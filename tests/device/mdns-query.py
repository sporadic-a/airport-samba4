"""Ask a host's mDNS responder directly (unicast to port 5353) which instances
of a service type it advertises. Exit 0 if there is at least one.

Usage: python3 mdns-query.py HOST TYPE   e.g. 10.0.1.1 _smb._tcp
Prints each instance and its TXT strings.
"""
import socket, struct, sys

def qname(name):
    return b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\0"

def read_name(msg, off):
    labels = []
    while True:
        n = msg[off]
        if n & 0xC0 == 0xC0:
            ptr = struct.unpack(">H", msg[off:off + 2])[0] & 0x3FFF
            return ".".join(labels + [read_name(msg, ptr)[0]]).strip("."), off + 2
        off += 1
        if n == 0:
            return ".".join(labels), off
        labels.append(msg[off:off + n].decode(errors="replace"))
        off += n

def ask(host, name, qtype):
    """Answers of type qtype for name: PTR targets or TXT strings."""
    query = struct.pack(">HHHHHH", 0x1234, 0, 1, 0, 0, 0) + qname(name) + struct.pack(">HH", qtype, 1)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(3)
    s.sendto(query, (host, 5353))
    try:
        msg = s.recv(9000)
    except socket.timeout:
        return None
    ancount = struct.unpack(">H", msg[6:8])[0]
    off = read_name(msg, 12)[1] + 4
    out = []
    for _ in range(ancount):
        _, off = read_name(msg, off)
        rtype, _, _, rdlen = struct.unpack(">HHIH", msg[off:off + 10]); off += 10
        if rtype == qtype == 12:
            out.append(read_name(msg, off)[0])
        elif rtype == qtype == 16:
            i = off
            while i < off + rdlen:
                n = msg[i]; out.append(msg[i + 1:i + 1 + n].decode(errors="replace")); i += 1 + n
        off += rdlen
    return out

host, svc = sys.argv[1], sys.argv[2]
found = ask(host, svc + ".local", 12)
if found is None:
    print(f"{svc}: no answer"); sys.exit(1)
print(f"{svc}: " + (", ".join(found) if found else "none"))
for inst in found:
    txt = ask(host, inst, 16) or []
    print(f"  TXT {inst}: " + " | ".join(t for t in txt if t))
sys.exit(0 if found else 1)
