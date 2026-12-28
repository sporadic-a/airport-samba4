#!/usr/bin/env bash
#
# netbsd-vm.sh -- run the NetBSD 10 build-host VM with QEMU, on macOS or Linux.
#
# The VM runs NetBSD 10.2 (as TimeCapsuleSMB's build host does); inside it the
# build cross-compiles NetBSD 7.2's toolchain and then smbd for the AirPort.
# The VM's CPU type does not change the result, so it defaults to the
# workstation's own (aarch64 on Apple Silicon or ARM Linux, x86_64 on PCs)
# with hardware acceleration: HVF on macOS, KVM on Linux (else emulation).
#
# Everything runs in this terminal (serial console); there is no window.
#
# Usage:
#   vm/netbsd-vm.sh install   # first time: fetch the installer, run sysinst here
#   vm/netbsd-vm.sh run       # boot the installed VM in the background
#   vm/netbsd-vm.sh console   # boot in the foreground with its console here
#   vm/netbsd-vm.sh ssh       # log in (root@localhost, port 2222)
#   vm/netbsd-vm.sh status    # is the background VM running?
#   vm/netbsd-vm.sh stop      # stop the background VM
#
# Settings (environment): CPUS=4 MEM_MB=4096 DISK_GB=40 VMDIR=~/netbsd10-vm
#   ARCH=aarch64|x86_64  default: the workstation's own
#   SSH_PORT=2222        the VM's ssh, forwarded to localhost
#   NET=vmnet            macOS only: put the VM on macOS's shared network
#                        (own 192.168.x address, needs sudo) instead
#
# Needs QEMU: installed with Homebrew on macOS if missing; on Linux install it
# from your distribution (Debian/Ubuntu: qemu-system-arm qemu-efi-aarch64
# qemu-utils, or qemu-system-x86 qemu-utils on PCs).

set -euo pipefail

VER="${VER:-10.2}"
VMDIR="${VMDIR:-$HOME/netbsd10-vm}"
DISK_GB="${DISK_GB:-40}"
CPUS="${CPUS:-4}"
MEM_MB="${MEM_MB:-4096}"
SSH_PORT="${SSH_PORT:-2222}"
NET="${NET:-user}"
OS="$(uname -s)"

case "$(uname -m)" in arm64|aarch64) HOST_ARCH=aarch64 ;; *) HOST_ARCH=x86_64 ;; esac
ARCH="${ARCH:-$HOST_ARCH}"

DISK="$VMDIR/netbsd10-${ARCH}.qcow2"
PIDFILE="$VMDIR/netbsd10-${ARCH}.pid"
CONLOG="$VMDIR/console.log"
BASE_URL="https://cdn.netbsd.org/pub/NetBSD/NetBSD-${VER}/images"

case "$ARCH" in
    aarch64)
        QEMU=qemu-system-aarch64
        MEDIA_GZ="NetBSD-${VER}-evbarm-aarch64-install.img.gz"   # its .iso does not UEFI-boot
        MEDIA="$VMDIR/installer-aarch64.img"
        FW_CODE="$VMDIR/edk2-aarch64-code.fd"
        FW_VARS="$VMDIR/edk2-aarch64-vars.fd"
        ;;
    x86_64)
        QEMU=qemu-system-x86_64
        MEDIA_NAME="NetBSD-${VER}-amd64.iso"
        MEDIA="$VMDIR/$MEDIA_NAME"
        ;;
    *) echo "error: ARCH must be aarch64 or x86_64" >&2; exit 2 ;;
esac

# Hardware acceleration only for the workstation's own CPU type.
accel() {
    if [ "$ARCH" != "$HOST_ARCH" ]; then echo "tcg,thread=multi"
    elif [ "$OS" = Darwin ]; then echo hvf
    elif [ -w /dev/kvm ]; then echo kvm
    else echo "tcg,thread=multi"; fi
}

SUDO=""
if [ "$NET" = vmnet ]; then
    [ "$OS" = Darwin ] || { echo "error: NET=vmnet is macOS only" >&2; exit 2; }
    SUDO=sudo   # QEMU needs root for macOS's vmnet
fi

need_qemu() {
    if command -v "$QEMU" >/dev/null 2>&1 && command -v qemu-img >/dev/null 2>&1; then return; fi
    if [ "$OS" = Darwin ]; then
        command -v brew >/dev/null 2>&1 || { echo "error: install Homebrew (https://brew.sh) or QEMU" >&2; exit 1; }
        echo "* installing QEMU with Homebrew"
        brew install qemu
    else
        echo "error: $QEMU and qemu-img are needed; install QEMU from your distribution" >&2
        echo "       (Debian/Ubuntu: sudo apt install qemu-system-arm qemu-efi-aarch64 qemu-utils" >&2
        echo "        or qemu-system-x86 qemu-utils on a PC)" >&2
        exit 1
    fi
}

# aarch64 boots through UEFI firmware, which ships with QEMU or the distribution.
prepare_firmware() {
    [ "$ARCH" = aarch64 ] || return 0
    if [ ! -f "$FW_CODE" ]; then
        local f found=""
        for f in "$( [ "$OS" = Darwin ] && brew --prefix qemu 2>/dev/null )/share/qemu/edk2-aarch64-code.fd" \
                 /usr/share/qemu/edk2-aarch64-code.fd /usr/share/AAVMF/AAVMF_CODE.fd \
                 /usr/share/qemu-efi-aarch64/QEMU_EFI.fd /usr/share/edk2/aarch64/QEMU_EFI.fd; do
            [ -f "$f" ] && { found="$f"; break; }
        done
        [ -n "$found" ] || { echo "error: no aarch64 UEFI firmware found (Debian/Ubuntu: qemu-efi-aarch64)" >&2; exit 1; }
        cp "$found" "$FW_CODE"
        # pflash images must be 64 MiB; some distributions ship a smaller QEMU_EFI.fd.
        if [ "$(wc -c < "$FW_CODE")" -lt 67108864 ]; then
            dd if=/dev/zero of="$FW_CODE" bs=1 count=0 seek=67108864 2>/dev/null
        fi
    fi
    [ -f "$FW_VARS" ] || dd if=/dev/zero of="$FW_VARS" bs=1048576 count=64 2>/dev/null
}

# QARGS: what every boot shares. $1: "term" (console here) or "bg" (background).
QARGS=()
base_args() {
    QARGS=( -smp "$CPUS" -m "$MEM_MB" -device virtio-rng-pci )
    if [ "$NET" = vmnet ]; then
        QARGS+=( -netdev "vmnet-shared,id=n0" )
    else
        QARGS+=( -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22" )
    fi
    QARGS+=( -device virtio-net-pci,netdev=n0 )
    local acc cpu=cortex-a72
    acc="$(accel)"
    case "$acc" in hvf|kvm) cpu=host ;; esac
    if [ "$ARCH" = aarch64 ]; then
        QARGS+=( -machine virt -accel "$acc" -cpu "$cpu"
                 -drive "if=pflash,format=raw,readonly=on,file=$FW_CODE"
                 -drive "if=pflash,format=raw,file=$FW_VARS" )
    else
        QARGS+=( -machine q35 -accel "$acc" )
    fi
    case "$1" in
        term) QARGS+=( -nographic ) ;;
        bg)   QARGS+=( -display none -serial "file:$CONLOG" -pidfile "$PIDFILE" -daemonize ) ;;
    esac
}

# The installed system's disk, first in the boot order (no PXE or UEFI shell).
BOOTDISK=()
boot_disk_args() {
    if [ "$ARCH" = aarch64 ]; then
        BOOTDISK=( -drive "if=none,id=hd0,file=$DISK,format=qcow2" -device virtio-blk-pci,drive=hd0,bootindex=0 )
    else
        BOOTDISK=( -drive "file=$DISK,if=virtio,format=qcow2" -boot c )
    fi
}

fetch() {  # fetch URL DEST
    [ -f "$2" ] && { echo "* have $(basename "$2")"; return; }
    echo "* downloading $(basename "$2")"
    curl -fL -C - --connect-timeout 30 --speed-limit 1024 --speed-time 60 -o "$2.part" "$1" && mv "$2.part" "$2"
}

cmd_install() {
    need_qemu; mkdir -p "$VMDIR"; prepare_firmware
    [ -f "$DISK" ] || qemu-img create -f qcow2 "$DISK" "${DISK_GB}G"
    local -a media
    if [ "$ARCH" = aarch64 ]; then
        fetch "$BASE_URL/$MEDIA_GZ" "$VMDIR/$MEDIA_GZ"
        [ -f "$MEDIA" ] || { echo "* decompressing the installer"; gzip -dc "$VMDIR/$MEDIA_GZ" > "$MEDIA"; }
        # The installer image boots first and must be writable (its root is live).
        media=( -drive "if=none,id=inst,file=$MEDIA,format=raw" -device virtio-blk-pci,drive=inst,bootindex=0
                -drive "if=none,id=hd0,file=$DISK,format=qcow2" -device virtio-blk-pci,drive=hd0,bootindex=1 )
    else
        fetch "$BASE_URL/$MEDIA_NAME" "$MEDIA"
        media=( -cdrom "$MEDIA" -drive "file=$DISK,if=virtio,format=qcow2" -boot d )
    fi
    cat <<EOT
* Starting NetBSD's installer (sysinst) in this terminal. See README.md
  ("Building", step 2) for the answers. Quit QEMU with Ctrl-a x when done.
EOT
    base_args term
    exec $SUDO "$QEMU" "${QARGS[@]}" "${media[@]}"
}

cmd_run() {
    need_qemu; prepare_firmware
    base_args bg; boot_disk_args
    $SUDO "$QEMU" "${QARGS[@]}" "${BOOTDISK[@]}"
    if [ "$NET" = vmnet ]; then
        echo "* VM booting on macOS's shared network; find its address with 'console' (ifconfig)."
    else
        echo "* VM booting; in a minute: ssh -p $SSH_PORT root@localhost  (or: vm/netbsd-vm.sh ssh)"
    fi
}

cmd_console() {
    need_qemu; prepare_firmware
    base_args term; boot_disk_args
    echo "* Console here. Quit QEMU with Ctrl-a x."
    exec $SUDO "$QEMU" "${QARGS[@]}" "${BOOTDISK[@]}"
}

cmd_ssh()  { exec ssh -p "$SSH_PORT" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 root@localhost; }
# A VM started as root (NET=vmnet) has a PID file only root can read.
vm_pid() { if [ -O "$PIDFILE" ]; then cat "$PIDFILE"; else sudo cat "$PIDFILE"; fi; }
cmd_status() {
    [ -f "$PIDFILE" ] || { echo "* not running"; return; }
    pid="$(vm_pid)"
    if ps -p "$pid" >/dev/null 2>&1; then echo "* running (pid $pid)"
    else echo "* not running (stale $PIDFILE)"; fi
}
cmd_stop() {
    [ -f "$PIDFILE" ] || { echo "* no background VM"; return; }
    if [ -O "$PIDFILE" ]; then kill "$(vm_pid)"; else sudo kill "$(vm_pid)"; fi
    rm -f "$PIDFILE" && echo "* stopped"
}

case "${1:-}" in
    install) cmd_install ;;
    run)     cmd_run ;;
    console) cmd_console ;;
    ssh)     cmd_ssh ;;
    status)  cmd_status ;;
    stop)    cmd_stop ;;
    *) sed -n '2,/^$/p' "$0"; exit 1 ;;
esac
