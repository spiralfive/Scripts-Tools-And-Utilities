#!/bin/sh
# OpenWrt Configuration Backup to USB with 30-Day Retention


# Cron commands for running this and setting up access:

# # Backup settings twice a day to USB storage
# 0 3,15 * * * /root/backup_usb.sh >/dev/null 2>&1

# # Mount the backups folder so it can be browsed remotely - ex: ts-rr.acld.cc/backups
# @reboot ln -sfn /mnt/usb/openwrt_backups /www/backups

# TODO:

# To Add: Verify the USB drive is mounted before running the backup. If not, attempt to mount it or exit with an error message.

# To Add : setup logging to USB drive if drive is mounted, or remove the config item if not present 

# To Add: Backup static DHCP leases from /etc/config/dhcp - and de-duplicate them before adding to the backup archive. This ensures that any custom static leases are preserved across backups.

# To Add: Restore DHCP leases - add a flag to copy the backup back to /etc/config/dhcp and restart the DHCP service. This allows for easy restoration of static leases if needed.

# --- Configuration ---
# Set this to the actual mount point of your USB drive
BACKUP_DIR="/mnt/usb/openwrt_backups"
# How many days of backups to keep
RETENTION_DAYS=30

# --- Setup ---
# Create the backup directory if it doesn't exist
mkdir -p "$BACKUP_DIR"

# Generate a timestamp for the filename (Format: YYYY-MM-DD_HHMMSS)
TIMESTAMP=$(date +"%Y-%m-%d_%H%M%S")
BACKUP_FILE="$BACKUP_DIR/backup_${TIMESTAMP}.tar.gz"

# --- Perform Backup ---
# sysupgrade -b creates a standard OpenWrt configuration archive
echo "Starting backup to $BACKUP_FILE"
sysupgrade -b "$BACKUP_FILE"

# Check if the backup was successful (file exists and is not empty)
if [ -s "$BACKUP_FILE" ]; then
    echo "Backup successful: $BACKUP_FILE"
else
    echo "Error: Backup failed or file is empty."
    # Remove the empty file if it exists
    rm -f "$BACKUP_FILE"
    exit 1
fi

# --- Retention (Delete files older than 30 days) ---
# Find and delete files in the backup directory older than RETENTION_DAYS
echo "Cleaning up backups older than $RETENTION_DAYS days..."
find "$BACKUP_DIR" -type f -name "backup_*.tar.gz" -mtime +$RETENTION_DAYS -exec rm -v {} \;

echo "Backup process finished."