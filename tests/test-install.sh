#!/usr/bin/env bash
# Test scripts/install.sh's checks against a fake AirPort: ssh and scp are
# stubbed, so no device is needed. Runs on macOS and Linux.
#   - no USB disk: stops with a message about attaching one (Mac OS Extended);
#   - a disk diskd will not mount (File Sharing off): stops, says so;
#   - a mounted disk: completes, syncs the flash, starts Samba through the
#     boot hook (/mnt/Flash/rc.local), with no reboot, and runs the
#     check-shares check;
#   - the same, but the check fails: install.sh fails and shows why.
# Usage: tests/test-install.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/copied"
# A copy of this repo whose VERSION names the smbd in its dist/.
mkdir -p "$T/proj/dist"; cp -R "$PROJECT/scripts" "$PROJECT/files" "$PROJECT/tests" "$T/proj/"
echo 9.9.9-7 > "$T/proj/VERSION"; : > "$T/proj/dist/smbd-9.9.9-7"

# Fake AirPort: answers install.sh's ssh commands from $T/dmesg and $T/mount.
cat > "$T/bin/ssh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/log"         # every command, for the checks
case "$*" in                             # all arguments: options, host, command
    *" -O exit "*) exit 0 ;;
    *" true") exit 0 ;;
    *dmesg*) cat "$FAKE/dmesg" ;;
    *fstat*) echo "root     smbd   100   26* internet stream tcp *:445" ;;
    *check-shares*) if [ -f "$FAKE/shares-fail" ]; then echo "FAIL: /Volumes/dk1 (USB) is not mounted"; exit 1
                    else echo PASS; fi ;;
    *sysctl*) cat "$FAKE/disknames" ;;
    *mount*) cat "$FAKE/mount" ;;
    *) exit 0 ;;
esac
STUB
cat > "$T/bin/scp" <<'STUB'
#!/bin/sh
# Keep a copy of each directory sent (the package), for the checks.
for a; do [ -d "$a" ] && cp -R "$a" "$FAKE/copied/"; done
exit 0
STUB
chmod 755 "$T/bin/ssh" "$T/bin/scp"
export FAKE="$T"

run() { PATH="$T/bin:$PATH" bash "$T/proj/scripts/install.sh" fake-airport 2>&1; }
fail=0
expect() {  # expect NAME PATTERN: install.sh fails and its output matches PATTERN
    out="$(run)"; rc=$?
    if [ $rc -eq 0 ] || ! printf '%s' "$out" | tr '\n' ' ' | grep -qi "$2"; then
        echo "FAIL ($1): exit $rc, output:"; printf '%s\n' "$out" | sed 's/^/    /'; fail=1
    else
        echo "ok   ($1)"
    fi
}

# 1. No USB disk at all.
printf 'md0a\n' > "$T/disknames"
printf 'sd0 at scsibus0 target 0 lun 0: <Generic>\n' > "$T/dmesg"   # only the boot log
: > "$T/mount"
expect "no USB disk" "USB disk.*Mac OS Extended"

# 2. An HFS disk, but diskd does not mount it (File Sharing off).
printf 'md0 flash0 sd0 dk0 dk1\n' > "$T/disknames"
printf 'dk1 at sd0: x\ndk1: 7315376 blocks at 409640, type: hfs\n' > "$T/dmesg"
: > "$T/mount"
expect "File Sharing off" "File Sharing"

# 3. A disk diskd has mounted: the install completes, syncs, starts Samba.
printf ' on /Volumes/dk1 type hfs\n' > "$T/mount"
: > "$T/log"
out="$(run)"; rc=$?
last="$(grep -v -- '-O exit' "$T/log" | tail -n 1)"   # not the connection cleanup
if [ $rc -eq 0 ] && grep -q 'sync' "$T/log" && grep -q 'sh /mnt/Flash/rc.local' "$T/log" &&
   grep -q 'check-shares' "$T/log" && ! grep -q 'acRB' "$T/log" &&
   [ "$(cat "$T/copied/.samba4/VERSION" 2>/dev/null)" = smbd-9.9.9-7 ] &&
   [ ! -d "$T/copied/.samba4/logs" ]; then   # smbd logging is off unless logs/ exists
    echo "ok   (install starts Samba)"
else
    echo "FAIL (install starts Samba): exit $rc; last command: $last"
    printf '%s\n' "$out" | sed 's/^/    /'; fail=1
fi

# 4. The same, but the share check fails after the start.
touch "$T/shares-fail"
expect "share check fails" "not mounted"

[ $fail = 0 ] && echo PASS
exit $fail
