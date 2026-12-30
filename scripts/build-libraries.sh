#!/usr/bin/env bash
# Step 3: cross-compile Samba's external dependencies as static libraries for
# the AirPort: GMP -> nettle -> libtasn1 -> GnuTLS, at the versions and with
# the options TimeCapsuleSMB uses (its build/_samba4x.sh): no threads (GnuTLS
# patched, patches/timecapsulesmb/gnutls), nettle's ARMv6 assembly, GMP's C
# code. Also zlib 1.4, in place of NetBSD 9.5's zlib 1.2.10 (which still has
# CVE-2018-25032, fixed in 1.2.12, and holes fixed later). Needs step 1
# (scripts/build-toolchain.sh).
#
# Usage: scripts/build-libraries.sh
#   BUILD=/path  build location (default: ~/airport-samba4-build)
#   JOBS=n       parallel jobs (default: number of CPUs)

set -euo pipefail

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
DL="$PROJECT/downloads/deps"
BUILD="${BUILD:-$HOME/airport-samba4-build}"
JOBS="${JOBS:-$(nproc)}"

TRIPLE=armv4--netbsdelf-eabi
HOST_ALIAS=armv4-unknown-netbsd9.5
SYSROOT="$BUILD/destdir"

PREFIX="$BUILD/deps"
SRC="$BUILD/src"
CONFIGURE_HOST=(--host="$HOST_ALIAS")
# nettle picks its ARMv6 assembly from an armv7 host name, assembled for
# ARMv6 (TimeCapsuleSMB: the NetBSD 6 lane's Cortex-A9).
NETTLE_HOST=(--host="armv7-${HOST_ALIAS#*-}")
NETTLE_ASM=(--enable-assembler --disable-fat --disable-arm-neon)
export ASM_FLAGS="-march=armv6"
export PATH="$BUILD/tools/bin:$PATH"
export CC="$TRIPLE-gcc --sysroot=$SYSROOT"
export AR="$TRIPLE-ar" RANLIB="$TRIPLE-ranlib" NM="$TRIPLE-nm" STRIP="$TRIPLE-strip"
export CFLAGS="-Os -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-ident -fno-pie -fcommon"
export CPPFLAGS="-I$PREFIX/include -D_NETBSD_SOURCE -D_LARGEFILE_SOURCE -D_FILE_OFFSET_BITS=64 -D_LARGE_FILES"
export LDFLAGS="-L$PREFIX/lib"
# Only find our own .pc files, never the build host's.
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
export PKG_CONFIG_PATH=""

mkdir -p "$SRC" "$PREFIX"

# unpack NAME ARCHIVE: a fresh source tree in $SRC/NAME, made the current directory.
unpack() {
    bash "$PROJECT/scripts/fetch-sources.sh" "deps/$2"
    rm -rf "${SRC:?}/$1"
    mkdir -p "$SRC/$1"
    tar -xf "$DL/$2" -C "$SRC/$1" --strip-components=1
    cd "$SRC/$1"
}

# build NAME ARCHIVE CONFIGURE_ARGS...
build() {
    local name="$1" archive="$2"
    shift 2
    echo "* $name: building"
    unpack "$name" "$archive"
    ./configure "${CONFIGURE_HOST[@]}" --prefix="$PREFIX" \
        --enable-static --disable-shared "$@"
    make -j "$JOBS"
    make install
}

# zlib's own configure takes no --host: CHOST names the target, so that it
# does not look at the build machine's system.
echo "* zlib: building"
unpack zlib zlib-1.4.tar.gz
CHOST="$HOST_ALIAS" ./configure --prefix="$PREFIX" --static
make -j "$JOBS" libz.a
make install

build gmp gmp-6.3.0.tar.xz \
    --disable-assembly

echo "* nettle: building"
unpack nettle nettle-3.10.1.tar.gz
./configure "${NETTLE_HOST[@]}" --prefix="$PREFIX" \
    --enable-static --disable-shared --disable-documentation \
    "${NETTLE_ASM[@]}"
# configure links the assembly it chose into the build directory; only
# nettle's ARMv6 set has a SHA-256 routine. Without it the build would
# quietly use the C code.
if [ ! -e sha256-compress-n.asm ]; then
    echo "error: nettle did not select its ARMv6 assembly" >&2
    exit 1
fi
make -j "$JOBS"
make install

build libtasn1 libtasn1-4.20.0.tar.gz \
    --disable-doc

echo "* gnutls: building"
unpack gnutls gnutls-3.8.5.tar.xz
while IFS= read -r patch; do
    case "$patch" in ''|\#*) continue ;; esac
    patch="${patch%%|*}"
    echo "  applying $patch"
    git apply --check "$PROJECT/patches/timecapsulesmb/gnutls/$patch"
    git apply "$PROJECT/patches/timecapsulesmb/gnutls/$patch"
done < "$PROJECT/patches/timecapsulesmb/gnutls/series"
./configure "${CONFIGURE_HOST[@]}" --prefix="$PREFIX" \
    --enable-static --disable-shared \
    --disable-doc --disable-tools --disable-tests --disable-cxx \
    --disable-nls --without-p11-kit --without-idn --without-tpm \
    --without-zlib --without-brotli --without-zstd \
    --with-included-unistring
make -j "$JOBS"
make install

# Everything here is static-only, so make plain "pkg-config --libs" give the
# full static link line (Samba's build doesn't ask for --static): promote
# Requires.private and Libs.private into Requires and Libs.
echo "* pkg-config files: flattening for static linking"
for pc in "$PREFIX"/lib/pkgconfig/*.pc; do
    python3 - "$pc" <<'EOF'
import sys
p = sys.argv[1]
# Drop "# ..." comments (nettle's templates comment out the shared variants).
lines = [l.split("#", 1)[0].rstrip() for l in open(p).read().splitlines()]
def values(key):
    return [v.strip() for l in lines if l.startswith(key + ":")
            for v in l.split(":", 1)[1].split(",") if v.strip()]
reqs = list(dict.fromkeys(values("Requires") + values("Requires.private")))
private = [l.split(":", 1)[1].strip() for l in lines if l.startswith("Libs.private:")]
out = [l for l in lines if not l.startswith(("Requires", "Libs.private:"))]
out = [l + " " + " ".join(private) if l.startswith("Libs:") and private else l for l in out]
if reqs:
    out.append("Requires: " + ", ".join(reqs))
open(p, "w").write("\n".join(out) + "\n")
EOF
done

# Prove the libraries link into a program.
echo "* checking: linking a test program against GnuTLS"
cat > "$SRC/gnutls-check.c" <<'EOF'
#include <stdio.h>
#include <gnutls/gnutls.h>
#include <gnutls/crypto.h>
int main(void) {
    unsigned char digest[32];
    if (gnutls_global_init() < 0) return 1;
    gnutls_hash_fast(GNUTLS_DIG_SHA256, "abc", 3, digest);
    printf("GnuTLS %s, sha256(abc) starts %02x%02x\n",
           gnutls_check_version(NULL), digest[0], digest[1]);
    return 0;
}
EOF
$CC $CFLAGS $CPPFLAGS -static -o "$SRC/gnutls-check" "$SRC/gnutls-check.c" \
    $LDFLAGS $(pkg-config --static --libs gnutls)
"$TRIPLE-readelf" -h "$SRC/gnutls-check" | grep -E "Machine|Flags"
echo "* done: static libraries in $PREFIX/lib"
