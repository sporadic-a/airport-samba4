#!/usr/bin/env bash
# Test scripts/fetch-sources.sh against a scratch downloads folder: one archive
# missing (fetched), one corrupt (replaced), the rest present (left alone).
# Needs network access; GMP (~2 MB) and libtasn1 (~1.7 MB) are downloaded.
# Runs on macOS and Linux.
#
# Usage: tests/test-fetch-sources-online.sh EXISTING_DOWNLOADS_DIR
#   NO_SHA256SUM=1  hide sha256sum (as on macOS) to test the fallback
set -eu
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$(cd "${1:?usage: tests/test-fetch-sources-online.sh EXISTING_DOWNLOADS_DIR}" && pwd)"
SAMBA="$(sed -n 's|^[0-9a-f]*  \(samba/samba-.*\.tar\.gz\)$|\1|p' "$PROJECT/SOURCES")"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/dl/netbsd-7.2" "$T/dl/samba" "$T/dl/deps"
for f in netbsd-7.2/src.tgz netbsd-7.2/gnusrc.tgz netbsd-7.2/sharesrc.tgz netbsd-7.2/syssrc.tgz \
         "$SAMBA" deps/nettle-3.10.1.tar.gz deps/gnutls-3.8.5.tar.xz; do
    ln "$SRC/$f" "$T/dl/$f" 2>/dev/null || cp "$SRC/$f" "$T/dl/$f"
done
echo "not a real archive" > "$T/dl/deps/libtasn1-4.20.0.tar.gz"
inode() { ls -i "$1" | awk '{print $1}'; }
before="$(inode "$T/dl/$SAMBA")"

if [ "${NO_SHA256SUM:-}" = 1 ]; then
    # A PATH like macOS's: every tool fetch-sources.sh uses, but no sha256sum.
    mkdir "$T/bin"
    for t in bash env curl sed cut dirname mkdir mv rm cat shasum openssl; do
        p="$(command -v "$t" 2>/dev/null)" && ln -s "$p" "$T/bin/$t"
    done
    run() { PATH="$T/bin" DOWNLOADS="$T/dl" "$PROJECT/scripts/fetch-sources.sh"; }
else
    run() { DOWNLOADS="$T/dl" "$PROJECT/scripts/fetch-sources.sh"; }
fi

run
# Second run: every archive must now be present and correct.
out="$(run)"
[ "$(printf '%s\n' "$out" | grep -c ': present$')" = 9 ] || { echo "FAIL: not all 9 present"; echo "$out"; exit 1; }
[ "$(inode "$T/dl/$SAMBA")" = "$before" ] || { echo "FAIL: a good file was replaced"; exit 1; }
echo PASS
