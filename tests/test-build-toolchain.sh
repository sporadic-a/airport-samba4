#!/usr/bin/env bash
# Test scripts/build-toolchain.sh with stand-ins for NetBSD's build.sh and
# nbmake, so nothing is really built: it names each library it builds by its
# folder.
#
# Usage: tests/test-build-toolchain.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/proj"; cp -R "$PROJECT/scripts" "$PROJECT/SOURCES" "$T/proj/"
run() { BUILD="$T/build" bash "$T/proj/scripts/build-toolchain.sh" 2>&1; }
fail=0

# Unpacked sources: it names each library by its full folder (xz's folder
# ends in a plain "lib"). Stand-ins for NetBSD's build.sh and nbmake do
# nothing; the magic files already have their edits.
mkdir -p "$T/build/usr/src" "$T/build/tools/bin"
for f in build.sh ../../tools/bin/nbmake-evbarm; do
    printf '#!/bin/sh\nexit 0\n' > "$T/build/usr/src/$f"; chmod 755 "$T/build/usr/src/$f"
done
M="$T/build/usr/src/external/bsd/file/dist/magic/magdir"; mkdir -p "$M"
printf '0\tsearch/4096\tBEGIN{\n' > "$M/commands"
printf '0\tsearch/4096\tdef \n' > "$M/python"
printf '0\tsearch/8192\t[Version]\n' > "$M/windows"
out="$(run)"; rc=$?
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q "^\* NetBSD 7.2's external/public-domain/xz/lib (" &&
   printf '%s' "$out" | grep -q "^\* NetBSD 7.2's lib/libc ("; then
    echo "ok   (names each library by its folder)"
else echo "FAIL (library names): exit $rc: $out"; fail=1; fi

[ $fail = 0 ] && echo PASS
exit $fail
