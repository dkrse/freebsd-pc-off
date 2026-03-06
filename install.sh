#!/bin/sh
# ==============================================================================
# INSTALL.SH - Installation script for idle-shutdown
# ==============================================================================
#
# Usage:
#   chmod +x install.sh
#   sudo ./install.sh
#
# What it does:
#   1. Copies idle-shutdown.sh to /usr/local/sbin/
#   2. Sets correct permissions (755, root:wheel)
#   3. Creates the log file
#   4. Offers to add the cron entry
#
# ==============================================================================

# Output colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Paths
SCRIPT_DIR="$(dirname "$0")"
SOURCE_FILE="${SCRIPT_DIR}/idle-shutdown.sh"
DEST_DIR="/usr/local/sbin"
DEST_FILE="${DEST_DIR}/idle-shutdown.sh"
LOG_FILE="/var/log/idle-shutdown.log"
CRON_LINE="*/15 * * * * ${DEST_FILE} >> ${LOG_FILE} 2>&1"

# ------------------------------------------------------------------------------
# Functions
# ------------------------------------------------------------------------------

log_info() {
    echo "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo "${RED}[ERROR]${NC} $1"
}

# ------------------------------------------------------------------------------
# Pre-flight checks
# ------------------------------------------------------------------------------

# Must be run as root
if [ "$(id -u)" -ne 0 ]; then
    log_error "This script must be run as root!"
    echo "Use: sudo $0"
    exit 1
fi

# Source file must exist
if [ ! -f "$SOURCE_FILE" ]; then
    log_error "File idle-shutdown.sh not found!"
    echo "Expected path: $SOURCE_FILE"
    echo "Make sure install.sh and idle-shutdown.sh are in the same directory."
    exit 1
fi

# ------------------------------------------------------------------------------
# Installation
# ------------------------------------------------------------------------------

echo "=============================================="
echo "  IDLE-SHUTDOWN INSTALLATION"
echo "=============================================="
echo ""

# 1. Back up existing script
if [ -f "$DEST_FILE" ]; then
    BACKUP_FILE="${DEST_FILE}.backup.$(date +%Y%m%d_%H%M%S)"
    log_warn "Existing script will be backed up to: $BACKUP_FILE"
    cp "$DEST_FILE" "$BACKUP_FILE"
fi

# 2. Copy the script
log_info "Copying idle-shutdown.sh to ${DEST_DIR}/"
cp "$SOURCE_FILE" "$DEST_FILE"

if [ $? -ne 0 ]; then
    log_error "Copy failed!"
    exit 1
fi

# 3. Set permissions
log_info "Setting permissions (755, root:wheel)"
chmod 755 "$DEST_FILE"
chown root:wheel "$DEST_FILE"

# 4. Create log file
if [ ! -f "$LOG_FILE" ]; then
    log_info "Creating log file: $LOG_FILE"
    touch "$LOG_FILE"
    chmod 644 "$LOG_FILE"
else
    log_info "Log file already exists: $LOG_FILE"
fi

# 5. Check crontab
echo ""
log_info "Checking crontab..."

if crontab -l 2>/dev/null | grep -q "idle-shutdown.sh"; then
    log_warn "Cron entry already exists:"
    crontab -l | grep "idle-shutdown.sh"
    echo ""
    echo "To change the interval, use: sudo crontab -e"
else
    echo ""
    echo "No cron entry found. Do you want to add one?"
    echo ""
    echo "  ${CRON_LINE}"
    echo ""
    printf "Add to crontab? [y/N]: "
    read -r answer

    if [ "$answer" = "y" ] || [ "$answer" = "Y" ]; then
        # Add to crontab
        (crontab -l 2>/dev/null; echo "$CRON_LINE") | crontab -

        if [ $? -eq 0 ]; then
            log_info "Cron entry added!"
        else
            log_error "Failed to add cron entry!"
            echo "Add it manually with: sudo crontab -e"
        fi
    else
        log_info "Cron entry was not added."
        echo ""
        echo "To add it manually, run:"
        echo "  sudo crontab -e"
        echo ""
        echo "And add the line:"
        echo "  ${CRON_LINE}"
    fi
fi

# ------------------------------------------------------------------------------
# Done
# ------------------------------------------------------------------------------

echo ""
echo "=============================================="
echo "  INSTALLATION COMPLETE"
echo "=============================================="
echo ""
echo "Files:"
echo "  Script:  $DEST_FILE"
echo "  Log:     $LOG_FILE"
echo ""
echo "Next steps:"
echo "  1. Edit the configuration in the script:"
echo "     sudo nano $DEST_FILE"
echo ""
echo "  2. Check disk settings (DATA_DISKS):"
echo "     camcontrol devlist"
echo ""
echo "  3. Check network interface (NETWORK_INTERFACE):"
echo "     ifconfig | grep '^[a-z]'"
echo ""
echo "  4. Test the script:"
echo "     sudo sh -x $DEST_FILE"
echo ""
echo "  5. Watch the log:"
echo "     tail -f $LOG_FILE"
echo ""
