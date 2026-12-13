#!/bin/sh
# Run on the AirPort after a reboot (or after install). Passes when the boot
# hook is installed, the USB disk is mounted with the package on it, and
# smbd (not Apple's wcifsfs) serves port 445 from its RAM filesystem.
# Uses only the AirPort's commands (no grep, head, tr).
fail=0
no() { echo "FAIL: $*"; fail=1; }
[ -f /mnt/Flash/rc.local ] || no "/mnt/Flash/rc.local missing"
disk=""
for m in $(/sbin/mount | sed -n 's|.* on \(/Volumes/[^ ]*\) type hfs.*|\1|p'); do disk=$m; done
[ -n "$disk" ] || no "no HFS disk mounted under /Volumes"
[ -n "$disk" ] && { [ -x "$disk/.samba4/bin/smbd" ] || no "$disk/.samba4/bin/smbd missing"; }
smbd=no; apple=no
for p in $(fstat | sed -n 's/^[^ ]* *\([^ ]*\) .*:445$/\1/p'); do
    case "$p" in smbd) smbd=yes ;; wcifsfs) apple=yes ;; esac
done
[ "$smbd" = yes ] || no "smbd is not listening on 445"
[ "$apple" = no ] || no "Apple's wcifsfs is listening on 445"
[ -x /mnt/Samba/smbd ] || no "/mnt/Samba/smbd missing"
echo "disk: ${disk:-none}"
[ $fail = 0 ] && echo PASS
exit $fail
