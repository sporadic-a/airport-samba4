#!/bin/sh
# mount-scratch-disk.sh DIR -- inside NetBSD, as root: make the VM's empty
# second disk (vm/start-netbsd.sh --scratch) a fresh file system, mounted
# on DIR. Work done there (the toolchain build's source and object files)
# never touches the root disk, so a disk image saved from the root disk
# (vm/stop-netbsd.sh --save-disk) holds only what was installed on it.
set -eu
DIR="${1:?usage: mount-scratch-disk.sh DIR}"

# The root disk: the root device itself (ld0 on amd64), or the disk under its
# partition (dk1 at ld4 on aarch64).
root="$(sysctl -n kern.root_device)"
case "$root" in
dk*) rootdisk="$(dkctl "$root" getwedgeinfo | sed -n 's/^[^ ]* at \([a-z]*[0-9]*\):.*/\1/p')" ;;
*)   rootdisk="$root" ;;
esac

# The scratch disk: the other virtual disk.
scratch=""
for d in $(sysctl -n hw.disknames); do
    case "$d" in ld*) [ "$d" = "$rootdisk" ] || scratch="$d" ;; esac
done
[ -n "$scratch" ] || { echo "error: no scratch disk (root is on $rootdisk)" >&2; exit 1; }

# One partition, labelled "scratch", with a new file system on it.
gpt create "$scratch" >/dev/null
gpt add -l scratch -t ffs "$scratch" >/dev/null
dkctl "$scratch" makewedges >/dev/null 2>&1 || true
wedge="$(dkctl "$scratch" listwedges | sed -n 's/^\(dk[0-9]*\): scratch,.*/\1/p')"
[ -n "$wedge" ] || { echo "error: no partition on scratch disk $scratch" >&2; exit 1; }
newfs -O 2 "/dev/r$wedge" >/dev/null
mkdir -p "$DIR"
mount -o async "/dev/$wedge" "$DIR"
echo "* scratch disk $scratch ($wedge) mounted on $DIR"
