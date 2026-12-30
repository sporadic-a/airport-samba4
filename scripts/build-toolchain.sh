#!/usr/bin/env bash
# Step 1: build NetBSD 7.2's cross toolchain, and its headers and libraries
# for the target (evbarm/earmv4), in NetBSD 7.2's sources unpacked in
# $BUILD/usr/src (linux-build/Dockerfile unpacks them). NetBSD 7 is the
# oldest release that builds ARM EABI, and its C library works on the
# AirPort's NetBSD 6 kernel with TimeCapsuleSMB's Samba patches; NetBSD 10's
# did not (TimeCapsuleSMB DETAIL.md).
#
# Usage: scripts/build-toolchain.sh
#   BUILD=/path         build location (default: ~/airport-samba4-build)
#   JOBS=n              parallel jobs (default: number of CPUs)
#   HOST_CC, HOST_CXX   the build machine's compiler (default: gcc-9, g++-9)

set -euo pipefail

BUILD="${BUILD:-$HOME/airport-samba4-build}"
JOBS="${JOBS:-$(nproc)}"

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
# Host compiler flags as TimeCapsuleSMB (build/env.sh). Its compiler is
# pkgsrc's GCC 7; GCC 9 builds NetBSD 7.2's host tools too, and newer ones
# are not tested. NO_PTHREADS=1 as TimeCapsuleSMB sets it.
export HOST_CC="${HOST_CC:-gcc-9}" HOST_CXX="${HOST_CXX:-g++-9}"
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
    echo "* NetBSD 7.2's $dir ($(date +%H:%M:%S))"
    "$NBMAKE" -C "$dir" -j "$JOBS" obj
    "$NBMAKE" -C "$dir" -j "$JOBS" dependall
    "$NBMAKE" -C "$dir" install
done

echo "* NetBSD 7.2's toolchain, headers and libraries: done ($(date +%H:%M:%S))"
