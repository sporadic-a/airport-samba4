#!/usr/bin/env bash
# install-qemu.sh -- on a GitHub runner: install QEMU, and let the runner's
# user use KVM, so the NetBSD VMs run with hardware acceleration.
set -euo pipefail
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' |
    sudo tee /etc/udev/rules.d/99-kvm.rules
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm
sudo apt-get update -q
sudo apt-get install -y -q qemu-system-x86 qemu-utils
