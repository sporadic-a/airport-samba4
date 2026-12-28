#!/usr/bin/env bash
# fetch-image.sh -- print the path of NetBSD's official image for this
# machine's CPU, for vm/start-netbsd.sh. Fetched once into CACHE and accepted
# only if it matches its pinned SHA-512.
#
#   vm/fetch-image.sh        CACHE=/path (default: ~/.cache/airport-samba4)
#   vm/fetch-image.sh name   only print its file name; fetch nothing
#
# aarch64: arm64.img. NetBSD publishes no checksum for it, so its SHA-512 is
#   that of the copy fetched from cdn.netbsd.org on 2026-12-28.
# x86_64: the amd64 live image, with the SHA-512 NetBSD publishes.
set -euo pipefail
CACHE="${CACHE:-$HOME/.cache/airport-samba4}"

case "$(uname -m)" in
arm64|aarch64)
    IMAGE="$CACHE/NetBSD-10.2-arm64.img"
    url=https://cdn.netbsd.org/pub/NetBSD/NetBSD-10.2/evbarm-aarch64/binary/gzimg/arm64.img.gz
    want=88cc6f0525bdf6b2b2c179802b17cc3e1abb91e21af0ecc494e9f0f0583ceb648cd57a9f292e10f0101993583c54b5ba3fd300e74f9e1b7976cfe3aac3c68430 ;;
*)
    IMAGE="$CACHE/NetBSD-10.2-amd64-live.img"
    url=https://cdn.netbsd.org/pub/NetBSD/NetBSD-10.2/images/NetBSD-10.2-amd64-live.img.gz
    want=8fa20f075d0e558e7b942a4003db2c5e54f2e41f5ca348bb7eafeda2e3d9039f70b574da303f2c797b45648d343d23881fbcc57361e9ff91d1ee68917b21e0d9 ;;
esac

if [ "${1:-}" = name ]; then basename "$IMAGE"; exit 0; fi
if [ ! -f "$IMAGE" ]; then
    mkdir -p "$CACHE"
    echo "* fetching $url" >&2
    curl -fL --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 60 -o "$IMAGE.gz" "$url" >&2
    if command -v sha512sum >/dev/null; then got="$(sha512sum "$IMAGE.gz" | cut -d' ' -f1)"
    else got="$(shasum -a 512 "$IMAGE.gz" | cut -d' ' -f1)"; fi
    [ "$got" = "$want" ] || { echo "error: $url: SHA-512 mismatch" >&2; rm -f "$IMAGE.gz"; exit 1; }
    gunzip "$IMAGE.gz"
fi
echo "$IMAGE"
