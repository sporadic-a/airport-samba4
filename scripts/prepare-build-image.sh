#!/usr/bin/env bash
# prepare-build-image.sh -- make the build image (VM 1), if there is none for
# these files yet. The build image is NetBSD's official image for this
# machine's CPU with the build's packages, NetBSD 7.2's toolchain and the
# libraries installed; scripts/build.sh boots it to build Samba (VM 2).
#
#   scripts/prepare-build-image.sh             make it if missing (every
#                                              stage below); print its path
#   scripts/prepare-build-image.sh key         print its key
#   scripts/prepare-build-image.sh path        print the path it has, or will have
#
# The same, a stage at a time (the build workflow runs each as a step):
#
#   scripts/prepare-build-image.sh start       boot VM 1 (the official image,
#                                              with a scratch disk)
#   scripts/prepare-build-image.sh stage NAME  run one stage in it, in order:
#       scratch-disk packages toolchain libraries unmount-scratch-disk
#       (scripts/prepare-in-netbsd.sh says what each does)
#   scripts/prepare-build-image.sh copy-downloads  after scratch-disk: copy
#       the archives already in downloads/ in, if any
#   scripts/prepare-build-image.sh finish      stop VM 1, saving its disk as
#                                              the build image
#   scripts/prepare-build-image.sh abort       stop VM 1 without saving it
#
# It is kept as CACHE/build-image-<key>.qcow2: the key is a hash of
# everything that goes into it, so a change to any of that makes a new one.
# VM 1's logs go to CACHE/build-image-<key>-logs/.
#
# Settings (environment): CACHE=dir (default: ~/.cache/airport-samba4), and
#   vm/vm-common.sh's (CPUS, MEM_MB, ...).
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/airport-samba4}"; export CACHE
STAGES="scratch-disk packages toolchain libraries unmount-scratch-disk"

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
image_path() { echo "$CACHE/build-image-$(image_key).qcow2"; }

# The files VM 1 works from: what git does not ignore, committed or not.
# (Not downloads/: in VM 1 the archives are fetched onto the scratch disk.)
copy_project() {  # copy_project DIR
    (cd "$PROJECT" && git ls-files -co --exclude-standard |
        while IFS= read -r f; do [ -e "$f" ] && printf '%s\n' "$f"; done |
        tar -cf - -T -) | tar -xf - -C "$1"
}

start_vm1() {
    local in
    in="$(mktemp -d)"
    copy_project "$in"
    bash "$PROJECT/vm/start-netbsd.sh" --scratch 40 "$(bash "$PROJECT/vm/fetch-image.sh")" "$in" ||
        { rm -rf "$in"; return 1; }
    rm -rf "$in"
}

# The NetBSD 7.2 and library archives already downloaded here, if any, go
# into VM 1 (onto its scratch disk, after the scratch-disk stage), so it need
# not download them; it still checks each against SOURCES.
copy_downloads() {
    local d
    for d in netbsd-7.2 deps; do
        if [ -d "$PROJECT/downloads/$d" ]; then
            echo "* copying downloads/$d in"
            bash "$PROJECT/vm/copy-into-netbsd.sh" "$PROJECT/downloads/$d" downloads
        fi
    done
}

# Each stage shows when it started and how long it took.
run_stage() {  # run_stage NAME
    local start=$SECONDS rc=0
    echo "== $1 (started $(date +%H:%M:%S))"
    bash "$PROJECT/vm/run-in-netbsd.sh" sh scripts/prepare-in-netbsd.sh "$1" || rc=$?
    echo "* $1 took $(( (SECONDS - start) / 60 ))m$(( (SECONDS - start) % 60 ))s"
    return $rc
}

# Stop VM 1; with "save", keep its disk as the build image. Its logs go next
# to the image either way.
stop_vm1() {  # stop_vm1 save|discard
    local image logs out rc=0
    image="$(image_path)"; logs="${image%.qcow2}-logs"
    out="$(mktemp -d)"
    if [ "$1" = save ]; then
        bash "$PROJECT/vm/stop-netbsd.sh" --save-disk "$image" "$out" || rc=$?
    else
        bash "$PROJECT/vm/stop-netbsd.sh" "$out" || rc=$?
    fi
    rm -rf "$logs"; mkdir -p "$logs"
    if [ -d "$out/logs" ]; then cp -R "$out/logs/." "$logs/"; fi
    rm -rf "$out"
    echo "* VM 1's logs: $logs/"
    return $rc
}

# Every stage, in order; VM 1 is stopped whatever happens.
make_image() {
    start_vm1 || { stop_vm1 discard || true; return 1; }
    for s in $STAGES; do
        run_stage "$s" || { echo "error: stage $s failed"; stop_vm1 discard || true; return 1; }
        if [ "$s" = scratch-disk ]; then
            copy_downloads || { echo "error: copying the archives in failed"; stop_vm1 discard || true; return 1; }
        fi
    done
    stop_vm1 save
    echo "* made $(image_path)"
}

case "${1:-}" in
    key)    image_key ;;
    path)   image_path ;;
    start)  start_vm1 ;;
    stage)  run_stage "${2:?usage: scripts/prepare-build-image.sh stage NAME}" ;;
    copy-downloads) copy_downloads ;;
    finish) stop_vm1 save ;;
    abort)  stop_vm1 discard ;;
    "")
        if [ ! -f "$(image_path)" ]; then
            # Everything shown goes to stderr, so stdout is only the path.
            { echo "* no $(image_path); making it (VM 1: packages, toolchain, libraries)"
              make_image; } >&2 ||
                { echo "error: making the build image failed" >&2; exit 1; }
        fi
        image_path ;;
    *) echo "usage: scripts/prepare-build-image.sh [key|path|start|stage NAME|finish|abort]" >&2; exit 2 ;;
esac
