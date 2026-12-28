#!/usr/bin/env bash
# Test that the Samba version comes from SOURCES alone (the Samba archive's
# name), with no other file naming it.
#
# Usage: tests/test-version.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cp -R "$PROJECT/scripts" "$T/"
sed 's|samba/samba-[0-9.]*\.tar\.gz$|samba/samba-9.9.9.tar.gz|' "$PROJECT/SOURCES" > "$T/SOURCES"
v="$(PROJECT="$T" bash -c '. "$PROJECT/scripts/samba-common.sh" && echo "$SAMBA_VERSION"' 2>&1)"
if [ "$v" = 9.9.9 ]; then echo PASS; else echo "FAIL: SAMBA_VERSION is '$v', not 9.9.9"; exit 1; fi
