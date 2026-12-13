#!/bin/sh
# The whole build, inside the NetBSD 10 build VM (as root), from a copy of
# this directory (README.md, "Building", step 3, shows how to copy it in):
#
#   1. install the packages the build uses (pkgsrc binaries; pkgin first if
#      the VM has none), and the python3 name pkgsrc leaves out;
#   2. download the source archives into downloads/ (scripts/setup.sh; it
#      keeps any already there and correct);
#   3. scripts/build-netbsd.sh, build-deps.sh, build-samba.sh;
#   4. the unit tests.
#
# Each step is safe to rerun and skips work already done; the first run takes
# a while (the NetBSD 7.2 toolchain), later ones are quick. Plain sh: bash is
# one of the packages it installs.
#
# Output: $BUILD/samba-stage/smbd.stripped. Logs: $BUILD/logs/.
# Usage: sh scripts/build.sh      BUILD=/path (default: ~/airport-samba4-build)

set -eu

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD:-$HOME/airport-samba4-build}"
# A full system PATH: an ssh command on NetBSD gets one without /sbin.
PATH="/usr/pkg/sbin:/usr/pkg/bin:/sbin:/usr/sbin:/bin:/usr/bin:$PATH"; export PATH BUILD

# gcc7: host compiler (TimeCapsuleSMB's HOST_CC); bison, Parse::Yapp: Samba's
# generated sources; git: git apply; gmake, pkgconf, bash and GNU tools for the
# scripts (/usr/pkg/gnu/bin); python3; curl: downloads.
PACKAGES="gcc7 bison p5-Parse-Yapp git-base gmake pkgconf python311 bash
    coreutils gsed gtar findutils gawk curl"

[ "$(uname -s)" = NetBSD ] || { echo "error: run this inside the NetBSD build VM" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "error: run this as root" >&2; exit 1; }
mkdir -p "$BUILD/logs"

echo "== 1. packages"
if ! command -v pkgin >/dev/null 2>&1; then
    repo="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -p)/$(uname -r)/All"
    echo "* installing pkgin from $repo"
    PKG_PATH="$repo" pkg_add pkgin
    echo "$repo" > /usr/pkg/etc/pkgin/repositories.conf
fi
missing=""
for p in $PACKAGES; do pkg_info -e "$p" >/dev/null 2>&1 || missing="$missing $p"; done
if [ -n "$missing" ]; then
    pkgin -y update >/dev/null
    # shellcheck disable=SC2086
    pkgin -y install $missing
else
    echo "* all installed"
fi
[ -e /usr/pkg/bin/python3 ] || ln -s python3.11 /usr/pkg/bin/python3

echo "== 2. source archives (downloading any missing)"
bash "$PROJECT/scripts/setup.sh"

# step NAME SCRIPT: run one build step, logged; on failure show the log's end.
step() {
    log="$BUILD/logs/$1.log"
    echo "== $1 (log: $log)"
    if bash "$PROJECT/scripts/$2" > "$log" 2>&1; then
        tail -n 3 "$log"
    else
        echo "error: $2 failed; the end of $log:" >&2
        tail -n 30 "$log" >&2
        exit 1
    fi
}
step 3a-netbsd build-netbsd.sh
step 3b-deps   build-deps.sh
step 3c-samba  build-samba.sh

echo "== 4. unit tests"
(cd "$PROJECT" && python3 -m unittest discover -s tests)

echo "== done: $BUILD/samba-stage/smbd.stripped ($(wc -c < "$BUILD/samba-stage/smbd.stripped") bytes)"
