#!/bin/sh
# name: Network tools
# summary: nmap, dig, curl, ssh, netcat, iperf3, whois and friends for exploring and debugging your network. Works with pocketbox-lan-scan.
# category: Network
# icon: network
# size: about 35 MB download
# network: yes
# order: 45
# runs: apk add nmap nmap-scripts iproute2 bind-tools curl openssh-client netcat-openbsd iperf3 whois socat jq
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=3

pb_step "Checking the internet connection"
pb_need_net

pb_step "Installing network tools"
pb_apk nmap nmap-scripts iproute2 bind-tools curl openssh-client netcat-openbsd iperf3 whois socat jq

pb_step "Your network"
pocketbox-net || true

pb_done "Network tools are ready"
cat <<'MSG'

Try
  pocketbox-lan-scan        devices on your Wi-Fi
  pocketbox-lan-scan -p     ...and their open ports
  pocketbox-discover        Bonjour services (TVs, printers, NAS)
  nmap -sT 192.168.1.10     detailed scan of one device
  dig example.com           DNS lookup

iOS allows no raw sockets: use nmap -sT (the
default here), not -sS, -sU or -O.
MSG
