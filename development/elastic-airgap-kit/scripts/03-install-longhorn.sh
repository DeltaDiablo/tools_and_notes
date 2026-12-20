#!/usr/bin/env bash
set -euo pipefail

# Longhorn 1.13.0 installer
# RKE2 development environment
# Single-node configuration

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(dirname "$SCRIPT_DIR")"

CHART="$KIT_DIR/charts/longhorn-1.13.0.tgz"
VALUES="$KIT_DIR/config/longhorn-values.yaml"

export KUBECONFIG="${KUBECONFIG:-/etc/rancher/rke2/rke2.yaml}"

echo "=== Checking prerequisites ==="

command -v helm
command -v kubectl

test -f "$CHART"
test -f "$VALUES"
test -r "$KUBECONFIG"

kubectl cluster-info >/dev/null

echo "=== Validating Longhorn chart ==="

helm lint "$CHART" -f "$VALUES"

echo "=== Installing Longhorn 1.13.0 ==="

helm upgrade --install longhorn \
    "$CHART" \
    --namespace longhorn-system \
    --create-namespace \
    --values "$VALUES" \
    --wait \
    --timeout 15m

echo "=== Checking deployment ==="

helm status longhorn -n longhorn-system

kubectl get pods -n longhorn-system
kubectl get storageclass

echo "=== Longhorn installation complete ==="
