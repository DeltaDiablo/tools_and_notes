#!/usr/bin/env bash
set -euo pipefail

# ECK 3.6.0 installer
# Uses locally packaged Helm chart

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(dirname "$SCRIPT_DIR")"

CHART="$KIT_DIR/charts/eck-operator-3.6.0.tgz"
VALUES="$KIT_DIR/config/eck-values.yaml"

export KUBECONFIG="${KUBECONFIG:-/etc/rancher/rke2/rke2.yaml}"

echo "=== Checking prerequisites ==="

command -v helm
command -v kubectl

test -f "$CHART"
test -f "$VALUES"
test -r "$KUBECONFIG"

kubectl cluster-info >/dev/null

echo "=== Validating ECK chart ==="

helm lint "$CHART" -f "$VALUES"

echo "=== Installing ECK 3.6.0 ==="

helm upgrade --install elastic-operator \
    "$CHART" \
    --namespace elastic-system \
    --create-namespace \
    --values "$VALUES" \
    --wait \
    --timeout 15m

echo "=== Checking deployment ==="

helm status elastic-operator -n elastic-system

kubectl get pods -n elastic-system
kubectl get crds | grep elastic.co

echo "=== ECK installation complete ==="
