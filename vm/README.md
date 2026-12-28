# vm/: the NetBSD build machines

`smbd` for the AirPort is built inside NetBSD 10. NetBSD 10 cross-compiles
NetBSD 7.2's toolchain for the AirPort's ARM CPU, and then Samba with it.
The one build command, on your own computer and on GitHub, is
`scripts/build.sh OUTDIR`, and it builds in two VMs:

| VM | Runs | Does |
|---|---|---|
| 1 (`scripts/prepare-build-image.sh`) | only when there is no build image for these files | boots NetBSD's official image, installs the build's packages, builds NetBSD 7.2's toolchain and the libraries, and saves its disk as the **build image**, `build-image-<key>.qcow2` |
| 2 (`scripts/build.sh`) | every build | boots the build image and builds Samba |

The key is a hash of everything that goes into the build image, so VM 1
runs again only when one of those changes. On Apple Silicon, VM 1 takes
about 20 minutes and makes an image of about 900 MB; VM 2 takes about 5.

The scripts here run them:

- `fetch-image.sh` fetches NetBSD's official image for the computer's CPU,
  once, checked against a pinned SHA-512;
- `start-netbsd.sh`, `run-in-netbsd.sh` and `stop-netbsd.sh` start a
  throwaway NetBSD VM, run commands in it, and stop it.

## Starting, running in and stopping a VM

```
vm/start-netbsd.sh [--scratch GB] IMAGE INDIR    boot it; copy INDIR in
vm/run-in-netbsd.sh COMMAND...                   run one command in it
vm/stop-netbsd.sh [--save-disk FILE] OUTDIR      bring $OUT back; stop it
```

`start-netbsd.sh` boots a fresh copy of IMAGE in the background: NetBSD's own
official image, unchanged (`arm64.img` on ARM, the amd64 live image on PCs
and GitHub), or a build image. The image is for the computer's CPU, so it
always runs at full speed, and it never changes itself. The VM keeps running
while `run-in-netbsd.sh` runs commands in it, each one SSH call, as root, so
each stage of a build can be its own step (on GitHub, its own step of the
job). `stop-netbsd.sh` copies back what the commands wrote to `$OUT`, and
powers the VM off. The running VM's details (its SSH key, disks and console
log) live in `~/.cache/airport-samba4/vm/` until then.

How it gets in without changing the image:

1. **The key.** QEMU tells NetBSD it is running in a cloud: Amazon's on
   amd64, Oracle's on ARM, because those are what each image checks for.
   NetBSD's own start-up script for clouds (`ec2_init`) then asks the usual
   cloud address for an SSH key. `cloud-metadata.py` answers with a key made
   for this VM.
2. **The space.** The virtual disk is bigger than the image. On its first
   boot, NetBSD grows its file system to fill it and restarts once.
3. **Files in.** `scp` copies `INDIR` into the VM, as `~/in`.
4. **Commands.** Each `run-in-netbsd.sh` is one SSH login, running one
   command as root in `~/in`. Nothing is typed into the VM's console.
5. **Files out.** `scp` copies back what the commands wrote to `$OUT`, and
   the VM powers off.

For VM 1, two options:

- **`--scratch GB`** adds a second, empty disk, thrown away afterwards.
  `scripts/mount-scratch-disk.sh` makes it a file system inside NetBSD, and
  VM 1 lays folders of it over the ones that fill with throwaway files (the
  sources, object files and downloads), so they never reach the VM's own disk.
- **`--save-disk FILE`** saves the VM's disk afterwards, compressed, as a new
  image: the build image. As the throwaway files never reached it, it holds
  only what was installed.

### Reaching the VM from another machine (macOS)

With `NET=vmnet` (macOS only), the VM also gets a second network card on
macOS's shared network, so another machine on that network can SSH straight
into it (for example to follow a build): QEMU then runs under `sudo`, the
VM's details, its key included, go to `out/vm/` in this repo instead of
`~/.cache/airport-samba4/vm/`, and the VM is also at that network's `.2`
address, written to `out/vm/address`:

```
NET=vmnet scripts/build.sh out
ssh -i out/vm/key opc@$(cat out/vm/address)
```

The VM's default route then goes through that card (its key and DNS still
come over the first one).

## Tests

- `tests/test-netbsd-vm.sh` starts NetBSD, runs commands in it (it keeps
  running between them), and expects `NetBSD`, root and its files back.
- `tests/test-build-image-in-netbsd.sh` checks the scratch disk and a saved
  disk, in two short boots.

Both VMs have run on macOS with the ARM image (NetBSD 10.2, hardware
acceleration), giving the released `smbd` byte for byte; that was before
the split into start, run and stop, which has not run in a VM yet. The amd64 image is
NetBSD 10.2's too, checked against the SHA-512 NetBSD publishes, but has not
yet been booted in this setup.

NetBSD publishes a SHA-512 for the amd64 image but not for `arm64.img.gz`.
`fetch-image.sh` pins the SHA-512 of the copy downloaded from NetBSD's
server on 2026-12-28, so it only proves later downloads are the same file.

## On GitHub

The build workflow runs the same `scripts/build.sh`, with hardware
acceleration (KVM). The build image is stored on the pre-release
`build-images`; only a run on `main` stores one, and GitHub attests it. A
build uses a stored image only if that attestation says this workflow made
it on `main`, so a pull request can never supply one. This has not run on
GitHub yet.
