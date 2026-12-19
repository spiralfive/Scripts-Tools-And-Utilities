#!/bin/sh

# TODO modify this to accept the webhook url and the action as arguments, so it can be run from cron with different values.

# ACTION and INTERFACE are provided by mwan3 as environment variables.

HA="http://10.0.0.42:8123/api/webhook"

notify() {
    logger -t mwan3-notify "$1"
    curl -m 10 -fsS -X POST "$HA/$2" \
        -H "Content-Type: application/json" \
        -d "{\"state\":\"$3\"}" \
        || logger -t mwan3-notify "Webhook $2 failed"
}

case "$ACTION $INTERFACE" in
    "disconnected wan")  notify "Primary WAN down"      primary-wan-down   down ;;
    "connected wan")     notify "Primary WAN restored"  primary-wan-up     up   ;;
    "disconnected wanb") notify "Secondary WAN down"    secondary-wan-down down ;;
    "connected wanb")    notify "Secondary WAN restored" secondary-wan-up  up   ;;
esac