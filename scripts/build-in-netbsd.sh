#!/bin/sh
# build-in-netbsd.sh -- inside the build image (VM 2, run by scripts/build.sh),
# as root: build smbd, then run the unit tests. The image already has the
# packages, NetBSD 7.2's toolchain and the libraries (scripts/prepare-in-netbsd.sh).
#
# Output: $BUILD/samba-stage/smbd.stripped. Logs: $BUILD/logs/.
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

step 1-samba build-samba.sh

echo "== 2. unit tests"
(cd "$PROJECT" && python3 -m unittest discover -s tests)

echo "== done: $BUILD/samba-stage/smbd.stripped ($(wc -c < "$BUILD/samba-stage/smbd.stripped") bytes)"
