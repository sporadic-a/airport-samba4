#!/bin/sh
# build-in-netbsd.sh STAGE -- inside the build image, as root (VM 2, run stage
# by stage by scripts/build.sh). The image already has the packages, NetBSD
# 7.2's toolchain and the libraries (scripts/prepare-in-netbsd.sh). The
# stages, in order:
#
#   samba        build smbd (build-samba.sh); put it in $OUT/smbd
#   unit-tests   run the unit tests
#
# Each stage puts the logs so far in $OUT/logs/.
set -eu

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$HOME/airport-samba4-build"
# A full system PATH: an ssh command on NetBSD gets one without /sbin.
PATH="/usr/pkg/sbin:/usr/pkg/bin:/sbin:/usr/sbin:/bin:/usr/bin:$PATH"; export PATH BUILD
. "$PROJECT/scripts/lib/step.sh"

[ "$(uname -s)" = NetBSD ] || { echo "error: run this inside NetBSD" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "error: run this as root" >&2; exit 1; }
[ -d "$BUILD/tools" ] || { echo "error: no toolchain in $BUILD: not a build image" >&2; exit 1; }
mkdir -p "$BUILD/logs"

stage_samba() {
    step samba build-samba.sh
    cp "$BUILD/samba-stage/smbd.stripped" "$OUT/smbd"
    echo "* smbd: $(wc -c < "$OUT/smbd") bytes"
    # What smbd was linked from (which libraries, which members), and what
    # Samba's configure found: kept with the logs.
    cp "$BUILD/samba-work/smbd.map" "$BUILD/logs/smbd.map" 2>/dev/null || true
    cp "$BUILD/src/samba/bin/config.log" "$BUILD/logs/samba-config.log" 2>/dev/null || true
}

stage_unit_tests() {
    (cd "$PROJECT" && python3 -m unittest discover -s tests)
}

STAGE="${1:?usage: build-in-netbsd.sh samba|unit-tests}"
mkdir -p "$OUT"
# A stage runs in a subshell with set -e on (in a function called as
# "f || ...", sh would ignore set -e), and its logs are kept even if it fails.
rc=0
run_stage() { set +e; ( set -e; "$1" ); rc=$?; set -e; }
case "$STAGE" in
    samba)      run_stage stage_samba ;;
    unit-tests) run_stage stage_unit_tests ;;
    *) echo "error: no stage $STAGE" >&2; exit 2 ;;
esac
cp -R "$BUILD/logs" "$OUT/" 2>/dev/null || true
exit $rc
