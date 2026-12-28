#!/usr/bin/env bash
# stop-netbsd.sh -- bring back what was written to $OUT in the VM
# vm/start-netbsd.sh started, power it off, and (--save-disk) keep its disk as
# a new image. Safe to run whatever state the VM is in, even if it never
# started: whatever can be done is done, and the VM is gone afterwards.
#
#   vm/stop-netbsd.sh [--save-disk FILE] OUTDIR
#
#   --save-disk FILE  save the VM's root disk, compressed, as FILE: a qcow2
#                     image that vm/start-netbsd.sh can boot. Only the blocks in
#                     use, and its own file (not an overlay on the old image).
set -euo pipefail
. "$(dirname "$0")/vm-common.sh"

USAGE="usage: vm/stop-netbsd.sh [--save-disk FILE] OUTDIR"
SAVE_DISK=""
while [ $# -gt 0 ]; do
    case "$1" in
        --save-disk) SAVE_DISK="${2:?$USAGE}"; shift 2 ;;
        -*)          echo "$USAGE" >&2; exit 2 ;;
        *)           break ;;
    esac
done
OUTDIR="${1:?$USAGE}"

rc=0
pid="$(vm_pid)" || pid=""
if [ -n "$pid" ]; then
    echo "* copying the results back to $OUTDIR"
    "${SSH[@]}" "su -l root -c 'chown -R $VMUSER ~$VMUSER/out'" 2>/dev/null || true
    rm -rf "$VM_STATE/out"
    if "${SCP[@]}" "$VMUSER@127.0.0.1:out" "$VM_STATE/out"; then
        mkdir -p "$OUTDIR"
        cp -Rp "$VM_STATE/out/." "$OUTDIR/"
    else
        echo "error: no results came back"; rc=1
    fi

    echo "* powering the VM off"
    "${SSH[@]}" "su -l root -c '/sbin/shutdown -p now'" >/dev/null 2>&1 || true
    waited=0
    while ps -p "$pid" >/dev/null 2>&1; do
        if [ $waited -ge 120 ]; then echo "* still running after 120 s; stopping it"; $SUDO kill "$pid" 2>/dev/null || true; break; fi
        sleep 2; waited=$((waited + 2))
    done
    while ps -p "$pid" >/dev/null 2>&1; do sleep 1; done
else
    echo "* no VM running"
fi

if [ -n "$SAVE_DISK" ]; then
    if [ $rc = 0 ] && [ -n "$pid" ]; then
        echo "* saving the VM's disk as $SAVE_DISK"
        mkdir -p "$(dirname "$SAVE_DISK")"
        qemu-img convert -c -O qcow2 "$VM_STATE/root.qcow2" "$SAVE_DISK.part"
        mv "$SAVE_DISK.part" "$SAVE_DISK"
        echo "* saved $(du -h "$SAVE_DISK" | cut -f1)"
    else
        echo "error: not saving the disk: the VM was not running, or its results did not come back"; rc=1
    fi
fi
$SUDO rm -rf "$VM_STATE"
exit $rc
