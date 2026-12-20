#!/usr/bin/env bash
set -e

echo "=== Updating system ==="
sudo dnf update -y

echo "=== Installing containerd ==="
sudo dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo
sudo dnf makecache
sudo dnf install -y containerd.io

echo "=== Configuring containerd ==="
if [ -f /etc/containerd/config.toml ]; then
    sudo mv /etc/containerd/config.toml /etc/containerd/config.toml.bak
fi
containerd config default | sudo tee /etc/containerd/config.toml >/dev/null

echo "=== Enabling systemd cgroups ==="
sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
sudo systemctl enable --now containerd

echo "=== Loading kernel modules ==="
echo -e "overlay\nbr_netfilter" | sudo tee /etc/modules-load.d/k8s.conf
sudo modprobe overlay
sudo modprobe br_netfilter

echo "=== Applying sysctl settings ==="
cat <<EOF | sudo tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables=1
net.ipv4.ip_forward=1
net.bridge.bridge-nf-call-ip6tables=1
EOF
sudo sysctl --system

echo "=== Installing kubeadm and kubelet ==="
sudo dnf install -y kubeadm kubelet
sudo systemctl enable --now kubelet

echo "=== Initializing Kubernetes cluster ==="
sudo kubeadm init --ignore-preflight-errors=all

echo "=== Configuring kubectl ==="
mkdir -p $HOME/.kube
sudo cp /etc/kubernetes/admin.conf $HOME/.kube/config
sudo chown $USER:$USER $HOME/.kube/config

echo "=== Installing Calico CNI ==="
kubectl apply -f https://docs.projectcalico.org/manifests/calico.yaml

echo "=== Kubernetes installation complete ==="
echo "Run 'kubectl get nodes' in a few minutes to verify readiness."
