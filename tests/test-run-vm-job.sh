#!/usr/bin/env bash
# Test vm/run-vm-job.sh: boot NetBSD's official image for this machine's CPU
# (aarch64 or amd64) unattended, run a script as root through ec2_init's SSH
# key, and bring its output back. Needs QEMU and network access.
#
# Usage: tests/test-run-vm-job.sh
#   IMAGE=/path/image   default: vm/fetch-image.sh's, fetched once
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-$(bash "$PROJECT/vm/fetch-image.sh")}"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/in"
cat > "$T/in/run.sh" <<'EOF'
uname -s > "$OUT/uname"
id -u > "$OUT/uid"
df -k / > "$OUT/df"
EOF
rc=0
bash "$PROJECT/vm/run-vm-job.sh" "$IMAGE" "$T/in" "$T/out" || rc=$?
echo "--- returned: exit $rc"; ls -l "$T/out" 2>/dev/null || true
cat "$T/out/df" 2>/dev/null || true
if [ $rc -eq 0 ] && [ "$(cat "$T/out/uname" 2>/dev/null)" = NetBSD ] &&
   [ "$(cat "$T/out/uid" 2>/dev/null)" = 0 ]; then
    echo PASS
else
    echo "FAIL: expected NetBSD and uid 0 back"; exit 1
fi
