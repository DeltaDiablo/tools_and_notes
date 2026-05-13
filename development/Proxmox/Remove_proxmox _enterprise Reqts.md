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
