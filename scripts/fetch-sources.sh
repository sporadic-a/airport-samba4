#!/usr/bin/env bash
# fetch-sources.sh -- download source archives into downloads/ and check
# each against its SHA-256 in SOURCES. An archive already present and correct
# is left alone; a missing or wrong one is downloaded again. Nothing is kept
# unless it matches SOURCES. Each build step fetches the archives it needs,
# when it builds; with no FILE, every archive is fetched.
#
# These are other projects' releases, so they are not kept in this repo.
# Runs on macOS, Linux and NetBSD (bash 3.2 or later, curl or NetBSD's ftp).
#
# Usage: scripts/fetch-sources.sh [FILE...]   FILE: a path under downloads/,
#                                             as SOURCES lists it
#   DOWNLOADS=/path  where to put them (default: downloads/ in this repo)

set -eu

# On a NetBSD host, use pkgsrc's unprefixed GNU tools when installed.
if [ -d /usr/pkg/gnu/bin ]; then export PATH="/usr/pkg/gnu/bin:/usr/pkg/bin:$PATH"; fi

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
DOWNLOADS="${DOWNLOADS:-$PROJECT/downloads}"
. "$PROJECT/scripts/samba-common.sh"   # SAMBA_VERSION, from SOURCES

# path under downloads/   URL it comes from
ARCHIVES=(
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

# The URL an archive comes from.
url_of() {  # url_of PATH
    local entry path url
    for entry in "${ARCHIVES[@]}"; do
        read -r path url <<< "$entry"
        if [ "$path" = "$1" ]; then echo "$url"; return; fi
    done
}

download() {  # download URL DEST
    if command -v curl >/dev/null 2>&1; then
        # Give up on a dead server (30 s to connect, under 1 KB/s for 60 s).
        curl -fL --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 60 -o "$2" "$1"
    else
        ftp -q 60 -o "$2" "$1"    # NetBSD's ftp(1): http(s); -q: give up after 60 s stalled
    fi
}

# Make downloads/PATH the archive SOURCES lists: keep it if it is already
# there and correct, else download it and check it.
fetch_archive() {  # fetch_archive PATH
    local path="$1" url want dest
    url="$(url_of "$path")"
    want="$(expected "$path")"
    if [ -z "$url" ] || [ -z "$want" ]; then
        echo "error: $path is not an archive SOURCES lists" >&2; return 1
    fi
    dest="$DOWNLOADS/$path"
    if [ -f "$dest" ] && [ "$(actual "$dest")" = "$want" ]; then
        echo "* $path: present"; return 0
    fi
    echo "* $path: downloading"
    mkdir -p "$(dirname "$dest")"
    if download "$url" "$dest.part" && [ "$(actual "$dest.part")" = "$want" ]; then
        mv "$dest.part" "$dest"
        echo "  $path: OK"
    else
        rm -f "$dest.part"
        echo "error: $path: download failed or its SHA-256 does not match SOURCES" >&2
        return 1
    fi
}

if [ $# = 0 ]; then
    for entry in "${ARCHIVES[@]}"; do read -r path _ <<< "$entry"; set -- "$@" "$path"; done
fi
failed=0
for path; do fetch_archive "$path" || failed=1; done
exit $failed
