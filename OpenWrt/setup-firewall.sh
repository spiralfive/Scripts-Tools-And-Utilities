#!/bin/sh
# OpenWrt fw4 nftables hostname allowlist updater (source-based)
# Allows inbound TCP to $PORTS only from IPs resolved from $HOSTNAMES.

# Store in router at /usr/bin/update_wan_allow.sh

# TODO: modify this to accept the ports and hostnames as arguments, so it can be run from cron with different values.

# --- CONFIGURATION ---
HOSTNAMES="rr.acld.cc pt.acld.cc"
PORTS="80"
SET_NAME="wan_allow_hosts"
CHAIN_NAME="wan_allow_in"
TABLE="inet fw4"
# ---------------------

# 1. Rebuild the set
nft destroy set $TABLE $SET_NAME 2>/dev/null
nft add set $TABLE $SET_NAME { type ipv4_addr \; }

# 2. Resolve hostnames
for HOST in $HOSTNAMES; do
    for IP in $(nslookup "$HOST" 2>/dev/null | awk '/^Address: / { print $2 }'); do
        case "$IP" in
            *[!0-9.]*) continue ;;
        esac
        nft add element $TABLE $SET_NAME { $IP }
    done
done

# 3. Build the chain (destroy + recreate so the rule is always fresh)
nft destroy chain $TABLE $CHAIN_NAME 2>/dev/null
nft add chain $TABLE $CHAIN_NAME

# Only accept traffic whose SOURCE is in the set, to the given port(s)
nft add rule $TABLE $CHAIN_NAME ip saddr @$SET_NAME tcp dport { $PORTS } accept

# 4. Hook the chain into input (idempotent — remove old jump first)
nft -a list chain $TABLE input 2>/dev/null \
  | awk -v c="$CHAIN_NAME" '$0 ~ "jump " c {print $NF}' \
  | while read h; do nft delete rule $TABLE input handle $h; done

nft insert rule $TABLE input jump $CHAIN_NAME