#!/usr/bin/env bash
# Test scripts/build.sh and scripts/prepare-build-image.sh without a VM: in a
# copy of the repo, stand-ins replace the image download, the VM (start,
# run and stop a "VM" whose disk is a folder here, saved as a tar of it) and
# the two scripts that run inside NetBSD.
#
#   - a first build makes the build image (VM 1, every stage in order, given
#     the source archives already downloaded here), then builds in it (VM 2);
#   - "key" names the image; it changes with the packages, not with the
#     Samba build script;
#   - a second build boots the image it made, and VM 1 does not run again;
#   - the built smbd is tested (scripts/test-smbd.sh);
#   - a failed build clears an earlier smbd and says so;
#   - a failed VM 1 stores no image and says so.
#
# Usage: tests/test-build.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export T
mkdir "$T/proj"
cp -R "$PROJECT/scripts" "$PROJECT/vm" "$PROJECT/patches" "$PROJECT/SOURCES" "$T/proj/"

cat > "$T/proj/vm/fetch-image.sh" <<'EOF'
[ "${1:-}" = name ] && { echo official.img; exit; }
touch "$T/official.img"; echo "$T/official.img"
EOF
# The VM: start, run and stop a "VM" whose disk is a folder here; a saved
# disk is a tar of that folder.
cat > "$T/proj/vm/start-netbsd.sh" <<'EOF'
[ "$1" = --scratch ] && shift 2
image="$1" in="$2"
echo "$(basename "$image")" >> "$T/booted"
rm -rf "$T/vmhome"; mkdir "$T/vmhome"
case "$image" in *.qcow2) tar -xf "$image" -C "$T/vmhome" ;; esac
rm -rf "$T/vmhome/in" "$T/vmhome/out"; cp -R "$in" "$T/vmhome/in"; mkdir "$T/vmhome/out"
touch "$T/vm-running"
EOF
cat > "$T/proj/vm/run-in-netbsd.sh" <<'EOF'
[ -f "$T/vm-running" ] || exit 2
cd "$T/vmhome/in" && OUT="$T/vmhome/out" HOME="$T/vmhome" sh -c "$*"
EOF
cat > "$T/proj/vm/copy-into-netbsd.sh" <<'EOF'
[ -f "$T/vm-running" ] || exit 2
mkdir -p "$T/vmhome/in/$2" && cp -R "$1" "$T/vmhome/in/$2/"
EOF
cat > "$T/proj/vm/stop-netbsd.sh" <<'EOF'
save=""; [ "$1" = --save-disk ] && { save="$2"; shift 2; }
[ -f "$T/vm-running" ] || { [ -z "$save" ]; exit; }
mkdir -p "$1"; cp -R "$T/vmhome/out/." "$1/"
if [ -n "$save" ]; then mkdir -p "$(dirname "$save")"; tar -cf "$save" -C "$T/vmhome" .; fi
rm -f "$T/vm-running"
EOF
# VM 1, inside NetBSD: note each stage; the toolchain stage installs a
# "toolchain", or fails.
cat > "$T/proj/scripts/prepare-in-netbsd.sh" <<'EOF'
B="$HOME/airport-samba4-build"; mkdir -p "$B/logs"
echo "$1" >> "$B/logs/stages"
rc=0
if [ "$1" = toolchain ]; then
    if [ -f downloads/netbsd-7.2/src.tgz ] && [ -f downloads/deps/gmp.tar.xz ]; then echo yes > "$B/logs/archives-given"; fi
    if [ "${FAIL_PREPARE:-}" = 1 ]; then rc=1; else mkdir -p "$B/tools"; fi
fi
cp -R "$B/logs" "$OUT/"
exit $rc
EOF
# VM 2, inside NetBSD: note whether the image had the toolchain; build or fail.
cat > "$T/proj/scripts/build-in-netbsd.sh" <<'EOF'
B="$HOME/airport-samba4-build"; mkdir -p "$B/logs"
rc=0
if [ "$1" = samba ]; then
    if [ -d "$B/tools" ]; then echo yes > "$B/logs/given"; else echo no > "$B/logs/given"; fi
    if [ "${FAIL:-}" = 1 ]; then rc=1; else echo smbd > "$OUT/smbd"; fi
fi
cp -R "$B/logs" "$OUT/"
exit $rc
EOF
# The test of the result: notes what it tested (it has its own test,
# tests/test-smbd-checks.sh).
cat > "$T/proj/scripts/test-smbd.sh" <<'EOF'
echo "$1" >> "$T/tested"
EOF
# Archives already downloaded here (git ignores downloads/).
mkdir -p "$T/proj/downloads/netbsd-7.2" "$T/proj/downloads/deps"
touch "$T/proj/downloads/netbsd-7.2/src.tgz" "$T/proj/downloads/deps/gmp.tar.xz"
echo downloads/ > "$T/proj/.gitignore"
(cd "$T/proj" && git init -q && git add -A)

# build CACHE OUTDIR [FAIL] [FAIL_PREPARE]: one build.
build() {
    rm -f "$T/booted" "$T/vm-running" "$T/tested"
    CACHE="$1" FAIL="${3:-}" FAIL_PREPARE="${4:-}" bash "$T/proj/scripts/build.sh" "$2" > "$T/log" 2>&1
}
key_now() { bash "$T/proj/scripts/prepare-build-image.sh" key 2>/dev/null; }
images() { ls "$1" 2>/dev/null | grep -c '^build-image-.*\.qcow2$'; }
fail=0
check() { if eval "$2"; then echo "ok   ($1)"; else echo "FAIL ($1)"; cat "$T/log"; fail=1; fi; }

build "$T/cache" "$T/out1"; rc=$?
check "first build: smbd and logs back" '[ $rc = 0 ] && [ -f "$T/out1/smbd" ] && [ -d "$T/out1/logs" ]'
check "first build: smbd tested" '[ "$(cat "$T/tested" 2>/dev/null)" = "$T/out1/smbd" ]'
check "first build: VM 1 made the image" '[ "$(images "$T/cache")" = 1 ] && [ "$(head -n 1 "$T/booted")" = official.img ]'
check "first build: VM 2 booted it and found the toolchain" '[ "$(tail -n 1 "$T/booted")" != official.img ] && [ "$(cat "$T/out1/logs/given")" = yes ]'
check "first build: VM 1 was given the archives already here" '[ "$(cat "$T/cache/build-image-$(key_now)-logs/archives-given" 2>/dev/null)" = yes ]'
check "first build: VM 1 ran every stage, in order" '[ "$(tr "\n" " " < "$T/cache/build-image-$(key_now)-logs/stages")" = "scratch-disk packages toolchain libraries unmount-scratch-disk " ]'

key="$(key_now)"
check "key: names the image" '[ -n "$key" ] && [ -f "$T/cache/build-image-$key.qcow2" ]'
cp "$T/proj/scripts/build-samba.sh" "$T/saved"; echo "# an edit" >> "$T/proj/scripts/build-samba.sh"
check "key: same after editing the Samba build" '[ "$(key_now)" = "$key" ]'
cp "$T/saved" "$T/proj/scripts/build-samba.sh"
cp "$T/proj/scripts/build-packages.txt" "$T/saved"; echo "another-package" >> "$T/proj/scripts/build-packages.txt"
check "key: changes with the packages" '[ "$(key_now)" != "$key" ]'
cp "$T/saved" "$T/proj/scripts/build-packages.txt"

build "$T/cache" "$T/out2"; rc=$?
check "second build: only VM 2, from the image" '[ $rc = 0 ] && [ "$(cat "$T/booted")" = "build-image-$key.qcow2" ] && [ "$(cat "$T/out2/logs/given")" = yes ]'

build "$T/cache" "$T/out1" 1; rc=$?
check "failed build over an old one: old smbd gone, says so" '[ $rc != 0 ] && [ ! -f "$T/out1/smbd" ] && grep -q "^error: the build failed" "$T/log"'

build "$T/cache-fail" "$T/out3" "" 1; rc=$?
check "failed VM 1: no image stored, says so" '[ $rc != 0 ] && [ "$(images "$T/cache-fail")" = 0 ] && grep -q "^error: making the build image failed" "$T/log"'

[ $fail = 0 ] && echo PASS
exit $fail
