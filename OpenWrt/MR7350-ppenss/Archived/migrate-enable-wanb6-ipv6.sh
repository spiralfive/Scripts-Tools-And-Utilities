#!/bin/sh
# Migrate a router set up by an older 123-initial-setup-script.sh to dual-WAN
# IPv6:
#   - enable wanb6 (secondary ISP IPv6) and re-enable IPv6 on lan4
#   - give wan/wan6/wanb/wanb6 distinct metrics
#   - enable NAT66 (masq6) on the WAN firewall zone
#   - enable mwan3 IPv6 failover across wan6 and wanb6
#
# Run on the router: sh migrate-enable-wanb6-ipv6.sh

WANB_DEV="lan4"

# --- network ---
echo "Setting distinct metrics on wan/wan6/wanb/wanb6..."
uci set network.wan.metric='10'
uci set network.wan6.metric='11'
uci set network.wanb.metric='20'
uci set network.wanb6.metric='21'

echo "Enabling wanb6..."
uci set network.wanb6.device="$WANB_DEV"
uci set network.wanb6.proto='dhcpv6'
uci -q delete network.wanb6.enabled || true
uci -q delete network.wanb6.disabled || true
uci -q delete network.wanb6.auto || true

# Re-enable IPv6 on the secondary WAN device (the old setup disabled it)
uci -q delete network.cfg0f0f15.ipv6 || true
for sec in $(uci -q show network | sed -n 's/^network\.\([^.=]*\)=device$/\1/p'); do
    if [ "$(uci -q get "network.$sec.name")" = "$WANB_DEV" ]; then
        uci -q delete "network.$sec.ipv6" || true
    fi
done

# --- firewall: add wanb6 to the WAN zone and enable NAT66 ---
echo "Adding wanb6 to the WAN firewall zone and enabling NAT66..."
i=0
while uci -q get "firewall.@zone[$i]" >/dev/null; do
    if [ "$(uci -q get "firewall.@zone[$i].name")" = "wan" ]; then
        uci -q del_list "firewall.@zone[$i].network=wanb6" || true
        uci add_list "firewall.@zone[$i].network=wanb6"
        uci set "firewall.@zone[$i].masq6=1"
        break
    fi
    i=$((i + 1))
done

# --- mwan3: enable wanb6 and add it to the IPv6 failover ---
echo "Updating mwan3 for IPv6 failover..."
uci set mwan3.globals.ipv6_routing='on'
uci -q delete mwan3.wanb6 || true
uci set mwan3.wanb6=interface
uci set mwan3.wanb6.enabled='1'
uci set mwan3.wanb6.family='ipv6'
uci add_list mwan3.wanb6.track_ip='2606:4700:4700::1111'
uci add_list mwan3.wanb6.track_ip='2001:4860:4860::8888'
uci set mwan3.wanb6.reliability='2'
uci set mwan3.wanb6.up='5'
uci set mwan3.wanb6.down='5'

uci -q delete mwan3.wanb6_m2 || true
uci set mwan3.wanb6_m2=member
uci set mwan3.wanb6_m2.interface='wanb6'
uci set mwan3.wanb6_m2.metric='2'
uci set mwan3.wanb6_m2.weight='1'

uci -q delete mwan3.failover.use_member || true
uci add_list mwan3.failover.use_member='wan_m1'
uci add_list mwan3.failover.use_member='wan6_m1'
uci add_list mwan3.failover.use_member='wanb_m2'
uci add_list mwan3.failover.use_member='wanb6_m2'

uci set mwan3.default_rule_v6.use_policy='failover'
uci set mwan3.web_rule_v6.use_policy='failover'

uci commit network
uci commit firewall
uci commit mwan3

/etc/init.d/network reload
sleep 3
/etc/init.d/firewall reload
/etc/init.d/mwan3 restart

echo "Done. Verify with:"
echo "  uci show network.wan network.wan6 network.wanb network.wanb6"
echo "  uci show firewall | grep -E 'network=|masq6'"
echo "  uci show mwan3 | grep -E 'wanb6|failover_|rule_v6'"
echo "  mwan3 status"
