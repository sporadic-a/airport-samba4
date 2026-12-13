r"""SMB round-trip test against the AirPort's smbd.

Usage: python3 smb-roundtrip.py SERVER USER PASSWORD SHARE   (needs smbprotocol)
Connects to \\SERVER\SHARE, writes and reads back 4 MiB of random data, makes
a folder with a small text file, and lists the share.
"""
import os, sys, smbclient
srv, user, password, sharename = sys.argv[1:5]
sess = smbclient.register_session(srv, username=user, password=password)
print("dialect: 0x%04x" % sess.connection.dialect, "signed:", sess.signing_required, "encrypted:", sess.encrypt_data)
share = r"\\%s\%s" % (srv, sharename)
data = os.urandom(4 * 1024 * 1024)
with smbclient.open_file(share + r"\hello.bin", mode="wb") as f:
    f.write(data)
with smbclient.open_file(share + r"\hello.bin", mode="rb") as f:
    back = f.read()
print("4 MiB write/read-back identical:", back == data)
smbclient.makedirs(share + r"\folder", exist_ok=True)
with smbclient.open_file(share + r"\folder\note.txt", mode="w") as f:
    f.write("hello from airport-samba4\n")
print("listing:", sorted(smbclient.listdir(share)))
print("note:", smbclient.open_file(share + r"\folder\note.txt").read().strip())
