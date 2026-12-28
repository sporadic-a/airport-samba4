#!/usr/bin/env bash
# prepare-build-image.sh -- make the build image, if there is none yet, and
# print its path. The build image is NetBSD's official image for this
# machine's CPU with the build's packages, NetBSD 7.2's toolchain and the
# libraries installed; scripts/build.sh boots it to build Samba.
#
#   scripts/prepare-build-image.sh       make it if missing; print its path
#   scripts/prepare-build-image.sh key   print its key; make nothing
#
# It is kept as CACHE/build-image-<key>.qcow2: the key is a hash of
# everything that goes into it, so a change to any of that makes a new one.
# Making one (VM 1) boots the official image with a scratch disk, runs
# scripts/prepare-in-netbsd.sh in it, and saves its disk; it takes a while
# (the toolchain build), and its logs go to CACHE/build-image-<key>-logs/.
#
# Settings (environment): CACHE=dir (default: ~/.cache/airport-samba4), and
#   vm/run-vm-job.sh's (CPUS, MEM_MB, ...).
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/airport-samba4}"; export CACHE

# A hash of what goes into the build image: the official NetBSD image, the
# packages, the toolchain's and the libraries' source archives, the scripts
# that build them, the GnuTLS patch, and the scripts that make the image.
image_key() {
    local sha256=(sha256sum)
    command -v sha256sum >/dev/null || sha256=(shasum -a 256)
    (cd "$PROJECT" && {
        bash vm/fetch-image.sh name
        grep -E '  (netbsd-7\.2|deps)/' SOURCES
        cat scripts/build-packages.txt scripts/build-toolchain.sh scripts/build-libraries.sh \
            patches/timecapsulesmb/gnutls/* \
            scripts/prepare-in-netbsd.sh scripts/mount-scratch-disk.sh scripts/lib/step.sh
        } | "${sha256[@]}" | cut -c1-16)
}

# The files to build from: what git does not ignore, committed or not.
# (Not downloads/: in VM 1 the archives are fetched onto the scratch disk.)
copy_project() {  # copy_project DIR
    (cd "$PROJECT" && git ls-files -co --exclude-standard |
        while IFS= read -r f; do [ -e "$f" ] && printf '%s\n' "$f"; done |
        tar -cf - -T -) | tar -xf - -C "$1"
}

# What runs in VM 1, as root: prepare the image, and hand back the logs.
write_vm_script() {  # write_vm_script DIR
    cat > "$1/run.sh" <<'EOF'
rc=0
sh scripts/prepare-in-netbsd.sh || rc=$?
cp -R "$HOME/airport-samba4-build/logs" "$OUT/" 2>/dev/null
exit $rc
EOF
}

# Boot NetBSD's official image with a scratch disk, run run.sh, and save the
# VM's disk as the build image if it succeeds.
launch_vm() {  # launch_vm INDIR OUTDIR IMAGE_FILE
    bash "$PROJECT/vm/run-vm-job.sh" --scratch 40 --save-disk "$3" \
        "$(bash "$PROJECT/vm/fetch-image.sh")" "$1" "$2"
}

[ "${1:-}" = key ] && { image_key; exit 0; }
IMAGE_FILE="$CACHE/build-image-$(image_key).qcow2"
if [ -f "$IMAGE_FILE" ]; then echo "$IMAGE_FILE"; exit 0; fi

# Making it: everything shown goes to stderr, so stdout is only the path.
{
    echo "* no $IMAGE_FILE; making it (VM 1: packages, toolchain, libraries)"
    W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
    mkdir "$W/in"
    copy_project "$W/in"
    write_vm_script "$W/in"
    rc=0
    launch_vm "$W/in" "$W/out" "$IMAGE_FILE" || rc=$?
    LOGS="${IMAGE_FILE%.qcow2}-logs"
    rm -rf "$LOGS"; mkdir -p "$LOGS"
    if [ -d "$W/out/logs" ]; then cp -R "$W/out/logs/." "$LOGS/"; fi
    if [ $rc != 0 ] || [ ! -f "$IMAGE_FILE" ]; then
        echo "error: making the build image failed (exit $rc); logs: $LOGS/"
        exit 1
    fi
    echo "* made $IMAGE_FILE (logs: $LOGS/)"
} >&2
echo "$IMAGE_FILE"
