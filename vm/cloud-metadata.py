#!/usr/bin/env python3
"""Answer one HTTP request as a cloud's metadata service would, for NetBSD's
/etc/rc.d/ec2_init: its hostname and the SSH key it installs. Amazon EC2's
addresses (amd64: user ec2-user) and Oracle Cloud's (aarch64: user opc).
QEMU runs this once per connection to 169.254.169.254:80 (vm/start-netbsd.sh),
with the connection on stdin and stdout.

    cloud-metadata.py KEY.pub
"""
import sys

KEY = open(sys.argv[1]).read().strip()
ANSWERS = {
    "/latest/meta-data/hostname": "netbsd-run",
    "/latest/meta-data/public-keys/0/openssh-key": KEY,
    "/opc/v1/instance/hostname": "netbsd-run",
    "/opc/v1/instance/metadata/ssh_authorized_keys": KEY,
    # ec2_init also asks OpenStack's address for a random seed; an empty
    # answer has none, so it moves on without an error.
    "/openstack/latest/meta_data.json": "{}",
}

inp, out = sys.stdin.buffer, sys.stdout.buffer
request = inp.readline().decode("latin-1").split()
while inp.readline() not in (b"\r\n", b"\n", b""):   # the headers
    pass
path = request[1] if len(request) > 1 else ""
body = ANSWERS.get(path)
status = "200 OK" if body is not None else "404 Not Found"
body = (body or "").encode() + (b"\n" if body else b"")
out.write("HTTP/1.0 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\n"
          "Connection: close\r\n\r\n".format(status, len(body)).encode() + body)
out.flush()
