#!/usr/bin/env bash
set -euo pipefail

# Kibana 9.5.6 deployment
# ECK-managed Kubernetes resource
# Development environment

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(dirname "$SCRIPT_DIR")"

MANIFEST="$KIT_DIR/manifests/dev/kibana-dev.yaml"

export KUBECONFIG="${KUBECONFIG:-/etc/rancher/rke2/rke2.yaml}"

echo "=== Checking prerequisites ==="

command -v kubectl
test -f "$MANIFEST"
test -r "$KUBECONFIG"

kubectl cluster-info >/dev/null

echo "=== Validating Kibana manifest ==="

kubectl apply --dry-run=client -f "$MANIFEST"

echo "=== Deploying Kibana 9.5.6 ==="

kubectl apply -f "$MANIFEST"

echo "=== Waiting for Kibana readiness ==="

kubectl wait \
    --for=jsonpath='{.status.health}'=green \
    kibana/kibana \
    -n elastic-system \
    --timeout=15m

echo "=== Kibana status ==="

kubectl get kibana -n elastic-system
kubectl get pods -n elastic-system

echo "=== Kibana deployment complete ==="
