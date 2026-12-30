#!/usr/bin/env bash
# test-smbd.sh -- test the final smbd as the AirPort needs it: a 32-bit ARM
# executable, statically linked, with no thread-local storage, built from the
# Samba version SOURCES names, and small enough for the AirPort's RAM disk.
# scripts/build.sh runs it after a build, and so does the build workflow's
# test-smbd job.
#
#   scripts/test-smbd.sh SMBD
#
# (scripts/build-samba.sh checks what needs the build tree: the link map has
# no libpthread, and the symbols show the data fault-ahead fix, the *at
# emulation and the fork repair.)
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
SMBD="${1:?usage: scripts/test-smbd.sh SMBD}"
[ -f "$SMBD" ] || { echo "error: $SMBD does not exist" >&2; exit 1; }
SAMBA="$(sed -n 's|^[0-9a-f]*  samba/samba-\(.*\)\.tar\.gz$|\1|p' "$PROJECT/SOURCES")"

python3 -I - "$SMBD" "$SAMBA" <<'EOF'
import struct, sys
path, samba = sys.argv[1], sys.argv[2]
LIMIT = 10485760   # 10 MiB, to fit the AirPort's 16 MB RAM disk
data = open(path, "rb").read()

def fail(why):
    sys.exit("error: %s %s" % (path, why))

# The ELF header: 32-bit, little-endian, an executable, for ARM.
if data[:4] != b"\x7fELF":
    fail("is not an ELF executable")
if data[4] != 1 or data[5] != 1:
    fail("is not 32-bit little-endian")
e_type, e_machine = struct.unpack_from("<HH", data, 16)
if e_type != 2 or e_machine != 40:
    fail("is not an ARM executable (type %d, machine %d)" % (e_type, e_machine))
# Statically linked: no program header asks for a dynamic loader or linking.
# No thread-local storage: the static libc's __tls_get_addr only aborts.
e_phoff, = struct.unpack_from("<I", data, 28)
e_phentsize, e_phnum = struct.unpack_from("<HH", data, 42)
for i in range(e_phnum):
    p_type, = struct.unpack_from("<I", data, e_phoff + i * e_phentsize)
    if p_type in (2, 3):   # PT_DYNAMIC, PT_INTERP
        fail("is not statically linked")
    if p_type == 7:        # PT_TLS
        fail("has thread-local storage")
# The version is stored as its own string, between NUL bytes.
if b"\0" + samba.encode() + b"\0" not in data:
    fail("does not contain Samba version %s" % samba)
if len(data) > LIMIT:
    fail("is %d bytes, over the %d that fit the AirPort's RAM disk" % (len(data), LIMIT))
print("* %s: Samba %s, 32-bit ARM, static, %d bytes: OK" % (path, samba, len(data)))
EOF
