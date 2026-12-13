#!/usr/bin/env python3
"""Read-only reader for little-endian FFSv1 (UFS1) filesystem images, such as
the root filesystem embedded in the AirPort's firmware kernel. Lists and
extracts files without mounting (which needs root).

    ffs_read.py list IMAGE           list every path with inode, mode and size
    ffs_read.py extract IMAGE DIR    copy files, directories and symlinks out
"""
import os
import stat
import struct
import sys
from collections import namedtuple

SBLOCK = 8192           # UFS1 superblock offset
FS_UFS1_MAGIC = 0x011954
DINODE1_SIZE = 128
NDADDR, NIADDR = 12, 3
MAXSYMLINKLEN = (NDADDR + NIADDR) * 4   # short symlinks live in the block pointers
ROOTINO = 2

Entry = namedtuple("Entry", "path inode mode nlink size link_target")


class FFS:
    def __init__(self, data):
        self.data = data
        sb = SBLOCK
        if struct.unpack_from("<i", data, sb + 1372)[0] != FS_UFS1_MAGIC:
            raise ValueError("not a little-endian FFSv1 (UFS1) image")
        (self.iblkno,) = struct.unpack_from("<i", data, sb + 16)
        self.cgoffset, self.cgmask = struct.unpack_from("<ii", data, sb + 24)
        self.bsize, self.fsize, self.frag = struct.unpack_from("<iii", data, sb + 48)
        (self.inopb,) = struct.unpack_from("<i", data, sb + 120)
        self.ipg, self.fpg = struct.unpack_from("<ii", data, sb + 184)
        self.nindir = self.bsize // 4

    def _inode_offset(self, ino):
        cg = ino // self.ipg
        cgstart = self.fpg * cg + self.cgoffset * (cg & ~self.cgmask)
        fsba = cgstart + self.iblkno + ((ino % self.ipg) // self.inopb) * self.frag
        return fsba * self.fsize + (ino % self.inopb) * DINODE1_SIZE

    def inode(self, ino):
        off = self._inode_offset(ino)
        mode, nlink = struct.unpack_from("<Hh", self.data, off)
        (size,) = struct.unpack_from("<Q", self.data, off + 8)
        blocks = struct.unpack_from("<15i", self.data, off + 40)
        return mode, nlink, size, blocks, self.data[off + 40:off + 40 + MAXSYMLINKLEN]

    def _block_pointers(self, blocks):
        yield from blocks[:NDADDR]
        for level, ptr in enumerate(blocks[NDADDR:], start=1):
            yield from self._indirect(ptr, level)

    def _indirect(self, ptr, level):
        if ptr == 0:
            # A hole: every block under it is empty.
            yield from [0] * (self.nindir ** level)
            return
        off = ptr * self.fsize
        for p in struct.unpack_from("<%di" % self.nindir, self.data, off):
            if level == 1:
                yield p
            else:
                yield from self._indirect(p, level - 1)

    def read(self, ino):
        mode, _, size, blocks, inline = self.inode(ino)
        if stat.S_ISLNK(mode) and size < MAXSYMLINKLEN:
            return inline[:size]
        out = bytearray()
        for ptr in self._block_pointers(blocks):
            if len(out) >= size:
                break
            want = min(self.bsize, size - len(out))
            if ptr == 0:
                out += bytes(want)
            else:
                out += self.data[ptr * self.fsize:ptr * self.fsize + want]
        return bytes(out)

    def listdir(self, ino):
        data = self.read(ino)
        pos = 0
        while pos + 8 <= len(data):
            fileno, reclen, _dtype, namlen = struct.unpack_from("<IHBB", data, pos)
            if reclen == 0:
                break
            if fileno:
                name = data[pos + 8:pos + 8 + namlen].decode("utf-8", "replace")
                if name not in (".", ".."):
                    yield name, fileno
            pos += reclen

    def walk(self, ino=ROOTINO, path=""):
        for name, child in sorted(self.listdir(ino)):
            mode, nlink, size, _, _ = self.inode(child)
            p = path + "/" + name
            target = self.read(child).decode("utf-8", "replace") if stat.S_ISLNK(mode) else None
            yield Entry(p, child, mode, nlink, size, target)
            if stat.S_ISDIR(mode):
                yield from self.walk(child, p)


def load(path):
    with open(path, "rb") as f:
        return FFS(f.read())


def extract(fs, dest):
    """Copy directories, regular files (hard links kept) and symlinks into dest."""
    os.makedirs(dest, exist_ok=True)
    seen = {}
    for e in fs.walk():
        out = os.path.join(dest, e.path.lstrip("/"))
        if stat.S_ISDIR(e.mode):
            os.makedirs(out, exist_ok=True)
        elif stat.S_ISLNK(e.mode):
            os.symlink(e.link_target, out)
        elif stat.S_ISREG(e.mode):
            if e.inode in seen:
                os.link(seen[e.inode], out)
            else:
                with open(out, "wb") as f:
                    f.write(fs.read(e.inode))
                os.chmod(out, stat.S_IMODE(e.mode) | stat.S_IRUSR | stat.S_IWUSR)
                seen[e.inode] = out
        # Device nodes, FIFOs and sockets are listed but not created.


def main(argv):
    if len(argv) >= 2 and argv[0] == "list":
        for e in load(argv[1]).walk():
            extra = " -> " + e.link_target if e.link_target is not None else ""
            print("%7d %s %3d %10d %s%s" % (e.inode, stat.filemode(e.mode), e.nlink,
                                            e.size, e.path, extra))
    elif len(argv) == 3 and argv[0] == "extract":
        extract(load(argv[1]), argv[2])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
