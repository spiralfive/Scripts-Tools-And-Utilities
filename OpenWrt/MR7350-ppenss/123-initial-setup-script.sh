#!/bin/sh
# 
# RUN COMMAND:
# wget -qO /tmp/123-initial-setup-script.sh 'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/123-initial-setup-script.sh' && chmod 0755 /tmp/123-initial-setup-script.sh && /tmp/123-initial-setup-script.sh
#
# VLAN trunking on lan1-3, and an isolated IoT network (VLAN 10) with its own
# DHCP range, firewall zone and SSID.
#
# Usage:
#   DEVICE_NAME=office ./99-setup-mwan-tailscale-footstrap.sh
#   ./99-setup-mwan-tailscale-footstrap.sh office
#   (or run it from an interactive shell and it will prompt)

# ===========================================================================
# Settings - edit these
# ===========================================================================
LAN_DEV_PORTS="lan1 lan2 lan3"     # trunk ports (VLAN 1 untagged, IoT VLAN tagged)
WANB_DEV="lan4"                    # secondary WAN port (may be eth0.4 etc. on some DSA targets)

IOT_VLAN="10"                      # change to 20 if you want VLAN 20 instead
IOT_DHCP_START="100"
IOT_DHCP_LIMIT="150"

USE_MWAN3="${USE_MWAN3:-}"
if [ -z "$USE_MWAN3" ] && [ -t 0 ]; then
    printf 'Use mwan3 for multiple WANs? [y/N]: '
    read -r _v
    case "${_v:-n}" in
        y|Y|yes|YES) USE_MWAN3="y" ;;
        *) USE_MWAN3="n" ;;
    esac
fi
case "${USE_MWAN3:-n}" in
    y|Y|yes|YES) USE_MWAN3="y" ;;
    *) USE_MWAN3="n" ;;
esac

# ===========================================================================
# 0. Set device name and prompt for network/wireless settings
# ===========================================================================
# uci-defaults runs at boot with no TTY, so only prompt when interactive.
DEVICE_NAME="${DEVICE_NAME:-$1}"
if [ -z "$DEVICE_NAME" ] && [ -t 0 ]; then
    printf 'Enter a short device name: '
    read -r DEVICE_NAME
fi

if [ -n "$DEVICE_NAME" ]; then
    uci set system.@system[0].hostname="OpenWrt-${DEVICE_NAME}"
else
    uci set system.@system[0].hostname='OpenWrt'
fi

# Set the timezone to Eastern Time (US & Canada). Change if needed.
uci set system.@system[0].zonename='America/New_York'
uci set system.@system[0].timezone='EST5EDT,M3.2.0,M11.1.0'

# Provide local time server
uci set system.ntp.enabled='0'
uci set system.ntp.enable_server='1'

# LAN / IoT settings are prompted when interactive; env vars pre-seed the answers.
LAN_IP="${LAN_IP:-10.0.0.1}"
LAN_NETMASK="${LAN_NETMASK:-255.255.252.0}"
LAN_SSID="${LAN_SSID:-MainNetwork}"
LAN_KEY="${LAN_KEY:-DefaultPasword123}"
IOT_IP="${IOT_IP:-192.168.10.1}"
IOT_NETMASK="${IOT_NETMASK:-255.255.255.0}"
IOT_SSID="${IOT_SSID:-IoTNetwork}"
IOT_KEY="${IOT_KEY:-123DefaultPasword}"
ROOT_PASSWORD="${ROOT_PASSWORD:-}"

apk update

# ##############################################################
# Tailscale Layout / Intention:
#
# - ts_bypass - failover, should be very stable for remote access
#
# - iot_restr_rule (only 192.168.10.66 - dynanode) - iot_wan_only
#
# - everything else = balanced

# ===========================================================================
# 1. Install mwan3-nft (not in official feed, use community script)
# ===========================================================================
if [ "$USE_MWAN3" = "y" ] && [ ! -f /etc/init.d/mwan3 ]; then
    # mwan3 requires ip-full. OpenWrt can leave ip-tiny installed and the
    # two ip implementations conflict, so replace the tiny variant first.
    if apk info -e ip-tiny >/dev/null 2>&1; then
        apk del ip-tiny || exit 1
        apk add ip-full || exit 1
    fi

    cd /tmp || exit 1
    wget -qO mwan3-nft-update.sh \
        https://gist.githubusercontent.com/jamesmacwhite/7f6463ae7b307692c26a81be5cddbdcf/raw/70088070644b1a95222f14d2f4b86d6bf7fdec32/mwan3-nft-update.sh
    chmod +x ./mwan3-nft-update.sh
    ./mwan3-nft-update.sh -l
fi

# ===========================================================================
# 2. Install luci-theme-footstrap
# ===========================================================================
apk add luci-theme-footstrap 2>/dev/null || {
    # If official feed does not have it, use author's install script
    wget -qO- https://raw.githubusercontent.com/VizzleTF/luci-theme-footstrap/main/install.sh | sh
}

# ===========================================================================
# 3. Set Footstrap as default theme
# ===========================================================================
uci set luci.themes.Footstrap='/luci-static/footstrap'
uci set luci.main.mediaurlbase='/luci-static/footstrap'
rm -f /tmp/luci-indexcache*

# ===========================================================================
# 4. Install Tailscale and patch memory parameters
# ===========================================================================
if ! command -v tailscale >/dev/null 2>&1; then
    apk add tailscale
fi

if [ -t 0 ]; then
    printf 'LAN IP address (ex: 10.0.0.1) [%s]: ' "$LAN_IP"; read -r _v; [ -n "$_v" ] && LAN_IP="$_v"
    printf 'LAN netmask (ex: 255.255.252.0) [%s]: ' "$LAN_NETMASK"; read -r _v; [ -n "$_v" ] && LAN_NETMASK="$_v"
    printf 'Main SSID (ex: ACloud) [%s]: ' "$LAN_SSID"; read -r _v; [ -n "$_v" ] && LAN_SSID="$_v"
    printf 'Main WiFi password [%s]: ' "$LAN_KEY"; read -r _v; [ -n "$_v" ] && LAN_KEY="$_v"
    printf 'IoT IP address (ex: 192.168.10.1) [%s]: ' "$IOT_IP"; read -r _v; [ -n "$_v" ] && IOT_IP="$_v"
    printf 'IoT netmask (ex: 255.255.255.0) [%s]: ' "$IOT_NETMASK"; read -r _v; [ -n "$_v" ] && IOT_NETMASK="$_v"
    printf 'IoT SSID (ex: ACloud-IoT) [%s]: ' "$IOT_SSID"; read -r _v; [ -n "$_v" ] && IOT_SSID="$_v"
    printf 'IoT WiFi password [%s]: ' "$IOT_KEY"; read -r _v; [ -n "$_v" ] && IOT_KEY="$_v"
    printf 'Router root password: '
    stty -echo 2>/dev/null
    read -r ROOT_PASSWORD
    stty echo 2>/dev/null
    echo
fi

# Set the root password if one was provided
if [ -n "$ROOT_PASSWORD" ]; then
    (printf '%s\n%s\n' "$ROOT_PASSWORD" "$ROOT_PASSWORD") | passwd root
fi

apk add luci-app-advanced-reboot
apk add https-dns-proxy
apk add luci-app-https-dns-proxy
apk add zram-swap
apk add ddns-scripts
apk add ddns-scripts-cloudflare
apk add ddns-scripts-services
apk add luci-app-ddns
apk add block-mount
apk add kmod-usb3
apk add kmod-usb-storage-uas
apk add kmod-fs-ext4
apk add kmod-fs-exfat
apk add e2fsprogs
apk add luci-app-tailscale-community
apk add nano
apk add miniupnpd-nftables
apk add luci-app-upnp
apk add nlbwmon
apk add luci-app-nlbwmon

# qualcomm usb drive addons
apk add kmod-usb-dwc3 
apk add kmod-usb-dwc3-qcom 
apk add kmod-usb-storage 
apk add usbutils


TS_INIT="/etc/init.d/tailscale"
if [ -f "$TS_INIT" ]; then
    if ! grep -q 'GOGC=10' "$TS_INIT"; then
        sed -i 's|procd_set_param env TS_DEBUG_FIREWALL_MODE="$fw_mode"|procd_set_param env TS_DEBUG_FIREWALL_MODE="$fw_mode" GOGC=10 GOMEMLIMIT=45MiB|' "$TS_INIT"
    fi
fi

# Disable tailscale stdout/stderr logging in its UCI config
TS_CFG="/etc/config/tailscale"
if [ -f "$TS_CFG" ]; then
    sed -i \
        -e "s/^\([[:space:]]*option[[:space:]]\+log_stderr[[:space:]]\+\)'1'/\1'0'/" \
        -e "s/^\([[:space:]]*option[[:space:]]\+log_stdout[[:space:]]\+\)'1'/\1'0'/" \
        "$TS_CFG"
fi

# Check if the IPv4 rule already exists
if ! uci show network | grep -q "network.@rule\[.*\].dest='100.64.0.0/10'"; then
    uci add network rule >/dev/null
    uci set network.@rule[-1].dest='100.64.0.0/10'
    uci set network.@rule[-1].lookup='52'
    uci set network.@rule[-1].priority='900'
    echo "Added IPv4 Tailscale rule."
else
    echo "IPv4 Tailscale rule already exists."
fi

# Check if the IPv6 rule already exists
if ! uci show network | grep -q "network.@rule\[.*\].dest='fd7a:115c:a1e0::/48'"; then
    uci add network rule >/dev/null
    uci set network.@rule[-1].dest='fd7a:115c:a1e0::/48'
    uci set network.@rule[-1].lookup='52'
    uci set network.@rule[-1].priority='900'
    echo "Added IPv6 Tailscale rule."
else
    echo "IPv6 Tailscale rule already exists."
fi

# ===========================================================================
# 4b. Tailscale firewall zone
# ===========================================================================
# Give tailscale0 a UCI network interface so fw4 can reference it.
uci -q delete network.tailscale || true
uci set network.tailscale=interface
uci set network.tailscale.proto='none'
uci set network.tailscale.device='tailscale0'

# Tailnet devices may reach this router (remote admin), and this router may
# reach tailnet devices. Tailnet devices are NOT allowed to reach LAN devices
# (we never add a tailscale -> lan forwarding rule).
uci -q delete firewall.tailscale || true
uci set firewall.tailscale=zone
uci set firewall.tailscale.name='tailscale'
uci set firewall.tailscale.input='ACCEPT'
uci set firewall.tailscale.output='ACCEPT'
uci set firewall.tailscale.forward='REJECT'
uci set firewall.tailscale.masq='1'
uci add_list firewall.tailscale.network='tailscale'

# LAN clients may reach tailnet devices through this router. Masquerading on
# the tailscale zone makes replies come back to the router's Tailscale address,
# so LAN routes do not need to be advertised to the tailnet.
uci -q delete firewall.lan_tailscale || true
uci set firewall.lan_tailscale=forwarding
uci set firewall.lan_tailscale.src='lan'
uci set firewall.lan_tailscale.dest='tailscale'

# ===========================================================================
# 5. Configure secondary WAN: wanb (IPv4) and wanb6 (IPv6)
# ===========================================================================
if [ "$USE_MWAN3" = "y" ]; then
uci -q delete network.wanb || true
uci set network.wanb=interface
uci set network.wanb.device="$WANB_DEV"
uci set network.wanb.proto='dhcp'
uci set network.wanb.metric='20'

uci -q delete network.wanb6 || true
uci set network.wanb6=interface
uci set network.wanb6.device="$WANB_DEV"
uci set network.wanb6.proto='dhcpv6'
uci set network.wanb6.metric='21'
uci set network.wanb6.norelease='1'

# All four WAN interfaces need distinct metrics (ISP1: wan/wan6,
# ISP2: wanb/wanb6) so their default routes do not clobber each other.
uci set network.wan.metric='10' 2>/dev/null || true
uci set network.wan6.metric='11' 2>/dev/null || true

# Re-enable IPv6 on the secondary WAN device (older setups set ipv6=0)
uci -q delete network.cfg0f0f15.ipv6 || true
for sec in $(uci -q show network | sed -n 's/^network\.\([^.=]*\)=device$/\1/p'); do
    if [ "$(uci -q get "network.$sec.name")" = "$WANB_DEV" ]; then
        uci -q delete "network.$sec.ipv6" || true
    fi
done

# ===========================================================================
# 6. Add wanb/wanb6 to the WAN firewall zone and enable NAT66
# ===========================================================================
i=0
while uci -q get "firewall.@zone[$i]" >/dev/null; do
    if [ "$(uci -q get "firewall.@zone[$i].name")" = "wan" ]; then
        for net in wanb wanb6; do
            uci -q del_list "firewall.@zone[$i].network=$net" || true
            uci add_list "firewall.@zone[$i].network=$net"
        done
        # NAT66: both ISPs provide their own IPv6 prefix, so masquerade LAN
        # traffic to the WAN IPv6 address of whichever ISP mwan3 selects.
        uci set "firewall.@zone[$i].masq6=1"
        break
    fi
    i=$((i + 1))
done

# ===========================================================================
# 7. Configure mwan3: interfaces, members, policies, rules
# ===========================================================================
uci -q delete mwan3.globals || true
uci set mwan3.globals=globals
uci set mwan3.globals.mmx_mask='0x3F00'
#uci set mwan3.globals.mmx_mask='0x1F00'
uci set mwan3.globals.fwmark_rule_base='1100'
uci set mwan3.globals.ipv6_routing='on'
uci set mwan3.globals.bypass_network='100.64.0.0/10'

# Restrict the complete IPv4 IoT subnet to the primary WAN.
uci -q delete mwan3.iot_restr_rule || true
uci set mwan3.iot_restr_rule=rule
uci set mwan3.iot_restr_rule.enabled='1'
IOT_CALC=$(ipcalc.sh "$IOT_IP" "$IOT_NETMASK" 2>/dev/null)
IOT_NETWORK=$(printf '%s\n' "$IOT_CALC" | sed -n 's/^NETWORK=//p')
IOT_PREFIX=$(printf '%s\n' "$IOT_CALC" | sed -n 's/^PREFIX=//p')

if [ -n "$IOT_NETWORK" ] && [ -n "$IOT_PREFIX" ]; then
    IOT_CIDR="${IOT_NETWORK}/${IOT_PREFIX}"
else
    IOT_CIDR="$IOT_IP/32"
fi
#uci set mwan3.iot_restr_rule.src_ip="$IOT_CIDR"

uci set mwan3.iot_restr_rule.src_ip="192.168.10.66"

uci set mwan3.iot_restr_rule.family='ipv4'
uci set mwan3.iot_restr_rule.use_policy='iot_wan_only'
uci set mwan3.iot_restr_rule.sticky='0'

# Send IPv4 HTTP/HTTPS traffic through the 75/25 weighted policy.
uci -q delete mwan3.web_rule_v4 || true
uci set mwan3.web_rule_v4=rule
uci set mwan3.web_rule_v4.enabled='1'
uci set mwan3.web_rule_v4.src_ip='0.0.0.0/0'
uci set mwan3.web_rule_v4.dest_ip='0.0.0.0/0'
uci set mwan3.web_rule_v4.proto='tcp'
uci set mwan3.web_rule_v4.dest_port='80, 443'
uci set mwan3.web_rule_v4.family='ipv4'
uci set mwan3.web_rule_v4.use_policy='balanced'
uci set mwan3.web_rule_v4.sticky='0'

# Send IPv6 HTTP/HTTPS traffic through the failover policy (both ISPs).
uci -q delete mwan3.web_rule_v6 || true
uci set mwan3.web_rule_v6=rule
uci set mwan3.web_rule_v6.enabled='1'
uci set mwan3.web_rule_v6.dest_ip='::/0'
uci set mwan3.web_rule_v6.proto='tcp'
uci set mwan3.web_rule_v6.dest_port='80, 443'
uci set mwan3.web_rule_v6.family='ipv6'
uci set mwan3.web_rule_v6.use_policy='balanced'
uci set mwan3.web_rule_v6.sticky='0'

# --- Interface tracking (add_list so both tracking IPs are kept) ---
mwan3_iface() {
    # $1 = name, $2 = family, $3 / $4 = track IPs
    uci -q delete "mwan3.$1" || true
    uci set "mwan3.$1=interface"
    uci set "mwan3.$1.enabled=1"
    uci set "mwan3.$1.family=$2"
    uci add_list "mwan3.$1.track_ip=$3"
    uci add_list "mwan3.$1.track_ip=$4"
    uci set "mwan3.$1.reliability=2"
    uci set "mwan3.$1.up=5"
    uci set "mwan3.$1.down=5"
}

mwan3_iface wan    ipv4 1.1.1.1 8.8.8.8
mwan3_iface wanb   ipv4 1.1.1.1 8.8.8.8
mwan3_iface wan6   ipv6 2606:4700:4700::1111 2001:4860:4860::8888
mwan3_iface wanb6  ipv6 2606:4700:4700::1111 2001:4860:4860::8888

# --- Members (lower metric = higher priority) ---
mwan3_member() {
    # $1 = name, $2 = interface, $3 = metric
    uci -q delete "mwan3.$1" || true
    uci set "mwan3.$1=member"
    uci set "mwan3.$1.interface=$2"
    uci set "mwan3.$1.metric=$3"
    uci set "mwan3.$1.weight=1"
}

mwan3_member wan_m1    wan    1
mwan3_member wan6_m1   wan6   1
mwan3_member wanb_m2   wanb   2
mwan3_member wanb6_m2  wanb6  2
# 75/25 weighted web traffic members
mwan3_member wan_web_m3   wan    1
uci set mwan3.wan_web_m3.weight='3'

mwan3_member wanb_web_m1  wanb   1
uci set mwan3.wanb_web_m1.weight='1'

# IPv4 WAN-only policy for IoT traffic
uci -q delete mwan3.iot_wan_only || true
uci set mwan3.iot_wan_only=policy
uci set mwan3.iot_wan_only.last_resort='unreachable'
uci add_list mwan3.iot_wan_only.use_member='wan_m1'

# 75/25 IPv4 web policy
#uci -q delete mwan3.web_75_25 || true
#uci set mwan3.web_75_25=policy
#uci set mwan3.web_75_25.last_resort='default'
#uci add_list mwan3.web_75_25.use_member='wan_web_m3'
#uci add_list mwan3.web_75_25.use_member='wanb_web_m1'

# --- Policies: wan only, and wan-with-wanb failover (no load balancing) ---
uci -q delete mwan3.wan_only || true
uci set mwan3.wan_only=policy
uci set mwan3.wan_only.last_resort='default'
uci add_list mwan3.wan_only.use_member='wan_m1'
uci add_list mwan3.wan_only.use_member='wan6_m1'

uci -q delete mwan3.failover || true
uci set mwan3.failover=policy
uci set mwan3.failover.last_resort='default'
uci add_list mwan3.failover.use_member='wan_m1'
uci add_list mwan3.failover.use_member='wan6_m1'
uci add_list mwan3.failover.use_member='wanb_m2'
uci add_list mwan3.failover.use_member='wanb6_m2'

# --- Rules ---
# Tailscale bypass traffic -> failover policy (must come before default rules)
uci -q delete mwan3.ts_bypass || true
uci set mwan3.ts_bypass=rule
uci set mwan3.ts_bypass.enabled='1'
uci set mwan3.ts_bypass.fwmark='0x80000'
uci set mwan3.ts_bypass.fwmask='0xff0000'
uci set mwan3.ts_bypass.family='any'
uci set mwan3.ts_bypass.use_policy='failover'
uci set mwan3.ts_bypass.sticky='0'

# IPv4 default: wan first, wanb only if wan is down (no load balancing)
uci -q delete mwan3.default_rule_v4 || true
uci set mwan3.default_rule_v4=rule
uci set mwan3.default_rule_v4.enabled='1'
uci set mwan3.default_rule_v4.dest_ip='0.0.0.0/0'
uci set mwan3.default_rule_v4.family='ipv4'
uci set mwan3.default_rule_v4.proto='all'
uci set mwan3.default_rule_v4.use_policy='balanced'
uci set mwan3.default_rule_v4.sticky='1'

# IPv6 default: wan6 first, wanb6 on failover
uci -q delete mwan3.default_rule_v6 || true
uci set mwan3.default_rule_v6=rule
uci set mwan3.default_rule_v6.enabled='1'
uci set mwan3.default_rule_v6.dest_ip='::/0'
uci set mwan3.default_rule_v6.family='ipv6'
uci set mwan3.default_rule_v6.use_policy='balanced'
uci set mwan3.default_rule_v6.sticky='1'
else
    # No multi-WAN setup: remove stale secondary-WAN and mwan3 configuration.
    uci -q delete network.wanb || true
    uci -q delete network.wanb6 || true
    uci -q delete network.cfg0f0f15.ipv6 || true
    uci -q delete mwan3 || true
    i=0
    while uci -q get "firewall.@zone[$i]" >/dev/null; do
        if [ "$(uci -q get "firewall.@zone[$i].name")" = "wan" ]; then
            uci -q del_list "firewall.@zone[$i].network=wanb" || true
            uci -q del_list "firewall.@zone[$i].network=wanb6" || true
            uci -q delete "firewall.@zone[$i].masq6" || true
            break
        fi
        i=$((i + 1))
    done
    uci set network.wan.metric='0' 2>/dev/null || true
fi

# ===========================================================================
# 8. Configure bridge and VLANs
# ===========================================================================
# Remove old device and bridge-vlan sections to avoid conflicts
while uci -q delete network.@device[0]; do :; done
while uci -q delete network.@bridge-vlan[0]; do :; done
uci -q delete network.br_lan || true
uci -q delete network.vlan1 || true
uci -q delete network.vlan_iot || true

# Bridge with VLAN filtering enabled
uci set network.br_lan=device
uci set network.br_lan.type='bridge'
uci set network.br_lan.name='br-lan'
uci set network.br_lan.vlan_filtering='1'
for p in $LAN_DEV_PORTS; do
    uci add_list network.br_lan.ports="$p"
done

# VLAN 1: untagged + PVID on the trunk ports (regular LAN)
uci set network.vlan1=bridge-vlan
uci set network.vlan1.device='br-lan'
uci set network.vlan1.vlan='1'
for p in $LAN_DEV_PORTS; do
    uci add_list network.vlan1.ports="${p}:u*"
done

# IoT VLAN: tagged on the trunk ports
uci set network.vlan_iot=bridge-vlan
uci set network.vlan_iot.device='br-lan'
uci set network.vlan_iot.vlan="$IOT_VLAN"

for p in $LAN_DEV_PORTS; do
    uci add_list network.vlan_iot.ports="${p}:t"
done

# Apply the requested LAN address and attach LAN to VLAN 1.
uci set network.lan.ipaddr="$LAN_IP"
uci set network.lan.netmask="$LAN_NETMASK"
uci set network.lan.device='br-lan.1'
uci set network.lan.netmask="$LAN_NETMASK"

# IoT interface on br-lan.<vlan>, separate subnet
uci -q delete network.iot || true
uci set network.iot=interface
uci set network.iot.device="br-lan.${IOT_VLAN}"
uci set network.iot.proto='static'
uci set network.iot.ipaddr="$IOT_IP"
uci set network.iot.netmask="$IOT_NETMASK"

# ===========================================================================
# 9. DHCP
# ===========================================================================
# LAN: advertise router as NTP server (option 42)
uci -q delete dhcp.lan.dhcp_option || true
uci add_list dhcp.lan.dhcp_option="42,${LAN_IP}"
uci set dhcp.lan.dhcpv4='server'
uci set dhcp.lan.ignore='0'
uci set dhcp.lan.dynamicdhcp='1'
uci set dhcp.lan.leasetime='4h'

# Reserve 100 addresses and place the LAN DHCP range at offsets 154-254.
LAN_CALC=$(ipcalc.sh "$LAN_IP" "$LAN_NETMASK" 2>/dev/null)
LAN_NETWORK=$(printf '%s\n' "$LAN_CALC" | sed -n 's/^NETWORK=//p')
LAN_BROADCAST=$(printf '%s\n' "$LAN_CALC" | sed -n 's/^BROADCAST=//p')
LAN_DHCP_RANGE=$(awk -v network="$LAN_NETWORK" -v broadcast="$LAN_BROADCAST" '
    BEGIN {
        split(network, n, ".")
        split(broadcast, b, ".")
        if (network == "" || broadcast == "" || n[4] == "") {
            print 154, 101
            exit
        }
        end_ip4 = (b[4] < 254) ? b[4] : 254
        end_index = (b[1] - n[1]) * 16777216 + (b[2] - n[2]) * 65536 + (b[3] - n[3]) * 256 + (end_ip4 - n[4])
        start_index = end_index - 100
        if (start_index < 1) {
            start_index = 1
        }
        limit = end_index - start_index + 1
        print start_index, limit
    }
')
LAN_DHCP_START=$(printf '%s\n' "$LAN_DHCP_RANGE" | awk '{ print $1 }')
LAN_DHCP_LIMIT=$(printf '%s\n' "$LAN_DHCP_RANGE" | awk '{ print $2 }')
uci set dhcp.lan.start="$LAN_DHCP_START"
uci set dhcp.lan.limit="$LAN_DHCP_LIMIT"

# IoT DHCP server
uci -q delete dhcp.iot || true
uci set dhcp.iot=dhcp
uci set dhcp.iot.interface='iot'
uci set dhcp.iot.dhcpv4='server'
uci set dhcp.iot.ignore='0'
uci set dhcp.iot.dynamicdhcp='1'
uci set dhcp.iot.start="$IOT_DHCP_START"
uci set dhcp.iot.limit="$IOT_DHCP_LIMIT"
uci set dhcp.iot.leasetime="12h"
uci set dhcp.cfg01411c.rebind_protection='0'

# ===========================================================================
# 10. Firewall: isolated IoT zone (internet only)
# ===========================================================================
uci -q delete firewall.iot_zone || true
uci set firewall.iot_zone=zone
uci set firewall.iot_zone.name='iot'
uci set firewall.iot_zone.input='REJECT'
uci set firewall.iot_zone.output='ACCEPT'
uci set firewall.iot_zone.forward='REJECT'
uci add_list firewall.iot_zone.network='iot'

# IoT -> WAN only (no forwarding to lan, so the networks stay segregated)
uci -q delete firewall.iot_fwd || true
uci set firewall.iot_fwd=forwarding
uci set firewall.iot_fwd.src='iot'
uci set firewall.iot_fwd.dest='wan'

# Allow IoT clients to reach the router for DHCP and DNS only
uci -q delete firewall.iot_dhcp || true
uci set firewall.iot_dhcp=rule
uci set firewall.iot_dhcp.name='Allow-DHCP-IoT'
uci set firewall.iot_dhcp.src='iot'
uci set firewall.iot_dhcp.proto='udp'
uci set firewall.iot_dhcp.dest_port='67'
uci set firewall.iot_dhcp.family='ipv4'
uci set firewall.iot_dhcp.target='ACCEPT'

uci -q delete firewall.iot_dns || true
uci set firewall.iot_dns=rule
uci set firewall.iot_dns.name='Allow-DNS-IoT'
uci set firewall.iot_dns.src='iot'
uci add_list firewall.iot_dns.proto='tcp'
uci add_list firewall.iot_dns.proto='udp'
uci set firewall.iot_dns.dest_port='53'
uci set firewall.iot_dns.target='ACCEPT'

# ===========================================================================
# 11. Wireless: main SSID on both radios, IoT SSID on both radios
#   IoT will use PSK, main will use SAE (WPA3) with WPA2 fallback. 
# ===========================================================================
for r in radio0 radio1; do
    uci set "wireless.${r}.cell_density=0"
    uci -q delete "wireless.${r}.disabled" || true

    uci set "wireless.default_${r}.ssid=$LAN_SSID"
    uci set "wireless.default_${r}.encryption=sae-compat"
    uci set "wireless.default_${r}.key=$LAN_KEY"
    uci set "wireless.default_${r}.disabled=0"
done

for r in radio0 radio1; do
    uci -q delete "wireless.iot_${r}" || true
    uci set "wireless.iot_${r}=wifi-iface"
    uci set "wireless.iot_${r}.device=${r}"
    uci set "wireless.iot_${r}.mode=ap"
    uci set "wireless.iot_${r}.ssid=$IOT_SSID"
    uci set "wireless.iot_${r}.encryption=psk2"
    uci set "wireless.iot_${r}.key=$IOT_KEY"
    uci set "wireless.iot_${r}.network=iot"
done

# Optional: add the mwan3 failover notification script.
if [ "$USE_MWAN3" = "y" ]; then
INSTALL_MWAN3_NOTIFY="${INSTALL_MWAN3_NOTIFY:-n}"
if [ -t 0 ]; then
    printf 'Install the mwan3 failover notification script? [y/N]: '
    read -r _v
    case "${_v:-n}" in
        y|Y|yes|YES) INSTALL_MWAN3_NOTIFY="y" ;;
    esac
fi

if [ "$INSTALL_MWAN3_NOTIFY" = "y" ]; then
    if wget -qO /etc/mwan3.user \
        'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/mwan3-hass-notification.sh'; then
        chmod 0755 /etc/mwan3.user
        echo "Installed mwan3 notification script at /etc/mwan3.user."
    else
        echo "Warning: unable to download the mwan3 notification script."
    fi
fi
else
    rm -f /etc/mwan3.user
    if [ -f /etc/init.d/mwan3 ]; then
        /etc/init.d/mwan3 stop >/dev/null 2>&1 || true
        /etc/init.d/mwan3 disable >/dev/null 2>&1 || true
    fi
    apk del mwan3 luci-app-mwan3 >/dev/null 2>&1 || true
fi

# Optional: install and run the USB backup script.
INSTALL_USB_BACKUP="${INSTALL_USB_BACKUP:-n}"
if [ -t 0 ]; then
    printf 'Install and run the USB configuration backup script? This will restore static DHCP as well. [y/N]: '
    read -r _v
    case "${_v:-n}" in
        y|Y|yes|YES) INSTALL_USB_BACKUP="y" ;;
    esac
fi

if [ "$INSTALL_USB_BACKUP" = "y" ]; then
    if wget -qO /root/backup_usb.sh \
        'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/usb-backup.sh'; then
        
        chmod 0755 /root/backup_usb.sh

        /root/backup_usb.sh restore

        mkdir -p /etc/crontabs
        touch /etc/crontabs/root
        if ! grep -Fqx '0 3,15 * * * /root/backup_usb.sh backup >/dev/null 2>&1' /etc/crontabs/root; then
            cat >>/etc/crontabs/root <<'EOF'

# Backup settings twice a day to USB storage
0 3,15 * * * /root/backup_usb.sh backup >/dev/null 2>&1
EOF
        fi
    fi
fi

# Optional: download and run the firewall setup script, and keep it updated hourly.
SETUP_FIREWALL="${SETUP_FIREWALL:-n}"
if [ -t 0 ]; then
    printf 'Install and run the firewall setup script? [y/N]: '
    read -r _v
    case "${_v:-n}" in
        y|Y|yes|YES) SETUP_FIREWALL="y" ;;
    esac
fi

if [ "$SETUP_FIREWALL" = "y" ]; then
    SETUP_FIREWALL_HOSTNAME="${SETUP_FIREWALL_HOSTNAME:-}"
    if [ -t 0 ] && [ -z "$SETUP_FIREWALL_HOSTNAME" ]; then
        printf 'Enter the firewall hostname (ex: rr.acld.cc): '
        read -r SETUP_FIREWALL_HOSTNAME
    fi

    if [ -n "$SETUP_FIREWALL_HOSTNAME" ]; then
        if wget -qO /root/setup-firewall.sh \
            'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/setup-firewall.sh'; then
            chmod 0755 /root/setup-firewall.sh

            /root/setup-firewall.sh "$SETUP_FIREWALL_HOSTNAME"

            mkdir -p /etc/crontabs
            touch /etc/crontabs/root
            CRON_ENTRY="0 * * * * wget -qO /root/setup-firewall.sh 'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/setup-firewall.sh' >/dev/null 2>&1 && chmod 0755 /root/setup-firewall.sh && /root/setup-firewall.sh '$SETUP_FIREWALL_HOSTNAME' >/dev/null 2>&1"
            if ! grep -Fqx "$CRON_ENTRY" /etc/crontabs/root; then
                cat >>/etc/crontabs/root <<EOF

# Keep the firewall setup script and rules up to date
$CRON_ENTRY
EOF
            fi

            /etc/init.d/cron enable 2>/dev/null || true
            /etc/init.d/cron restart 2>/dev/null || true

            echo "Installed firewall setup script and hourly cron entry."
        else
            echo "Warning: unable to download the firewall setup script."
        fi
    else
        echo "Warning: no hostname supplied; firewall setup script was not run or scheduled."
    fi
fi

# Download the boot script now and schedule it to refresh and run at reboot.
#   If the cron command changes, make sure to change it inside run-at-boot.sh as well.
#   The script will run at boot and then remove itself from the cron schedule.
#   If that fails, this will run every minute - and that is probably not desired!
if wget -qO /root/run-at-boot.sh \
    'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/run-at-boot.sh'; then
    chmod 0755 /root/run-at-boot.sh

    mkdir -p /etc/crontabs
    touch /etc/crontabs/root

    BOOT_CRON_ENTRY="* * * * * wget -qO /root/run-at-boot.sh 'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/run-at-boot.sh' >/dev/null 2>&1 && chmod 0755 /root/run-at-boot.sh && /root/run-at-boot.sh >/dev/null 2>&1"
    if ! grep -Fqx "$BOOT_CRON_ENTRY" /etc/crontabs/root; then
        cat >>/etc/crontabs/root <<EOF

# Download and run the boot setup script after every reboot
$BOOT_CRON_ENTRY
EOF
    fi

    echo "Installed run-at-boot.sh and reboot cron entry."
else
    echo "Warning: unable to download /root/run-at-boot.sh."
fi

# Schedule a weekly reboot
mkdir -p /etc/crontabs
touch /etc/crontabs/root
DAILY_REBOOT_ENTRY="0 0 * * 0 sleep 70 && touch /etc/banner && reboot"
if ! grep -Fqx "$DAILY_REBOOT_ENTRY" /etc/crontabs/root; then
    cat >>/etc/crontabs/root <<EOF

# Restart the router every week
$DAILY_REBOOT_ENTRY
EOF
fi
/etc/init.d/cron enable 2>/dev/null || true
/etc/init.d/cron restart 2>/dev/null || true

# For UPnP, disable secure mode (otherwise some IoT devices cannot reach the internet).

uci del upnpd.config.secure_mode
uci set upnpd.config.enabled='1'

# disable this so tailscale remote access works
uci set uhttpd.main.rfc1918_filter='0'

# --- 12. Commit all staged configuration ---
uci commit system
uci commit luci
uci commit network
uci commit dhcp
uci commit firewall
uci commit upnpd
uci commit wireless
uci commit uhttpd
uci commit mwan3 2>/dev/null || true   # commits both configured and cleared mwan3
uci commit uhttpd


# --- 13. Enable services ---
if [ "$USE_MWAN3" = "y" ]; then
    /etc/init.d/mwan3 enable
fi
/etc/init.d/tailscale enable
/etc/init.d/firewall enable

/etc/init.d/uhttpd restart

tailscale up

echo "Tailscale IP addresses are:"
echo $(tailscale ip -4)
echo $(tailscale ip -6)
echo "!!! SETUP THE DNS NAME (AA,AAAA) NOW !!!"

# --- 13b. Post-commit scripts (can no longer half-commit staged config) ---
if [ "$USE_MWAN3" = "y" ]; then
    :   # mwan3 restarted in the apply block below
else
    rm -f /etc/mwan3.user
    if [ -f /etc/init.d/mwan3 ]; then
        /etc/init.d/mwan3 stop >/dev/null 2>&1 || true
        /etc/init.d/mwan3 disable >/dev/null 2>&1 || true
    fi
    apk del mwan3 luci-app-mwan3 >/dev/null 2>&1 || true
fi

if [ "$INSTALL_USB_BACKUP" = "y" ] && mountpoint -q /mnt/usb 2>/dev/null; then
    /root/backup_usb.sh backup </dev/null
fi

if [ "$SETUP_FIREWALL" = "y" ] && [ -n "${SETUP_FIREWALL_HOSTNAME:-}" ]; then
    /root/setup-firewall.sh "$SETUP_FIREWALL_HOSTNAME"
fi

# --- 13c. Preserve files modified outside /etc/config across sysupgrade ---
# sysupgrade -b (used by usb-backup.sh) and firmware upgrades only keep
# /etc/config plus a few base files by default. List every file this script
# creates or edits outside /etc/config so it survives upgrade/restore.
PRESERVE_FILES="
/etc/init.d/tailscale
/etc/crontabs/root
/etc/tailscale
/root/backup_usb.sh
/root/setup-firewall.sh
/root/run-at-boot.sh
"
if [ "$USE_MWAN3" = "y" ]; then
    PRESERVE_FILES="$PRESERVE_FILES
/etc/mwan3.user"
fi
touch /etc/sysupgrade.conf
for f in $PRESERVE_FILES; do
    [ -e "$f" ] || continue
    if ! grep -Fqx "$f" /etc/sysupgrade.conf; then
        printf '%s\n' "$f" >> /etc/sysupgrade.conf
    fi
done

# --- 14. Apply services; network change last, detached so SSH drop can't kill it ---
echo "Setup complete. Reconnect to http://${LAN_IP}/ — network changes apply in 5 seconds."
( trap '' HUP
  sleep 5
  /etc/init.d/firewall reload
  /etc/init.d/dnsmasq restart
  [ "$USE_MWAN3" = "y" ] && /etc/init.d/mwan3 restart
  /sbin/wifi reload
  /etc/init.d/network reload
) </dev/null >/tmp/setup-apply.log 2>&1 &

exit 0