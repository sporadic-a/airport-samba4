#!/usr/bin/env bash
# run-in-netbsd.sh -- run a command as root in the VM vm/start-netbsd.sh started:
# one SSH call, in ~/in (the folder start-netbsd.sh copied in), with $OUT set to
# ~/out (what vm/stop-netbsd.sh brings back). Exits with the command's status.
#
#   vm/run-in-netbsd.sh COMMAND...      e.g. vm/run-in-netbsd.sh sh scripts/x.sh step
#
# The command goes through the VM's shell as one line, so it can use $OUT,
# ";" and redirections, but no single quotes.
set -euo pipefail
. "$(dirname "$0")/vm-common.sh"
[ $# -gt 0 ] || { echo "usage: vm/run-in-netbsd.sh COMMAND..." >&2; exit 2; }
vm_pid >/dev/null || { echo "error: no VM running (vm/start-netbsd.sh starts one)" >&2; exit 2; }

# The cloud user becomes root with su: the image's root has no password.
"${SSH[@]}" "su -l root -c 'OUT=~$VMUSER/out; export OUT; cd ~$VMUSER/in && $*'"
