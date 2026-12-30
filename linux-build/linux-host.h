/* Samba's config.h describes NetBSD; its build-time tools run on Linux:
 * take back the headers Linux does not have. */
#include "include/config.h"
#undef HAVE_NETGROUP_H
#undef HAVE_NSSWITCH_H
#undef HAVE_RPC_NETTYPE_H
#undef HAVE_RPC_RPC_H
#undef HAVE_RPC_TYPES_H
#undef HAVE_RPC_XDR_H
#undef HAVE_SYS_ATOMIC_H
#undef HAVE_SYS_EXTATTR_H
#undef HAVE_SYS_FILIO_H
#undef HAVE_UTIL_H
#undef HAVE_TERM_H
#undef HAVE_TERMCAP_H
#undef HAVE_CURSES_H
#undef HAVE_SYS_SYSCTL_H

/* What Linux has instead. */
#define HAVE_DIRFD 1
#include <errno.h>
#define getprogname() program_invocation_short_name
#define setprogname(name) ((void)0)
