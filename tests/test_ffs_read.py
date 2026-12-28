"""Tests for tools/ffs_read.py, using small FFS images made with NetBSD's own
makefs (nbmakefs from the cross toolchain, scripts/build-toolchain.sh)."""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import ffs_read  # noqa: E402

MAKEFS = os.path.join(os.environ.get("BUILD", os.path.expanduser("~/airport-samba4-build")),
                      "tools", "bin", "nbmakefs")


def make_image(tree, options="version=1,bsize=4096,fsize=512"):
    """Build an FFS image of directory `tree`; return its path."""
    fd, image = tempfile.mkstemp(suffix=".ffs")
    os.close(fd)
    subprocess.run([MAKEFS, "-t", "ffs", "-B", "le", "-o", options, image, tree],
                   check=True, capture_output=True)
    return image


@unittest.skipUnless(os.access(MAKEFS, os.X_OK), "needs nbmakefs from step 1")
class FFSReadTest(unittest.TestCase):
    def setUp(self):
        self.tree = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.tree, "etc", "rc.d"))
        os.makedirs(os.path.join(self.tree, "bin"))
        self.small = b"hello\n"
        # Big enough to need indirect blocks: 12 direct 4 KB blocks = 48 KB.
        self.big = bytes((i * 7) % 251 for i in range(300 * 1024))
        with open(os.path.join(self.tree, "etc", "motd"), "wb") as f:
            f.write(self.small)
        # A top-level file that sorts first, as /.editrc does in the firmware.
        with open(os.path.join(self.tree, ".profile"), "wb") as f:
            f.write(self.small)
        with open(os.path.join(self.tree, "bin", "crunched"), "wb") as f:
            f.write(self.big)
        os.link(os.path.join(self.tree, "bin", "crunched"), os.path.join(self.tree, "bin", "ls"))
        os.symlink("../etc/motd", os.path.join(self.tree, "bin", "short-link"))
        os.symlink("x" * 100, os.path.join(self.tree, "bin", "long-link"))
        self.image = make_image(self.tree)
        self.fs = ffs_read.load(self.image)

    def tearDown(self):
        os.unlink(self.image)
        shutil.rmtree(self.tree)

    def entries(self):
        return {e.path: e for e in self.fs.walk()}

    def test_lists_all_paths(self):
        paths = set(self.entries())
        self.assertTrue({"/etc", "/etc/rc.d", "/etc/motd", "/bin", "/bin/crunched",
                         "/bin/ls", "/bin/short-link", "/bin/long-link"} <= paths)

    def test_reads_small_and_large_files(self):
        e = self.entries()
        self.assertEqual(self.fs.read(e["/etc/motd"].inode), self.small)
        self.assertEqual(self.fs.read(e["/bin/crunched"].inode), self.big)

    def test_hard_links_share_an_inode(self):
        e = self.entries()
        self.assertEqual(e["/bin/ls"].inode, e["/bin/crunched"].inode)
        self.assertEqual(e["/bin/ls"].nlink, 2)

    def test_symlinks_inline_and_in_blocks(self):
        e = self.entries()
        self.assertEqual(e["/bin/short-link"].link_target, "../etc/motd")
        self.assertEqual(e["/bin/long-link"].link_target, "x" * 100)

    def test_extract_recreates_tree(self):
        out = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, out)
        ffs_read.extract(self.fs, out)
        with open(os.path.join(out, "bin", "crunched"), "rb") as f:
            self.assertEqual(f.read(), self.big)
        self.assertEqual(os.readlink(os.path.join(out, "bin", "short-link")), "../etc/motd")
        self.assertEqual(os.stat(os.path.join(out, "bin", "ls")).st_ino,
                         os.stat(os.path.join(out, "bin", "crunched")).st_ino)

    def test_extract_creates_missing_destination(self):
        parent = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, parent)
        out = os.path.join(parent, "new")
        ffs_read.extract(self.fs, out)
        with open(os.path.join(out, "etc", "motd"), "rb") as f:
            self.assertEqual(f.read(), self.small)


if __name__ == "__main__":
    unittest.main()
