#!/usr/bin/env bash
# Test that scripts/build-toolchain.sh skips a toolchain already built from the
# same inputs (a stored one), fetching nothing, and that for other inputs it
# builds: it fetches NetBSD 7.2's source sets first, and names each library
# it builds by its folder. No network: a stand-in
# curl records what it is asked for, and fails, so nothing is really built.
#
# Usage: tests/test-build-toolchain.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/proj"; cp -R "$PROJECT/scripts" "$PROJECT/SOURCES" "$T/proj/"
mkdir "$T/bin"
cat > "$T/bin/curl" <<EOF
#!/bin/sh
for a; do last="\$a"; done
echo "\$last" >> "$T/asked"
exit 1
EOF
chmod 755 "$T/bin/curl"
run() { PATH="$T/bin:$PATH" BUILD="$T/build" bash "$T/proj/scripts/build-toolchain.sh" 2>&1; }
asked() { cat "$T/asked" 2>/dev/null; }
fail=0

# A toolchain built from these inputs: it is skipped.
mkdir -p "$T/build/tools" "$T/build/destdir"
# The record the script writes after a build.
{ grep ' netbsd-7\.2/' "$T/proj/SOURCES"; cat "$T/proj/scripts/build-toolchain.sh"; } > "$T/build/.netbsd-inputs"
out="$(run)"; rc=$?
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q 'already built' && [ -z "$(asked)" ]; then
    echo "ok   (same inputs: skipped, nothing fetched)"
else echo "FAIL (same inputs): exit $rc, fetched: $(asked): $out"; fail=1; fi

# Built from other inputs: not skipped; it fetches the source sets (and here
# then fails, as the stand-in curl does).
echo "older build-toolchain.sh" >> "$T/build/.netbsd-inputs"
out="$(run)"; rc=$?
if [ $rc -ne 0 ] && ! printf '%s' "$out" | grep -q 'already built' &&
   asked | grep -q '/NetBSD-7.2/source/sets/src.tgz$'; then
    echo "ok   (other inputs: fetches the source sets to build)"
else echo "FAIL (other inputs): exit $rc, fetched: $(asked): $out"; fail=1; fi

# Sources present: it builds, and names each library by its full folder
# (xz's folder ends in a plain "lib"). Stand-ins for NetBSD's build.sh and
# nbmake do nothing; the magic files already have their edits.
rm -rf "$T/build"; mkdir -p "$T/build/usr/src" "$T/build/tools/bin"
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
    echo "ok   (sources present: names each library by its folder)"
else echo "FAIL (sources present): exit $rc: $out"; fail=1; fi

[ $fail = 0 ] && echo PASS
exit $fail
