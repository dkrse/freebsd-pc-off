#!/bin/sh
# ==============================================================================
# IDLE SHUTDOWN SCRIPT for FreeBSD
# ==============================================================================
#
# PURPOSE:
#   Automatically shuts down the machine when ALL of the following conditions
#   are met:
#     1. No critical processes are running (pkg, rsync, build, ...)
#     2. SSH session is idle for more than 10 minutes (or none exists)
#     3. SFTP session is idle for more than 10 minutes (or none exists)
#     4. All HDD disks are in standby mode
#     5. All conditions are met 3 times in a row (= 45 min with 15-min cron)
#
# NOTE ON SSH/SFTP/SCP:
#   - SSH: idle time is tracked via 'w'. If the user has been idle for more
#     than 10 minutes, the session is ignored.
#     Idle time formats from 'w' on FreeBSD:
#       -      = currently active (0s)
#       34     = 34 minutes (bare number without colon)
#       1:23   = 1 hour 23 minutes
#       2days  = multiple days
#   - SFTP: existence of the 'sftp-server' process is monitored. On first
#     occurrence, the time and PID are recorded. If the connection is older
#     than IDLE_TIMEOUT, it is ignored. If SFTP disappears and reappears
#     (new PID), the timer resets.
#   - SCP: during an active transfer, disks are active (STEP 4), which blocks
#     shutdown on its own.
#
# INSTALLATION:
#   1. Copy the script:
#      sudo cp idle-shutdown.sh /usr/local/sbin/idle-shutdown.sh
#
#   2. Set permissions:
#      sudo chmod 750 /usr/local/sbin/idle-shutdown.sh
#
#   3. Add to crontab (sudo crontab -e):
#      */15 * * * * /usr/local/sbin/idle-shutdown.sh >> /var/log/idle-shutdown.log 2>&1
#
#   4. Create log file:
#      sudo touch /var/log/idle-shutdown.log
#
# TESTING:
#   Run manually with debug output:
#      sudo sh -x /usr/local/sbin/idle-shutdown.sh
#
#   Watch the log:
#      tail -f /var/log/idle-shutdown.log
#
# DISK CONFIGURATION:
#   Disks are configured to spin down after 600s (10 min) via camcontrol:
#      camcontrol standby ada0 -t 600
#      camcontrol standby ada1 -t 600
#      camcontrol standby ada3 -t 600
#
# ==============================================================================

# ==============================================================================
# CONFIGURATION - EDIT AS NEEDED
# ==============================================================================

# List of HDD disks that must be in standby before shutdown
# Find your disks with: camcontrol devlist
DATA_DISKS="ada0 ada1 ada3"

# File where the counter of consecutive successful checks is stored
# Using /tmp because it is cleared on reboot
CHECK_FILE="/tmp/shutdown_counter"

# File where the time and PID of the first SFTP session occurrence are stored
SFTP_SEEN_FILE="/tmp/shutdown_sftp_seen"

# Number of consecutive successful checks required before shutdown
# With a 15-minute cron: 3 checks = 45 minutes
REQUIRED_CONSECUTIVE=3

# Maximum SSH/SFTP session idle time in seconds
# 600 seconds = 10 minutes
IDLE_TIMEOUT=600

# List of processes that ALWAYS block shutdown (exact name match)
SAFE_PROCESSES="pkg freebsd-update rsync gitea gmake build poudriere syncthing git"

# ==============================================================================
# FUNCTIONS
# ==============================================================================

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S'): $1"
}

reset_counter() {
    rm -f "$CHECK_FILE"
    exit 0
}

parse_idle_to_seconds() {
    idle_str="$1"

    case "$idle_str" in
        -)
            # Currently active
            echo 0
            ;;
        *s)
            # Seconds (e.g. "45s") - less than a minute, treat as active
            echo 0
            ;;
        *days)
            # Multiple days of inactivity
            echo 999999
            ;;
        *:*)
            # H:MM format - hours and minutes (e.g. "1:23" = 1h 23min)
            h=$(echo "$idle_str" | cut -d: -f1)
            m=$(echo "$idle_str" | cut -d: -f2)
            echo $((h * 3600 + m * 60))
            ;;
        *)
            # Bare number = minutes (e.g. "34" = 34 minutes)
            echo $(($idle_str * 60))
            ;;
    esac
}

# ==============================================================================
# MAIN LOGIC
# ==============================================================================

log "=== STARTING CHECK ==="

# ------------------------------------------------------------------------------
# STEP 1: CHECK CRITICAL PROCESSES (exact name match)
# ------------------------------------------------------------------------------
# pgrep -x matches the EXACT process name (not a substring)
# ------------------------------------------------------------------------------

for proc in $SAFE_PROCESSES; do
    if pgrep -x "$proc" > /dev/null 2>&1; then
        log "BLOCKED: Process '$proc' is running"
        reset_counter
    fi
done

log "OK: No critical processes"

# ------------------------------------------------------------------------------
# STEP 2: CHECK SFTP SESSIONS
# ------------------------------------------------------------------------------
# SFTP does not create an interactive session visible via 'w', so the existence
# of the sftp-server process is monitored.
#
# Idle timeout logic:
#   - If sftp-server is NOT running: delete any record of a previous occurrence
#   - If sftp-server is running for the FIRST TIME: record current time and PID
#   - If sftp-server is running and PID changed: new session, reset timer
#   - If sftp-server is running and time since first seen < IDLE_TIMEOUT: block
#   - If sftp-server is running and time since first seen >= IDLE_TIMEOUT: ignore
# ------------------------------------------------------------------------------

if pgrep -f "sftp-server" > /dev/null 2>&1; then
    current_pid=$(pgrep -f "sftp-server" | head -1)
    now=$(date '+%s')

    if [ -f "$SFTP_SEEN_FILE" ]; then
        seen_time=$(awk '{print $1}' "$SFTP_SEEN_FILE")
        seen_pid=$(awk '{print $2}' "$SFTP_SEEN_FILE")

        if [ "$seen_pid" != "$current_pid" ]; then
            # New SFTP connection (different PID) - reset timer
            log "INFO: New SFTP session (PID changed: $seen_pid -> $current_pid), resetting timer"
            echo "$now $current_pid" > "$SFTP_SEEN_FILE"
            log "BLOCKED: Active SFTP session (idle: 0s < ${IDLE_TIMEOUT}s)"
            reset_counter
        else
            sftp_idle=$((now - seen_time))
            if [ "$sftp_idle" -lt "$IDLE_TIMEOUT" ]; then
                log "BLOCKED: SFTP session idle ${sftp_idle}s < ${IDLE_TIMEOUT}s"
                reset_counter
            else
                log "INFO: SFTP session ignored (idle: ${sftp_idle}s >= ${IDLE_TIMEOUT}s)"
            fi
        fi
    else
        # First occurrence - record time and PID
        echo "$now $current_pid" > "$SFTP_SEEN_FILE"
        log "BLOCKED: New SFTP session recorded (PID: $current_pid), idle: 0s < ${IDLE_TIMEOUT}s"
        reset_counter
    fi
else
    # sftp-server is not running - delete any stale record
    if [ -f "$SFTP_SEEN_FILE" ]; then
        log "INFO: SFTP session ended, removing record"
        rm -f "$SFTP_SEEN_FILE"
    fi
    log "OK: No active SFTP sessions"
fi

# ------------------------------------------------------------------------------
# STEP 3: CHECK SSH SESSIONS
# ------------------------------------------------------------------------------
# The 'w' command shows interactive SSH sessions with idle time.
# If the user has been idle less than IDLE_TIMEOUT (10 min) -> block shutdown.
# If idle more than IDLE_TIMEOUT -> ignore.
#
# Idle time formats from 'w' on FreeBSD:
#   -      = currently active
#   34     = 34 minutes (bare number)
#   1:23   = 1 hour 23 minutes
#   2days  = multiple days
# ------------------------------------------------------------------------------

ssh_blocking=false

while read -r line; do
    [ -z "$line" ] && continue

    user=$(echo "$line" | awk '{print $1}')
    tty=$(echo "$line" | awk '{print $2}')
    idle_str=$(echo "$line" | awk '{print $5}')
    idle_secs=$(parse_idle_to_seconds "$idle_str")

    if [ "$idle_secs" -lt "$IDLE_TIMEOUT" ]; then
        log "BLOCKED: User '$user' on $tty is active (idle: ${idle_str} = ${idle_secs}s)"
        ssh_blocking=true
        break
    else
        log "INFO: User '$user' on $tty is idle (${idle_str} = ${idle_secs}s >= ${IDLE_TIMEOUT}s)"
    fi
done << EOF
$(w -h 2>/dev/null)
EOF

if [ "$ssh_blocking" = true ]; then
    reset_counter
fi

log "OK: No active SSH sessions"

# ------------------------------------------------------------------------------
# STEP 4: CHECK HDD DISKS
# ------------------------------------------------------------------------------
# ATA command E5h (CHECK POWER MODE) - does not wake a disk that is in standby.
# Checks the second-to-last byte of the response:
#   00 = standby
#   anything else = active
#
# This also covers SCP transfers - during an active copy, disks are active.
# Disks spin down after 10 minutes of inactivity (configured via camcontrol).
# ------------------------------------------------------------------------------

all_standby=true

for disk in $DATA_DISKS; do
    response=$(camcontrol cmd "$disk" -a "E5 00 00 00 00 00 00 00 00 00 00 00" -r - 2>&1)

    if echo "$response" | grep -qi "error\|failed\|invalid\|timeout"; then
        log "ERROR: Disk $disk - check failed: $response"
        all_standby=false
        break
    fi

    power_state=$(echo "$response" | awk '{print $(NF-1)}')

    if [ "$power_state" = "00" ]; then
        log "OK: Disk $disk is in STANDBY"
    else
        log "BLOCKED: Disk $disk is ACTIVE (power_state: $power_state)"
        all_standby=false
        break
    fi
done

if [ "$all_standby" = false ]; then
    reset_counter
fi

log "OK: All disks in standby"

# ------------------------------------------------------------------------------
# STEP 5: INCREMENT COUNTER AND DECIDE
# ------------------------------------------------------------------------------
# Safety mechanism - requires 3 consecutive successful checks before shutdown
# (with 15-min cron = 45 minutes of certainty).
# ------------------------------------------------------------------------------

current_count=$(cat "$CHECK_FILE" 2>/dev/null || echo 0)
new_count=$((current_count + 1))
echo "$new_count" > "$CHECK_FILE"

log "COUNTER: $new_count / $REQUIRED_CONSECUTIVE"

if [ "$new_count" -ge "$REQUIRED_CONSECUTIVE" ]; then
    log "============================================"
    log "ALL CONDITIONS MET ${REQUIRED_CONSECUTIVE} TIMES IN A ROW"
    log "SYSTEM IS SHUTTING DOWN"
    log "============================================"

    rm -f "$CHECK_FILE"
    rm -f "$SFTP_SEEN_FILE"

    /sbin/shutdown -p now "Auto-shutdown: system idle"
else
    remaining=$((REQUIRED_CONSECUTIVE - new_count))
    log "Waiting for more checks (remaining: $remaining)"
fi

log "=== CHECK COMPLETE ==="
