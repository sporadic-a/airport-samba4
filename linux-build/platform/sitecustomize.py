# Make Python describe NetBSD 6, the AirPort's system, instead of Linux.
# Python runs this file at start-up when its folder is in PYTHONPATH: set that
# for the Samba build only.
#
# Samba's configure takes two facts about the target from the build machine,
# even when it cross-compiles. On Linux both are wrong for the AirPort:
#   - sys.platform: it would define LINUX;
#   - whether /proc/sys/kernel/core_pattern exists: it would define
#     HAVE_SYS_KERNEL_PROC_CORE_PATTERN (source3/wscript).
import os
import sys

sys.platform = "netbsd6"

_exists = os.path.exists
os.path.exists = lambda path: path != "/proc/sys/kernel/core_pattern" and _exists(path)
