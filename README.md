# SHABM - System Health & Auto-Backup Manager

## Purpose
A single Bash script for beginners to practise Bash automation: system checks, logging, backups, and network ops.

## Features
- Asks user for name (validated non-empty).
- Checks root privilege and adapts logging destination.
- System health checks (uptime, disk, memory, top processes).
- Backup of system log into dated archive directory.
- Service status checks (uses associative array).
- Ping servers read from `servers.txt` (skips comments/empty lines).
- Demonstrates for/while/until loops, break & continue, indexed & associative arrays.
- Menu-driven with case statement.
- Central logging under `/var/log/shabm/` (or `/tmp/shabm-logs` fallback).
- All actions logged with timestamps.

## Requirements
- Bash shell (>=4 recommended)
- tar, ping, systemctl/service command available for full functionality.
- For writing to /var/log you should run as root, otherwise script falls back to /tmp for logs.

## Run
1. Place `shabm.sh` and `servers.txt` in same folder.
2. Make executable: `chmod +x shabm.sh`
3. Run: `sudo ./shabm.sh`  (recommended to get full features)

# shabm-project
