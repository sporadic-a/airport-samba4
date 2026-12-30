#!/usr/bin/env bash
# compare.sh -- say whether two smbd files are the same, byte for byte.
#
#   linux-build/compare.sh BUILT REFERENCE
#
# Exit status: 0 identical, 1 different, 2 a file is missing.
set -eu
BUILT="${1:?usage: compare.sh BUILT REFERENCE}"
REFERENCE="${2:?usage: compare.sh BUILT REFERENCE}"
for f in "$BUILT" "$REFERENCE"; do
    [ -f "$f" ] || { echo "error: no file $f" >&2; exit 2; }
done
if cmp -s "$BUILT" "$REFERENCE"; then
    echo "IDENTICAL: $BUILT and $REFERENCE"
    exit 0
fi
echo "DIFFERENT: $BUILT and $REFERENCE"
echo "  sizes: $(wc -c < "$BUILT") and $(wc -c < "$REFERENCE") bytes"
echo "  bytes that differ, up to the shorter length: $({ cmp -l "$BUILT" "$REFERENCE" 2>/dev/null || true; } | wc -l)"
exit 1
