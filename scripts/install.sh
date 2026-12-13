#!/usr/bin/env bash
# Install Samba on the AirPort: the package onto its USB disk
# (<disk>/.samba4) and the boot hook into its flash (/mnt/Flash/rc.local).
# At every boot the hook waits for Apple's diskd to list its shares, mounts
# the disk and runs <disk>/.samba4/start-samba.sh: our smbd replaces Apple's
# SMB server and serves diskd's shares, which diskd names and advertises.
# File Sharing must be on in AirPort Utility; Samba uses its share password
# (the disk password, or the device password when none is set).
#
# Run on a computer that can SSH to the AirPort as root (the base station
# password; enable SSH once with airport-acp's enable_ssh.py,
# https://github.com/sporadic-a/airport-acp; this script does not need it). One SSH
# connection is shared, so the AirPort password is asked for once.
#
# Usage: scripts/install.sh AIRPORT [SMBD]
#   AIRPORT         the AirPort's address
#   SMBD            the smbd to install (default: dist/smbd-VERSION, the one in this repo)
# It starts Samba straight away; it also starts at every boot.

set -eu

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
AIRPORT="${1:?usage: scripts/install.sh AIRPORT [SMBD]}"
SMBD="${2:-$PROJECT/dist/smbd-$(cat "$PROJECT/VERSION")}"
[ -f "$SMBD" ] || { echo "error: no smbd at $SMBD" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'ssh -O exit -o ControlPath="$WORK/ssh" "root@$AIRPORT" 2>/dev/null; rm -rf "$WORK"' EXIT
# Give up on an unreachable AirPort after 15 s, and on a connection that has
# gone silent for a minute (ssh's own timeouts: macOS has no timeout(1)).
SSH_OPTS=(-o HostKeyAlgorithms=+ssh-rsa -o ControlMaster=auto
          -o ControlPath="$WORK/ssh" -o ControlPersist=300
          -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
on_airport() { ssh "${SSH_OPTS[@]}" "root@$AIRPORT" "$@"; }
copy_to() { local dest="$1"; shift; scp -O -q "${SSH_OPTS[@]}" "$@" "root@$AIRPORT:$dest"; }

# First contact (asks for the password; later calls reuse the connection).
on_airport true || { echo "error: cannot log in to root@$AIRPORT over SSH (is SSH on? see README)" >&2; exit 1; }

# The USB disk's HFS partition: a partition (dkN) attached now (hw.disknames;
# the boot log in dmesg also lists disks unplugged since) that the kernel
# found to be HFS+.
attached="$(on_airport /sbin/sysctl -n hw.disknames)"
hfs="$(on_airport /sbin/dmesg | sed -n 's/^\(dk[0-9][0-9]*\): .*type: hfs$/\1/p' | sort -u)"
disk=""
for d in $hfs; do
    case " $attached " in *" $d "*) disk="${disk:+$disk }$d" ;; esac
done
case "$disk" in
    dk[0-9]*" "*) echo "error: more than one HFS disk ($disk); not sure which to use" >&2; exit 1 ;;
    dk[0-9]*) ;;
    *) cat >&2 <<EOT
error: no USB disk found on the AirPort.
Samba is installed onto a USB disk attached to the AirPort. Attach one
formatted as Mac OS Extended (Journaled), with a GUID partition map (Disk
Utility on a Mac can format it), then run this again.
EOT
       exit 1 ;;
esac
vol="/Volumes/$disk"
echo "* disk: /dev/$disk, mounted at $vol"
# Have diskd mount it (as Apple's file servers do); a disk mounted behind
# diskd's back makes it list no shares after its next restart.
on_airport "case \"\$(/sbin/mount)\" in *' on $vol '*) ;; *) /usr/bin/acp rpc diskd.useVolume path:s:$vol >/dev/null ;; esac; /sbin/mount" | grep -q " on $vol " ||
    { echo "error: diskd did not mount $vol (is File Sharing on in AirPort Utility?)" >&2; exit 1; }

# Stage the package here, then copy it in one go.
pkg="$WORK/.samba4"
mkdir -p "$pkg/bin" "$pkg/etc" "$pkg/private" "$pkg/logs"
cp "$SMBD" "$pkg/bin/smbd"
basename "$SMBD" > "$pkg/VERSION"     # which build is installed
cp "$PROJECT/files/smb.conf" "$PROJECT/files/smb-share.conf" "$pkg/etc/"
cp "$PROJECT/files/start-samba.sh" "$pkg/start-samba.sh"
chmod 755 "$pkg/bin/smbd" "$pkg/start-samba.sh"
# Any login name maps to root; its password is AirPort Utility's share
# password, which start-samba.sh reads on the AirPort.
printf '!root = root\nroot = *\n' > "$pkg/private/username.map"
sed "s|@DISK@|$disk|" "$PROJECT/files/rc.local" > "$WORK/rc.local"

echo "* copying the package to $vol/.samba4"
copy_to "$vol/" -r -p "$pkg"
echo "* installing the boot hook as /mnt/Flash/rc.local"
copy_to /mnt/Flash/rc.local "$WORK/rc.local"
on_airport "chmod 700 $vol/.samba4/private; rm -f $vol/.samba4/private/smbpasswd; chmod 644 /mnt/Flash/rc.local"
# Make sure the flash is written (it also holds the AirPort's settings, and
# the firmware recreates it if it was not written cleanly; as TimeCapsuleSMB:
# sync and wait), then start Samba now through the boot hook, as at boot; no
# reboot needed.
on_airport "sync; sleep 5; sync"
echo "* starting Samba"
on_airport "sh /mnt/Flash/rc.local"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    if [ -n "$(on_airport "fstat | sed -n '/smbd.*:445\$/p'")" ]; then
        # smbd is listening; now tests/device/check-shares.sh on the AirPort:
        # smbd serves exactly diskd's shares, each with its disk mounted.
        echo "* checking the shares"
        copy_to /tmp/check-shares.sh "$PROJECT/tests/device/check-shares.sh"
        if on_airport "sh /tmp/check-shares.sh" > "$WORK/check"; then
            sed 's/^/  /' "$WORK/check"
            echo "* done: Samba is running on $AIRPORT (and starts on its own at every boot)"
            exit 0
        fi
        sed 's/^/  /' "$WORK/check" >&2
        echo "error: Samba is running, but its shares are not as diskd lists them (above)" >&2
        exit 1
    fi
    sleep 5
done
echo "error: Samba did not start within a minute; the AirPort's boot log says:" >&2
on_airport "cat /tmp/airport-samba4-boot.log" >&2 || true
exit 1
