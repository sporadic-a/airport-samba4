#!/usr/bin/env bash
#
# run-vm-job.sh -- run one job in a throwaway NetBSD VM: boot a fresh copy of
# an image, run a script in it as root, unattended, bring back what it wrote,
# and (--save-disk) keep the VM's disk as a new image. Both of the build's
# VMs are one run of this (scripts/prepare-build-image.sh, scripts/build.sh).
# Runs on macOS and Linux. The image is for this machine's CPU, so it runs
# with hardware acceleration: arm64.img on aarch64 (Apple Silicon), the
# amd64 live image on x86_64.
#
#   vm/run-vm-job.sh [--scratch GB] [--save-disk FILE] IMAGE INDIR OUTDIR
#
# IMAGE is NetBSD's own arm64.img or NetBSD-<ver>-amd64-live.img, unpacked
# and unchanged, or a build image saved with --save-disk (*.qcow2). It is
# booted through a copy-on-write overlay, so it never changes. INDIR must
# hold run.sh; it runs as root with a copy of INDIR as its working directory,
# and what it writes to $OUT comes back to OUTDIR. Exits with run.sh's status.
#
#   --scratch GB      a second, empty disk of GB gigabytes, thrown away after
#                     the run (scripts/mount-scratch-disk.sh mounts it)
#   --save-disk FILE  if run.sh succeeds, save the VM's root disk, compressed,
#                     as FILE (a qcow2 image that can be IMAGE next time)
#
# How, with no change to the image and no console scripting:
#   - QEMU tells the VM it is a cloud machine (Amazon EC2 on amd64, Oracle
#     Cloud on aarch64: what each image's /etc/rc.conf looks for), so the
#     image's own /etc/rc.d/ec2_init creates its cloud user (ec2-user, opc)
#     and installs the SSH key it fetches from the metadata address
#     169.254.169.254, which QEMU forwards to a few-line responder here
#     (vm/cloud-metadata.py);
#   - the disk is made larger, so the image's own resize_root grows the root
#     file system on first boot and reboots once: that is the build space;
#   - scp copies INDIR in; one SSH call, as the cloud user, becomes root with
#     su (the image's root has no password) and runs run.sh; scp copies $OUT
#     back; the VM powers off.
#
# Settings (environment): CPUS (default: all) MEM_MB=4096 DISK_GB=40
#   SSH_PORT=2223 BOOT_TIMEOUT=1800 (seconds to wait for SSH)
#   ARCH=aarch64|x86_64 (default: this machine's; must match IMAGE)
#   ACCEL=kvm|hvf|tcg (default: hvf on macOS, kvm if /dev/kvm is usable,
#   else tcg; tcg whenever ARCH is not this machine's)

set -euo pipefail

USAGE="usage: vm/run-vm-job.sh [--scratch GB] [--save-disk FILE] IMAGE INDIR OUTDIR"
SCRATCH_GB=""
SAVE_DISK=""
while [ $# -gt 0 ]; do
    case "$1" in
        --scratch)   SCRATCH_GB="${2:?$USAGE}"; shift 2 ;;
        --save-disk) SAVE_DISK="${2:?$USAGE}"; shift 2 ;;
        -*)          echo "$USAGE" >&2; exit 2 ;;
        *)           break ;;
    esac
done
IMAGE="${1:?$USAGE}"
INDIR="${2:?$USAGE}"
OUTDIR="${3:?$USAGE}"
[ -f "$IMAGE" ] || { echo "error: no image at $IMAGE" >&2; exit 2; }
[ -f "$INDIR/run.sh" ] || { echo "error: no $INDIR/run.sh" >&2; exit 2; }
case "$(uname -m)" in arm64|aarch64) HOST_ARCH=aarch64 ;; *) HOST_ARCH=x86_64 ;; esac
ARCH="${ARCH:-$HOST_ARCH}"
case "$ARCH" in
    aarch64) QEMU=qemu-system-aarch64 VMUSER=opc ;;
    x86_64)  QEMU=qemu-system-x86_64  VMUSER=ec2-user ;;
    *) echo "error: ARCH must be aarch64 or x86_64" >&2; exit 2 ;;
esac
for c in "$QEMU" qemu-img ssh scp ssh-keygen python3; do
    command -v "$c" >/dev/null 2>&1 || { echo "error: $c is needed" >&2; exit 2; }
done

HERE="$(cd "$(dirname "$0")" && pwd)"
CPUS="${CPUS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}"
MEM_MB="${MEM_MB:-4096}"
DISK_GB="${DISK_GB:-40}"
SSH_PORT="${SSH_PORT:-2223}"
BOOT_TIMEOUT="${BOOT_TIMEOUT:-1800}"
if [ -z "${ACCEL:-}" ]; then
    if [ "$ARCH" != "$HOST_ARCH" ]; then ACCEL=tcg
    elif [ "$(uname -s)" = Darwin ]; then ACCEL=hvf
    elif [ -w /dev/kvm ]; then ACCEL=kvm
    else ACCEL=tcg; fi
fi

W="$(mktemp -d)"
pid=""          # QEMU
console=""      # the tail showing NetBSD's console while it boots
# Each step runs even if one before it fails (a process may already be gone).
cleanup() {
    if [ -n "$console" ]; then kill "$console" 2>/dev/null || true; fi
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; fi
    rm -rf "$W"
}
trap cleanup EXIT

# The key ec2_init installs, and the disks.
ssh-keygen -q -t ed25519 -N '' -f "$W/key"
case "$IMAGE" in *.qcow2) image_format=qcow2 ;; *) image_format=raw ;; esac
qemu-img create -q -f qcow2 -b "$(cd "$(dirname "$IMAGE")" && pwd)/$(basename "$IMAGE")" \
    -F "$image_format" "$W/root.qcow2" "${DISK_GB}G"
DISKS=( -drive if=none,id=d0,file="$W/root.qcow2",format=qcow2 -device virtio-blk-pci,drive=d0,bootindex=0 )
if [ -n "$SCRATCH_GB" ]; then
    qemu-img create -q -f qcow2 "$W/scratch.qcow2" "${SCRATCH_GB}G"
    DISKS+=( -drive if=none,id=d1,file="$W/scratch.qcow2",format=qcow2 -device virtio-blk-pci,drive=d1 )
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
    cp "$fw" "$W/fw-code.fd"
    # pflash images must be 64 MiB; some distributions ship a smaller one.
    if [ "$(wc -c < "$W/fw-code.fd")" -lt 67108864 ]; then
        dd if=/dev/zero of="$W/fw-code.fd" bs=1 count=0 seek=67108864 2>/dev/null
    fi
    dd if=/dev/zero of="$W/fw-vars.fd" bs=1048576 count=64 2>/dev/null
    case "$ACCEL" in hvf|kvm) cpu=host ;; *) cpu=cortex-a72 ;; esac
    MACHINE=( -machine virt -cpu "$cpu"
              -drive "if=pflash,format=raw,readonly=on,file=$W/fw-code.fd"
              -drive "if=pflash,format=raw,file=$W/fw-vars.fd"
              -smbios type=3,asset=OracleCloud.com )
else
    MACHINE=( -machine q35 -smbios type=1,manufacturer="Amazon EC2",product=netbsd-run )
fi

echo "* booting NetBSD (accel $ACCEL; console log: $W/console.log)"
"$QEMU" "${MACHINE[@]}" -accel "$ACCEL" -smp "$CPUS" -m "$MEM_MB" \
    "${DISKS[@]}" \
    -netdev "user,id=n0,net=169.254.169.0/24,ipv6=off,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22,guestfwd=tcp:169.254.169.254:80-cmd:python3 $HERE/cloud-metadata.py $W/key.pub" \
    -device virtio-net-pci,netdev=n0 \
    -display none -serial "file:$W/console.log" \
    -pidfile "$W/qemu.pid" -daemonize
pid="$(cat "$W/qemu.pid")"

OPTS=(-i "$W/key" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
      -o LogLevel=ERROR -o ConnectTimeout=5 -o ServerAliveInterval=30)
SSH=(ssh "${OPTS[@]}" -p "$SSH_PORT" "$VMUSER@127.0.0.1")
SCP=(scp "${OPTS[@]}" -P "$SSH_PORT" -rpq)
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
show_console "$W/console.log" &
console=$!
waited=0
until "${SSH[@]}" true 2>/dev/null; do
    kill -0 "$pid" 2>/dev/null || { echo "error: QEMU exited"; exit 1; }
    [ "$waited" -lt "$BOOT_TIMEOUT" ] || { echo "error: no SSH after ${BOOT_TIMEOUT}s"; exit 1; }
    sleep 10; waited=$((waited + 10))
done
# (wait reports the follower it stopped as an error; that is expected.)
kill "$console" 2>/dev/null; wait "$console" 2>/dev/null || true; console=""
echo
echo "* NetBSD is up"

# In the VM, INDIR is ~/in and $OUT is ~/out, in the cloud user's home. A
# saved image (--save-disk) still has the ones from the run that made it:
# they go first.
echo "* copying $INDIR in"
"${SSH[@]}" "su -l root -c 'rm -rf ~$VMUSER/in ~$VMUSER/out'"
"${SCP[@]}" "$INDIR" "$VMUSER@127.0.0.1:in"

echo "* running run.sh in the VM"
rc=0
"${SSH[@]}" "mkdir out && su -l root -c 'cd ~$VMUSER/in && OUT=~$VMUSER/out sh ./run.sh; rc=\$?; chown -R $VMUSER ~$VMUSER/out; exit \$rc'" || rc=$?

echo "* copying the results back to $OUTDIR"
"${SCP[@]}" "$VMUSER@127.0.0.1:out" "$W/out" ||
    { echo "error: no results came back"; tail -n 40 "$W/console.log"; exit 1; }
mkdir -p "$OUTDIR"
cp -Rp "$W/out/." "$OUTDIR/"

"${SSH[@]}" "su -l root -c '/sbin/shutdown -p now'" >/dev/null 2>&1 || true
while kill -0 "$pid" 2>/dev/null; do sleep 2; done
pid=""
echo "* run.sh exited $rc"

# The root disk, with what run.sh installed, saved as a new image: only the
# blocks in use, compressed, its own file (not an overlay on IMAGE).
if [ -n "$SAVE_DISK" ] && [ "$rc" = 0 ]; then
    echo "* saving the VM's disk as $SAVE_DISK"
    mkdir -p "$(dirname "$SAVE_DISK")"
    qemu-img convert -c -O qcow2 "$W/root.qcow2" "$SAVE_DISK.part"
    mv "$SAVE_DISK.part" "$SAVE_DISK"
    echo "* saved $(du -h "$SAVE_DISK" | cut -f1)"
fi
exit "$rc"
