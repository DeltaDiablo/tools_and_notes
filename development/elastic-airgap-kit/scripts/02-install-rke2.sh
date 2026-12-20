#!/usr/bin/env bash
set -euo pipefail

# RKE2 installation
# Rocky Linux
# Internet-connected staging environment

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(dirname "$SCRIPT_DIR")"

RKE2_VERSION="v1.37.4+rke2r1"

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: Run with sudo."
    exit 1
fi

if systemctl is-active --quiet rke2-server; then
    echo "ERROR: RKE2 is already running."
    exit 1
fi

echo "=== Installing RKE2 ${RKE2_VERSION} ==="

export INSTALL_RKE2_VERSION="$RKE2_VERSION"
export INSTALL_RKE2_METHOD="tar"

curl -fsSL https://get.rke2.io \
    -o /tmp/install-rke2.sh

bash /tmp/install-rke2.sh

echo "=== Installing RKE2 configuration ==="

mkdir -p /etc/rancher/rke2

install -m 0600 \
    "$KIT_DIR/config/rke2-config.yaml" \
    /etc/rancher/rke2/config.yaml

echo "=== Configuring Longhorn startup dependency ==="

mkdir -p /etc/systemd/system/rke2-server.service.d

install -m 0644 \
    "$KIT_DIR/config/rke2-longhorn.conf" \
    /etc/systemd/system/rke2-server.service.d/longhorn.conf

systemctl daemon-reload

echo "=== Enabling RKE2 ==="

systemctl enable rke2-server

echo "=== Starting RKE2 ==="

systemctl start rke2-server

echo "=== RKE2 installation initiated ==="

echo "Verify with:"
echo "  systemctl status rke2-server"
echo "  sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get nodes"
