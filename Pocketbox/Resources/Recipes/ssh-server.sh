#!/bin/sh
# name: SSH server
# summary: Lets you log in to this device from your computer (ssh root@<this device> -p 2222), with your public key or a password.
# category: Network
# icon: desktopcomputer
# size: about 1 MB download
# network: yes
# order: 46
# runs: apk add dropbear dropbear-scp openssh-sftp-server
# runs: add your public key to ~/.ssh/authorized_keys (or set a root password)
# runs: dropbear -R -p 2222 (runs while Pocketbox is open)
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=4

pb_step "Installing the SSH server"
pb_has dropbear || { pb_need_net; pb_apk dropbear dropbear-scp openssh-sftp-server; }

pb_step "Who may log in"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
touch "$HOME/.ssh/authorized_keys" && chmod 600 "$HOME/.ssh/authorized_keys"
echo "Paste your computer's public key (the line from ~/.ssh/id_ed25519.pub),"
echo "or press Return to set a root password instead:"
read -r key
if [ -n "$key" ]; then
    grep -qxF "$key" "$HOME/.ssh/authorized_keys" || echo "$key" >> "$HOME/.ssh/authorized_keys"
    pb_info "Key added"
else
    passwd root
fi

pb_step "Starting the server on port 2222"
pkill dropbear 2>/dev/null || true
dropbear -R -p 2222 || pb_fail "Could not start dropbear"

pb_step "How to connect"
. /run/pocketbox/network 2>/dev/null || true
pb_done "SSH server running"
cat <<MSG

From your computer on the same Wi-Fi:
  ssh -p 2222 root@${PB_NET_IP:-<this device's IP>}

Copy files:
  scp -P 2222 file.txt root@${PB_NET_IP:-IP}:~/projects/

The server runs while Pocketbox is open (or the
Session Journal keeps it in the background).
iOS asks once for Local Network permission.
Stop it with: pkill dropbear
MSG
