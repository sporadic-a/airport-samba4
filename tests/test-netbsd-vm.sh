#!/usr/bin/env bash
# Test vm/start-netbsd.sh, run-in-netbsd.sh and stop-netbsd.sh: boot NetBSD's
# official image for this machine's CPU unattended, run two commands in it
# as root (the VM keeps running between them), and bring their output back.
# Needs QEMU and network access.
#
# Usage: tests/test-netbsd-vm.sh
#   IMAGE=/path/image   default: vm/fetch-image.sh's, fetched once
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-$(bash "$PROJECT/vm/fetch-image.sh")}"
T="$(mktemp -d)"; trap 'bash "$PROJECT/vm/stop-netbsd.sh" "$T/out" >/dev/null 2>&1 || true; rm -rf "$T"' EXIT
mkdir "$T/in"; echo hello > "$T/in/greeting"

bash "$PROJECT/vm/start-netbsd.sh" "$IMAGE" "$T/in"
bash "$PROJECT/vm/run-in-netbsd.sh" 'uname -s > $OUT/uname; id -u > $OUT/uid'
bash "$PROJECT/vm/run-in-netbsd.sh" 'cp greeting $OUT/greeting; df -k / > $OUT/df'
rc=0; bash "$PROJECT/vm/run-in-netbsd.sh" false || rc=$?
bash "$PROJECT/vm/stop-netbsd.sh" "$T/out"

cat "$T/out/df" 2>/dev/null || true
if [ "$(cat "$T/out/uname" 2>/dev/null)" = NetBSD ] && [ "$(cat "$T/out/uid" 2>/dev/null)" = 0 ] &&
   [ "$(cat "$T/out/greeting" 2>/dev/null)" = hello ] && [ $rc != 0 ]; then
    echo PASS
else
    echo "FAIL: expected NetBSD, uid 0, the greeting copied in, and a failing command's status"; exit 1
fi
