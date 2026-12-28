# vm-common.sh -- sourced by vm/start-netbsd.sh, run-in-netbsd.sh and stop-netbsd.sh:
# the settings they share, and how to reach the running VM.
#
# One VM at a time: its details (SSH key, disks, console log, QEMU's process)
# live in VM_STATE (default: CACHE/vm, CACHE being ~/.cache/airport-samba4;
# with NET=vmnet, out/vm/ in this repo, so whoever shares the folder can reach
# the VM too).
#
#   NET=vmnet (macOS only) also puts the VM on macOS's shared network, with an
#   address of its own (written to VM_STATE/address) that other machines on
#   that network can reach with VM_STATE/key. QEMU needs root for this, so it
#   runs under sudo.
#
# Settings (environment): CPUS (default: on a Mac, half of each kind of core,
#   with QEMU at utility priority; elsewhere, all) MEM_MB=4096 DISK_GB=40
#   SSH_PORT=2223 BOOT_TIMEOUT=1800 (seconds to wait for SSH)
#   ARCH=aarch64|x86_64 (default: this machine's; must match the image)
#   ACCEL=kvm|hvf|tcg (default: hvf on macOS, kvm if /dev/kvm is usable,
#   else tcg; tcg whenever ARCH is not this machine's)

VM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NET="${NET:-user}"
SUDO=""
case "$NET" in
    user)  VM_STATE="${VM_STATE:-${CACHE:-$HOME/.cache/airport-samba4}/vm}" ;;
    vmnet) [ "$(uname -s)" = Darwin ] || { echo "error: NET=vmnet is macOS only" >&2; exit 2; }
           VM_STATE="${VM_STATE:-$(cd "$VM_DIR/.." && pwd)/out/vm}"
           SUDO=sudo ;;     # QEMU needs root for macOS's vmnet
    *)     echo "error: NET must be user or vmnet" >&2; exit 2 ;;
esac

case "$(uname -m)" in arm64|aarch64) HOST_ARCH=aarch64 ;; *) HOST_ARCH=x86_64 ;; esac
ARCH="${ARCH:-$HOST_ARCH}"
case "$ARCH" in
    aarch64) QEMU=qemu-system-aarch64 VMUSER=opc ;;
    x86_64)  QEMU=qemu-system-x86_64  VMUSER=ec2-user ;;
    *) echo "error: ARCH must be aarch64 or x86_64" >&2; exit 2 ;;
esac
SSH_PORT="${SSH_PORT:-2223}"

# SSH and scp to the VM, as its cloud user, with the key start-netbsd.sh made.
OPTS=(-i "$VM_STATE/key" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
      -o LogLevel=ERROR -o ConnectTimeout=5 -o ServerAliveInterval=30)
SSH=(ssh "${OPTS[@]}" -p "$SSH_PORT" "$VMUSER@127.0.0.1")
SCP=(scp "${OPTS[@]}" -P "$SSH_PORT" -rpq)

# QEMU's process, if the VM is running. (ps, not kill -0: with NET=vmnet
# QEMU runs as root, and kill -0 on it fails for anyone else.)
vm_pid() {
    local pid
    pid="$(cat "$VM_STATE/qemu.pid" 2>/dev/null)" || return 1
    ps -p "$pid" >/dev/null 2>&1 && echo "$pid"
}
