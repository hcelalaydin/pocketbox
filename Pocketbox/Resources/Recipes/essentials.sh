#!/bin/sh
# name: Essentials
# summary: The everyday toolbox: bash, git, curl, nano, vim, less, htop, jq, zip, tmux and an SSH client.
# category: System
# icon: wrench.and.screwdriver
# size: about 40 MB download
# network: yes
# order: 50
# runs: apk add bash bash-completion git curl nano vim less htop jq zip unzip tmux openssh-client ripgrep file tree
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=2

pb_step "Checking the internet connection"
pb_need_net

pb_step "Installing tools"
pb_apk bash bash-completion git curl nano vim less htop jq zip unzip tmux openssh-client ripgrep file tree ca-certificates

pb_done "Essentials installed. New tabs now open in bash."
