#!/usr/bin/env bash
# Test vm/netbsd-vm.sh stop: it stops the VM whoever started it, using sudo
# only when the VM runs as root (as with NET=vmnet), without being told.
# Needs Linux's /proc for a root-owned PID file; skipped elsewhere.
#
# Usage: tests/test-vm-stop.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
[ -e /proc/1/environ ] && ! [ -r /proc/1/environ ] || { echo "SKIP: needs Linux's /proc, as a non-root user"; exit 0; }
T="$(mktemp -d)"; trap 'kill "$pid" 2>/dev/null; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/vm"
# Stub sudo: records what it was asked; as root it could read the PID file.
printf '#!/bin/sh\necho "$@" >> "%s/sudo.log"\n[ "$1" = cat ] && echo 4242\nexit 0\n' "$T" > "$T/bin/sudo"
chmod 755 "$T/bin/sudo"
stop() { PATH="$T/bin:$PATH" VMDIR="$T/vm" ARCH=aarch64 bash "$PROJECT/vm/netbsd-vm.sh" stop 2>&1; }
fail=0
pidfile="$T/vm/netbsd10-aarch64.pid"

# 1. A VM run as this user: stopped with a plain kill.
sleep 300 & pid=$!
echo "$pid" > "$pidfile"
out="$(stop)"
if kill -0 "$pid" 2>/dev/null || [ -e "$T/sudo.log" ]; then
    echo "FAIL (own VM): $out"; fail=1
else
    echo "ok   (own VM)"
fi

# 2. A VM run as root (a PID file only root can read, as QEMU writes it),
#    stop run without NET=vmnet.
ln -s /proc/1/environ "$pidfile"
out="$(stop)"
if grep -qx 'kill 4242' "$T/sudo.log" 2>/dev/null; then
    echo "ok   (root VM)"
else
    echo "FAIL (root VM): sudo not used: $out"; fail=1
fi

[ $fail = 0 ] && echo PASS
exit $fail
