#!/usr/bin/env bash
set -euo pipefail

# Rocky Linux host preparation
# RKE2 + Longhorn prerequisites
# Run before installing RKE2.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(dirname "$SCRIPT_DIR")"

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: Run with sudo."
    exit 1
fi

echo "=== Installing required packages ==="

dnf install -y \
    curl \
    tar \
    iptables \
    iscsi-initiator-utils \
    nfs-utils \
    cryptsetup \
    device-mapper

echo "=== Configuring NetworkManager ==="

mkdir -p /etc/NetworkManager/conf.d

install -m 0644 \
    "$KIT_DIR/config/rke2-canal.conf" \
    /etc/NetworkManager/conf.d/rke2-canal.conf

echo "=== Configuring kernel modules ==="

install -m 0644 \
    "$KIT_DIR/config/longhorn.conf" \
    /etc/modules-load.d/longhorn.conf

modprobe iscsi_tcp
modprobe nfs
modprobe dm_crypt

echo "=== Configuring iSCSI ==="

systemctl enable --now iscsid

echo "=== Preparing Longhorn storage directory ==="

mkdir -p /var/lib/longhorn

echo "=== Installing Longhorn mount service ==="

install -m 0644 \
    "$KIT_DIR/config/longhorn-mount.service" \
    /etc/systemd/system/longhorn-mount.service

systemctl daemon-reload
systemctl enable --now longhorn-mount.service

echo "=== Verifying mount propagation ==="

findmnt -o TARGET,PROPAGATION /
findmnt -o TARGET,PROPAGATION -T /var/lib/longhorn

echo "=== Host preparation complete ==="
echo "Reboot the host before installing RKE2."
