# Kubernetes Cluster Setup on Proxmox (Steps 4+)

This section begins after Proxmox is installed and enterprise repositories have been removed.

---

# 4. Upload Ubuntu Cloud‑Init Image

Proxmox UI → **local (pve)** → **ISO Images** → **Upload**

Download the official Ubuntu cloud image:

- `ubuntu-22.04-server-cloudimg-amd64.img`

Upload it to Proxmox.

---

# 5. Create the Cloud‑Init Template VM

Proxmox UI → **Create VM**

### General
- **Name:** `k8s-template`

### OS
- **Do not use any installation media**
- We will attach the cloud image manually

### System
- **Machine:** q35
- **BIOS:** UEFI
- **QEMU Guest Agent:** Enabled

### Hard Disk
- **Bus/Device:** SCSI
- **Storage:** local-lvm
- **Disk Size:** 20–40GB
- **SSD Emulation:** Enabled

### CPU
- **Cores:** 2

### Memory
- **4096 MB**

### Network
- **VirtIO (paravirtualized)**

Create the VM.

---

## 5.1 Attach the Cloud Image

VM → **Hardware** → Add → **Disk**
- **Bus:** SCSI
- **Use existing disk image**
- Select: `ubuntu-22.04-server-cloudimg-amd64.img`

Set this disk as **SCSI0**.

---

## 5.2 Add Cloud‑Init Drive

VM → **Hardware** → Add → **Cloud‑Init Drive**
- Storage: local-lvm

---

## 5.3 Configure Cloud‑Init

VM → **Cloud‑Init**
- **User:** ubuntu
- **Password:** set one
- **SSH Key:** optional
- **IP Config:** DHCP or static (your choice)

---

## 5.4 Convert to Template

VM → **More** → **Convert to Template**

This becomes your golden Kubernetes node template.

---

# 6. Clone Kubernetes Nodes

Right‑click the template → **Clone**

### Control Plane
- **Name:** `k8s-cp01`
- **Mode:** Full Clone
- Set static IP in Cloud‑Init
- Start VM

### Workers
Repeat for:
- `k8s-wk01`
- `k8s-wk02`

---

# 7. Install Containerd (All Nodes)

```bash
apt update
apt install -y container