# Building smbd on Linux instead of in the NetBSD 10 VM: findings and handover

Written for an engineer or LLM who continues this work with no other context.

## Result

**Linux gives the same `smbd`.** NetBSD 7.2's cross toolchain, built and run on
Ubuntu 24.04, compiles Samba 4.25.4 to the same bytes as the repo's NetBSD 10
VM build, once the build folder's path is mapped (see "What is proven").

| | SHA-256 |
|---|---|
| Reference: `dist/smbd-4.25.4-1`, and a fresh VM build of 2026-12-30 | `95d4b83c50d9402832ac7b19a660a39a3addf09c29f0f98ac51c81e94ae566c8` |
| Linux build, build path mapped to the VM's | `95d4b83c50d9402832ac7b19a660a39a3addf09c29f0f98ac51c81e94ae566c8` |
| Linux build, as built | `2a8ada6d3dfce67e4fc1558021bd874f683a0586455989d6bfd05616d96fc9d9` |

All are 10,098,168 bytes. The two link maps list the same 30,797 input
sections, with the same sizes, in the same order. The Linux build passes
`scripts/test-smbd.sh` and the checks in `scripts/build-samba.sh`.

## Background

The target is an Apple AirPort: ARM, on an old NetBSD 6 kernel. The repo's
`scripts/build.sh` boots NetBSD 10 VMs under QEMU, builds NetBSD 7.2's
toolchain in one, and cross-compiles Samba with it. The question was whether a
Linux machine can replace the VMs with no change to the output.

The same three scripts do the work in both cases, in this order:
`scripts/build-toolchain.sh`, `scripts/build-libraries.sh`,
`scripts/build-samba.sh`. The cross compiler is NetBSD's GCC 4.8.5
(`armv4--netbsdelf-eabi-gcc`, "nb2 20150115").

## What Linux needs that the VM does not

1. **Host compiler.** The scripts name pkgsrc's GCC 7 by its full path,
   `/usr/pkg/gcc7/bin/gcc` and `g++`. GCC 9.5 (`gcc-9`, `g++-9`) worked. Newer
   ones were not tried for the toolchain.
2. **`config.guess`, on aarch64 Linux only.** Several old GNU packages in the
   NetBSD 7.2 sources do not know that host; `texinfo` stopped with "cannot
   guess build type". `newer-config-guess.sh SRC` replaces those files with
   GCC's copies from the same source tree. They only name the build machine.
3. **`sys.platform`.** Samba's configure takes the target's OS from the build
   machine's Python, even when cross-compiling. On Linux it would define
   `LINUX`. `platform/sitecustomize.py` makes Python report `netbsd6`, the
   target's system. `netbsd10`, which the VM reports, gave the same `smbd`.
4. **`/proc/sys/kernel/core_pattern`.** `source3/wscript` checks for this file
   on the build machine, and defines `HAVE_SYS_KERNEL_PROC_CORE_PATTERN` if it
   is there. The same Python file hides it. This was the only cause of
   difference in the first complete Linux build (784 bytes larger; 13 sections
   in `dumpcore.c`, `build_options.c` and `util_file.c`). Configure does not
   print this check, so comparing configure output does not show it.
5. **Samba's build-time tools** (`compile_et`, `asn1_compile`). They run on
   the build machine but include the target's `config.h`, which promises
   NetBSD headers and functions. `samba-host-gcc` is a wrapper that
   force-includes `linux-host.h`, which corrects `config.h`, only for
   compiles with `-D_SAMBA_HOSTCC_`. The ARM code never sees it.

With 3 in place, all 991 configure checks that Samba prints matched the VM's,
except for the paths and versions of build programs.

## Files here

| File | Use |
|---|---|
| `Dockerfile` | builds `smbd` with all the fixes, and compares it |
| `platform/sitecustomize.py` | fixes 3 and 4; put its folder in `PYTHONPATH` for the Samba step only |
| `samba-host-gcc`, `linux-host.h` | fix 5; `HOST_GCC` sets the real compiler (default `gcc-9`) |
| `newer-config-guess.sh` | fix 2; run it after unpacking NetBSD's sources, before the toolchain build |
| `compare.sh BUILT REFERENCE` | says IDENTICAL or DIFFERENT |
| `test.sh` | tests what does not need Docker, in seconds |

## How to repeat it

In the repo's root folder, with Docker (BuildKit, its default builder):

```sh
docker build --progress=plain -f linux-build/Dockerfile --output out/linux .
```

It downloads the sources, applies the fixes above, and builds in
`/root/airport-samba4-build`, the VM's path, so no mapping should be needed.
It brings back, in `out/linux/`:

- `comparison.txt`: IDENTICAL or DIFFERENT, for each `smbd` in `dist/`. A
  difference does not fail the build;
- `smbd`: the stripped result;
- `logs/`: each step's log, the link map and Samba's `config.log`.

Docker keeps each stage (packages, toolchain, libraries, Samba), so a change
to Samba's build script does not build the toolchain again.

**Docker itself has not run this Dockerfile.** Its `COPY` and `RUN` steps were
run by a script on Ubuntu 24.04, from an empty folder, with only the commands,
headers and libraries of the listed packages. That found three missing pieces
(`zlib1g-dev`, `flex` and a `cc` link), added since; after each fix the run
continued from the step that had failed. It gave the reference `smbd`, with
the build path mapped. That run, like the earlier builds, had no root access,
so it built in a folder of 26 characters, like the VM's path. To compare
such a build:

```sh
LC_ALL=C sed 's#/home/user1/airport-build1#/root/airport-samba4-build#g' \
    smbd.stripped | cmp - dist/smbd-4.25.4-1
```

## Times

| Step | NetBSD 10 VM, 3 CPUs | Ubuntu, 1 CPU |
|---|---|---|
| Packages | 3 min 16 s | under 2 min |
| Toolchain, headers, libraries | 6 min 41 s | about 9 min (two runs added up) |
| GMP, nettle, libtasn1, GnuTLS | 1 min 44 s | 1 min 54 s |
| Samba | 6 min 4 s | 4 min 3 s |
| VM starts and image work | about 4 min | none |

One measurement each, with `JOBS=2` on Ubuntu. Both ran on the same Mac, partly
at the same time, so treat these as rough.

## What is proven, and what is not

Proven, on Ubuntu 24.04, aarch64:

- the mapped `smbd` equals the reference byte for byte;
- the toolchain, the four libraries and Samba all build on Linux.

Not proven:

- a build in `/root/airport-samba4-build`, which should match with no mapping;
- an x86-64 Linux host (fix 2 should not be needed there);
- the Dockerfile in Docker: the base image, the `apt-get` step, the stages and
  `--output`. An early try under `proot`, a container stand-in, failed in
  a configure script that worked outside it;
- the Linux-built file on an AirPort. It was not installed on one.

## Next steps

1. Run the Dockerfile and expect `IDENTICAL` with no mapping.
2. Repeat on x86-64.
3. If Linux is to replace the VMs, decide how `scripts/` should name the host
   compiler, so that `/usr/pkg/gcc7` is not needed.

If a build differs, compare the link maps first
(`$BUILD/samba-work/smbd.map` against the VM build's `out/logs/smbd.map`):
that led straight to fix 4. Then look for host checks in Samba's `wscript`
files: `sys.platform` and `os.path.exists("/...")`.
