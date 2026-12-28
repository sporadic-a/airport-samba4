#!/usr/bin/env bash
# start-netbsd.sh -- boot a throwaway NetBSD VM in the background, wait until it
# can be reached, and copy a folder into it. vm/run-in-netbsd.sh then runs
# commands in it, and vm/stop-netbsd.sh brings the results back and stops it.
#
#   vm/start-netbsd.sh [--scratch GB] IMAGE INDIR
#
# IMAGE is NetBSD's own arm64.img or NetBSD-<ver>-amd64-live.img, unpacked
# and unchanged, or a disk image saved by vm/stop-netbsd.sh --save-disk (*.qcow2).
# It is booted through a copy-on-write overlay, so it never changes. It must
# be for this machine's CPU, so the VM runs with hardware acceleration.
# INDIR is copied to ~/in in the VM, and ~/out is made empty, for the results.
#
#   --scratch GB   a second, empty disk of GB gigabytes, thrown away when the
#                  VM stops (scripts/mount-scratch-disk.sh mounts it)
#
# How it gets in, with no change to the image and no console scripting:
#   - QEMU tells the VM it is a cloud machine (Amazon EC2 on amd64, Oracle
#     Cloud on aarch64: what each image's /etc/rc.conf looks for), so the
#     image's own /etc/rc.d/ec2_init creates its cloud user (ec2-user, opc)
#     and installs the SSH key it fetches from the metadata address
#     169.254.169.254, which QEMU forwards to vm/cloud-metadata.py;
#   - the disk is made larger, so on a first boot the image's own resize_root
#     grows the root file system and reboots once.
#
# Settings: see vm/vm-common.sh.
set -euo pipefail
. "$(dirname "$0")/vm-common.sh"

USAGE="usage: vm/start-netbsd.sh [--scratch GB] IMAGE INDIR"
SCRATCH_GB=""
while [ $# -gt 0 ]; do
    case "$1" in
        --scratch) SCRATCH_GB="${2:?$USAGE}"; shift 2 ;;
        -*)        echo "$USAGE" >&2; exit 2 ;;
        *)         break ;;
    esac
done
IMAGE="${1:?$USAGE}"
INDIR="${2:?$USAGE}"
[ -f "$IMAGE" ] || { echo "error: no image at $IMAGE" >&2; exit 2; }
[ -d "$INDIR" ] || { echo "error: no folder $INDIR" >&2; exit 2; }
for c in "$QEMU" qemu-img ssh scp ssh-keygen python3; do
    command -v "$c" >/dev/null 2>&1 || { echo "error: $c is needed" >&2; exit 2; }
done
if vm_pid >/dev/null; then echo "error: a VM is already running (vm/stop-netbsd.sh stops it)" >&2; exit 2; fi

CPUS="${CPUS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}"
MEM_MB="${MEM_MB:-4096}"
DISK_GB="${DISK_GB:-40}"
BOOT_TIMEOUT="${BOOT_TIMEOUT:-1800}"
if [ -z "${ACCEL:-}" ]; then
    if [ "$ARCH" != "$HOST_ARCH" ]; then ACCEL=tcg
    elif [ "$(uname -s)" = Darwin ]; then ACCEL=hvf
    elif [ -w /dev/kvm ]; then ACCEL=kvm
    else ACCEL=tcg; fi
fi

rm -rf "$VM_STATE"; mkdir -p "$VM_STATE"
console=""      # the follower showing NetBSD's console while it boots
# If starting fails, nothing is left running.
started=no
on_exit() {
    if [ -n "$console" ]; then kill "$console" 2>/dev/null || true; fi
    if [ $started = no ]; then
        pid="$(vm_pid)" && kill "$pid" 2>/dev/null || true
    fi
}
trap on_exit EXIT

# The key ec2_init installs, and the disks.
ssh-keygen -q -t ed25519 -N '' -f "$VM_STATE/key"
case "$IMAGE" in *.qcow2) image_format=qcow2 ;; *) image_format=raw ;; esac
qemu-img create -q -f qcow2 -b "$(cd "$(dirname "$IMAGE")" && pwd)/$(basename "$IMAGE")" \
    -F "$image_format" "$VM_STATE/root.qcow2" "${DISK_GB}G"
DISKS=( -drive if=none,id=d0,file="$VM_STATE/root.qcow2",format=qcow2 -device virtio-blk-pci,drive=d0,bootindex=0 )
if [ -n "$SCRATCH_GB" ]; then
    qemu-img create -q -f qcow2 "$VM_STATE/scratch.qcow2" "${SCRATCH_GB}G"
    DISKS+=( -drive if=none,id=d1,file="$VM_STATE/scratch.qcow2",format=qcow2 -device virtio-blk-pci,drive=d1 )
fi

# The machine for each CPU. aarch64 boots through UEFI firmware, which ships
# with QEMU (Homebrew) or the distribution (Debian/Ubuntu: qemu-efi-aarch64).
if [ "$ARCH" = aarch64 ]; then
    fw=""
    for f in "$( [ "$(uname -s)" = Darwin ] && brew --prefix qemu 2>/dev/null )/share/qemu/edk2-aarch64-code.fd" \
             /usr/share/qemu/edk2-aarch64-code.fd /usr/share/AAVMF/AAVMF_CODE.fd \
             /usr/share/qemu-efi-aarch64/QEMU_EFI.fd /usr/share/edk2/aarch64/QEMU_EFI.fd; do
        [ -f "$f" ] && { fw="$f"; break; }
    done
    [ -n "$fw" ] || { echo "error: no aarch64 UEFI firmware found" >&2; exit 2; }
    cp "$fw" "$VM_STATE/fw-code.fd"
    # pflash images must be 64 MiB; some distributions ship a smaller one.
    if [ "$(wc -c < "$VM_STATE/fw-code.fd")" -lt 67108864 ]; then
        dd if=/dev/zero of="$VM_STATE/fw-code.fd" bs=1 count=0 seek=67108864 2>/dev/null
    fi
    dd if=/dev/zero of="$VM_STATE/fw-vars.fd" bs=1048576 count=64 2>/dev/null
    case "$ACCEL" in hvf|kvm) cpu=host ;; *) cpu=cortex-a72 ;; esac
    MACHINE=( -machine virt -cpu "$cpu"
              -drive "if=pflash,format=raw,readonly=on,file=$VM_STATE/fw-code.fd"
              -drive "if=pflash,format=raw,file=$VM_STATE/fw-vars.fd"
              -smbios type=3,asset=OracleCloud.com )
else
    MACHINE=( -machine q35 -smbios type=1,manufacturer="Amazon EC2",product=netbsd-run )
fi

echo "* booting NetBSD (accel $ACCEL; console log: $VM_STATE/console.log)"
"$QEMU" "${MACHINE[@]}" -accel "$ACCEL" -smp "$CPUS" -m "$MEM_MB" \
    "${DISKS[@]}" \
    -netdev "user,id=n0,net=169.254.169.0/24,ipv6=off,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22,guestfwd=tcp:169.254.169.254:80-cmd:python3 $VM_DIR/cloud-metadata.py $VM_STATE/key.pub" \
    -device virtio-net-pci,netdev=n0 \
    -display none -serial "file:$VM_STATE/console.log" \
    -pidfile "$VM_STATE/qemu.pid" -daemonize

# Follow a console log as plain text: its terminal control codes (clearing
# the screen, colours, cursor moves) and carriage returns are dropped.
show_console() {  # show_console FILE
    exec python3 -c '
import re, sys, time
codes = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]"     # ESC [ ... (CSI) sequences
                   r"|\x1b[()#][0-9A-Za-z]"        # character set selection
                   r"|\x1b[@-Z\\\]^_c78=>]"        # other ESC sequences
                   r"|[\x00-\x08\x0b-\x1f\x7f]")   # other control codes, CR
with open(sys.argv[1], errors="replace") as f:
    while True:
        line = f.readline()
        if line:
            sys.stdout.write(codes.sub("", line)); sys.stdout.flush()
        else:
            time.sleep(1)
' "$1"
}

# NetBSD's console is shown here while it boots, until SSH answers.
echo "* waiting for ec2_init's SSH (a new disk is grown first, with one reboot); NetBSD's console:"
show_console "$VM_STATE/console.log" &
console=$!
waited=0
until "${SSH[@]}" true 2>/dev/null; do
    vm_pid >/dev/null || { echo "error: QEMU exited"; exit 1; }
    [ "$waited" -lt "$BOOT_TIMEOUT" ] || { echo "error: no SSH after ${BOOT_TIMEOUT}s"; exit 1; }
    sleep 10; waited=$((waited + 10))
done
# (wait reports the follower it stopped as an error; that is expected.)
kill "$console" 2>/dev/null; wait "$console" 2>/dev/null || true; console=""
echo
echo "* NetBSD is up"

# ~/in and ~/out, in the cloud user's home. A saved image still has the ones
# from the run that made it: they go first.
echo "* copying $INDIR in"
"${SSH[@]}" "su -l root -c 'rm -rf ~$VMUSER/in ~$VMUSER/out' && mkdir out"
"${SCP[@]}" "$INDIR" "$VMUSER@127.0.0.1:in"
started=yes
echo "* VM running (vm/run-in-netbsd.sh runs commands in it, vm/stop-netbsd.sh stops it)"
