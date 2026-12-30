#!/usr/bin/env bash
# Test scripts/build.sh without Docker: a stand-in docker notes what it is
# asked to do, and "builds" an image whose files are a folder here.
#
#   - a build builds linux-build/Dockerfile from the repo, brings back
#     smbd, comparison.txt and logs/, and tests smbd (scripts/test-smbd.sh);
#   - the container it copies from is removed afterwards;
#   - a failed build clears an earlier smbd and says so.
#
# Usage: tests/test-build.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export T
mkdir "$T/proj" "$T/bin"
cp -R "$PROJECT/scripts" "$T/proj/"

# docker build: note the Dockerfile and the context, then "build" (or fail).
# docker create/cp/rm: copy from the "image" folder; note the removal.
cat > "$T/bin/docker" <<'EOF'
#!/bin/sh
echo "$*" >> "$T/docker-calls"
case "$1" in
build)
    [ "${FAIL:-}" = 1 ] && exit 1
    rm -rf "$T/image"; mkdir -p "$T/image/logs"
    echo smbd > "$T/image/smbd"; echo IDENTICAL > "$T/image/comparison.txt"
    echo log > "$T/image/logs/samba.log" ;;
create) echo created > "$T/container" ;;
cp) [ -f "$T/container" ] || exit 1; cp -R "$T/image/${2#*:/}" "$3" ;;
rm) rm -f "$T/container" ;;
esac
EOF
chmod 755 "$T/bin/docker"
# The test of the result: notes what it tested (it has its own test,
# tests/test-smbd-checks.sh).
cat > "$T/proj/scripts/test-smbd.sh" <<'EOF'
echo "$1" >> "$T/tested"
EOF

build() {  # build OUTDIR [FAIL]
    rm -f "$T/docker-calls" "$T/tested"
    PATH="$T/bin:$PATH" FAIL="${2:-}" bash "$T/proj/scripts/build.sh" "$1" > "$T/log" 2>&1
}
fail=0
check() { if eval "$2"; then echo "ok   ($1)"; else echo "FAIL ($1)"; cat "$T/log"; fail=1; fi; }

build "$T/out1"; rc=$?
check "build: the Dockerfile, from the repo" 'grep -q "^build .*-f $T/proj/linux-build/Dockerfile .*$T/proj\$" "$T/docker-calls"'
check "build: smbd, comparison and logs back" '[ $rc = 0 ] && [ -f "$T/out1/smbd" ] && [ -f "$T/out1/comparison.txt" ] && [ -f "$T/out1/logs/samba.log" ]'
check "build: smbd tested" '[ "$(cat "$T/tested" 2>/dev/null)" = "$T/out1/smbd" ]'
check "build: the container removed" '[ ! -f "$T/container" ] && grep -q "^rm " "$T/docker-calls"'

build "$T/out1" 1; rc=$?
check "failed build over an old one: old smbd gone, says so" '[ $rc != 0 ] && [ ! -f "$T/out1/smbd" ] && grep -q "^error: the build failed" "$T/log"'

[ $fail = 0 ] && echo PASS
exit $fail
