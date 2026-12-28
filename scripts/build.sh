#!/usr/bin/env bash
# build.sh -- build smbd: the one build command, on a Mac or Linux machine
# and in the build workflow.
#
#   scripts/build.sh OUTDIR   build; bring back OUTDIR/smbd, OUTDIR/logs/
#
# Two VMs, each booted fresh and thrown away afterwards:
#   VM 1, only when needed: scripts/prepare-build-image.sh makes the build
#         image (NetBSD's official image with the packages, NetBSD 7.2's
#         toolchain and the libraries) if there is none for these files;
#   VM 2, every build: boots the build image and runs
#         scripts/build-in-netbsd.sh on a copy of this directory: Samba only.
#
# Settings (environment): CACHE=dir, for the NetBSD images (default:
#   ~/.cache/airport-samba4), and vm/run-vm-job.sh's (CPUS, MEM_MB, ...).
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/airport-samba4}"; export CACHE

# An earlier build's smbd and logs/ in OUTDIR are removed first, so what is
# there afterwards is this build's (and nothing, if it failed early).
clear_old_results() {  # clear_old_results OUTDIR
    rm -rf "$1/smbd" "$1/logs"
}

# The files to build from: what git does not ignore (committed or not), and
# Samba's source archive from downloads/ if there, so the VM need not fetch it.
copy_project() {  # copy_project DIR
    (cd "$PROJECT" && git ls-files -co --exclude-standard |
        while IFS= read -r f; do [ -e "$f" ] && printf '%s\n' "$f"; done |
        tar -cf - -T -) | tar -xf - -C "$1"
    if [ -d "$PROJECT/downloads/samba" ]; then
        mkdir -p "$1/downloads" && cp -R "$PROJECT/downloads/samba" "$1/downloads/"
    fi
}

# What runs in VM 2, as root: build, and put the result and the logs in $OUT.
write_vm_script() {  # write_vm_script DIR
    cat > "$1/run.sh" <<'EOF'
B="$HOME/airport-samba4-build"
rc=0
sh scripts/build-in-netbsd.sh || rc=$?
cp -R "$B/logs" "$OUT/" 2>/dev/null
if [ $rc = 0 ]; then cp "$B/samba-stage/smbd.stripped" "$OUT/smbd"; fi
exit $rc
EOF
}

# Boot the build image, run run.sh in it, bring back $OUT.
launch_vm() {  # launch_vm IMAGE_FILE INDIR OUTDIR
    bash "$PROJECT/vm/run-vm-job.sh" "$1" "$2" "$3"
}

# What came back (smbd, logs/) goes to OUTDIR.
return_results() {  # return_results DIR OUTDIR
    mkdir -p "$2"
    if [ -d "$1" ]; then cp -R "$1/." "$2/"; fi
}

OUTDIR="${1:?usage: scripts/build.sh OUTDIR}"
clear_old_results "$OUTDIR"

rc=0
IMAGE_FILE="$(bash "$PROJECT/scripts/prepare-build-image.sh")" || rc=$?
if [ $rc = 0 ]; then
    echo "* using the build image $IMAGE_FILE"
    W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
    mkdir "$W/in"
    copy_project "$W/in"
    write_vm_script "$W/in"
    launch_vm "$IMAGE_FILE" "$W/in" "$W/out" || rc=$?
    return_results "$W/out" "$OUTDIR"
    if [ $rc = 0 ] && [ ! -f "$OUTDIR/smbd" ]; then
        echo "error: the build brought back no smbd" >&2; rc=1
    fi
fi
if [ $rc = 0 ]; then
    echo "* built $OUTDIR/smbd"
else
    echo "error: the build failed (exit $rc); logs, if any, are in $OUTDIR/logs/" >&2
fi
exit $rc
