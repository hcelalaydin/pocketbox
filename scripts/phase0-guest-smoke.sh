#!/bin/sh
# Phase 0 checklist, run inside the Alpine guest on the device.
# Prints PASS/FAIL per automated step and the manual steps at the end.
# Paste the full output into docs/SPIKE.md.
set -u

step() {
    name="$1"; shift
    start=$(date +%s)
    if "$@" >/tmp/p0-step.log 2>&1; then r=PASS; else r="FAIL($?)"; fi
    end=$(date +%s)
    printf '%-45s %-9s %ss\n' "$name" "$r" "$((end - start))"
    [ "$r" = PASS ] || tail -n 20 /tmp/p0-step.log | sed 's/^/    | /'
}

echo "== Pocketbox Phase 0 guest smoke"
echo "uname: $(uname -a)"
echo "alpine: $(cat /etc/alpine-release 2>/dev/null || echo unknown)"
grep -E 'MemTotal|MemAvailable' /proc/meminfo 2>/dev/null

step "apk add bash curl nodejs npm python3 git" apk add bash curl nodejs npm python3 git
step "node --version" node --version
step "python3 --version" python3 --version
step "claude-code recipe" sh "$(dirname "$0")/../recipes/claude-code.sh"
step "claude --version" claude --version
step "claude doctor" claude doctor

cat <<'EOF'

Manual steps (record results in docs/SPIKE.md):
  7. Run "claude", open the URL in Safari, sign in, paste the code back.
  8. mkdir -p ~/projects/spike && cd ~/projects/spike && echo hello > a.txt
     Ask Claude Code: "change a.txt to say hello from the phone". Check the file.
  9. python3 -m http.server --bind 127.0.0.1 8000
     Open http://localhost:8000 in Safari.
 10. Repeat 9 with the app in the background and location keep-alive on.
     Wait 5 minutes in Safari, reload. Record whether it still answers.
EOF
