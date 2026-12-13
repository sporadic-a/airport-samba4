#!/usr/bin/env bash
# Prepare this directory for a build: download the source archives the build
# needs into downloads/ and check each against its SHA-256 in SOURCES.
# Archives already present and correct are left alone; missing or wrong ones
# are (re)downloaded. Nothing is installed unless it matches SOURCES.
#
# These are other projects' releases, so they are not kept in this repo.
# Runs on macOS, Linux and NetBSD (bash 3.2 or later, curl or NetBSD's ftp).
#
# Usage: scripts/setup.sh
#   DOWNLOADS=/path  where to put them (default: downloads/ in this repo)

set -eu

# On a NetBSD host, use pkgsrc's unprefixed GNU tools when installed.
if [ -d /usr/pkg/gnu/bin ]; then export PATH="/usr/pkg/gnu/bin:/usr/pkg/bin:$PATH"; fi

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
DOWNLOADS="${DOWNLOADS:-$PROJECT/downloads}"
SAMBA_VERSION="$(sed 's/-[0-9]*$//' "$PROJECT/VERSION")"   # VERSION without the build number

# path under downloads/   URL it comes from
FILES=(
    "netbsd-7.2/src.tgz       https://archive.netbsd.org/pub/NetBSD-archive/NetBSD-7.2/source/sets/src.tgz"
    "netbsd-7.2/gnusrc.tgz    https://archive.netbsd.org/pub/NetBSD-archive/NetBSD-7.2/source/sets/gnusrc.tgz"
    "netbsd-7.2/sharesrc.tgz  https://archive.netbsd.org/pub/NetBSD-archive/NetBSD-7.2/source/sets/sharesrc.tgz"
    "netbsd-7.2/syssrc.tgz    https://archive.netbsd.org/pub/NetBSD-archive/NetBSD-7.2/source/sets/syssrc.tgz"
    "samba/samba-$SAMBA_VERSION.tar.gz     https://download.samba.org/pub/samba/stable/samba-$SAMBA_VERSION.tar.gz"
    "deps/gmp-6.3.0.tar.xz         https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz"
    "deps/nettle-3.10.1.tar.gz     https://ftp.gnu.org/gnu/nettle/nettle-3.10.1.tar.gz"
    "deps/libtasn1-4.20.0.tar.gz   https://ftp.gnu.org/gnu/libtasn1/libtasn1-4.20.0.tar.gz"
    "deps/gnutls-3.8.5.tar.xz      https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.5.tar.xz"
)

# expected PATH: its SHA-256 from SOURCES.
expected() { sed -n "s|^\([0-9a-f]\{64\}\)  $1\$|\1|p" "$PROJECT/SOURCES"; }
# SHA-256 of a file: sha256sum (Linux, NetBSD with coreutils), shasum
# (macOS), or openssl.
if command -v sha256sum >/dev/null 2>&1; then
    actual() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
    actual() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
    actual() { openssl dgst -sha256 "$1" | sed 's/.*= //'; }
fi

fetch() {  # fetch URL DEST
    if command -v curl >/dev/null 2>&1; then
        # Give up on a dead server (30 s to connect, under 1 KB/s for 60 s).
        curl -fL --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 60 -o "$2" "$1"
    else
        ftp -q 60 -o "$2" "$1"    # NetBSD's ftp(1): http(s); -q: give up after 60 s stalled
    fi
}

failed=0
for entry in "${FILES[@]}"; do
    read -r path url <<< "$entry"
    want="$(expected "$path")"
    [ -n "$want" ] || { echo "error: $path is not listed in SOURCES" >&2; exit 1; }
    dest="$DOWNLOADS/$path"
    if [ -f "$dest" ] && [ "$(actual "$dest")" = "$want" ]; then
        echo "* $path: present"
        continue
    fi
    echo "* $path: downloading"
    mkdir -p "$(dirname "$dest")"
    if fetch "$url" "$dest.part" && [ "$(actual "$dest.part")" = "$want" ]; then
        mv "$dest.part" "$dest"
        echo "  $path: OK"
    else
        rm -f "$dest.part"
        echo "error: $path: download failed or its SHA-256 does not match SOURCES" >&2
        failed=1
    fi
done
exit $failed
