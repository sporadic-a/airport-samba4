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

Samba's cross build runs some of its tools with the build machine's compiler
against the target's headers, so the build runs in a **NetBSD 10 virtual
machine**, started fresh for each build from NetBSD's own official image.
Inside it, the build first cross-compiles NetBSD **7.2**'s toolchain and
system libraries (the AirPort's NetBSD 6(ish) kernel will run NetBSD 7's ARM
binaries), then the libraries Samba needs, then `smbd`. GitHub runs the same
command for releases (see "Releases" below); build it yourself to test a
change before you commit it.

### 0. What you need

- A Mac or Linux computer with `bash`, `curl`, `git`, `ssh` and `python3`.
- QEMU: `brew install qemu` on a Mac; on Debian/Ubuntu, `qemu-system-arm
  qemu-efi-aarch64 qemu-utils` on an ARM computer, `qemu-system-x86
  qemu-utils` on a PC. The VM uses your computer's own CPU type with hardware
  acceleration (HVF on macOS, KVM on Linux). The CPU type does not change
  the result: builds on Apple Silicon (arm64) and on GitHub's x86 runners
  (amd64) have given the same `smbd`, byte for byte.
- Internet access: the build downloads NetBSD's image, its packages and the
  source archives.

### 1. Build

```
scripts/build.sh out
```

This builds in two NetBSD VMs, under QEMU, each booted fresh and thrown away
afterwards, and brings back `out/smbd` and the build logs in `out/logs/`:

1. **VM 1, only when needed,** makes the *build image*: it boots NetBSD's
   official image for your computer's CPU (fetched once and checked against
   its SHA-512), installs the build's packages, builds NetBSD 7.2's toolchain
   and the libraries, and saves its disk as
   `~/.cache/airport-samba4/build-image-<key>.qcow2` (about 900 MB). The key
   is a hash of everything that goes into the image, so VM 1 runs again only
   when one of those changes. On Apple Silicon this takes about 20 minutes.
2. **VM 2, every build,** boots the build image and builds Samba on a copy
   of this directory: about 5 minutes.

`vm/README.md` explains how the VMs run unattended.

Install the result on a test AirPort with
`scripts/install.sh AIRPORT_ADDRESS out/smbd`.

What runs inside NetBSD, each step logged, its status lines shown as it
goes. Each build step downloads the source archives it needs
(`scripts/fetch-sources.sh`, accepting each only if its SHA-256 matches
`SOURCES`):

- **VM 1,** `scripts/prepare-in-netbsd.sh`, with everything it throws away
  (sources, object files, downloads) on a scratch disk, so the saved image
  holds only what was installed:
  1. installs the packages the build uses from pkgsrc, listed with their
     reasons in `scripts/build-packages.txt`;
  2. `scripts/build-toolchain.sh`: NetBSD 7.2's cross toolchain and system
     libraries (evbarm/earmv4), from NetBSD 7.2's source sets (about 330 MB);
  3. `scripts/build-libraries.sh`: GMP, nettle, libtasn1 and GnuTLS as static
     ARM libraries.
- **VM 2,** `scripts/build-in-netbsd.sh`:
  1. `scripts/build-samba.sh`: Samba's `smbd`, fully static, with
     TimeCapsuleSMB's 63 patches and overlay, its configure options
     and its configure answers recorded on a real device
     (`patches/timecapsulesmb/samba-cross-answers-netbsd7.txt`);
  2. runs the unit tests.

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
- **After the build:** `build-in-netbsd.sh` runs the unit tests in the VM
  (`python3 -m unittest discover -s tests`; they need the toolchain's
  `nbmakefs`, so on another computer they are skipped).
- **For script development, without an AirPort or a VM** (seconds; the
  workflow runs these on every pull request): `tests/test-install.sh`,
  `test-version.sh`, `test-build.sh` (the two VMs, with stand-ins),
  `test-build-toolchain.sh`, `test-fetch-sources.sh`,
  `test-cloud-metadata.sh` and `test-smbd-checks.sh`.
- **In a real VM** (a few minutes each): `tests/test-netbsd-vm.sh` starts
  NetBSD, runs commands in it and stops it; `test-build-image-in-netbsd.sh`
  checks the scratch disk and a saved, rebooted disk.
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

- **Every pull request** runs the script tests (seconds, no VM).
- **A pull request that changes what goes into `smbd`** (`SOURCES`, the
  patches, the build scripts) also builds it with `scripts/build.sh`, tests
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

To save time, the build image (VM 1's work: the packages, NetBSD 7.2's
toolchain and the libraries) is kept on the pre-release `build-images`, which
is storage, not a release, and later builds only build Samba. Only a run on
`main` stores one, and a build uses a stored image only if GitHub's
attestation shows this workflow made it on `main`, so a pull request can
never supply one.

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

NetBSD 7.2 stays: it is what TimeCapsuleSMB's patches and configure answers
target. NetBSD 10's libraries fail on the AirPort; 8 and 9 are untested.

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
- **The build runs as root inside the NetBSD VM** (needed for installing
  packages, not for building). The VM is meant to be a dedicated build
  machine.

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
