#!/usr/bin/env bash
# Test, in a real VM and in a few minutes, what VM 1 relies on without
# building anything: vm/start-netbsd.sh's scratch disk, vm/stop-netbsd.sh's
# saved disk, and scripts/mount-scratch-disk.sh with a folder of it laid over
# the VM's own disk.
#
#   1. boot NetBSD's official image with a scratch disk; mount it; write a
#      big file through a folder laid over the VM's disk, and a small marker
#      on that disk itself; save the disk;
#   2. boot the saved disk: the marker is there, the big file is not, and
#      the saved image is small.
#
# Needs QEMU and network access.
#
# Usage: tests/test-build-image-in-netbsd.sh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-$(bash "$PROJECT/vm/fetch-image.sh")}"
T="$(mktemp -d)"; trap 'bash "$PROJECT/vm/stop-netbsd.sh" "$T/x" >/dev/null 2>&1 || true; rm -rf "$T"' EXIT
mkdir -p "$T/in/scripts"
cp "$PROJECT/scripts/mount-scratch-disk.sh" "$T/in/scripts/"

echo "=== 1. official image, scratch disk, save the disk"
bash "$PROJECT/vm/start-netbsd.sh" --scratch 4 "$IMAGE" "$T/in"
bash "$PROJECT/vm/run-in-netbsd.sh" sh scripts/mount-scratch-disk.sh /scratch
bash "$PROJECT/vm/run-in-netbsd.sh" 'mkdir -p /scratch/junk /root/junk && mount -t null /scratch/junk /root/junk'
bash "$PROJECT/vm/run-in-netbsd.sh" 'dd if=/dev/urandom of=/root/junk/big bs=1m count=300 2>/dev/null && echo kept > /root/marker'
bash "$PROJECT/vm/run-in-netbsd.sh" 'umount /root/junk && umount /scratch'
bash "$PROJECT/vm/stop-netbsd.sh" --save-disk "$T/saved.qcow2" "$T/out1"

echo "=== 2. the saved disk"
bash "$PROJECT/vm/start-netbsd.sh" "$T/saved.qcow2" "$T/in"
bash "$PROJECT/vm/run-in-netbsd.sh" 'cat /root/marker > $OUT/marker; ls /root/junk > $OUT/junk'
bash "$PROJECT/vm/stop-netbsd.sh" "$T/out2"

size_mb=$(( $(wc -c < "$T/saved.qcow2") / 1048576 ))
echo "saved image: ${size_mb} MB"
if [ "$(cat "$T/out2/marker" 2>/dev/null)" = kept ] && [ -z "$(cat "$T/out2/junk" 2>/dev/null)" ] &&
   [ "$size_mb" -lt 1500 ]; then
    echo PASS
else
    echo "FAIL: marker: '$(cat "$T/out2/marker" 2>/dev/null)', junk on disk: '$(cat "$T/out2/junk" 2>/dev/null)', ${size_mb} MB"
    exit 1
fi
