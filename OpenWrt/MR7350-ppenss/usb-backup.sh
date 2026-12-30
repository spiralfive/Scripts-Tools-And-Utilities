#!/bin/sh
# usb-backup.sh - OpenWrt backups to a USB drive
# Usage: usb-backup.sh {backup|backup-dhcp|restore-dhcp|backup-ddns|restore-ddns|backup-tailscale|restore-tailscale|backup-https-dns-proxy|restore-https-dns-proxy|backup-mwan3|restore-mwan3|mount|restore}

MOUNT_POINT="/mnt/usb"
BACKUP_DIR="$MOUNT_POINT/openwrt_backups"
TAILSCALE_BACKUP="$MOUNT_POINT/openwrt_tailscale"
DHCP_BACKUP="$BACKUP_DIR/dhcp.conf"
DHCP_CONFIG="/etc/config/dhcp"
DDNS_BACKUP="$BACKUP_DIR/ddns.conf"
DDNS_CONFIG="/etc/config/ddns"
HTTPS_DNS_PROXY_BACKUP="$BACKUP_DIR/https_dns_proxy.conf"
HTTPS_DNS_PROXY_CONFIG="/etc/config/https-dns-proxy"
MWAN3_BACKUP="$BACKUP_DIR/mwan3.conf"
MWAN3_CONFIG="/etc/config/mwan3"
TAILSCALE_CONFIG="/etc/tailscale"
WEB_LINK="/www/backups"
KEEP=14

die() { echo "ERROR: $*" >&2; exit 1; }

usage() {
    echo "Usage: $0 {backup|backup-dhcp|restore-dhcp|backup-ddns|restore-ddns|backup-tailscale|restore-tailscale|backup-https-dns-proxy|restore-https-dns-proxy|backup-mwan3|restore-mwan3|mount|restore}" >&2
    exit 1
}

# List USB partitions (or whole disks without a partition table).
# Internal disks are ignored, which matters on x86 routers.
find_usb_devices() {
    for sys in /sys/block/sd*; do
        [ -e "$sys" ] || continue
        readlink -f "$sys" | grep -q '/usb' || continue
        [ "$(cat "$sys/size")" -gt 0 ] || continue   # empty card reader
        disk="${sys##*/}"
        found=0
        for part in "$sys/$disk"[0-9]*; do
            [ -e "$part" ] || continue
            echo "/dev/${part##*/}"
            found=1
        done
        [ "$found" -eq 1 ] || echo "/dev/$disk"
    done
}

mounted_source() {
    awk -v mp="$MOUNT_POINT" '$2 == mp { dev = $1 } END { print dev }' /proc/mounts
}

prepare_drive() {

    echo ---------------------------------------------------------------------------------------------
    echo This may fail if this is being run from the init script because the device requires a reboot!
    echo If that happens, reboot and try running this command again:
    echo /root/backup_usb.sh restore
    echo ---------------------------------------------------------------------------------------------

    devices="$(find_usb_devices)"
    [ -n "$devices" ] || die "No USB drive detected."

    source="$(mounted_source)"
    if [ -z "$source" ]; then
        mkdir -p "$MOUNT_POINT" || die "Cannot create $MOUNT_POINT"
        for dev in $devices; do
            mount "$dev" "$MOUNT_POINT" 2>/dev/null && break
        done
        source="$(mounted_source)"
        [ -n "$source" ] || die "Drive found but could not be mounted. Check filesystem drivers."
    else
        # Catch a stale mount left behind by an unplugged drive
        case "$source" in
            /dev/*) [ -b "$source" ] || die "$MOUNT_POINT points to missing device $source. Unmount it and retry." ;;
        esac
    fi

    mkdir -p "$BACKUP_DIR" || die "Cannot write to $BACKUP_DIR"

    # Make the backups reachable at http://<router-ip>/backups/
    if [ -d "$WEB_LINK" ] && [ ! -L "$WEB_LINK" ]; then
        die "$WEB_LINK is a real directory; not replacing it."
    fi
    ln -sfn "$BACKUP_DIR" "$WEB_LINK" || die "Cannot create $WEB_LINK"
}

do_backup() {
    host="$(uci -q get system.@system[0].hostname || echo openwrt)"
    file="$BACKUP_DIR/backup-$(date +%Y%m%d-%H%M%S)-$host.tar.gz"
    tmp="$file.tmp"

    sysupgrade -b "$tmp" || { rm -f "$tmp"; die "sysupgrade backup failed."; }
    tar -tzf "$tmp" >/dev/null 2>&1 || { rm -f "$tmp"; die "Backup archive is corrupt."; }
    mv "$tmp" "$file" || die "Could not save $file"
    chmod 644 "$file" 2>/dev/null   # web server needs read access
    sync
    echo "Backup saved: $file"

    # Keep the newest $KEEP (names sort by date). Runs only after a good backup.
    ls -1 "$BACKUP_DIR"/backup-*.tar.gz | sort -r | tail -n +$((KEEP + 1)) |
    while IFS= read -r old; do
        rm -f "$old" && echo "Removed old backup: $old"
    done

    do_backup_dhcp
    do_backup_ddns
    do_backup_tailscale
    do_backup_https_dns_proxy
    do_backup_mwan3
}

# Print only the "config host" (static lease) sections
extract_hosts() {
    awk '
        /^config / { keep = ($2 == "host"); if (keep) { print; next } }
        /^[ \t]*$/ { if (keep) print ""; keep = 0; next }
        keep
    '
}

do_backup_dhcp() {
    export_data="$(uci -q export dhcp)" || die "Could not read the DHCP config."
    tmp="$DHCP_BACKUP.tmp"

    printf '%s\n' "$export_data" | extract_hosts > "$tmp" || die "Could not write $tmp"
    rm -f "$DHCP_BACKUP"
    mv "$tmp" "$DHCP_BACKUP" || die "Could not save $DHCP_BACKUP"
    chmod 644 "$DHCP_BACKUP" 2>/dev/null
    sync

    count="$(grep -c '^config host' "$DHCP_BACKUP")"
    echo "Saved $count static DHCP entries to $DHCP_BACKUP"
}

do_backup_ddns() {
    [ -f "$DDNS_CONFIG" ] || { echo "DDNS config not found; skipping DDNS backup." >&2; return 0; }

    tmp="$DDNS_BACKUP.tmp"
    cp "$DDNS_CONFIG" "$tmp" || die "Could not write $tmp"
    rm -f "$DDNS_BACKUP"
    mv "$tmp" "$DDNS_BACKUP" || die "Could not save $DDNS_BACKUP"
    chmod 644 "$DDNS_BACKUP" 2>/dev/null
    sync
    echo "Saved DDNS config to $DDNS_BACKUP"
}

do_restore_ddns() {
    [ -s "$DDNS_BACKUP" ] || die "$DDNS_BACKUP is missing or empty."

    safety="/tmp/ddns.before-restore"
    cp "$DDNS_CONFIG" "$safety" 2>/dev/null || die "Could not make a safety copy."
    cp "$DDNS_BACKUP" "$DDNS_CONFIG" || die "Could not restore $DDNS_CONFIG"

    if command -v uci >/dev/null 2>&1 && ! uci -q export ddns >/dev/null; then
        cp "$safety" "$DDNS_CONFIG"
        die "Restored DDNS config was invalid; original config put back."
    fi

    if [ -x /etc/init.d/ddns ]; then
        /etc/init.d/ddns restart || die "DDNS restart failed. Original config: $safety"
    fi
    echo "Restored DDNS config from $DDNS_BACKUP"
}

do_backup_https_dns_proxy() {
    [ -f "$HTTPS_DNS_PROXY_CONFIG" ] || { echo "HTTPS DNS Proxy config not found; skipping HTTPS DNS Proxy backup." >&2; return 0; }

    tmp="$HTTPS_DNS_PROXY_BACKUP.tmp"
    cp "$HTTPS_DNS_PROXY_CONFIG" "$tmp" || die "Could not write $tmp"
    rm -f "$HTTPS_DNS_PROXY_BACKUP"
    mv "$tmp" "$HTTPS_DNS_PROXY_BACKUP" || die "Could not save $HTTPS_DNS_PROXY_BACKUP"
    chmod 644 "$HTTPS_DNS_PROXY_BACKUP" 2>/dev/null
    sync
    echo "Saved HTTPS DNS Proxy config to $HTTPS_DNS_PROXY_BACKUP"
}

do_restore_https_dns_proxy() {
    [ -s "$HTTPS_DNS_PROXY_BACKUP" ] || die "$HTTPS_DNS_PROXY_BACKUP is missing or empty."

    safety="/tmp/https-dns-proxy.before-restore"
    cp "$HTTPS_DNS_PROXY_CONFIG" "$safety" 2>/dev/null || die "Could not make a safety copy."
    cp "$HTTPS_DNS_PROXY_BACKUP" "$HTTPS_DNS_PROXY_CONFIG" || die "Could not restore $HTTPS_DNS_PROXY_CONFIG"

    if command -v uci >/dev/null 2>&1 && ! uci -q export https-dns-proxy >/dev/null; then
        cp "$safety" "$HTTPS_DNS_PROXY_CONFIG"
        die "Restored HTTPS DNS Proxy config was invalid; original config put back."
    fi

    if [ -x /etc/init.d/https-dns-proxy ]; then
        /etc/init.d/https-dns-proxy restart || die "HTTPS DNS Proxy restart failed. Original config: $safety"
    fi
    echo "Restored HTTPS DNS Proxy config from $HTTPS_DNS_PROXY_BACKUP"
}

do_backup_mwan3() {
    [ -f "$MWAN3_CONFIG" ] || { echo "mwan3 config not found; skipping mwan3 backup." >&2; return 0; }

    tmp="$MWAN3_BACKUP.tmp"
    cp "$MWAN3_CONFIG" "$tmp" || die "Could not write $tmp"
    rm -f "$MWAN3_BACKUP"
    mv "$tmp" "$MWAN3_BACKUP" || die "Could not save $MWAN3_BACKUP"
    chmod 644 "$MWAN3_BACKUP" 2>/dev/null
    sync
    echo "Saved mwan3 config to $MWAN3_BACKUP"
}

do_restore_mwan3() {
    [ -s "$MWAN3_BACKUP" ] || die "$MWAN3_BACKUP is missing or empty."

    safety="/tmp/mwan3.before-restore"
    cp "$MWAN3_CONFIG" "$safety" 2>/dev/null || die "Could not make a safety copy."
    cp "$MWAN3_BACKUP" "$MWAN3_CONFIG" || die "Could not restore $MWAN3_CONFIG"

    if command -v uci >/dev/null 2>&1 && ! uci -q export mwan3 >/dev/null; then
        cp "$safety" "$MWAN3_CONFIG"
        die "Restored mwan3 config was invalid; original config put back."
    fi

    if [ -x /etc/init.d/mwan3 ]; then
        /etc/init.d/mwan3 restart || die "mwan3 restart failed. Original config: $safety"
    fi
    echo "Restored mwan3 config from $MWAN3_BACKUP"
}

do_backup_tailscale() {
    [ -d "$TAILSCALE_CONFIG" ] || { echo "Tailscale config folder not found; skipping Tailscale backup." >&2; return 0; }

    rm -rf "$TAILSCALE_BACKUP" || die "Could not clear $TAILSCALE_BACKUP"
    mkdir -p "$TAILSCALE_BACKUP" || die "Could not create $TAILSCALE_BACKUP"
    cp -a "$TAILSCALE_CONFIG"/. "$TAILSCALE_BACKUP"/ || die "Could not copy Tailscale config."
    sync
    echo "Saved Tailscale config to $TAILSCALE_BACKUP"
}

do_restore_tailscale() {
    [ -d "$TAILSCALE_BACKUP" ] || die "$TAILSCALE_BACKUP is missing."

    if [ -x /etc/init.d/tailscale ]; then
        /etc/init.d/tailscale stop >/dev/null 2>&1 || true
    fi

    rm -rf "$TAILSCALE_CONFIG" || die "Could not clear $TAILSCALE_CONFIG"
    mkdir -p "$TAILSCALE_CONFIG" || die "Could not create $TAILSCALE_CONFIG"
    cp -a "$TAILSCALE_BACKUP"/. "$TAILSCALE_CONFIG"/ || die "Could not restore Tailscale config."
    sync

    if [ -x /etc/init.d/tailscale ]; then
        /etc/init.d/tailscale start || die "Tailscale restart failed."
    fi
    echo "Restored Tailscale config from $TAILSCALE_BACKUP"
}

do_restore() {
    do_restore_ddns
    do_restore_tailscale
    do_restore_https_dns_proxy
    do_restore_mwan3
    do_restore_dhcp
}

do_restore_dhcp() {
    [ -s "$DHCP_BACKUP" ] || die "$DHCP_BACKUP is missing or empty."
    current="$(uci -q export dhcp)" || die "$DHCP_CONFIG is missing or invalid."

    new="/tmp/dhcp.new.$$"
    existing="/tmp/dhcp.existing.$$"
    safety="/tmp/dhcp.before-restore"
    printf '%s\n' "$current" | extract_hosts > "$existing"

    # Skip any entry whose MAC or IP is already configured, because
    # duplicates can stop dnsmasq from starting.
    tr -d '\r' < "$DHCP_BACKUP" | awk -v existing="$existing" '
        function values(line,   n, i, f) {
            if (line !~ /^[ \t]*(option|list) (mac|ip) /) return ""
            gsub(/\047|"/, "", line)
            n = split(tolower(line), f, " ")
            list = ""
            for (i = 3; i <= n; i++)
                if (f[i] != "ignore") list = list " " f[2] "=" f[i]
            return list
        }
        function flush(   n, i, f, dup) {
            if (block == "") return
            n = split(keys, f, " ")
            for (i = 1; i <= n; i++) if (f[i] in seen) dup = 1
            if (!dup) {
                printf "\n%s", block
                for (i = 1; i <= n; i++) seen[f[i]] = 1
            }
            block = ""; keys = ""
        }
        BEGIN {
            while ((getline line < existing) > 0) {
                n = split(values(line), f, " ")
                for (i = 1; i <= n; i++) seen[f[i]] = 1
            }
        }
        /^config host/ { flush(); block = $0 "\n"; next }
        /^config /     { flush(); next }
        /^[ \t]*$/     { flush(); next }
        block != ""    { block = block $0 "\n"; keys = keys values($0) }
        END            { flush() }
    ' > "$new"

    count="$(grep -c '^config host' "$new")"
    if [ "$count" -eq 0 ]; then
        rm -f "$new" "$existing"
        echo "Nothing to restore; all entries already exist."
        return 0
    fi

    cp "$DHCP_CONFIG" "$safety" || die "Could not make a safety copy."
    cat "$new" >> "$DHCP_CONFIG"
    rm -f "$new" "$existing"

    if ! uci -q export dhcp >/dev/null; then
        cp "$safety" "$DHCP_CONFIG"
        die "Restored file was invalid; original config put back."
    fi

    /etc/init.d/dnsmasq restart || die "dnsmasq restart failed. Original config: $safety"
    echo "Restored $count static DHCP entries."
}

# Validate the option before touching the drive
[ $# -eq 0 ] && { echo "ERROR: No option was selected." >&2; usage; }
[ $# -eq 1 ] || usage
case "$1" in
    backup|backup-dhcp|restore-dhcp|backup-ddns|restore-ddns|backup-tailscale|restore-tailscale|backup-https-dns-proxy|restore-https-dns-proxy|backup-mwan3|restore-mwan3|mount|restore) ;;
    *) echo "ERROR: Unknown option: $1" >&2; usage ;;
esac

prepare_drive

case "$1" in
    backup)            do_backup ;;
    backup-dhcp)       do_backup_dhcp ;;
    restore-dhcp)      do_restore_dhcp ;;
    backup-ddns)       do_backup_ddns ;;
    restore-ddns)      do_restore_ddns ;;
    backup-tailscale)  do_backup_tailscale ;;
    restore-tailscale) do_restore_tailscale ;;
    backup-https-dns-proxy)  do_backup_https_dns_proxy ;;
    restore-https-dns-proxy) do_restore_https_dns_proxy ;;
    backup-mwan3)      do_backup_mwan3 ;;
    restore-mwan3)     do_restore_mwan3 ;;
    mount)             echo "USB drive ready at $MOUNT_POINT" ;;
    restore)           do_restore ;;
esac