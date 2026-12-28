#!/usr/bin/env bash
# Test, in a real VM and in a few minutes, what VM 1 relies on without
# building anything: vm/run-vm-job.sh's scratch disk and saved disk, and
# scripts/mount-scratch-disk.sh with a folder of it laid over this disk.
#
#   1. boot NetBSD's official image with a scratch disk; mount it; write a
#      big file through a folder laid over this disk, and a small marker on
#      this disk itself; save the disk;
#   2. boot the saved disk: the marker is there, the big file is not, and
#      the saved image is small.
#
# Needs QEMU and network access.
#
# Usage: tests/test-build-image-in-netbsd.sh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-$(bash "$PROJECT/vm/fetch-image.sh")}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

mkdir -p "$T/in1/scripts" "$T/in2"
cp "$PROJECT/scripts/mount-scratch-disk.sh" "$T/in1/scripts/"
cat > "$T/in1/run.sh" <<'EOF'
set -eu
sh scripts/mount-scratch-disk.sh /scratch
mkdir -p /scratch/junk /root/junk
mount -t null /scratch/junk /root/junk
dd if=/dev/urandom of=/root/junk/big bs=1m count=300 2>/dev/null
echo kept > /root/marker
umount /root/junk
umount /scratch
ls /root/junk > "$OUT/junk-after"
echo ok > "$OUT/step1"
EOF
cat > "$T/in2/run.sh" <<'EOF'
cat /root/marker > "$OUT/marker" 2>/dev/null || true
ls /root/junk > "$OUT/junk" 2>/dev/null || true
EOF

echo "=== 1. official image, scratch disk, save the disk"
rc=0
bash "$PROJECT/vm/run-vm-job.sh" --scratch 4 --save-disk "$T/saved.qcow2" "$IMAGE" "$T/in1" "$T/out1" || rc=$?
[ $rc = 0 ] && [ -f "$T/saved.qcow2" ] || { echo "FAIL: step 1 (exit $rc)"; exit 1; }

echo "=== 2. the saved disk"
bash "$PROJECT/vm/run-vm-job.sh" "$T/saved.qcow2" "$T/in2" "$T/out2" ||
    { echo "FAIL: the saved disk did not boot or run"; exit 1; }

size_mb=$(( $(wc -c < "$T/saved.qcow2") / 1048576 ))
echo "saved image: ${size_mb} MB"
if [ "$(cat "$T/out2/marker" 2>/dev/null)" = kept ] && [ -z "$(cat "$T/out2/junk" 2>/dev/null)" ] &&
   [ "$size_mb" -lt 1500 ]; then
    echo PASS
else
    echo "FAIL: marker: '$(cat "$T/out2/marker" 2>/dev/null)', junk on disk: '$(cat "$T/out2/junk" 2>/dev/null)', ${size_mb} MB"
    exit 1
fi
