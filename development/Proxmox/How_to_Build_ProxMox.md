# Proxmox 9.x on VirtualBox — Setup Guide

This guide documents the exact steps required to install Proxmox VE 9.x inside VirtualBox for
testing, Kubernetes prototyping, and home‑lab experimentation.

---

## 1. Create the VirtualBox VM

**VM Name:** proxmox  
**Type:** Linux  
**Version:** Debian (64‑bit)

### Hardware Settings
- **Memory:** 4096–8192 MB  
- **CPUs:** 4  
- **Video Memory:** 128 MB  
- **EFI:** Enabled  
- **I/O APIC:** Enabled  
- **PAE/NX:** Enabled  
- **Nested VT-x/AMD-V:** (Optional, only if available)

### Storage
- **Disk Size:** 80–100 GB  
- **Controller:** SATA  
- **Attach Proxmox ISO** to the optical drive

---

## 2. Configure Networking (Required for Web UI Access)

### Adapter 1
- **Attached to:** Bridged Adapter  
- **Name:** Your physical NIC (Realtek/Intel/etc.)  
- **Adapter Type:** Intel PRO/1000 MT Desktop (82540EM)  
- **Promiscuous Mode:** Deny  
- **Cable Connected:** ✔

Disable all other adapters.

---

## 3. Install Proxmox VE

Boot the VM and select:

1. **Install Proxmox VE**
2. Accept license
3. Select the default disk
4. Set root password + email
5. Set hostname (e.g., `proxmox`)
6. Use DHCP for networking

After installation, Proxmox will show a URL:

https://<your-ip>:8006


Log in as **root**.

---

## 4. Remove Enterprise Repositories (Proxmox 9.x / Debian Trixie)

Proxmox 9.x uses `.sources` files instead of `.list` files.  
This script removes all enterprise repos, installs the correct GPG key, and adds the no‑subscription repo.

```bash
# Remove Proxmox Enterprise repository (.sources format)
if [ -f /etc/apt/sources.list.d/pve-enterprise.sources ]; then
    rm -f /etc/apt/sources.list.d/pve-enterprise.sources
fi

# Remove Ceph Enterprise repository (.sources format)
if [ -f /etc/apt/sources.list.d/ceph.sources ]; then
    rm -f /etc/apt/sources.list.d/ceph.sources
fi

# Remove any leftover enterprise repo files (future-proofing)
rm -f /etc/apt/sources.list.d/*enterprise*.list 2>/dev/null
rm -f /etc/apt/sources.list.d/*enterprise*.sources 2>/dev/null
rm -f /etc/apt/sources.list.d/ceph-*.sources 2>/dev/null

# Install the official Proxmox GPG key (required for no-subscription repo)
wget -qO /usr/share/keyrings/proxmox-release-trixie.gpg \
    https://enterprise.proxmox.com/debian/proxmox-release-trixie.gpg

# Add the Proxmox no-subscription repository
cat <<EOF > /etc/apt/sources.list.d/pve-no-subscription.list
deb [signed-by=/usr/share/keyrings/proxmox-release-trixie.gpg] \
    http://download.proxmox.com/debian/pve trixie pve-no-subscription
EOF

# Update package lists
apt update
