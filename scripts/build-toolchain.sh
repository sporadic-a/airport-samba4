#!/usr/bin/env bash
# Step 1: build NetBSD 7.2's cross toolchain, and its headers and libraries
# for the target (evbarm/earmv4), on a case-sensitive local disk. NetBSD 7 is the oldest release that builds
# ARM EABI, and its C library works on the AirPort's NetBSD 6 kernel with
# TimeCapsuleSMB's Samba patches; NetBSD 10's did not (TimeCapsuleSMB DETAIL.md).
#
# Safe to rerun: build.sh -u continues where it
# left off instead of starting again. A toolchain already built from the same
# inputs (NetBSD's source sets in SOURCES and this script), recorded in
# $BUILD/.netbsd-inputs, is not built again; the build workflow restores one
# so from its cache.
#
# Usage: scripts/build-toolchain.sh
#   BUILD=/path  build location (default: ~/airport-samba4-build); must be on a
#                case-sensitive filesystem
#   JOBS=n       parallel jobs (default: number of CPUs)

set -euo pipefail

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
SETS="$PROJECT/downloads/netbsd-7.2"
BUILD="${BUILD:-$HOME/airport-samba4-build}"
JOBS="${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}"

mkdir -p "$BUILD"

inputs() { grep ' netbsd-7\.2/' "$PROJECT/SOURCES"; cat "$0"; }
if [ -d "$BUILD/tools" ] && [ -d "$BUILD/destdir" ] &&
   inputs | cmp -s - "$BUILD/.netbsd-inputs"; then
    echo "* NetBSD 7.2 toolchain and system already built from these inputs"
    exit 0
fi

# NetBSD's build output can contain names that differ only in case.
touch "$BUILD/CaseTest"
if [ -e "$BUILD/casetest" ]; then
    rm -f "$BUILD/CaseTest"
    echo "error: $BUILD is on a case-insensitive filesystem" >&2
    exit 1
fi
rm -f "$BUILD/CaseTest"

if [ ! -x "$BUILD/usr/src/build.sh" ]; then
    bash "$PROJECT/scripts/fetch-sources.sh" \
        netbsd-7.2/src.tgz netbsd-7.2/gnusrc.tgz netbsd-7.2/sharesrc.tgz netbsd-7.2/syssrc.tgz
    echo "* Unpacking NetBSD 7.2 sources into $BUILD"
    for set in src gnusrc sharesrc syssrc; do
        tar -xzf "$SETS/$set.tgz" -C "$BUILD"
    done
fi

# Samba only needs the toolchain, headers and static libraries, so leave out:
# manuals, docs, profiling and debug libraries, tests, games (BUILD_games is
# the top-level Makefile's switch for skipping a directory), the bigger
# optional parts, the second set of libraries for the old ARM binary format
# (MKCOMPAT), kernel modules (no kernel is built), CVS and GDB, the target's
# compiler programs and binutils (MKGCC still builds libgcc), and services
# nothing here uses. Samba is built without LDAP or PAM. MKMDNS stays on: its
# dns_sd library may let Samba announce shares over Bonjour.
# MKKERBEROS stays on although Samba brings its own Kerberos: NetBSD 9.5's
# BIND hard-coded Kerberos support and failed to build without it.
# Options this NetBSD version doesn't know are ignored.
#
# Host compiler and flags as TimeCapsuleSMB (build/env.sh): pkgsrc's GCC 7,
# since NetBSD 10's base GCC is too new for NetBSD 7's host tools.
# NO_PTHREADS=1 as TimeCapsuleSMB sets it.
export HOST_CC=/usr/pkg/gcc7/bin/gcc HOST_CXX=/usr/pkg/gcc7/bin/g++
export HOST_CFLAGS="-O -fcommon -fgnu89-inline"
export HOST_CXXFLAGS="-O -fcommon -fgnu89-inline"
export HOST_CPPFLAGS="-D__GNUC_GNU_INLINE__ -D__STDC_WANT_LIB_EXT1__=1"
# Skipping parts leaves files in NetBSD's file lists that were never built,
# and a few files get installed that the lists don't expect for this option
# mix (e.g. libgcc_eh.a, npf.boot.conf). CHECKFLIST_FLAGS="-m -e" makes the
# final file-list check accept both missing and extra files.
# TimeCapsuleSMB's NetBSD 7 file(1) magic compatibility patches
# (build/_download_sdk.sh): a few regex entries that the host's regex library
# rejects when the tools build compiles magic.mgc. Each edit runs only while
# its line is still the original regex, so reruns are safe.
MAGDIR="$BUILD/usr/src/external/bsd/file/dist/magic/magdir"
magic_edit() {  # magic_edit FILE MARKER AWK_PROGRAM
    if ! grep -qF -- "$2" "$MAGDIR/$1"; then
        awk "$3" "$MAGDIR/$1" > "$MAGDIR/$1.new" && mv "$MAGDIR/$1.new" "$MAGDIR/$1"
        grep -qF -- "$2" "$MAGDIR/$1" || { echo "error: magic patch for $1 failed" >&2; exit 1; }
    fi
}
magic_edit commands 'search/4096	BEGIN{' \
    'NR==59{$0="0\tsearch/4096\tBEGIN{\tawk script text"} {print}'
magic_edit python 'search/4096	def ' \
    'NR==38{$0="0\tsearch/4096\t import \tPython script text executable"} NR==59{$0=">&0\tsearch/4096\texcept:\tPython script text executable"} NR==65{$0="0\tsearch/4096\tdef \tPython script text executable"} NR==66{next} {print}'
magic_edit windows 'search/8192	[Version]' \
    'NR==163{$0="0\tsearch/8192\t[Version]\tWindows setup text"} {print}'

# As TimeCapsuleSMB's clean_magic_cache: drop compiled magic files shipped in
# the source set so file(1)'s magic is rebuilt by this host's tools.
find "$BUILD/usr/src/external/bsd/file/dist/magic" -type f -name '*.mgc' -delete 2>/dev/null || true
cd "$BUILD/usr/src"
BUILD_SH=(./build.sh -U -u -N1 -j "$JOBS" \
    -m evbarm -a earmv4 \
    -O "$BUILD/obj" -T "$BUILD/tools" -D "$BUILD/destdir" \
    -V MKMAN=no -V MKDOC=no -V MKINFO=no -V MKHTML=no -V MKCATPAGES=no \
    -V MKNLS=no -V MKPROFILE=no -V MKLINT=no -V MKATF=no \
    -V MKDEBUG=no -V MKDEBUGLIB=no -V MKX11=no \
    -V BUILD_games=no \
    -V MKRUMP=no -V MKZFS=no -V MKPOSTFIX=no -V MKLDAP=no \
    -V MKCOMPAT=no -V MKKMOD=no -V MKCVS=no -V MKGDB=no \
    -V MKGCCCMDS=no -V MKBINUTILS=no -V MKGROFF=no -V MKMANDOC=no \
    -V MKCTF=no -V MKDTRACE=no -V MKDTC=no -V MKFIRMWARE=no -V MKLVM=no \
    -V MKISCSI=no -V MKPERFUSE=no -V MKNPF=no -V MKPF=no -V MKIPFILTER=no \
    -V MKYP=no -V MKHESIOD=no -V MKSKEY=no -V MKUNBOUND=no -V MKPAM=no \
    -V "CHECKFLIST_FLAGS=-m -e" -V NO_PTHREADS=1)

# Only what Samba is built with: the cross toolchain, then 7.2's headers and
# libraries installed into destdir/, through the toolchain's own make
# (nbmake-evbarm, which build.sh sets up with all the options above). Not
# 7.2's programs (bin, sbin, usr.bin, ...), which a full "distribution"
# would also build and smbd never uses.
# The libraries: those smbd and build-libraries.sh link, those Samba's
# configure finds (its "Checking for library" lines), and what they need.
LIBRARIES="
    lib/csu external/gpl3/gcc/lib/libgcc lib/libc lib/libm lib/libpthread
    lib/libcrypt lib/libutil lib/libz lib/libresolv
    external/bsd/elftoolchain/lib/libelf lib/libexecinfo
    crypto/external/bsd/openssl/lib/libcrypto
    lib/libbz2 external/public-domain/xz/lib external/bsd/libarchive/lib/libarchive
    lib/libterminfo lib/libcurses lib/libform lib/libmenu"
NBMAKE="$BUILD/tools/bin/nbmake-evbarm"
echo "* NetBSD 7.2's tools ($(date +%H:%M:%S))"
"${BUILD_SH[@]}" tools
echo "* NetBSD 7.2's headers ($(date +%H:%M:%S))"
# (No "obj" for the whole source tree: each library below makes its own
# object folders, and the headers need none.)
"$NBMAKE" -j "$JOBS" do-distrib-dirs includes
for dir in $LIBRARIES; do
    echo "* NetBSD 7.2's $(basename "$dir") ($(date +%H:%M:%S))"
    "$NBMAKE" -C "$dir" -j "$JOBS" obj
    "$NBMAKE" -C "$dir" -j "$JOBS" dependall
    "$NBMAKE" -C "$dir" install
done

echo "* NetBSD 7.2's toolchain, headers and libraries: done ($(date +%H:%M:%S))"
inputs > "$BUILD/.netbsd-inputs"   # what this toolchain was built from
