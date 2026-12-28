#!/usr/bin/env bash
# Test that scripts/fetch-sources.sh FILE... fetches only the archives it is given,
# and refuses one SOURCES does not list. No network: a stand-in curl records
# what it is asked for, and fails.
#
# Usage: tests/test-fetch-sources.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
cat > "$T/bin/curl" <<EOF
#!/bin/sh
for a; do last="\$a"; done
echo "\$last" >> "$T/asked"
exit 1
EOF
chmod 755 "$T/bin/curl"
setup() { PATH="$T/bin:$PATH" DOWNLOADS="$T/dl" bash "$PROJECT/scripts/fetch-sources.sh" "$@" > "$T/log" 2>&1; }
fail=0

setup deps/gmp-6.3.0.tar.xz
asked="$(cat "$T/asked" 2>/dev/null)"
if [ "$asked" = https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz ]; then echo "ok   (one file: only it fetched)"
else echo "FAIL (one file): asked for: $asked"; cat "$T/log"; fail=1; fi

rm -f "$T/asked"
if ! setup deps/nothing-1.0.tar.gz && [ ! -f "$T/asked" ]; then echo "ok   (unknown file: refused)"
else echo "FAIL (unknown file)"; cat "$T/log"; fail=1; fi

[ $fail = 0 ] && echo PASS
exit $fail
