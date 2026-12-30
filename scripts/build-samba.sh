#!/usr/bin/env bash
# Step 4: cross-compile Samba's smbd (the version SOURCES names) for the AirPort, following
# TimeCapsuleSMB's build (build/_samba4x.sh, NetBSD 7 lane): its 63 patches
# and overlay (patches/timecapsulesmb), its configure options and its
# configure answers generated on a real NetBSD 6 device, a fully static smbd
# with the fork-repair wrappers, and its checks on the result. Needs steps 1
# and 3 (scripts/build-toolchain.sh, scripts/build-libraries.sh). Runs in
# the build container (linux-build/Dockerfile).
#
# Output: $BUILD/samba-stage/smbd (with symbols) and smbd.stripped.
#
# Usage: scripts/build-samba.sh
#   BUILD=/path  build location (default: ~/airport-samba4-build)
#   JOBS=n       parallel jobs (default: number of CPUs)
#   HOST_CC      compiler for Samba's build-time tools (default: gcc-9; the
#                Dockerfile sets linux-build/samba-host-gcc)

# No pipefail, as TimeCapsuleSMB (set -eu): its helpers in lib/ pipe into
# awk/grep that exit at the first match, and the writer's SIGPIPE must not
# count as a failure (with pipefail it did, and "if ... | grep -q" could
# also miss a match).
set -eu

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD:-$HOME/airport-samba4-build}"
JOBS="${JOBS:-$(nproc)}"

TRIPLE=armv4--netbsdelf-eabi
TOOLDIR="$BUILD/tools"
SYSROOT="$BUILD/destdir"
DEPS="$BUILD/deps"
SRC="$BUILD/src/samba"
WORK="$BUILD/samba-work"
STAGE="$BUILD/samba-stage"
MAP_FILE="$WORK/smbd.map"
mkdir -p "$WORK" "$STAGE"

# Host compiler for Samba's build-time tools (--hostcc).
HOSTCC="${HOST_CC:-gcc-9}"

# shellcheck source=samba-common.sh
. "$PROJECT/scripts/samba-common.sh"
bash "$PROJECT/scripts/fetch-sources.sh" "samba/samba-$SAMBA_VERSION.tar.gz"
samba_prepare
# The fork-repair flags and the binary checks (TimeCapsuleSMB's).
# shellcheck source=lib/data-segment-check.sh
. "$PROJECT/scripts/lib/data-segment-check.sh"

export PATH="$TOOLDIR/bin:$PATH"
export CC="$TRIPLE-gcc --sysroot=$SYSROOT"
export CPP="$TRIPLE-cpp --sysroot=$SYSROOT"
export LD="$TRIPLE-ld --sysroot=$SYSROOT"
export AR="$TRIPLE-ar" RANLIB="$TRIPLE-ranlib" STRIP="$TRIPLE-strip"

# What the patches switch on for the appliance (see _samba4x.sh's comments):
# *at emulation (the kernel has no *at calls), no openat2 constraints, the
# embedded srvsvc, Apple's native xattr system calls, the appliance-only code
# (data fault-ahead fix, no helper processes), the fork repair, and file
# times up to the year 9999.
DEFS="-DTC_SAMBA4X_AT_EMULATION=1 -DDISABLE_VFS_OPEN_HOW_RESOLVE_NO_SYMLINKS=1 \
-DDISABLE_VFS_OPEN_HOW_RESOLVE_NO_XDEV=1 -DTC_SAMBA4X_EMBEDDED_SRVSVC=1 \
-DTC_AIRPORT_NATIVE_XATTR_SYSCALLS=1 -DTC_SAMBA4X_APPLIANCE=1 \
$TC_FORK_REPAIR_CORE_CFLAGS -DTIME_T_MAX=253402300799LL"
export CFLAGS="-Os -ffunction-sections -fdata-sections -fomit-frame-pointer \
-fno-unwind-tables -fno-asynchronous-unwind-tables -fno-ident -fno-pie -fcommon \
-I$DEPS/include $DEFS"
export CXXFLAGS="$CFLAGS"
export CPPFLAGS="-I$DEPS/include -I$SYSROOT/usr/include -D_NETBSD_SOURCE \
-D_LARGEFILE_SOURCE -D_FILE_OFFSET_BITS=64 -D_LARGE_FILES $DEFS"
# configure links its probes with LDFLAGS; the fork-repair wrappers go only on
# the final static links (waf cache below), or probes calling mmap/fork fail.
export LDFLAGS="-Wl,-Bstatic -static -Wl,--gc-sections -L$DEPS/lib -L$SYSROOT/lib -L$SYSROOT/usr/lib"
export HOST_CFLAGS="-O -fcommon -fgnu89-inline"
export HOST_CPPFLAGS="-D__GNUC_GNU_INLINE__ -D__STDC_WANT_LIB_EXT1__=1"
export PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig" PKG_CONFIG_PATH="$DEPS/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR=

WRAPPERS_OBJECT="$WORK/tc_fork_repair_wrappers.o"
LIBDIRS="'-L$DEPS/lib', '-L$SYSROOT/lib', '-L$SYSROOT/usr/lib'"
SHARED_LDFLAGS_LIST="$LIBDIRS"
TC_STATIC_LDFLAGS="'-Wl,-Bstatic', '-static', '-Wl,--gc-sections', $LIBDIRS$(tc_fork_repair_waf_list)"
TC_STATIC_LINKFLAGS="$TC_STATIC_LDFLAGS, '$WRAPPERS_OBJECT'"
FINAL_LDFLAGS_LIST="'-Wl,-Bstatic', '-static', '-Wl,--gc-sections', '-Wl,-Map=$MAP_FILE', $LIBDIRS$(tc_fork_repair_waf_list)"
NO_THREAD_ATEXIT_OBJECT="$WORK/no-thread-atexit.o"
FINAL_LINKFLAGS="$FINAL_LDFLAGS_LIST, '$WRAPPERS_OBJECT', '$NO_THREAD_ATEXIT_OBJECT'"

# compile_with_progress COMMAND...: run a waf build, all its output kept, with
# a status line every 250 of the tasks it numbers ("[ 123/4567] ..."). This
# script runs without pipefail, so COMMAND's own exit status is passed on.
compile_with_progress() {
    { "$@" 2>&1; echo $? > "$WORK/compile.exit"; } | awk '
        { print }
        /^\[ *[0-9]+\/[0-9]+\]/ {
            split(substr($0, 2), part, "]"); split(part[1], count, "/")
            n = count[1] + 0
            if (n >= shown + 250) { shown = n - n % 250; printf "* compiling: %d of %d\n", shown, count[2] + 0; fflush() }
        }'
    return "$(cat "$WORK/compile.exit")"
}

# configure appends any question it has no answer for; keep the repo's copy.
cp "$PROJECT/patches/timecapsulesmb/samba-cross-answers-netbsd7.txt" "$WORK/cross-answers.txt"
# NetBSD 9.5's headers have realtime signals, which NetBSD 7.2's did not, so
# configure asks two more questions. Their values are NetBSD 9.5's
# <sys/signal.h>, not recorded on a device (whose NSIG, above, is 64).
cat >> "$WORK/cross-answers.txt" <<'EOF'
Checking value of SIGRTMAX: "63"
Checking value of SIGRTMIN: "33"
EOF

cd "$SRC"
rm -rf bin .lock-wscript
# --without-libarchive: only smbclient's tar mode uses it, and Samba's check
# links a test shared library, which fails against NetBSD 9.5's static libc
# (its thread-local storage cannot go in a shared object).
echo "* configuring Samba"
./configure \
    --cross-compile --cross-answers="$WORK/cross-answers.txt" --hostcc="$HOSTCC" \
    --prefix=/usr/local/samba \
    --without-pie --disable-python --disable-avahi --without-acl-support \
    --without-ad-dc --without-ads --without-automount --without-dmapi \
    --without-ldap --without-json --without-gettext --without-pam \
    --disable-cups --disable-iprint --without-winbind --without-utmp \
    --without-syslog --without-quotas --disable-pthreadpool \
    --disable-tdb-mutex-locking --disable-pthread --without-libarchive \
    --nonshared-binary=smbd/smbd \
    --with-static-modules=vfs_catia,vfs_fruit,vfs_streams_xattr,vfs_xattr_tdb,vfs_acl_xattr,vfs_aio_fork

# No threads anywhere: patch 0013 defines __thread away, and the device's
# static libc cannot run thread-local storage.
for symbol in HAVE_PTHREAD HAVE_PTHREAD_CREATE HAVE_PTHREAD_ATTR_INIT HAVE_LIBPTHREAD \
    HAVE___THREAD WITH_PTHREADPOOL HAVE_ROBUST_MUTEXES HAVE_PTHREAD_MUTEXATTR_SETROBUST \
    HAVE_PTHREAD_MUTEXATTR_SETROBUST_NP HAVE_DECL_PTHREAD_MUTEX_ROBUST \
    HAVE_DECL_PTHREAD_MUTEX_ROBUST_NP HAVE_PTHREAD_MUTEX_CONSISTENT \
    HAVE_PTHREAD_MUTEX_CONSISTENT_NP USE_TDB_MUTEX_LOCKING; do
    if grep -rqE "^#define[[:space:]]+$symbol([[:space:]]|$)" --include=config.h bin/default; then
        echo "error: no-pthread configure defined $symbol" >&2
        exit 1
    fi
done

# TimeCapsuleSMB's waf cache settings: static links with the fork repair and
# a link map, no PIE, and libc features that do not work on the device off.
OFF_SYMBOLS="HAVE_POSIX_FALLOCATE _POSIX_FALLOCATE_CAPABLE_LIBC HAVE_BACKTRACE \
HAVE_BACKTRACE_SYMBOLS HAVE_EXECINFO_H HAVE_SETPROCTITLE HAVE_SETPROCTITLE_INIT"
python3 - bin/c4che/*.py <<EOF
import re, sys
values = {
    "HOST_CFLAGS": "'$HOST_CFLAGS'",
    "HOST_CPPFLAGS": "'$HOST_CPPFLAGS'",
    "ENABLE_PIE": "False",
    "LDFLAGS": "[$SHARED_LDFLAGS_LIST]",
    "SMBD_STATIC_LINKFLAGS": "[$FINAL_LINKFLAGS]",
    "SMBD_STATIC_LDFLAGS": "[$FINAL_LDFLAGS_LIST]",
    "TC_STATIC_LINKFLAGS": "[$TC_STATIC_LINKFLAGS]",
    "TC_STATIC_LDFLAGS": "[$TC_STATIC_LDFLAGS]",
    "TC_SAMBA4X_EMBEDDED_SRVSVC": "True",
}
values.update({name: "()" for name in "$OFF_SYMBOLS".split()})
for path in sys.argv[1:]:
    text = open(path).read()
    for name, value in values.items():
        line = "%s = %s" % (name, value)
        pattern = re.compile(r"^%s = .*$" % re.escape(name), re.M)
        text = pattern.sub(lambda m: line, text) if pattern.search(text) else text + line + "\n"
    open(path, "w").write(text)
EOF
# (NetBSD 9.5's GCC 7 gets -fstack-protector-strong; NetBSD 7.2's GCC 4.8 got
# -fstack-protector.)
for flag in "'-fstack-protector(-strong)?'" "-D_FORTIFY_SOURCE="; do
    grep -qE "^EXTRA_CFLAGS = .*$flag" bin/c4che/*.py ||
        { echo "error: configure did not enable $flag" >&2; exit 1; }
done
for header in bin/default/include/config.h bin/default/source3/include/config.h \
    bin/default/source4/include/config.h; do
    [ -f "$header" ] || continue
    for symbol in $OFF_SYMBOLS; do
        sed -i -E "s|^#define[ \t]+$symbol([ \t].*)?$|/* #undef $symbol */|" "$header"
    done
done

$CC $CPPFLAGS $CFLAGS -UTC_FORK_REPAIR $TC_FORK_REPAIR_WRAPPERS_CFLAGS \
    -c lib/replace/tc_fork_repair.c -o "$WRAPPERS_OBJECT"
# NetBSD 9.5's exit() runs C++ thread_local destructors, through these two
# symbols, from a list libc keeps in thread-local storage (which the AirPort
# may not run). smbd is C and has none, so link a stand-in that keeps no
# list; libc's copy then stays out, and smbd has no thread-local storage.
cat > "$WORK/no-thread-atexit.c" <<'EOF'
#include <stdbool.h>
bool __cxa_thread_atexit_used = false;
void __cxa_thread_run_atexit(void) {}
EOF
$CC $CFLAGS -c "$WORK/no-thread-atexit.c" -o "$NO_THREAD_ATEXIT_OBJECT"

rm -f "$MAP_FILE" bin/default/source3/smbd/smbd
echo "* compiling smbd"
compile_with_progress samba_waf build -j "$JOBS" --targets=smbd/smbd
echo "* checking smbd"

# Checks, as TimeCapsuleSMB's before it stages smbd, that need the build
# tree (the link map, smbd's symbols). The checks on the final, stripped
# smbd (static, no thread-local storage, the size) are scripts/test-smbd.sh.
SMBD=bin/default/source3/smbd/smbd
grep -qE '^OUTPUT\(.*source3/smbd/smbd([[:space:]]|\))' "$MAP_FILE" ||
    { echo "error: link map does not name smbd" >&2; exit 1; }
if grep -qF libpthread.a "$MAP_FILE"; then
    echo "error: smbd links libpthread.a" >&2; exit 1
fi
# The AirPort runs a NetBSD 6 kernel: smbd must call none of the kernel
# functions NetBSD 9 adds after 6 (sys/kern/syscalls.master), so it must link
# none of libc's stubs for them.
NEW_CALLS='_ksem_timedwait|recvmmsg|sendmmsg|clock_nanosleep|___lwp_park60|posix_fallocate|fdiscard|getsockopt2|_sched_protect|wait6|clock_getcpuclockid2'
if grep -oE "libc\.a\(($NEW_CALLS)\.o\)" "$MAP_FILE" | sort -u | grep .; then
    echo "error: smbd calls kernel functions the AirPort's NetBSD 6 kernel lacks" >&2; exit 1
fi
echo "$SMBD: no kernel calls newer than NetBSD 6"
# zlib must be build-libraries.sh's, not NetBSD's older one in the sysroot.
if grep -qF "$SYSROOT/usr/lib/libz.a(" "$MAP_FILE" || ! grep -qF "$DEPS/lib/libz.a(" "$MAP_FILE"; then
    echo "error: smbd does not link zlib from $DEPS" >&2; exit 1
fi
verify_data_faultahead "$SMBD" tc_disable_data_faultahead
symbols="$("$TRIPLE-nm" "$SMBD")"
for name in openat fstatat mkdirat unlinkat readlinkat renameat linkat symlinkat \
    mknodat mkfifoat utimensat futimens fchmodat fchownat faccessat; do
    if printf '%s\n' "$symbols" | grep -Eq " [TtWw] _*$name\$"; then
        echo "error: smbd links libc's $name instead of the *at emulation" >&2; exit 1
    fi
done
echo "$SMBD: *at calls go through the emulation"
verify_fork_repair "$SMBD"

cp "$SMBD" "$STAGE/smbd"
"$STRIP" --strip-unneeded -o "$STAGE/smbd.stripped" "$SMBD"
size="$(wc -c < "$STAGE/smbd.stripped")"
echo "smbd stripped: $size bytes"
echo "* done: $STAGE/smbd.stripped"
