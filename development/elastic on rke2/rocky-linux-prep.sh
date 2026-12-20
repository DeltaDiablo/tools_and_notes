#!/usr/bin/env bash
set -e

echo "=== Updating system ==="
sudo dnf update -y

echo "=== Installing EPEL ==="
sudo dnf install -y epel-release

echo "=== Installing Ansible Core ==="
sudo dnf install -y ansible-core

echo "=== Installing kubectl ==="
sudo dnf install -y kubectl

echo "=== Installing Python dependencies ==="
sudo python3 -m pip install --upgrade pip
sudo python3 -m pip install kubernetes openshift pyyaml requests

echo "=== Installing Ansible Kubernetes collections ==="
ansible-galaxy collection install kubernetes.core
ansible-galaxy collection install community.kubernetes

echo "=== Verifying installations ==="
ansible --version
kubectl version --client

echo "=== Bootstrap complete ==="