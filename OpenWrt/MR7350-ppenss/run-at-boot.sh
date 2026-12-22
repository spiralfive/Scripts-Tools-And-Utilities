#!/bin/sh
#
# This runs at each boot, is for custom commands to run at each boot.

RUN_AT_BOOT_MODE="${RUN_AT_BOOT_MODE:-once}"
RUN_AT_BOOT_MARKER="/etc/run-at-boot.done"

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

echo "Running custom commands at boot..."

# Persist completion so this script only runs once on subsequent boots.
touch "$RUN_AT_BOOT_MARKER"