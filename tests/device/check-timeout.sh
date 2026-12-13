#!/bin/sh
# Test with_timeout, as defined in start-samba.sh (the AirPort has no
# timeout(1)): a slow command is cut off, a quick one returns at once with its
# status, and captured output does not wait for the timeout.
# Usage: sh check-timeout.sh PATH/TO/start-samba.sh   (runs in any sh)
fail=0
no() { echo "FAIL: $*"; fail=1; }
eval "$(sed -n '/^with_timeout()/,/^}/p' "${1:?usage: check-timeout.sh start-samba.sh}")"
command -v with_timeout >/dev/null 2>&1 || { echo "FAIL: no with_timeout in $1"; exit 1; }

t0=$(date +%s); with_timeout 2 sleep 30; rc=$?; t=$(( $(date +%s) - t0 ))
[ $rc -ne 0 ] || no "slow command: status 0"
[ $t -le 4 ] || no "slow command took ${t}s (limit 2s)"

t0=$(date +%s); with_timeout 10 sh -c 'exit 3'; rc=$?; t=$(( $(date +%s) - t0 ))
[ $rc -eq 3 ] || no "quick command: status $rc, expected 3"
[ $t -le 1 ] || no "quick command took ${t}s"

t0=$(date +%s); out="$(with_timeout 10 echo hello)"; t=$(( $(date +%s) - t0 ))
[ "$out" = hello ] || no "captured output: '$out'"
[ $t -le 1 ] || no "captured output took ${t}s (waited for the timeout)"

[ $fail = 0 ] && echo PASS
exit $fail
