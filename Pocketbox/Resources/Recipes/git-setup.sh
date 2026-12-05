#!/bin/sh
# name: Git identity and SSH key
# summary: Sets your git name and email and creates an SSH key you can add to GitHub or GitLab.
# category: System
# icon: key
# network: yes
# order: 60
# runs: apk add git openssh-keygen
# runs: git config --global user.name / user.email
# runs: ssh-keygen -t ed25519 (only if you do not have a key yet)
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=3

pb_step "Installing git and ssh-keygen"
pb_has git && pb_has ssh-keygen || pb_apk git openssh-keygen

pb_step "Your git identity"
current_name=$(git config --global user.name || true)
current_email=$(git config --global user.email || true)
printf 'Name [%s]: ' "$current_name"; read -r name
printf 'Email [%s]: ' "$current_email"; read -r email
[ -n "$name" ] && git config --global user.name "$name"
[ -n "$email" ] && git config --global user.email "$email"

pb_step "SSH key"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
if [ -f "$HOME/.ssh/id_ed25519" ]; then
    pb_info "You already have ~/.ssh/id_ed25519, keeping it"
else
    ssh-keygen -t ed25519 -N "" -C "${email:-pocketbox}" -f "$HOME/.ssh/id_ed25519"
fi
cat "$HOME/.ssh/id_ed25519.pub" | pbcopy 2>/dev/null || true

pb_done "Git is set up"
echo
echo "Your public key (already copied to the clipboard):"
cat "$HOME/.ssh/id_ed25519.pub"
echo
echo "Add it at github.com/settings/keys, then: ssh -T git@github.com"
