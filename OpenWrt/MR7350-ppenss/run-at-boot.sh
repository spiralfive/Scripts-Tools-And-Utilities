#!/bin/sh
#
# This runs at each boot, is for custom commands to run at each boot.
touch "$RUN_AT_BOOT_MARKER"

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

echo "Running custom commands at boot..."

# Persist completion so this script only runs once on subsequent boots.
touch "$RUN_AT_BOOT_MARKER"