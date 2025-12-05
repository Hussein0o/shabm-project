#!/usr/bin/env bash
# SHABM - System Health & Auto-Backup Manager
# Features: variables, user input validation, file tests, functions, loops, arrays,
#           case menu, logging, backup, ping servers, service checks, etc

DATE="$(date +%F)"                          # YYYY-MM-DD
TIME="$(date +%T)"                          # HH:MM:SS
BASE_ARCHIVE_DIR="/tmp/shabm-backups-$DATE"
LOG_DIR="/var/log/shabm"
LOG_FILE="${LOG_DIR}/shabm.log"
SERVERS_FILE="./servers.txt"                # file containing servers to ping
SYSLOG_CANDIDATES=("/var/log/syslog" "/var/log/messages" "/var/log/auth.log")

# Indexed array (will be filled from servers.txt)
declare -a SERVERS_INDEXED
# Associative array: service -> friendly name
declare -A SERVICES_MAP=( ["ssh"]="SSH Daemon" ["cron"]="Cron Daemon" ["networking"]="Networking" ["nginx"]="Nginx" )

# -------------------------
# Utility: logging function
# -------------------------
log() {
    local level="$1"; shift
    local msg="$*"
    local ts
    ts="$(date +"%F %T")"
    # Ensure log dir exists (if not root, fallback to /tmp)
    if [ ! -d "$LOG_DIR" ]; then
        mkdir -p "$LOG_DIR" 2>/dev/null || mkdir -p "/tmp/shabm-logs" >/dev/null 2>&1 && LOG_DIR="/tmp/shabm-logs" && LOG_FILE="${LOG_DIR}/shabm.log"
    fi
    echo "[$ts] [$level] $msg" | tee -a "$LOG_FILE"
}

# -------------------------
# Validate user input (name)
# -------------------------
ask_username() {
    local name=""
    while true; do
        read -r -p "Enter your name (required): " name
        # trim whitespace
        name="$(echo "$name" | awk '{$1=$1;print}')"
        if [ -z "$name" ]; then
            echo "Name cannot be empty. Please enter a valid name."
            continue
        fi
        USER_NAME="$name"
        log "INFO" "User provided name: $USER_NAME"
        break
    done
}

# -------------------------
# Check if script runs as root (demonstration)
# -------------------------
check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        log "WARN" "Script is NOT running as root. Some operations (writing to /var/log, reading protected logs) may fail."
        echo "Warning: Not running as root. I'll try to continue, but some features may need root privileges."
        # We will not exit; instead fallback logging dir may be used in log()
    else
        log "INFO" "Script is running as root."
    fi
}

# -------------------------
# System health check
# -------------------------
system_health_check() {
    log "INFO" "Starting system health check..."
    echo "---- System Health ----"
    # Uptime & Load
    uptime_info="$(uptime -p 2>/dev/null || cat /proc/uptime 2>/dev/null)"
    echo "Uptime: $uptime_info"
    log "INFO" "Uptime: $uptime_info"

    # Disk usage (root)
    df -h / 2>/dev/null | sed -n '1,2p' | tee -a "$LOG_FILE"
    disk_percent=$(df / --output=pcent 2>/dev/null | tail -1 | tr -dc '0-9')
    log "INFO" "Root disk usage: ${disk_percent:-N/A}%"

    # Memory usage
    free -h | sed -n '1,2p' | tee -a "$LOG_FILE"
    mem_used=$(free -m | awk '/^Mem:/ {print $3 "MB / " $2 "MB"}')
    log "INFO" "Memory: $mem_used"

    # Check top processes (requires ps)
    echo "Top 5 processes by memory:"
    ps aux --sort=-%mem | awk 'NR<=6{print $0}' | tee -a "$LOG_FILE"
    log "INFO" "Completed system health check."
}

# -------------------------
# Backup function
# -------------------------
backup_syslog() {
    log "INFO" "Starting backup process..."
    mkdir -p "$BASE_ARCHIVE_DIR"
    # Find a syslog candidate that exists and is readable
    local source=""
    for cand in "${SYSLOG_CANDIDATES[@]}"; do
        if [ -f "$cand" ] && [ -r "$cand" ]; then
            source="$cand"
            break
        fi
    done

    if [ -z "$source" ]; then
        log "ERROR" "No readable syslog found among candidates: ${SYSLOG_CANDIDATES[*]}"
        echo "No readable system log found to back up."
        return 1
    fi

    # If file empty -> warn but continue
    if [ ! -s "$source" ]; then
        log "WARN" "Source log $source is empty."
        echo "Warning: $source is empty. Proceeding to create archive anyway."
    fi

    # Create tar.gz archive named with timestamp
    local tarname="syslog-$(date +"%F_%H-%M-%S").tar.gz"
    tar -czf "$BASE_ARCHIVE_DIR/$tarname" -C "$(dirname "$source")" "$(basename "$source")" 2>/dev/null
    if [ $? -eq 0 ]; then
        log "INFO" "Backup successful: $BASE_ARCHIVE_DIR/$tarname"
        echo "Backup created: $BASE_ARCHIVE_DIR/$tarname"
    else
        log "ERROR" "Backup failed for $source"
        echo "Backup failed."
        return 2
    fi
}

# -------------------------
# Service status check
# -------------------------
check_services() {
    log "INFO" "Checking services..."
    echo "Service status:"
    # iterate associative array (for loop)
    for svc in "${!SERVICES_MAP[@]}"; do
        friendly="${SERVICES_MAP[$svc]}"
        # Prefer systemctl if available
        if command -v systemctl >/dev/null 2>&1; then
            status="$(systemctl is-active "$svc" 2>/dev/null)"
            if [ "$status" = "active" ]; then
                echo "$friendly ($svc): ACTIVE"
                log "INFO" "$svc is active"
            else
                echo "$friendly ($svc): INACTIVE or NOT FOUND"
                log "WARN" "$svc is inactive/not-found"
            fi
        else
            # fallback to service command
            service "$svc" status >/dev/null 2>&1
            if [ $? -eq 0 ]; then
                echo "$friendly ($svc): ACTIVE (via service)"
                log "INFO" "$svc is active (service)"
            else
                echo "$friendly ($svc): INACTIVE or NOT FOUND (via service)"
                log "WARN" "$svc is inactive/not-found (service)"
            fi
        fi
    done
}

# -------------------------
# Ping servers function
# -------------------------
ping_servers() {
    log "INFO" "Starting ping servers procedure..."
    # Check servers file exists and readable
    if [ ! -f "$SERVERS_FILE" ]; then
        log "ERROR" "Servers file $SERVERS_FILE not found."
        echo "Servers file not found: $SERVERS_FILE"
        return 1
    fi
    if [ ! -r "$SERVERS_FILE" ]; then
        log "ERROR" "Servers file $SERVERS_FILE is not readable."
        echo "Servers file is not readable: $SERVERS_FILE"
        return 2
    fi

    # Read servers into indexed array, skipping empty/comment lines
    SERVERS_INDEXED=()
    while IFS= read -r line || [ -n "$line" ]; do
        # trim
        line="$(echo "$line" | awk '{$1=$1;print}')"
        # continue for comments or empty
        [[ -z "$line" || "$line" =~ ^# ]] && continue
        # If line equals STOP -> break scanning (demonstrate break)
        if [ "$line" = "STOP" ]; then
            log "INFO" "Encountered STOP marker in servers file. Stopping scan."
            break
        fi
        SERVERS_INDEXED+=("$line")
    done < "$SERVERS_FILE"

    # For each server try ping with an until loop (wait for response) with timeout attempts
    for srv in "${SERVERS_INDEXED[@]}"; do
        echo "Pinging $srv..."
        log "INFO" "Attempting to ping $srv"
        attempts=0
        max_attempts=5
        success=0
        # until ping returns success or attempts exceed max_attempts
        until [ $attempts -ge $max_attempts ]; do
            # Using ping with 1 packet and 2s timeout
            if ping -c 1 -W 2 "$srv" >/dev/null 2>&1; then
                echo "$srv is reachable"
                log "INFO" "$srv reachable on attempt $((attempts+1))"
                success=1
                break  # stop until loop early on success
            else
                log "DEBUG" "Attempt $((attempts+1)) failed for $srv"
            fi
            attempts=$((attempts+1))
            sleep 1
        done

        if [ $success -eq 0 ]; then
            echo "$srv is not reachable after $max_attempts attempts."
            log "WARN" "$srv not reachable after $max_attempts attempts"
        fi
    done
    log "INFO" "Completed ping servers procedure."
}

# -------------------------
# Menu (case statement)
# -------------------------
show_menu() {
    clear
    cat <<EOF
SHABM - System Health & Auto-Backup Manager
Date: $DATE  Time: $TIME
User: ${USER_NAME:-Unknown}
Choose an option:
  1) Run system health check
  2) Create a backup (syslog)
  3) Check service status
  4) Ping servers (from $SERVERS_FILE)
  5) Exit
EOF
}

# -------------------------
# Bootstrap & validations
# -------------------------
main() {
    # Ask user name (must not be empty)
    ask_username

    # Check root (log warning if not)
    check_root

    # Ensure log directory exists and is writable (file tests -d -f -r -s)
    if [ -d "$LOG_DIR" ]; then
        log "INFO" "Log directory exists: $LOG_DIR"
    else
        mkdir -p "$LOG_DIR" 2>/dev/null || { log "WARN" "Could not create $LOG_DIR, switching to /tmp/shabm-logs"; LOG_DIR="/tmp/shabm-logs"; mkdir -p "$LOG_DIR"; LOG_FILE="${LOG_DIR}/shabm.log"; }
    fi

    # Show menu loop
    while true; do
        show_menu
        read -r -p "Select [1-5]: " choice
        case "$choice" in
            1)
                log "INFO" "User selected: system health check"
                system_health_check
                read -r -p "Press Enter to continue..."
                ;;
            2)
                log "INFO" "User selected: create backup"
                backup_syslog
                read -r -p "Press Enter to continue..."
                ;;
            3)
                log "INFO" "User selected: service status"
                check_services
                read -r -p "Press Enter to continue..."
                ;;
            4)
                log "INFO" "User selected: ping servers"
                ping_servers
                read -r -p "Press Enter to continue..."
                ;;
            5)
                log "INFO" "User exited the program."
                echo "Goodbye, $USER_NAME"
                exit 0
                ;;
            *)
                echo "Invalid option. Valid choices: 1,2,3,4,5"
                log "WARN" "Invalid menu choice: $choice"
                ;;
        esac
    done
}

# trap Ctrl+C to log exit
trap 'log "INFO" "User interrupted (SIGINT). Exiting."; exit 1' INT

# Run main
main

