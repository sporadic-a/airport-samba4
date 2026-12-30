#!/bin/sh
# prepare-in-netbsd.sh STAGE -- inside NetBSD, as root (VM 1, run stage by
# stage by scripts/prepare-build-image.sh): turn this VM's disk into the
# build image, which the Samba build boots (VM 2). The stages, in order:
#
#   scratch-disk          mount the scratch disk, and lay folders of it over
#                         the ones that fill with throwaway files: NetBSD
#                         7.2's source, object files, the libraries' source,
#                         the downloaded archives and packages
#   packages              install the packages the build uses
#                         (scripts/build-packages.txt)
#   toolchain             build NetBSD 7.2's toolchain (build-toolchain.sh)
#   libraries             build the libraries (build-libraries.sh)
#   unmount-scratch-disk  take the scratch disk away again, so this disk
#                         keeps only what was installed
#
# The toolchain and libraries go to ~/airport-samba4-build, where the Samba
# build expects them. Each stage puts the logs so far in $OUT/logs/.
# Plain sh: bash is one of the packages it installs.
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

# The folders that fill with throwaway files, laid over with scratch folders.
THROWAWAY="$PROJECT/downloads $BUILD/usr $BUILD/obj /var/db/pkgin/cache"

# Lay a folder of the scratch disk over DIR (a null mount): what is written
# there never reaches this disk.
on_scratch() {  # on_scratch DIR
    mkdir -p "/scratch$1" "$1"
    mount -t null "/scratch$1" "$1"
}

stage_scratch_disk() {
    sh "$PROJECT/scripts/mount-scratch-disk.sh" /scratch
    for dir in $THROWAWAY; do on_scratch "$dir"; done
    # The libraries' source (build-libraries.sh) is on the scratch disk
    # directly, through a symbolic link: through a null mount, make once
    # failed to read one of its directories ("readdir .: Invalid argument").
    mkdir -p /scratch/libraries-src
    ln -sfn /scratch/libraries-src "$BUILD/src"
    # Archives already downloaded on the host can then be copied in, by the
    # cloud user that owns this folder (scripts/prepare-build-image.sh).
    chown "$(stat -f %u:%g "$PROJECT")" "$PROJECT/downloads"
}

stage_packages() {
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
}

stage_toolchain() { step toolchain build-toolchain.sh; }
stage_libraries() { step libraries build-libraries.sh; }

stage_unmount_scratch_disk() {
    rm -f "$BUILD/src"
    for dir in $THROWAWAY; do umount "$dir"; done
    umount /scratch
    echo "* the toolchain and libraries are in $BUILD; the scratch disk is gone"
}

STAGE="${1:?usage: prepare-in-netbsd.sh scratch-disk|packages|toolchain|libraries|unmount-scratch-disk}"
# A stage runs in a subshell with set -e on (in a function called as
# "f || ...", sh would ignore set -e), and its logs are kept even if it fails.
rc=0
run_stage() { set +e; ( set -e; "$1" ); rc=$?; set -e; }
case "$STAGE" in
    scratch-disk)         run_stage stage_scratch_disk ;;
    packages)             run_stage stage_packages ;;
    toolchain)            run_stage stage_toolchain ;;
    libraries)            run_stage stage_libraries ;;
    unmount-scratch-disk) run_stage stage_unmount_scratch_disk ;;
    *) echo "error: no stage $STAGE" >&2; exit 2 ;;
esac
mkdir -p "$OUT" && cp -R "$BUILD/logs" "$OUT/" 2>/dev/null || true
exit $rc
