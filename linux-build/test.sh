#!/usr/bin/env bash
# Test what does not need Docker (seconds):
#   - platform/sitecustomize.py makes Python describe NetBSD 6, not Linux;
#   - compare.sh tells identical files from different ones;
#   - the files the Dockerfile copies exist.
# The real test is the build itself (scripts/build.sh).
#
# Usage: linux-build/test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   ($1)"; else echo "FAIL ($1)"; fail=1; fi; }

platform="$(PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$HERE/platform" python3 -c 'import sys; print(sys.platform)')"
check "Python reports netbsd6" '[ "$platform" = netbsd6 ]'
exists() { PYTHONPATH="$HERE/platform" python3 -c 'import os, sys; print(os.path.exists(sys.argv[1]))' "$1"; }
check "Python does not see Linux's core_pattern" '[ "$(exists /proc/sys/kernel/core_pattern)" = False ]'
check "Python still sees other files" '[ "$(exists "$HERE/test.sh")" = True ]'

echo same > "$T/a"; echo same > "$T/b"; echo diff > "$T/c"
out="$(bash "$HERE/compare.sh" "$T/a" "$T/b" 2>&1)"; rc=$?
check "identical files: says so, exit 0" '[ $rc = 0 ] && printf "%s" "$out" | grep -q "^IDENTICAL"'
out="$(bash "$HERE/compare.sh" "$T/a" "$T/c" 2>&1)"; rc=$?
check "different files: says so, exit 1" '[ $rc = 1 ] && printf "%s" "$out" | grep -q "^DIFFERENT"'
out="$(bash "$HERE/compare.sh" "$T/a" "$T/missing" 2>&1)"; rc=$?
check "missing file: an error, exit 2" '[ $rc = 2 ]'

# Every file the Dockerfile copies from the repo (its build context) exists.
sources="$(sed -n '/--from=/d; s/^COPY \(--[^ ]* \)*\(.*\) [^ ]*$/\2/p' "$HERE/Dockerfile")"
missing=""
for f in $sources; do [ -e "$HERE/../$f" ] || missing="$missing $f"; done
check "the Dockerfile's files exist:$missing" '[ -n "$sources" ] && [ -z "$missing" ]'

[ $fail = 0 ] && echo PASS
exit $fail
