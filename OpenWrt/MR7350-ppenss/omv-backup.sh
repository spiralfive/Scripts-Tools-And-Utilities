#!/bin/sh
#
# Download the newest .tar.gz backup and every .txt and .conf file from a
# directory listing page.
#
# Usage:   router-backup.sh <subfolder> <listing-url>
# Example: router-backup.sh RobinRoad https://10.0.0.1/backups
#
# Actual reference CRON command:
# rm -f /tmp/backup-openwrt.sh && wget -O /tmp/backup-openwrt.sh 'https://github.com/spiralfive/Scripts-Tools-And-Utilities/raw/refs/heads/main/OpenWrt/MR7350-ppenss/omv-backup.sh' && sh /tmp/backup-openwrt.sh "RobinRoad/MR7340" https://10.0.0.1/backups
# rm -f /tmp/backup-openwrt.sh && wget -O /tmp/backup-openwrt.sh 'https://github.com/spiralfive/Scripts-Tools-And-Utilities/raw/refs/heads/main/OpenWrt/MR7350-ppenss/omv-backup.sh' && sh /tmp/backup-openwrt.sh "Plantation/MR7340" https://tailscale.pt.acld.cc/backups

set -eu

BASE_DIR="/srv/dev-disk-by-uuid-41b5de0e-926e-4f12-8d6b-39b4ff4fffa5/Backups/Router"

die() { echo "ERROR: $*" >&2; exit 1; }

[ $# -eq 2 ] || die "Usage: $0 <subfolder> <listing-url>"
SUBDIR="$1"
URL="${2%/}/"

case "$SUBDIR" in
    ""|/*|*..*) die "Subfolder must be a relative path without '..'" ;;
esac

command -v wget >/dev/null || die "wget is not installed (apt install wget)"

# Not created automatically: if the data disk isn't mounted, we don't
# want to fill up the system drive instead.
[ -d "$BASE_DIR" ] || die "Base directory not found (disk not mounted?): $BASE_DIR"

DEST="$BASE_DIR/$SUBDIR"
mkdir -p "$DEST"

TMP=""
trap '[ -z "$TMP" ] || rm -f "$TMP"' EXIT

# Download to a temporary file first, so that a failed transfer never
# leaves a partial file or overwrites a good one.
download() {
    local name="$1" target="${2:-$1}"
    TMP="$(mktemp "$DEST/.download.XXXXXX")"
    wget --no-check-certificate --quiet --timeout=15 --tries=3 --output-document="$TMP" "$URL$name" || die "Download failed: $name"
    [ -s "$TMP" ] || die "Downloaded file is empty: $name"
    case "$name" in
        *.tar.gz) gzip -t "$TMP" || die "Downloaded archive is corrupt: $name" ;;
    esac
    chmod 644 "$TMP"
    mv -f "$TMP" "$DEST/$target"
    TMP=""
    echo "Saved: $DEST/$target (from $name)"
}

PAGE="$(wget --no-check-certificate --quiet --timeout=15 --tries=3 --output-document=- "$URL")" || die "Could not load listing: $URL"

# Pull out each link target and keep only the file name.
FILES="$(printf '%s\n' "$PAGE" \
    | grep -oE "href=(\"[^\"]*\"|'[^']*')" \
    | sed -E "s/^href=.//; s/.$//; s#.*/##" || true)"

# The names start with backup-YYYYMMDD-HHMMSS, so the last one in
# sorted order is the newest.
NEWEST="$(printf '%s\n' "$FILES" \
    | grep -E '^backup-[0-9]{8}-[0-9]{6}.*\.tar\.gz$' \
    | LC_ALL=C sort | tail -n 1 || true)"

[ -n "$NEWEST" ] || die "No backup-*.tar.gz files found at $URL"

# Always saved under the same name, replacing the previous copy.
download "$NEWEST" backup-latest.tar.gz

# Text and config files keep the same name, so always refresh them.
while IFS= read -r name; do
    case "$name" in
        *.txt|*.conf) download "$name" ;;
    esac
done <<EOT
$FILES
EOT