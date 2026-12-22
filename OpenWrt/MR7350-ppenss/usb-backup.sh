#!/bin/sh
# OpenWrt Configuration Backup to USB with 30-Day Retention

# --- Configuration ---
BACKUP_DIR="/mnt/usb/openwrt_backups"
LOG_DIR="/mnt/usb/openwrt_logs"
LOG_FILE="$LOG_DIR/system.log"
FALLBACK_LOG="/tmp/system.log"
RETENTION_DAYS=30
DHCP_LEASES_FILE="$BACKUP_DIR/dhcp_static_leases.conf"

# --- Mount Check ---
mkdir -p /mnt/usb

if mountpoint -q /mnt/usb 2>/dev/null; then
    echo "USB backup filesystem is already mounted at /mnt/usb."
else
    # Let block-mount handle devices with existing fstab configuration first.
    if command -v block >/dev/null 2>&1; then
        block mount >/dev/null 2>&1 || true
    fi

    if ! mountpoint -q /mnt/usb 2>/dev/null; then
        USB_DEVICE_FOUND=0

        # Try removable USB disk partitions, then the whole disk.
        for sys_disk in /sys/class/block/sd*; do
            [ -r "$sys_disk/removable" ] || continue
            [ "$(cat "$sys_disk/removable" 2>/dev/null)" = "1" ] || continue

            disk=$(basename "$sys_disk")
            for sys_partition in "$sys_disk"/*; do
                [ -d "$sys_partition" ] || continue
                partition=$(basename "$sys_partition")
                [ "$partition" != "$disk" ] || continue
                [ -e "/dev/$partition" ] || continue
                USB_DEVICE_FOUND=1
                if mount "/dev/$partition" /mnt/usb >/dev/null 2>&1; then
                    break 2
                fi
            done

            if [ -e "/dev/$disk" ]; then
                USB_DEVICE_FOUND=1
                if mount "/dev/$disk" /mnt/usb >/dev/null 2>&1; then
                    break
                fi
            fi
        done
    fi
fi

if ! mountpoint -q /mnt/usb 2>/dev/null; then
    if [ "${USB_DEVICE_FOUND:-0}" = "0" ]; then
        echo "ERROR: No USB drive detected. No backup was performed." >> "$FALLBACK_LOG"
    else
        echo "ERROR: A USB drive was detected, but mounting /mnt/usb failed. No backup was performed." >> "$FALLBACK_LOG"
    fi
    exit 1
fi

# --- Setup Directories ---
if ! mkdir -p "$BACKUP_DIR" "$LOG_DIR"; then
    echo "ERROR: Could not create backup directories on /mnt/usb." >> "$FALLBACK_LOG"
    exit 1
fi

if ! touch "$BACKUP_DIR/.write_test" 2>/dev/null; then
    echo "ERROR: USB filesystem at /mnt/usb is not writable." >> "$FALLBACK_LOG"
    exit 1
fi
rm -f "$BACKUP_DIR/.write_test"

# --- Configure System Logging to USB ---
# Set system log to write to USB log file (using the UCI commands you provided)
uci del system.ntp.enabled 2>/dev/null
uci set system.@system[0].log_proto='udp'
uci set system.@system[0].log_file="$LOG_FILE"
uci set system.@system[0].conloglevel='8'
uci set system.@system[0].log_type='file'
uci commit system
/etc/init.d/log restart 2>/dev/null

# --- DHCP Static Leases Backup & Merge ---
backup_and_merge_dhcp_leases() {
    local tmp_leases="/tmp/dhcp_leases_current.conf"
    local new_leases="/tmp/dhcp_leases_new.conf"
    local existing_leases="/tmp/dhcp_leases_existing.conf"

    # Extract current static host sections from /etc/config/dhcp
    # Format: one block per host, using uci show output
    uci show dhcp 2>/dev/null | grep -E "^dhcp\.@host\[[0-9]+\]\." | \
        sed 's/^dhcp\.@host\[[0-9]+\]\.//' > "$tmp_leases"

    if [ ! -s "$tmp_leases" ]; then
        echo "No static DHCP leases found in /etc/config/dhcp."
        return 0
    fi

    # If backup file doesn't exist, save current leases and return
    if [ ! -f "$DHCP_LEASES_FILE" ]; then
        cp "$tmp_leases" "$DHCP_LEASES_FILE"
        echo "Saved $(wc -l < "$tmp_leases") static DHCP lease entries to $DHCP_LEASES_FILE"
        return 0
    fi

    # Load existing backup leases
    cp "$DHCP_LEASES_FILE" "$existing_leases"

    # Find entries in current config that are NOT in the backup file
    # Compare by MAC address (the primary identifier for static leases)
    : > "$new_leases"

    # Extract MAC addresses from current config
    grep '^mac=' "$tmp_leases" | sort -u > /tmp/macs_current.txt
    grep '^mac=' "$existing_leases" | sort -u > /tmp/macs_backup.txt

    # Find MACs in current but not in backup
    comm -23 /tmp/macs_current.txt /tmp/macs_backup.txt > /tmp/macs_new.txt

    if [ -s /tmp/macs_new.txt ]; then
        echo "Found $(wc -l < /tmp/macs_new.txt) new static lease(s) not in backup. Adding..."
        # For each new MAC, extract its full block from current config and append to backup
        while IFS= read -r mac_line; do
            mac_value="${mac_line#mac=}"
            # Extract all lines for this MAC from tmp_leases
            # A host block may have multiple lines; we need to capture the full entry
            # Simple approach: grep the mac line and associated ip/name lines that follow
            # Since uci show outputs each option on its own line, we collect lines until next mac
            awk -v mac="$mac_value" '
                BEGIN { in_block = 0; block = "" }
                /^mac=/ {
                    if (in_block) { print block; block = ""; in_block = 0 }
                    if ($0 == "mac=" mac) { in_block = 1; block = $0 "\n" }
                    next
                }
                in_block { block = block $0 "\n" }
                END { if (in_block) print block }
            ' "$tmp_leases" >> "$DHCP_LEASES_FILE"
        done < /tmp/macs_new.txt
        echo "Updated $DHCP_LEASES_FILE with new entries."
    else
        echo "No new static DHCP leases to add."
    fi

    # Clean up temp files
    rm -f "$tmp_leases" "$new_leases" "$existing_leases" /tmp/macs_*.txt
}

backup_and_merge_dhcp_leases

# --- Perform Backup ---
TIMESTAMP=$(date +"%Y-%m-%d_%H%M%S")
BACKUP_FILE="$BACKUP_DIR/backup_${TIMESTAMP}.tar.gz"

echo "Starting backup to $BACKUP_FILE"
sysupgrade -b "$BACKUP_FILE"

if [ -s "$BACKUP_FILE" ]; then
    echo "Backup successful: $BACKUP_FILE"
else
    echo "Error: Backup failed or file is empty."
    rm -f "$BACKUP_FILE"
    exit 1
fi

# --- Retention ---
echo "Cleaning up backups older than $RETENTION_DAYS days..."
find "$BACKUP_DIR" -type f -name "backup_*.tar.gz" -mtime +$RETENTION_DAYS -exec rm -v {} \;

echo "Backup process finished."