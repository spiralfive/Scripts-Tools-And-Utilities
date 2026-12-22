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
IOT_DHCP_LEASE="12h"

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
    printf 'Root password: '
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

TS_INIT="/etc/init.d/tailscale"
if [ -f "$TS_INIT" ]; then
    if ! grep -q 'GOGC=10' "$TS_INIT"; then
        sed -i 's|procd_set_param env TS_DEBUG_FIREWALL_MODE="$fw_mode"|procd_set_param env TS_DEBUG_FIREWALL_MODE="$fw_mode" GOGC=10 GOMEMLIMIT=45MiB|' "$TS_INIT"
    fi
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
# 5. Configure secondary WAN: wanb (IPv4) and wanb6 (IPv6, disabled)
# ===========================================================================
if [ "$USE_MWAN3" = "y" ]; then
uci -q delete network.wanb || true
uci set network.wanb=interface
uci set network.wanb.device="$WANB_DEV"
uci set network.wanb.proto='dhcp'
uci set network.wanb.metric='20'

uci set network.wan6.metric='15'

# wanb6 stays defined but disabled: OpenWrt cannot run multiple IPv6 WANs
uci -q delete network.wanb6 || true
uci set network.wanb6=interface
uci set network.wanb6.device="$WANB_DEV"
uci set network.wanb6.proto='dhcpv6'
uci set network.wanb6.metric='25'
uci set network.wanb6.enabled='0'

# Primary WAN metric must be lower than wanb
uci set network.wan.metric='10' 2>/dev/null || true

# ===========================================================================
# 6. Add wanb to the WAN firewall zone (required for failover)
# ===========================================================================
i=0
while uci -q get "firewall.@zone[$i]" >/dev/null; do
    if [ "$(uci -q get "firewall.@zone[$i].name")" = "wan" ]; then
        uci -q del_list "firewall.@zone[$i].network=wanb" || true
        uci add_list "firewall.@zone[$i].network=wanb"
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
uci set mwan3.globals.fwmark_rule_base='1100'
uci set mwan3.globals.ipv6_routing='on'
uci set mwan3.globals.bypass_network='100.64.0.0/10'

# Restrict the complete IPv4 IoT subnet to the primary WAN.
uci -q delete mwan3.iot_restricted_rule || true
uci set mwan3.iot_restricted_rule=rule
uci set mwan3.iot_restricted_rule.enabled='1'

IOT_CIDR="$IOT_IP/32"

uci set mwan3.iot_restricted_rule.src_ip="$IOT_CIDR"
uci set mwan3.iot_restricted_rule.family='ipv4'
uci set mwan3.iot_restricted_rule.use_policy='iot_wan_only'
uci set mwan3.iot_restricted_rule.sticky='0'

# Send IPv4 HTTP/HTTPS traffic through the 75/25 weighted policy.
uci -q delete mwan3.web_rule_v4 || true
uci set mwan3.web_rule_v4=rule
uci set mwan3.web_rule_v4.enabled='1'
uci set mwan3.web_rule_v4.src_ip='0.0.0.0/0'
uci set mwan3.web_rule_v4.dest_ip='0.0.0.0/0'
uci set mwan3.web_rule_v4.proto='tcp'
uci set mwan3.web_rule_v4.dest_port='80 443'
uci set mwan3.web_rule_v4.family='ipv4'
uci set mwan3.web_rule_v4.use_policy='web_75_25'
uci set mwan3.web_rule_v4.sticky='0'

# Send IPv6 HTTP/HTTPS traffic through the primary IPv6 WAN.
uci -q delete mwan3.web_rule_v6 || true
uci set mwan3.web_rule_v6=rule
uci set mwan3.web_rule_v6.enabled='1'
uci set mwan3.web_rule_v6.dest_ip='::/0'
uci set mwan3.web_rule_v6.proto='tcp'
uci set mwan3.web_rule_v6.dest_port='80 443'
uci set mwan3.web_rule_v6.family='ipv6'
uci set mwan3.web_rule_v6.use_policy='wan_only'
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
uci set mwan3.wanb6.enabled='0'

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
uci -q delete mwan3.web_75_25 || true
uci set mwan3.web_75_25=policy
uci set mwan3.web_75_25.last_resort='default'
uci add_list mwan3.web_75_25.use_member='wan_web_m3'
uci add_list mwan3.web_75_25.use_member='wanb_web_m1'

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
uci set mwan3.default_rule_v4.use_policy='failover'
uci set mwan3.default_rule_v4.sticky='1'

# IPv6 default: wan6 only (wanb6 is disabled, so there is no IPv6 failover)
uci -q delete mwan3.default_rule_v6 || true
uci set mwan3.default_rule_v6=rule
uci set mwan3.default_rule_v6.enabled='1'
uci set mwan3.default_rule_v6.dest_ip='::/0'
uci set mwan3.default_rule_v6.family='ipv6'
uci set mwan3.default_rule_v6.use_policy='wan_only'
uci set mwan3.default_rule_v6.sticky='1'
else
    # No multi-WAN setup: remove stale secondary-WAN and mwan3 configuration.
    uci -q delete network.wanb || true
    uci -q delete network.wanb6 || true
    uci -q delete mwan3 || true
    i=0
    while uci -q get "firewall.@zone[$i]" >/dev/null; do
        if [ "$(uci -q get "firewall.@zone[$i].name")" = "wan" ]; then
            uci -q del_list "firewall.@zone[$i].network=wanb" || true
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

# IoT DHCP server
uci -q delete dhcp.iot || true
uci set dhcp.iot=dhcp
uci set dhcp.iot.interface='iot'
uci set dhcp.iot.dhcpv4='server'
uci set dhcp.iot.ignore='0'
uci set dhcp.iot.dynamicdhcp='1'
uci set dhcp.iot.start="$IOT_DHCP_START"
uci set dhcp.iot.limit="$IOT_DHCP_LIMIT"
uci set dhcp.iot.leasetime="$IOT_DHCP_LEASE"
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
# ===========================================================================
for r in radio0 radio1; do
    uci set "wireless.${r}.cell_density=0"
    uci -q delete "wireless.${r}.disabled" || true

    uci set "wireless.default_${r}.ssid=$LAN_SSID"
    uci set "wireless.default_${r}.encryption=psk2"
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

        if /root/backup_usb.sh; then
            mkdir -p /etc/crontabs
            touch /etc/crontabs/root
            if ! grep -Fqx '0 3,15 * * * /root/backup_usb.sh >/dev/null 2>&1' /etc/crontabs/root; then
                cat >>/etc/crontabs/root <<'EOF'

# Backup settings twice a day to USB storage
0 3,15 * * * /root/backup_usb.sh >/dev/null 2>&1
EOF
            fi

            ln -sfn /mnt/usb/openwrt_backups /www/backups
            /etc/init.d/cron enable 2>/dev/null || true
            /etc/init.d/cron restart 2>/dev/null || true

            echo "Installed USB backup script and cron entries."
        else
            echo "Warning: USB backup was not run and cron entries were not created because the drive is missing or could not be mounted."
        fi
    else
        echo "Warning: unable to download the USB backup script."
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

# Download the boot script now and install a procd/OpenWrt boot service.
if wget -qO /root/run-at-boot.sh \
    'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/run-at-boot.sh'; then
    chmod 0755 /root/run-at-boot.sh

    cat >/etc/init.d/run-at-boot <<'EOF'
#!/bin/sh /etc/rc.common

START=99

start() {
    wget -qO /root/run-at-boot.sh \
        'https://raw.githubusercontent.com/spiralfive/Scripts-Tools-And-Utilities/refs/heads/main/OpenWrt/MR7350-ppenss/run-at-boot.sh' &&
        chmod 0755 /root/run-at-boot.sh &&
        /root/run-at-boot.sh
}
EOF
    chmod 0755 /etc/init.d/run-at-boot
    /etc/init.d/run-at-boot enable

    # Remove unsupported @reboot entries left in older crontabs.
    if [ -f /etc/crontabs/root ]; then
        sed -i '/^[[:space:]]*@reboot[[:space:]]/d' /etc/crontabs/root
        /etc/init.d/cron restart 2>/dev/null || true
    fi

    /root/run-at-boot.sh
    echo "Installed run-at-boot.sh and enabled the boot service."
else
    echo "Warning: unable to download /root/run-at-boot.sh."
fi

# ===========================================================================
# 12. Commit everything (dhcp included)
# ===========================================================================
uci commit system
uci commit luci
uci commit network
uci commit dhcp
uci commit firewall
if [ "$USE_MWAN3" = "y" ]; then
    uci commit mwan3
fi
uci commit wireless

# ===========================================================================
# 12. Make changes for gaming
# ===========================================================================

printf "Do you want to set up Xbox and PS5 port forwarding? [y/N]: "
read -r ANSWER

case "$ANSWER" in
    [yY]|[yY][eE][sS])
        # ---------- Port forwarding setup ----------
        CONSOLE_IP="192.168.1.100"   # <<< Change to your Xbox or PS5 IP

        echo "Setting up port forwarding to $CONSOLE_IP ..."

        # Xbox: TCP/UDP 3074
        uci add firewall redirect
        uci set firewall.@redirect[-1].name='Xbox_3074'
        uci set firewall.@redirect[-1].src='wan'
        uci set firewall.@redirect[-1].dest='lan'
        uci set firewall.@redirect[-1].proto='tcpudp'
        uci set firewall.@redirect[-1].src_dport='3074'
        uci set firewall.@redirect[-1].dest_ip="$CONSOLE_IP"
        uci set firewall.@redirect[-1].dest_port='3074'
        uci set firewall.@redirect[-1].target='DNAT'

        # Xbox: UDP 88
        uci add firewall redirect
        uci set firewall.@redirect[-1].name='Xbox_88'
        uci set firewall.@redirect[-1].src='wan'
        uci set firewall.@redirect[-1].dest='lan'
        uci set firewall.@redirect[-1].proto='udp'
        uci set firewall.@redirect[-1].src_dport='88'
        uci set firewall.@redirect[-1].dest_ip="$CONSOLE_IP"
        uci set firewall.@redirect[-1].dest_port='88'
        uci set firewall.@redirect[-1].target='DNAT'

        # Xbox/PS5 shared: UDP 500
        uci add firewall redirect
        uci set firewall.@redirect[-1].name='XboxPS5_500'
        uci set firewall.@redirect[-1].src='wan'
        uci set firewall.@redirect[-1].dest='lan'
        uci set firewall.@redirect[-1].proto='udp'
        uci set firewall.@redirect[-1].src_dport='500'
        uci set firewall.@redirect[-1].dest_ip="$CONSOLE_IP"
        uci set firewall.@redirect[-1].dest_port='500'
        uci set firewall.@redirect[-1].target='DNAT'

        # Xbox/PS5 shared: UDP 3544 (Teredo)
        uci add firewall redirect
        uci set firewall.@redirect[-1].name='XboxPS5_3544'
        uci set firewall.@redirect[-1].src='wan'
        uci set firewall.@redirect[-1].dest='lan'
        uci set firewall.@redirect[-1].proto='udp'
        uci set firewall.@redirect[-1].src_dport='3544'
        uci set firewall.@redirect[-1].dest_ip="$CONSOLE_IP"
        uci set firewall.@redirect[-1].dest_port='3544'
        uci set firewall.@redirect[-1].target='DNAT'

        # Xbox/PS5 shared: UDP 4500
        uci add firewall redirect
        uci set firewall.@redirect[-1].name='XboxPS5_4500'
        uci set firewall.@redirect[-1].src='wan'
        uci set firewall.@redirect[-1].dest='lan'
        uci set firewall.@redirect[-1].proto='udp'
        uci set firewall.@redirect[-1].src_dport='4500'
        uci set firewall.@redirect[-1].dest_ip="$CONSOLE_IP"
        uci set firewall.@redirect[-1].dest_port='4500'
        uci set firewall.@redirect[-1].target='DNAT'

        # PS5: TCP/UDP 3478-3480
        uci add firewall redirect
        uci set firewall.@redirect[-1].name='PS5_3478_3480'
        uci set firewall.@redirect[-1].src='wan'
        uci set firewall.@redirect[-1].dest='lan'
        uci set firewall.@redirect[-1].proto='tcpudp'
        uci set firewall.@redirect[-1].src_dport='3478-3480'
        uci set firewall.@redirect[-1].dest_ip="$CONSOLE_IP"
        uci set firewall.@redirect[-1].dest_port='3478-3480'
        uci set firewall.@redirect[-1].target='DNAT'

        uci commit firewall
        /etc/init.d/firewall reload
        echo "Done. Port forwarding rules added and firewall reloaded."
        ;;
    *)
        echo "Aborted. No changes were made."
        ;;
esac

# ===========================================================================
# 13. Enable services
# ===========================================================================
if [ "$USE_MWAN3" = "y" ]; then
    /etc/init.d/mwan3 enable
fi
/etc/init.d/tailscale enable
/etc/init.d/firewall enable

# Apply the network and Wi-Fi changes now rather than waiting for a reboot.
/etc/init.d/network reload
/etc/init.d/firewall reload
/etc/init.d/dnsmasq restart
/sbin/wifi reload

echo "Setup complete. Network, firewall, DHCP, and Wi-Fi changes have been applied."
exit 0