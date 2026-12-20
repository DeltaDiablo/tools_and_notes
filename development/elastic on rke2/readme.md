# Run Ansible locally with WSL

## Install and choose a WSL distribution

1. Open PowerShell as Administrator and install WSL and Ubuntu:

```powershell
wsl --install -d Ubuntu
```

Restart Windows if prompted, then start Ubuntu and create a Linux username and password. If WSL is already installed, list available distributions with `wsl --list --online` and install one with `wsl --install -d <DistributionName>`.

2.List installed distributions and choose the default:

```powershell
wsl --list --verbose
wsl --set-default Ubuntu
```

Replace `Ubuntu` with the installed distribution name if needed. Start the default distribution with `wsl`, or start a specific one with `wsl -d Ubuntu`.

## Install Ansible

In the WSL Ubuntu terminal, run:

```bash
sudo apt update
sudo apt install -y ansible
ansible --version
```
## rocky installation

```bash
sudo dnf install epel-release -y
sudo dnf install ansible-core -y
ansible --version
```

## rocky minimal installation setup is going to be weird,

you need to run this script to setup the kubernetes repo for use

```bash
cat <<EOF | sudo tee /etc/yum.repos.d/kubernetes.repo
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/v1.36/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/v1.36/rpm/repodata/repomd.xml.key
EOF
```

then run the update command again

```bash
sudo dnf update -y
```

then run the install for kubectl

```bash
sudo dnf install -y kubectl
```

then verify

```bash
kubectl version --client
```

after that run these commands in order this will install containerd, you will need it

```bash
sudo dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo
sudo dnf makecache
sudo dnf install -y containerd.io
```

then run this command to get a config fresh or create one

```bash
sudo mv /etc/containerd/config.toml /etc/containerd/config.toml.bak
containerd config default | sudo tee /etc/containerd/config.toml
```

then you need to enable systemd groups with this command

```bash
sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
sudo systemctl enable --now containerd
```

then run this command

```bash
echo -e "overlay\nbr_netfilter" | sudo tee /etc/modules-load.d/k8s.conf
sudo modprobe overlay
sudo modprobe br_netfilter
```

then setup sysctl

```bash
cat <<EOF | sudo tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables=1
net.ipv4.ip_forward=1
net.bridge.bridge-nf-call-ip6tables=1
EOF

sudo sysctl --system
```

to you need to finish installing kubectl (kubeadm and kubelet)

```bash
sudo dnf install -y kubeadm kubelet
sudo systemctl enable --now kubelet
```

now this will prep your rocky minimal to work correctly, 

next is to create the control plane

```bash
sudo kubeadm init
```

once its done configure the kubectl

```bash
mkdir -p ~/.kube
sudo cp /etc/kubernetes/admin.conf ~/.kube/config
sudo chown $USER:$USER ~/.kube/config
```

then you can test it out (calico is whats recommended)

```bash
kubectl apply -f https://docs.projectcalico.org/manifests/calico.yaml
```

let it finish and then check the nodes and pods you should see something


## Run a playbook locally

From the WSL terminal, go to this directory and find the Ansible files:

```bash
cd "$(wslpath 'd:\development\GitKraken\tools_and_notes\development\elastic on rke2')"
find . -type f \( -name '*.yml' -o -name '*.yaml' \)
```

Change into the directory containing the playbook so its relative paths and configuration can be found. Replace `<playbook.yml>` below with the actual filename:

```bash
cd <ansible-directory>
ansible-playbook --syntax-check <playbook.yml>
ansible-playbook -i 'localhost,' -c local <playbook.yml> --ask-become-pass
```

The inline inventory targets WSL's localhost, not Windows itself. The playbook's `hosts` pattern must match `localhost`; use the project's inventory and documented settings instead if it targets other hosts. Omit `--ask-become-pass` if privilege escalation is not required. Review playbooks and their variables before running them, as they can modify the WSL environment or other configured targets.
