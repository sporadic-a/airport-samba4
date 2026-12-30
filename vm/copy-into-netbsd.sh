#!/usr/bin/env bash
# copy-into-netbsd.sh -- copy a folder into the VM vm/start-netbsd.sh
# started, as ~/in/DEST/NAME (NAME being the folder's own name).
#
#   vm/copy-into-netbsd.sh FOLDER DEST     e.g. ... downloads/deps downloads
#
# ~/in/DEST must be writable by the VM's cloud user.
set -euo pipefail
. "$(dirname "$0")/vm-common.sh"
FOLDER="${1:?usage: vm/copy-into-netbsd.sh FOLDER DEST}"
DEST="${2:?usage: vm/copy-into-netbsd.sh FOLDER DEST}"
[ -d "$FOLDER" ] || { echo "error: no folder $FOLDER" >&2; exit 2; }
vm_pid >/dev/null || { echo "error: no VM running (vm/start-netbsd.sh starts one)" >&2; exit 2; }
"${SCP[@]}" "$FOLDER" "$VMUSER@127.0.0.1:in/$DEST/"
