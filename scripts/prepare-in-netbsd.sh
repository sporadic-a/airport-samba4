#!/bin/sh
# prepare-in-netbsd.sh -- inside NetBSD, as root (VM 1, run by
# scripts/prepare-build-image.sh): turn this VM's disk into the build image.
#
#   1. install the packages the build uses (scripts/build-packages.txt);
#   2. build NetBSD 7.2's toolchain and the libraries (build-toolchain.sh,
#      build-libraries.sh) into ~/airport-samba4-build, where the Samba build
#      expects them.
#
# Everything thrown away afterwards (NetBSD 7.2's source, object files, the
# libraries' source, the downloaded archives and packages) goes to the
# scratch disk, laid over those folders, so this disk keeps only what was
# installed and the saved image stays small.
#
# Logs: $BUILD/logs/. Plain sh: bash is one of the packages it installs.
set -eu

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$HOME/airport-samba4-build"
# A full system PATH: an ssh command on NetBSD gets one without /sbin.
PATH="/usr/pkg/sbin:/usr/pkg/bin:/sbin:/usr/sbin:/bin:/usr/bin:$PATH"; export PATH BUILD
. "$PROJECT/scripts/lib/step.sh"

# The packages the build uses, and why: scripts/build-packages.txt.
PACKAGES="$(sed 's/#.*//' "$PROJECT/scripts/build-packages.txt")"

[ "$(uname -s)" = NetBSD ] || { echo "error: run this inside NetBSD" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "error: run this as root" >&2; exit 1; }
mkdir -p "$BUILD/logs"

# Lay a folder of the scratch disk over DIR (a null mount): what is written
# there never reaches this disk.
on_scratch() {  # on_scratch DIR
    mkdir -p "/scratch$1" "$1"
    mount -t null "/scratch$1" "$1"
}

echo "== 1. scratch disk"
sh "$PROJECT/scripts/mount-scratch-disk.sh" /scratch
on_scratch "$PROJECT/downloads"
on_scratch "$BUILD/usr"     # NetBSD 7.2's source (build-toolchain.sh)
on_scratch "$BUILD/obj"     # its object files
on_scratch "$BUILD/src"     # the libraries' source (build-libraries.sh)

echo "== 2. packages"
# The package tools have no timeout of their own: a server that stops
# answering would hang the build, so each gets a limit (timeout(1), in
# NetBSD's base system).
pkg_fail() { echo "error: $1 failed or took over $2 s (is cdn.netbsd.org up? https://status.netbsd.org)" >&2; exit 1; }
if ! command -v pkgin >/dev/null 2>&1; then
    repo="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -p)/$(uname -r)/All"
    echo "* installing pkgin from $repo"
    PKG_PATH="$repo" timeout 600 pkg_add pkgin || pkg_fail "installing pkgin" 600
    echo "$repo" > /usr/pkg/etc/pkgin/repositories.conf
fi
on_scratch /var/db/pkgin/cache  # the downloaded packages
missing=""
for p in $PACKAGES; do pkg_info -e "$p" >/dev/null 2>&1 || missing="$missing $p"; done
if [ -n "$missing" ]; then
    timeout 600 pkgin -y update >/dev/null || pkg_fail "pkgin update" 600
    # shellcheck disable=SC2086
    timeout 1800 pkgin -y install $missing || pkg_fail "pkgin install" 1800
else
    echo "* all installed"
fi
[ -e /usr/pkg/bin/python3 ] || ln -s python3.11 /usr/pkg/bin/python3

step 3a-toolchain build-toolchain.sh
step 3b-libraries build-libraries.sh

echo "== 4. keeping only what was installed"
for dir in /var/db/pkgin/cache "$BUILD/src" "$BUILD/obj" "$BUILD/usr" "$PROJECT/downloads"; do
    umount "$dir"
done
umount /scratch
echo "== done: the toolchain and libraries are in $BUILD"
