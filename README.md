# airport-samba4

A modern Samba 4 file server for the obsolete Apple AirPort, so that current Macs can use the AirPort's disks again.

This is a build of Samba 4 for the AirPort, with automatic startup scripts. Nothing more than that.

It builds on research performed by the [TimeCapsuleSMB](https://github.com/jamesyc/TimeCapsuleSMB) group and others for information about a
NetBSD 7 build system and their Samba patches.

Tested on an AirPort Extreme 802.11ac (A1521), firmware 7.7.9.

## Installation

#### You need:

- an Apple AirPort, that you know the device password for
- [airport-acp](https://github.com/sporadic-a/airport-acp) to enable SSH on the AirPort (other tools can also do this)
- **a USB disk attached to it, formatted as Mac OS Extended (Journaled) with
  a GUID partition map** (Disk Utility on a Mac can format it).

#### Steps:
1. Turn on SSH on the AirPort with
   [airport-acp](https://github.com/sporadic-a/airport-acp)'s `enable_ssh.py`
   (or another tool). This reboots the AirPort.
2. In AirPort Utility, turn on **File Sharing** for the disk and choose
   "With device password" or "With a disk password".
3. Install from your computer:

   ```
   scripts/install.sh AIRPORT_ADDRESS
   ```

   It asks for the AirPort's device password, installs Samba, starts it and checks it is running. From then on, the new smbd is started
   automatically at every boot.

## What is Installed on the AirPort

| Where | What |
|---|---|
| `/mnt/Flash/rc.local` | boot hook (`files/rc.local`); `/etc/rc` sources it |
| `<disk>/.samba4/` | `bin/smbd`, `VERSION` (the installed build's name), `etc/smb.conf` + `etc/smb-share.conf` templates, `start-samba.sh`, `private/username.map` |
| `/tmp/airport-samba4-boot.log`, `/tmp/samba-watcher.log` | logs (RAM; the watcher's is kept under 64 KB) |

`smbd` itself does not log, to spare the disk (it may be an SSD). To turn its
log on, create the folder `<disk>/.samba4/logs/` and restart the AirPort;
delete the folder to turn it off again.

## Rebuilding samba4 binary

The build runs in a **Linux container** (Ubuntu 24.04, from
`linux-build/Dockerfile`). In it, the build first cross-compiles NetBSD
**9.5**'s toolchain and system libraries, then the libraries Samba needs, then
`smbd`. (The AirPort's NetBSD 6(ish) kernel runs NetBSD 7.2's ARM binaries;
NetBSD 9.5's are not tested on an AirPort yet.) GitHub runs the same Dockerfile for releases (see "Releases" below);
build it yourself to test a change before you commit it.

Samba's cross build runs some of its tools on the build machine, against the
target's headers and configure results. On Linux, a few of those leak the
build machine into the result; `linux-build/` corrects them (each fix is
explained in its own file), and the result is the same `smbd`, byte for byte, as the
NetBSD-hosted build that made `dist/smbd-4.25.4-1`.

### 0. What you need

- A Mac or Linux computer with `bash`, `git` and Docker (Docker Desktop,
  Colima, OrbStack, or Docker Engine on Linux). Docker's old builder works;
  BuildKit is not needed. The CPU type does not change the result: Apple
  Silicon (arm64) gives the same `smbd` as `dist/`.
- Internet access: the build downloads Ubuntu's packages and the source
  archives.

### 1. Build

```
scripts/build.sh out
```

This builds the Dockerfile's stages, then brings back `out/smbd`,
`out/comparison.txt` (IDENTICAL or DIFFERENT, for each `smbd` in `dist/`)
and the build logs in `out/logs/`. Docker keeps each stage, so a second
build starts at the first stage whose files changed:

1. **packages:** Ubuntu's packages for the build;
2. **toolchain:** `scripts/build-toolchain.sh`, NetBSD 9.5's cross toolchain
   and system libraries (evbarm/earmv4), from NetBSD 9.5's source sets
   (about 330 MB);
3. **libraries:** `scripts/build-libraries.sh`, zlib, GMP, nettle, libtasn1
   and GnuTLS as static ARM libraries;
4. **samba:** `scripts/build-samba.sh`, Samba's `smbd`, fully static, with
   TimeCapsuleSMB's 63 patches and overlay, its configure options
   and its configure answers recorded on a real device
   (`patches/timecapsulesmb/samba-cross-answers-netbsd7.txt`);
5. **compare:** the unit tests, and the comparison with `dist/`.

Each build step downloads the source archives it needs
(`scripts/fetch-sources.sh`, accepting each only if its SHA-256 matches
`SOURCES`), and logs its output, its status lines shown as it goes.

Install the result on a test AirPort with
`scripts/install.sh AIRPORT_ADDRESS out/smbd`.

### 2. Tests

- **During the build:** `build-samba.sh` checks what needs the build tree
  (the link map and `smbd`'s symbols) and fails the build if any check
  fails: no threads (`libpthread`), every `*at` call goes through the
  emulation, data fault-ahead is off and `fork` is repaired (the AirPort
  kernel's quirks).
- **Testing the result:** `scripts/test-smbd.sh` checks the final,
  stripped `smbd` is a 32-bit ARM executable, statically linked, with no
  thread-local storage, built from the Samba version `SOURCES` names, and
  within the 10 MiB that fit the AirPort's RAM disk. `scripts/build.sh` runs it at the end of a build, and the workflow
  runs it as its `test-smbd` job.
- **After the build:** the Dockerfile's last stage runs the unit tests
  (`python3 -m unittest discover -s tests`; they need the toolchain's
  `nbmakefs`, so on another computer they are skipped).
- **For script development, without an AirPort or Docker** (seconds; the
  workflow runs these on every pull request): `tests/test-install.sh`,
  `test-version.sh`, `test-build.sh` (with a stand-in for Docker),
  `test-build-toolchain.sh`, `test-fetch-sources.sh`,
  `test-smbd-checks.sh` and `linux-build/test.sh`.
- **With the source archives here** (`scripts/fetch-sources.sh` fetches them; needs
  network): `bash tests/test-fetch-sources-online.sh downloads` checks that `fetch-sources.sh`
  fetches a missing archive, replaces a corrupt one and keeps good ones.

### 3. The result

`out/smbd` (about 10 MB, stripped). The repo ships a built copy in `dist/`,
which `scripts/install.sh` installs, so installing needs no build.

### Releases

GitHub builds, tests and releases `smbd` by itself
(`.github/workflows/build.yml`). Work on a branch in this repo and open a
pull request to `main`:

- **Every pull request** runs the script tests (seconds).
- **A pull request that changes what goes into `smbd`** (`SOURCES`, the
  patches, the build scripts) also builds it with `linux-build/Dockerfile`, tests
  the result, and attests that the workflow built it. Check a downloaded file
  with `gh attestation verify FILE --repo sporadic-a/airport-samba4`.
- **Merging a change to `SOURCES`** releases the pull request's tested `smbd`
  as `v<samba>-<build>`, with `smbd-<samba>-<build>` and its SHA-256. If there
  is no tested build of exactly the merged files, it builds one first.

The Samba version is the one `SOURCES` names, the one place it is set; the
build number is 1 for a new Samba version, else one more than the last
release's. To release a change that is not in `SOURCES` (a patch, a build
script), or to retry a failed run, run the workflow by hand from the Actions
tab: it releases the next build number. Pull requests from forks are ignored.

To save time, GitHub's Actions cache keeps the Dockerfile's stages, so
later builds only build what changed (usually only Samba). A run on `main`
uses only caches made on `main`; a pull request's own caches are kept for its
branch only.

### Updating a version

The source archives are pinned to exact versions on purpose: TimeCapsuleSMB's
Samba patches and configure answers were made for Samba 4.25, its GnuTLS
patch for GnuTLS 3.8.5, and exact pins keep the build reproducible. Change a
version deliberately (for example for a Samba security release), never by
accepting whatever is newest:

1. Download the new archive and check it against its project's signature or
   published checksum, once.
2. Record it:
   - `SOURCES`: its SHA-256 and file name (for Samba, that is all: the
     version comes from the file name);
   - the libraries: also the archive name and URL in `scripts/build-libraries.sh`
     and `scripts/fetch-sources.sh`.
3. Build it yourself and test it on an AirPort. For Samba or GnuTLS, the
   patches must still apply: the build checks each with `git apply --check`
   and stops if one does not. A new Samba also needs configure answers made
   for it.
4. Commit: GitHub builds, tests and releases it (see "Releases").

This build uses NetBSD 9.5, for the fixes in its C library since NetBSD
7.2. The Samba patches and configure answers in `patches/` target NetBSD 7.2, whose
libraries work on the AirPort; NetBSD 10's fail there, and NetBSD 9.5's are
not tested on an AirPort yet. NetBSD 10 adds kernel calls that NetBSD 6 does
not have (for example `__statvfs190`); `build-samba.sh` checks that `smbd`
uses none of the calls NetBSD 9 adds. NetBSD 9.5's libc also brings
thread-local storage, which NetBSD 7.2's static libc could not run: the build
uses libc's older malloc (`HAVE_JEMALLOC=100`) and a stand-in for `exit()`'s
C++ `thread_local` hook, so that `smbd` still has none.

## How the scripts on the AirPort work

Apple's way, with Apple's SMB server swapped out:

- With **File Sharing on** in AirPort Utility, Apple's `diskd` lists one share
  per disk, named after the disk's volume name (`/etc/cifs/cs_cfg.txt`), and
  advertises it over Bonjour (`_smb._tcp`, and `_adisk._tcp` for Time
  Machine). Renaming the disk renames the share.
- Our `smbd` replaces Apple's `wcifsfs` on port 445 and serves exactly
  `diskd`'s shares. `diskd` mounts the disks for us (RPC `diskd.useVolume`,
  as Apple's own servers do), so it stays their owner.
- The password is AirPort Utility's: the **disk password** when one is set,
  otherwise the **device password** (user name: anything). "With accounts"
  mode is not supported; it falls back to the device password.
- A watcher checks every 10 seconds: it keeps `wcifsfs` down, re-requests
  disks `diskd` dropped (an AirPort Utility save restarts `diskd`), follows
  share-list changes (smbd reloads), and follows password changes. Allow about
  30 seconds after an AirPort Utility save.
- `smbd` and Samba's state run from RAM (`/mnt/Samba`, `/mnt/Memory`,
  `/mnt/Locks`), because Apple may unmount or sleep the disk.

## Known bugs and missing features

- **"With accounts" disk sharing (a user name and password per account) is
  not implemented.** In that mode Samba falls back to the device password and
  ignores the accounts.
- **The build runs as root inside its container** (needed for installing
  packages, and for the build folder `/root/airport-samba4-build`, whose path
  `smbd` contains).

## Credits

- Many thanks to James Chang for
  [TimeCapsuleSMB](https://github.com/jamesyc/TimeCapsuleSMB): the Samba and
  GnuTLS patches and configure answers in `patches/timecapsulesmb/`, the
  data-segment check in `scripts/lib/`, and his research into the quirks of Apple's
  NetBSD 6 kernel. Building on his work saved a lot of headscratching and made
  this project much easier. While my project builds on their work under the GPL,
  my project does not make any claims of affiliation with TimeCapsuleSMB.
- Artem Naluzhnyy: `smb3 directory leases = no`, which stops recursive
  directory listings being silently cut short (TimeCapsuleSMB pull request #297).
- Blair: the SMB3 signing and encryption algorithm order, measured on these
  devices, which cuts the CPU cost of signed transfers (TimeCapsuleSMB pull
  request #390).

airport-samba4 is an independent project, not affiliated with or endorsed by
the Samba Team, TimeCapsuleSMB or their authors. AirPort, Time Machine and
Mac are trademarks of Apple Inc. This project is not affiliated with Apple,
and distributes no Apple code or binaries.

## Licence

GPLv3 (`LICENSE`)
