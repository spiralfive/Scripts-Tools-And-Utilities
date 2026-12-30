#!/usr/bin/env bash
#
# Download the newest .tar.gz backup and every .txt file from a
# directory listing page.
#
# Usage:   router-backup.sh <subfolder> <listing-url>
# Example: router-backup.sh RobinRoad http://10.0.0.1/backups

set -euo pipefail

BASE_DIR="/srv/dev-disk-by-uuid-41b5de0e-926e-4f12-8d6b-39b4ff4fffa5/Backups/Router"

die() { echo "ERROR: $*" >&2; exit 1; }

[ $# -eq 2 ] || die "Usage: $0 <subfolder> <listing-url>"
SUBDIR="$1"
URL="${2%/}/"

case "$SUBDIR" in
    ""|/*|*..*) die "Subfolder must be a relative path without '..'" ;;
esac

command -v curl >/dev/null || die "curl is not installed (apt install curl)"

# Not created automatically: if the data disk isn't mounted, we don't
# want to fill up the system drive instead.
[ -d "$BASE_DIR" ] || die "Base directory not found (disk not mounted?): $BASE_DIR"

DEST="$BASE_DIR/$SUBDIR"
mkdir -p "$DEST"

fetch() {
    curl --fail --silent --show-error --location \
         --connect-timeout 15 --max-time 300 --retry 3 "$@"
}

TMP=""
trap '[ -z "$TMP" ] || rm -f "$TMP"' EXIT

# Download to a temporary file first, so that a failed transfer never
# leaves a partial file or overwrites a good one.
download() {
    local name="$1" target="${2:-$1}"
    TMP="$(mktemp "$DEST/.download.XXXXXX")"
    fetch --remote-time --output "$TMP" "$URL$name" || die "Download failed: $name"
    [ -s "$TMP" ] || die "Downloaded file is empty: $name"
    if [[ "$name" == *.tar.gz ]]; then
        gzip -t "$TMP" || die "Downloaded archive is corrupt: $name"
    fi
    chmod 644 "$TMP"
    mv -f "$TMP" "$DEST/$target"
    TMP=""
    echo "Saved: $DEST/$target (from $name)"
}

PAGE="$(fetch "$URL")" || die "Could not load listing: $URL"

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
download "$NEWEST" backup.tar.gz

# Text files keep the same name each day, so always refresh them.
while IFS= read -r name; do
    if [[ "$name" == *.txt ]]; then
        download "$name"
    fi
done <<< "$FILES"