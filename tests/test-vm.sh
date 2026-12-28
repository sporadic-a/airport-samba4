#!/usr/bin/env bash
# Test vm/netbsd-vm.sh status and stop: both work whoever started the VM,
# using sudo only when it runs as root (as with NET=vmnet), without being told.
# Needs Linux's /proc for a PID file only root can read; skipped elsewhere.
#
# Usage: tests/test-vm.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
[ -e /proc/1/environ ] && ! [ -r /proc/1/environ ] || { echo "SKIP: needs Linux's /proc, as a non-root user"; exit 0; }
T="$(mktemp -d)"; trap 'kill "$pid" 2>/dev/null; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/vm"
# Stub sudo: records what it was asked; as root it could read the PID file
# (which holds FAKE_PID).
printf '#!/bin/sh\necho "$@" >> "%s/sudo.log"\n[ "$1" = cat ] && echo "${FAKE_PID:-4242}"\nexit 0\n' "$T" > "$T/bin/sudo"
chmod 755 "$T/bin/sudo"
vm() { PATH="$T/bin:$PATH" VMDIR="$T/vm" ARCH=aarch64 bash "$PROJECT/vm/netbsd-vm.sh" "$@" 2>&1; }
fail=0
pidfile="$T/vm/netbsd10-aarch64.pid"
check() {  # check NAME OUTPUT PATTERN
    if printf '%s' "$2" | grep -q "$3"; then echo "ok   ($1)"
    else echo "FAIL ($1): $2"; fail=1; fi
}

# status
check "status, no VM" "$(vm status)" "not running"
sleep 300 & pid=$!
echo "$pid" > "$pidfile"
check "status, own VM" "$(vm status)" "running (pid $pid)"
rm "$pidfile"; ln -s /proc/1/environ "$pidfile"
check "status, root VM" "$(FAKE_PID=$pid vm status)" "running (pid $pid)"
check "status, root VM gone" "$(FAKE_PID=999999 vm status)" "not running"
rm -f "$pidfile" "$T/sudo.log"

# 1. stop, a VM run as this user: stopped with a plain kill.
echo "$pid" > "$pidfile"
out="$(vm stop)"
if kill -0 "$pid" 2>/dev/null || [ -e "$T/sudo.log" ]; then
    echo "FAIL (stop, own VM): $out"; fail=1
else
    echo "ok   (stop, own VM)"
fi

# 2. stop, a VM run as root (a PID file only root can read, as QEMU writes
#    it), run without NET=vmnet.
ln -s /proc/1/environ "$pidfile"
out="$(vm stop)"
if grep -qx 'kill 4242' "$T/sudo.log" 2>/dev/null; then
    echo "ok   (stop, root VM)"
else
    echo "FAIL (stop, root VM): sudo not used: $out"; fail=1
fi

[ $fail = 0 ] && echo PASS
exit $fail
