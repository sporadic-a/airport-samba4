#!/usr/bin/env bash
# Test scripts/build.sh and scripts/prepare-build-image.sh without a VM: in a
# copy of the repo, stand-ins replace the image download, the VM (it runs
# run.sh here, and "saves its disk" as a tar of what run.sh left in its home)
# and the two scripts that run inside NetBSD.
#
#   - a first build makes the build image (VM 1), then builds in it (VM 2);
#   - "key" names the image; it changes with the packages, not with the
#     Samba build script;
#   - a second build boots the image it made, and VM 1 does not run again;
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
# The VM: run run.sh here, in a fresh home; a saved disk is a tar of that home.
cat > "$T/proj/vm/run-vm-job.sh" <<'EOF'
save=""
while [ $# -gt 3 ]; do
    case "$1" in --scratch) shift 2 ;; --save-disk) save="$2"; shift 2 ;; esac
done
image="$1" in="$2" out="$3"
echo "$(basename "$image")" >> "$T/booted"
rm -rf "$T/vmhome"; mkdir "$T/vmhome"
case "$image" in *.qcow2) tar -xf "$image" -C "$T/vmhome" ;; esac
rc=0
(cd "$in" && mkdir -p "$out" && OUT="$out" HOME="$T/vmhome" sh ./run.sh) || rc=$?
if [ -n "$save" ] && [ $rc = 0 ]; then mkdir -p "$(dirname "$save")"; tar -cf "$save" -C "$T/vmhome" .; fi
exit $rc
EOF
# VM 1, inside NetBSD: install a "toolchain", or fail.
cat > "$T/proj/scripts/prepare-in-netbsd.sh" <<'EOF'
B="$HOME/airport-samba4-build"
mkdir -p "$B/logs" "$B/tools"; echo prepared > "$B/logs/3a-toolchain.log"
[ "${FAIL_PREPARE:-}" = 1 ] && exit 1
exit 0
EOF
# VM 2, inside NetBSD: note whether the image had the toolchain; build or fail.
cat > "$T/proj/scripts/build-in-netbsd.sh" <<'EOF'
B="$HOME/airport-samba4-build"
mkdir -p "$B/logs" "$B/samba-stage"
if [ -d "$B/tools" ]; then echo yes > "$B/logs/given"; else echo no > "$B/logs/given"; fi
[ "${FAIL:-}" = 1 ] && exit 1
echo smbd > "$B/samba-stage/smbd.stripped"
EOF
(cd "$T/proj" && git init -q && git add -A)

# build CACHE OUTDIR [FAIL] [FAIL_PREPARE]: one build.
build() {
    rm -f "$T/booted"
    CACHE="$1" FAIL="${3:-}" FAIL_PREPARE="${4:-}" bash "$T/proj/scripts/build.sh" "$2" > "$T/log" 2>&1
}
key_now() { bash "$T/proj/scripts/prepare-build-image.sh" key 2>/dev/null; }
images() { ls "$1" 2>/dev/null | grep -c '^build-image-.*\.qcow2$'; }
fail=0
check() { if eval "$2"; then echo "ok   ($1)"; else echo "FAIL ($1)"; cat "$T/log"; fail=1; fi; }

build "$T/cache" "$T/out1"; rc=$?
check "first build: smbd and logs back" '[ $rc = 0 ] && [ -f "$T/out1/smbd" ] && [ -d "$T/out1/logs" ]'
check "first build: VM 1 made the image" '[ "$(images "$T/cache")" = 1 ] && [ "$(head -n 1 "$T/booted")" = official.img ]'
check "first build: VM 2 booted it and found the toolchain" '[ "$(tail -n 1 "$T/booted")" != official.img ] && [ "$(cat "$T/out1/logs/given")" = yes ]'
check "first build: VM 1 logs kept" '[ -f "$T/cache/build-image-$(key_now)-logs/3a-toolchain.log" ]'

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
