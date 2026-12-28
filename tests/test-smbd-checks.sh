#!/usr/bin/env bash
# Test scripts/test-smbd.sh: the released smbd passes; a file that is not a
# 32-bit ARM executable fails; an smbd for another Samba version than SOURCES
# names fails; an smbd over the 10 MiB that fit the AirPort's RAM disk fails;
# an smbd with thread-local storage, or one that is dynamically linked, fails
# (each made from the released one by changing one program header's type).
#
# Usage: tests/test-smbd-checks.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
GOOD="$(ls "$PROJECT"/dist/smbd-* | head -n 1)"
check() { bash "$PROJECT/scripts/test-smbd.sh" "$1" > "$T/log" 2>&1; }
fail=0

if check "$GOOD"; then echo "ok   (the released smbd passes)"
else echo "FAIL (the released smbd)"; cat "$T/log"; fail=1; fi

echo "not a program" > "$T/text"
if ! check "$T/text"; then echo "ok   (not an ARM executable: fails)"
else echo "FAIL (not an ARM executable passed)"; fail=1; fi

# The same smbd, checked against a copy of the repo naming another version.
mkdir "$T/proj"; cp -R "$PROJECT/scripts" "$T/proj/"
sed 's|samba/samba-[0-9.]*\.tar\.gz|samba/samba-9.9.9.tar.gz|' "$PROJECT/SOURCES" > "$T/proj/SOURCES"
if ! bash "$T/proj/scripts/test-smbd.sh" "$GOOD" > "$T/log" 2>&1; then echo "ok   (another Samba version: fails)"
else echo "FAIL (another Samba version passed)"; fail=1; fi

# The released smbd padded past 10 MiB: still a valid ARM executable of the
# right version, so only the size check can fail it.
cp "$GOOD" "$T/big"
head -c $(( 10485760 - $(wc -c < "$GOOD") + 1 )) /dev/zero >> "$T/big"
if ! check "$T/big" && grep -q "over the 10485760" "$T/log"; then echo "ok   (over 10 MiB: fails)"
else echo "FAIL (over 10 MiB)"; cat "$T/log"; fail=1; fi

# with_header TYPE FILE: the released smbd with its last program header's
# type changed to TYPE (7: thread-local storage; 3: a dynamic loader).
with_header() {
    python3 -I - "$GOOD" "$1" "$2" <<'PY'
import struct, sys
good, ptype, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
d = bytearray(open(good, "rb").read())
phoff, = struct.unpack_from("<I", d, 28)
phentsize, phnum = struct.unpack_from("<HH", d, 42)
struct.pack_into("<I", d, phoff + (phnum - 1) * phentsize, ptype)
open(out, "wb").write(d)
PY
}
with_header 7 "$T/tls"
if ! check "$T/tls" && grep -q "thread-local storage" "$T/log"; then echo "ok   (thread-local storage: fails)"
else echo "FAIL (thread-local storage)"; cat "$T/log"; fail=1; fi
with_header 3 "$T/dynamic"
if ! check "$T/dynamic" && grep -q "not statically linked" "$T/log"; then echo "ok   (dynamically linked: fails)"
else echo "FAIL (dynamically linked)"; cat "$T/log"; fail=1; fi

[ $fail = 0 ] && echo PASS
exit $fail
