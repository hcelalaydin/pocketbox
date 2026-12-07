#!/bin/sh
# name: Doctor
# summary: Checks memory, disk, DNS, HTTPS, the package repositories and installed tools, then prints a report you can share.
# category: System
# icon: stethoscope
# network: no
# order: 55
# runs: read-only checks (free, df, nslookup, wget, apk, claude doctor)
# ---
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=6
ok() { printf '  \033[32mok\033[0m    %s\n' "$*"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$*"; }
bad() { printf '  \033[31mfail\033[0m  %s\n' "$*"; }

pb_step "System"
echo "  $(cat /proc/ish/version 2>/dev/null || uname -a)"
echo "  Alpine $(cat /etc/alpine-release 2>/dev/null)"
echo "  $(uname -m), shell $SHELL"

pb_step "Memory and disk"
free -m 2>/dev/null | sed 's/^/  /'
df -h / 2>/dev/null | sed 's/^/  /'
df -h "$HOME/projects" 2>/dev/null | tail -n 1 | sed 's/^/  /'

pb_step "Network"
if nslookup dl-cdn.alpinelinux.org >/dev/null 2>&1; then ok "DNS works"; else bad "DNS lookup failed (check /etc/resolv.conf)"; fi
if wget -q -T 10 --spider https://dl-cdn.alpinelinux.org/alpine/ 2>/dev/null; then ok "HTTPS to the Alpine mirror works"; else bad "HTTPS to the Alpine mirror failed"; fi
if wget -q -T 10 --spider https://downloads.claude.ai/keys/claude-code.rsa.pub 2>/dev/null; then ok "downloads.claude.ai reachable"; else warn "downloads.claude.ai not reachable"; fi

pb_step "Packages"
apk --version 2>/dev/null | sed 's/^/  /'
sed 's/^/  repo  /' /etc/apk/repositories

pb_step "Tools"
for tool in bash git curl node npm python3 claude codex; do
    if pb_has "$tool"; then
        if [ "$tool" = codex ]; then
            version=$(OPENSSL_armcap=0 codex --version 2>/dev/null | head -n 1)
        else
            version=$("$tool" --version 2>/dev/null | head -n 1)
        fi
        ok "$tool $version"
    else
        printf '  -     %s not installed\n' "$tool"
    fi
done

pb_step "Claude Code"
if pb_has claude; then
    claude doctor 2>&1 | sed 's/^/  /' || warn "claude doctor reported a problem"
else
    echo "  Not installed. Run the Claude Code recipe."
fi

pb_done "Doctor finished. Long-press to select and copy this report."
