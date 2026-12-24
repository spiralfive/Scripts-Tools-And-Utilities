#!/bin/sh
#

RUN_AT_BOOT_MODE="${RUN_AT_BOOT_MODE:-once}"
RUN_AT_BOOT_MARKER="/tmp/run-at-boot.done"

case "$RUN_AT_BOOT_MODE" in
    off|disabled|0|n|N|no|NO)
        echo "Run-at-boot script is disabled."
        exit 0
        ;;
esac

if [ "$RUN_AT_BOOT_MODE" != "force" ] && [ -f "$RUN_AT_BOOT_MARKER" ]; then
    echo "Run-at-boot script has already completed; skipping."
    exit 0
fi


BOOT_CRON_ENTRY="* * * * * wget -qO /root/run-at-boot.sh 'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/run-at-boot.sh' >/dev/null 2>&1 && chmod 0755 /root/run-at-boot.sh && /root/run-at-boot.sh >/dev/null 2>&1"
BOOT_CRON_COMMENT="# Download and run the boot setup script after every reboot"
CRON_FILE="/etc/crontabs/root"
CRON_TMP="/tmp/run-at-boot.crontab"

if [ -f "$CRON_FILE" ]; then
    awk -v entry="$BOOT_CRON_ENTRY" -v comment="$BOOT_CRON_COMMENT" \
        '$0 != entry && $0 != comment' "$CRON_FILE" >"$CRON_TMP" &&
        cat "$CRON_TMP" >"$CRON_FILE"
    rm -f "$CRON_TMP"

    /etc/init.d/cron restart >/dev/null 2>&1 || true
fi

echo "Running custom commands at boot now..."

# Keep USB backup scipt up to date. It will be run at boot and then remove itself from the cron schedule.
if wget -qO /root/backup_usb.sh \
    'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/usb-backup.sh'; then
    
    chmod 0755 /root/backup_usb.sh

    echo "USB backup script updated."

fi

# Keep the firewall script up to date
if wget -qO /root/setup-firewall.sh \
    'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/setup-firewall.sh'; then
    
    chmod 0755 /root/setup-firewall.sh

    echo "Firewall setup script updated."

fi

# Keep Home Assistant notifiction script up to date
if wget -qO /etc/mwan3.user \
    'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/mwan3-hass-notification.sh'; then
    
    chmod 0755 /etc/mwan3.user
    
    echo "Updated mwan3 notification script"
fi

# Persist completion so this script only runs once on subsequent boots.
touch "$RUN_AT_BOOT_MARKER"