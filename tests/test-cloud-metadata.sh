#!/usr/bin/env bash
# Test vm/cloud-metadata.py: the answers NetBSD's ec2_init asks for (hostname,
# SSH key, for Amazon and Oracle; OpenStack's meta_data.json, so the script
# finds nothing to complain about), and 404 for anything else.
#
# Usage: tests/test-cloud-metadata.sh
set -u
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
echo "ssh-ed25519 AAAAtest key" > "$T/key.pub"
# ask PATH: the status line and body cloud-metadata.py answers with.
ask() {
    printf 'GET %s HTTP/1.0\r\nHost: x\r\n\r\n' "$1" |
        python3 "$PROJECT/vm/cloud-metadata.py" "$T/key.pub" | tr -d '\r' | sed -n '1p;$p' | paste -sd' ' -
}
fail=0
expect() {  # expect PATH ANSWER
    got="$(ask "$1")"
    if [ "$got" = "$2" ]; then echo "ok   ($1)"; else echo "FAIL ($1): got: $got"; fail=1; fi
}
expect /latest/meta-data/hostname                     "HTTP/1.0 200 OK netbsd-run"
expect /latest/meta-data/public-keys/0/openssh-key    "HTTP/1.0 200 OK ssh-ed25519 AAAAtest key"
expect /opc/v1/instance/hostname                      "HTTP/1.0 200 OK netbsd-run"
expect /opc/v1/instance/metadata/ssh_authorized_keys  "HTTP/1.0 200 OK ssh-ed25519 AAAAtest key"
expect /openstack/latest/meta_data.json               "HTTP/1.0 200 OK {}"
expect /anything/else                                 "HTTP/1.0 404 Not Found "
[ $fail = 0 ] && echo PASS
exit $fail
