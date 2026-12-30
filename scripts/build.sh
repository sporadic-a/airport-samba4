#!/usr/bin/env bash
# build.sh -- build smbd: the one build command, on a Mac or Linux machine.
#
#   scripts/build.sh OUTDIR   build; bring back OUTDIR/smbd, OUTDIR/logs/
#
# Two VMs, each booted fresh and thrown away afterwards:
#   VM 1, only when needed: scripts/prepare-build-image.sh makes the build
#         image (NetBSD's official image with the packages, NetBSD 7.2's
#         toolchain and the libraries) if there is none for these files;
#   VM 2, every build: boots the build image and builds Samba.
# Then scripts/test-smbd.sh tests the result, as the build workflow does.
#
# VM 2 a stage at a time (the build workflow runs each as a step; the build
# image must exist):
#
#   scripts/build.sh start           boot VM 2 from the build image
#   scripts/build.sh stage NAME      run one stage in it, in order:
#       samba unit-tests             (scripts/build-in-netbsd.sh)
#   scripts/build.sh finish OUTDIR   stop VM 2, bringing back smbd and logs
#
# Settings (environment): CACHE=dir, for the NetBSD images (default:
#   ~/.cache/airport-samba4), and vm/vm-common.sh's (CPUS, MEM_MB, ...).
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/airport-samba4}"; export CACHE
STAGES="samba unit-tests"

# The files VM 2 builds from: what git does not ignore (committed or not),
# and Samba's source archive from downloads/ if there.
copy_project() {  # copy_project DIR
    (cd "$PROJECT" && git ls-files -co --exclude-standard |
        while IFS= read -r f; do [ -e "$f" ] && printf '%s\n' "$f"; done |
        tar -cf - -T -) | tar -xf - -C "$1"
    if [ -d "$PROJECT/downloads/samba" ]; then
        mkdir -p "$1/downloads" && cp -R "$PROJECT/downloads/samba" "$1/downloads/"
    fi
}

start_vm2() {
    local image in
    image="$(bash "$PROJECT/scripts/prepare-build-image.sh" path)"
    [ -f "$image" ] || { echo "error: no build image $image (scripts/prepare-build-image.sh makes it)" >&2; return 1; }
    echo "* using the build image $image"
    in="$(mktemp -d)"
    copy_project "$in"
    bash "$PROJECT/vm/start-netbsd.sh" "$image" "$in" || { rm -rf "$in"; return 1; }
    rm -rf "$in"
}

# Each stage shows when it started and how long it took.
run_stage() {  # run_stage NAME
    local start=$SECONDS rc=0
    echo "== $1 (started $(date +%H:%M:%S))"
    bash "$PROJECT/vm/run-in-netbsd.sh" sh scripts/build-in-netbsd.sh "$1" || rc=$?
    echo "* $1 took $(( (SECONDS - start) / 60 ))m$(( (SECONDS - start) % 60 ))s"
    return $rc
}

# Stop VM 2 and bring back smbd and the logs. An earlier build's smbd and
# logs/ in OUTDIR are removed first, so what is there afterwards is this
# build's.
stop_vm2() {  # stop_vm2 OUTDIR
    rm -rf "$1/smbd" "$1/logs"
    bash "$PROJECT/vm/stop-netbsd.sh" "$1"
}

# Everything, in order; VM 2 is stopped whatever happens.
build_all() {  # build_all OUTDIR
    rm -rf "$1/smbd" "$1/logs"
    bash "$PROJECT/scripts/prepare-build-image.sh" >/dev/null || return 1
    start_vm2 || { stop_vm2 "$1" || true; return 1; }
    for s in $STAGES; do
        run_stage "$s" || { echo "error: stage $s failed"; stop_vm2 "$1" || true; return 1; }
    done
    stop_vm2 "$1"
    [ -f "$1/smbd" ] || { echo "error: the build brought back no smbd"; return 1; }
    echo "== test-smbd"
    bash "$PROJECT/scripts/test-smbd.sh" "$1/smbd"
}

case "${1:?usage: scripts/build.sh OUTDIR | start | stage NAME | finish OUTDIR}" in
    start)  start_vm2 ;;
    stage)  run_stage "${2:?usage: scripts/build.sh stage NAME}" ;;
    finish) stop_vm2 "${2:?usage: scripts/build.sh finish OUTDIR}" ;;
    *)
        rc=0
        build_all "$1" || rc=$?
        echo "* the build took $(( SECONDS / 60 ))m$(( SECONDS % 60 ))s"
        if [ $rc = 0 ]; then
            echo "* built $1/smbd"
        else
            echo "error: the build failed (exit $rc); logs, if any, are in $1/logs/" >&2
        fi
        exit $rc ;;
esac
