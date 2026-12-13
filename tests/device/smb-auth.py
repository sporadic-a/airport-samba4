r"""Check which passwords the AirPort's smbd accepts.

Usage: python3 smb-auth.py SERVER SHARE GOOD BAD   (user root; needs smbprotocol)
Passes when GOOD logs in to \\SERVER\SHARE and BAD is refused.
"""
import sys, uuid
from smbprotocol.connection import Connection
from smbprotocol.session import Session
from smbprotocol.tree import TreeConnect

def login(server, share, password):
    conn = Connection(uuid.uuid4(), server, 445)
    conn.connect()
    try:
        sess = Session(conn, "root", password)
        sess.connect()
        TreeConnect(sess, r"\\%s\%s" % (server, share)).connect()
        return True
    except Exception as e:
        return False
    finally:
        conn.disconnect()

server, share, good, bad = sys.argv[1:5]
ok_good, ok_bad = login(server, share, good), login(server, share, bad)
print(f"good password accepted: {ok_good}; bad password accepted: {ok_bad}")
ok = ok_good and not ok_bad
print("PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
