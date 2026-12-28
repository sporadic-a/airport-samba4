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
against the target's headers, so the build runs in a
**NetBSD 10.2 virtual machine**. Inside it, the build first cross-compiles
NetBSD **7.2**'s toolchain and system libraries (the AirPort's NetBSD 6(ish)
kernel will run NetBSD 7's ARM binaries), then the libraries Samba needs, then `smbd`.
Everything else runs on your own computer, macOS or Linux.

### 0. What you need

- A Mac or Linux computer with `bash`, `curl`, `ssh` and `tar`.
- QEMU. `vm/netbsd-vm.sh` installs it with Homebrew on a Mac; on Linux,
  install it from your distribution (Debian/Ubuntu: `qemu-system-arm
  qemu-efi-aarch64 qemu-utils`, or `qemu-system-x86 qemu-utils` on a PC).
  The VM uses your computer's own CPU type with hardware acceleration (HVF on
  macOS, KVM on Linux): aarch64 on Apple Silicon or ARM Linux, x86_64 on a
  PC.
- Internet access for the VM: the build downloads NetBSD packages and the
  source archives inside it.

Note: The VM CPU type does not change the result, but if you match the CPU type to your host machine, the VM should run much faster.

### 1. Set up the NetBSD VM (once)

```
vm/netbsd-vm.sh install
```

This downloads NetBSD 10.2's installer and starts it in QEMU.
Answer the installer (sysinst) like this:

- install to the larger (40 GB) disk; GPT; whole disk;
- distribution sets: **Full installation without X11** (it includes `comp`,
  the compiler and headers the build needs);
- network: DHCP (autoconfigure); **enable sshd**; set a **root password**;
- finish, then quit QEMU with **Ctrl-a x**.

(aarch64 only: if the VM stops at a `Shell>` prompt instead of booting,
type `FS0:` and then `EFI\BOOT\bootaa64.efi`.)

Then let root log in over SSH, which NetBSD refuses by default:

```
vm/netbsd-vm.sh console        # log in as root, then:
echo 'PermitRootLogin yes' >> /etc/ssh/sshd_config
/etc/rc.d/sshd restart
poweroff                       # then Ctrl-a x
```

From now on, start the VM in the background with `vm/netbsd-vm.sh run`
(check it with `vm/netbsd-vm.sh status`, stop it with `vm/netbsd-vm.sh stop`). Its SSH is at `localhost:2222`.

To reach the VM from another machine, start it with `NET=vmnet vm/netbsd-vm.sh run`
(macOS; needs sudo) and use its own address, port 22.

### 2. Build

With the VM running (`vm/netbsd-vm.sh run`), from this directory: copy what
the build needs into the VM (the scripts, patches, `SOURCES` and `VERSION`,
plus the unit tests and the tool they test), build there, and copy the result
back to `dist/`, named after `VERSION`. Each command
asks for the VM's root password. The VM downloads the source archives itself,
so your computer needs no copy of them.

```
COPYFILE_DISABLE=1 tar -cf - SOURCES VERSION scripts patches tests tools |
    ssh -p 2222 root@localhost 'mkdir -p airport-samba4 && tar -xf - -C airport-samba4'
ssh -p 2222 root@localhost sh airport-samba4/scripts/build.sh
scp -P 2222 root@localhost:airport-samba4-build/samba-stage/smbd.stripped "dist/smbd-$(cat VERSION)"
```

Before you build a changed `smbd` to publish, for example to fix a bug, raise
the build number in `VERSION` (for example `4.25.4-1` to `4.25.4-2`) and delete the old
`dist/smbd-*`, so people who installed the old one can see
there is a new build to install (`<disk>/.samba4/VERSION` on the AirPort
names the installed one), and bug reports say which build they are about.

`scripts/build.sh`, inside the VM:

1. installs the packages the build uses from pkgsrc (`gcc7`, `bison`, Parse::Yapp, `git`, `gmake`, `bash`,
   GNU tools, `python3`, ...);
2. downloads the source archives (`scripts/setup.sh`: about 400 MB, NetBSD
   7.2's source sets, Samba, GMP, nettle, libtasn1, GnuTLS) into
   `downloads/`, accepting each only if its SHA-256 matches `SOURCES`, and
   keeping any already there and correct;
3. runs the build steps, each logged in `~/airport-samba4-build/logs/`:
   - `scripts/build-netbsd.sh`: NetBSD 7.2's cross toolchain and system
     libraries (evbarm/earmv4), the longest step on a first build;
   - `scripts/build-deps.sh`: GMP, nettle, libtasn1 and GnuTLS as static ARM
     libraries;
   - `scripts/build-samba.sh`: Samba's `smbd`, fully static, with
     TimeCapsuleSMB's 63 patches and overlay, its configure options
     and its configure answers recorded on a real device
     (`patches/timecapsulesmb/samba-cross-answers-netbsd7.txt`);
4. runs the unit tests.

### 3. Tests

The first two run automatically during the build; the others are run by hand.

- **During the build:** `build-samba.sh` checks the binary and fails the
  build if any check fails: fully static, no threads or thread-local storage,
  every `*at` call goes through the emulation, data fault-ahead is off and
  `fork` is repaired (the AirPort kernel's quirks), at most 10 MiB stripped.
- **After the build:** `build.sh` runs the unit tests in the VM
  (`python3 -m unittest discover -s tests`; they need the toolchain's
  `nbmakefs`, so on another computer they are skipped).
- **For script development:** `tests/test-install.sh` tests `install.sh`
  without an AirPort.
- **In the VM, after a build** (it uses the archives there; needs network):
  `bash airport-samba4/tests/test-setup.sh airport-samba4/downloads` checks
  that `setup.sh` fetches a missing archive, replaces a corrupt one and
  keeps good ones.

### 4. The result

`dist/smbd-VERSION` (about 10 MB, stripped), where `VERSION` (the file at
the top of this repo, the one place the version is set) is Samba's version,
then a build number, raised when the binary changes for the same Samba version
(back to 1 for a new Samba version). `scripts/install.sh` installs it. The
repo ships a built copy there, so installing needs no build. In the VM it is
`~/airport-samba4-build/samba-stage/smbd.stripped`, next to `smbd` with
symbols, for debugging.

### Updating a version

The source archives are pinned to exact versions on purpose: TimeCapsuleSMB's
Samba patches and configure answers were made for Samba 4.25, its GnuTLS
patch for GnuTLS 3.8.5, and exact pins keep the build reproducible. Change a
version deliberately (for example for a Samba security release), never by
accepting whatever is newest:

1. Download the new archive and check it against its project's signature or
   published checksum, once.
2. Record it:
   - Samba: the new version in `VERSION`, with build number 1 (`4.26.0-1`);
     the libraries: the archive name and URL in `scripts/build-deps.sh` and
     `scripts/setup.sh`;
   - `SOURCES`: its SHA-256 and file name.
3. Rebuild. For Samba or GnuTLS, the patches must still apply: the build
   checks each with `git apply --check` and stops if one does not. A new
   Samba also needs configure answers made for it.
4. Remove the old `dist/smbd-*`, test the new one on an AirPort, and commit.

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
