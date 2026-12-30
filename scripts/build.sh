#!/usr/bin/env bash
# build.sh -- build smbd: the one build command, on a Mac or Linux machine
# with Docker.
#
#   scripts/build.sh OUTDIR   build; bring back OUTDIR/smbd,
#                             OUTDIR/comparison.txt and OUTDIR/logs/
#
# Builds linux-build/Dockerfile: NetBSD 9.5's cross toolchain and libraries,
# then Samba, in a Linux container. Docker keeps each stage, so a second build
# starts at the first stage whose files changed. Then scripts/test-smbd.sh
# tests the result, as the build workflow does.
#
# Only "docker build", "docker create" and "docker cp": it works with
# Docker's old builder as well as with BuildKit.
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE=airport-samba4-build

# Build the image, then copy the results out of a container made from it
# (never started: the image has no command, so "x" stands in for one).
build_all() {  # build_all OUTDIR
    rm -rf "$1/smbd" "$1/comparison.txt" "$1/logs"
    docker build -t "$IMAGE" -f "$PROJECT/linux-build/Dockerfile" "$PROJECT" || return 1
    local id rc=0
    id="$(docker create "$IMAGE" x)" || return 1
    mkdir -p "$1"
    for f in smbd comparison.txt logs; do
        docker cp "$id:/$f" "$1/" || rc=1
    done
    docker rm "$id" >/dev/null || true
    [ $rc = 0 ] || return 1
    cat "$1/comparison.txt"
    echo "== test-smbd"
    bash "$PROJECT/scripts/test-smbd.sh" "$1/smbd"
}

rc=0
build_all "${1:?usage: scripts/build.sh OUTDIR}" || rc=$?
echo "* the build took $(( SECONDS / 60 ))m$(( SECONDS % 60 ))s"
if [ $rc = 0 ]; then
    echo "* built $1/smbd"
else
    echo "error: the build failed (exit $rc); logs, if any, are in $1/logs/" >&2
fi
exit $rc
