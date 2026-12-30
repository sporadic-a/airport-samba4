#!/bin/bash
# newer-config-guess.sh SRC: give NetBSD 7.2's older GNU packages GCC's
# config.guess and config.sub (same source tree), which know aarch64 Linux.
set -eu
cd "$1"
for name in config.guess config.sub; do
    find external gnu -name $name ! -path 'external/gpl3/gcc/*' | while IFS= read -r f; do
        grep -q aarch64 "$f" || { cp external/gpl3/gcc/dist/$name "$f"; chmod +x "$f"; }
    done
done
