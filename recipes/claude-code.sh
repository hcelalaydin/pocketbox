#!/bin/sh
# ---
# name: Claude Code
# description: Installs Claude Code from the official signed Alpine apk repository and prepares ~/projects.
# size_estimate: "[PLACEHOLDER: measure on device]"
# runs:
#   - apk add bash curl git ripgrep
#   - download the Claude Code apk signing key and check its SHA-256
#   - add https://downloads.claude.ai/claude-code/apk/stable to /etc/apk/repositories
#   - apk add claude-code
#   - mkdir -p ~/projects
# ---
# Source of the repo URL, key URL and key hash: https://code.claude.com/docs/en/setup (read 2026-12-05).
# Status: draft, not yet run on device.
set -eu

KEY_URL="https://downloads.claude.ai/keys/claude-code.rsa.pub"
KEY_SHA256="395759c1f7449ef4cdef305a42e820f3c766d6090d142634ebdb049f113168b6"
KEY_PATH="/etc/apk/keys/claude-code.rsa.pub"
REPO_URL="https://downloads.claude.ai/claude-code/apk/stable"

echo "==> Installing base tools"
apk add bash curl git ripgrep

echo "==> Fetching Claude Code signing key"
tmp_key="$(mktemp)"
curl -fsSL -o "$tmp_key" "$KEY_URL"
actual="$(sha256sum "$tmp_key" | cut -d' ' -f1)"
if [ "$actual" != "$KEY_SHA256" ]; then
    echo "Key hash mismatch. Expected $KEY_SHA256, got $actual. Stopping." >&2
    rm -f "$tmp_key"
    exit 1
fi
mv "$tmp_key" "$KEY_PATH"
chmod 644 "$KEY_PATH"

echo "==> Adding Claude Code apk repository"
grep -qxF "$REPO_URL" /etc/apk/repositories || echo "$REPO_URL" >> /etc/apk/repositories

echo "==> Installing claude-code"
apk update
apk add claude-code

mkdir -p "$HOME/projects"

cat <<'EOF'

Done. Next steps:
  1. cd ~/projects
  2. Run: claude
  3. Open the login link it prints in Safari, sign in, and paste the code back here.
  4. Run "claude doctor" if anything looks wrong.
EOF
