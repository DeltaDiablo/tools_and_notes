#!/usr/bin/env bash
set -euo pipefail

# Elasticsearch 9.5.6 deployment
# ECK-managed Kubernetes resource
# Development environment

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(dirname "$SCRIPT_DIR")"

MANIFEST="$KIT_DIR/manifests/dev/elasticsearch-dev.yaml"

export KUBECONFIG="${KUBECONFIG:-/etc/rancher/rke2/rke2.yaml}"

echo "=== Checking prerequisites ==="

command -v kubectl
test -f "$MANIFEST"
test -r "$KUBECONFIG"

kubectl cluster-info >/dev/null

echo "=== Validating Elasticsearch manifest ==="

kubectl apply --dry-run=client -f "$MANIFEST"

echo "=== Deploying Elasticsearch 9.5.6 ==="

kubectl apply -f "$MANIFEST"

echo "=== Waiting for Elasticsearch readiness ==="

kubectl wait \
    --for=jsonpath='{.status.phase}'=Ready \
    elasticsearch/elasticsearch \
    -n elastic-system \
    --timeout=15m

echo "=== Elasticsearch status ==="

kubectl get elasticsearch -n elastic-system
kubectl get pvc -n elastic-system

echo "=== Elasticsearch deployment complete ==="
