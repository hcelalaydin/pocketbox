#!/bin/sh
# name: Claude Code
# summary: Anthropic's AI coding agent, installed from its official signed apk repository. You sign in with your own Claude account.
# category: AI coding
# icon: sparkles
# size: about 100 MB download
# network: yes
# data: Claude Code is made by Anthropic, not by Pocketbox. When you use it, it sends your prompts
# data: and the files and command output it reads to Anthropic, under your own account and
# data: Anthropic's terms. Pocketbox does not see or store any of it.
# order: 10
# runs: apk add bash curl git ripgrep less
# runs: download the repository key and check its SHA-256
# runs: add https://downloads.claude.ai/claude-code/apk/stable to /etc/apk/repositories
# runs: apk add claude-code (falls back to npm if that fails)
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=5

# From the official setup guide (code.claude.com/docs/en/setup).
KEY_URL=https://downloads.claude.ai/keys/claude-code.rsa.pub
KEY_SHA256=395759c1f7449ef4cdef305a42e820f3c766d6090d142634ebdb049f113168b6
REPO=https://downloads.claude.ai/claude-code/apk/stable

pb_step "Checking the internet connection"
pb_need_net

pb_step "Installing bash, curl, git and ripgrep"
pb_apk bash curl git ripgrep less ca-certificates

pb_step "Adding the official Claude Code repository"
tmp=$(mktemp)
curl -fsSL -o "$tmp" "$KEY_URL" || pb_fail "Could not download the repository key"
actual=$(sha256sum "$tmp" | cut -d ' ' -f 1)
if [ "$actual" != "$KEY_SHA256" ]; then
    rm -f "$tmp"
    pb_fail "The repository key does not match its published fingerprint. Nothing was installed."
fi
mv "$tmp" /etc/apk/keys/claude-code.rsa.pub
grep -qxF "$REPO" /etc/apk/repositories || echo "$REPO" >> /etc/apk/repositories
pb_info "Key verified ($KEY_SHA256)"

pb_step "Installing Claude Code"
apk update >/dev/null 2>&1 || true
if ! apk add --no-progress claude-code; then
    pb_info "The apk package did not install. Trying the npm package instead."
    pb_apk nodejs npm
    npm install -g @anthropic-ai/claude-code@latest || pb_fail "Could not install Claude Code"
fi

pb_step "Checking that it starts"
mkdir -p "$HOME/projects"
claude --version || pb_fail "Claude Code is installed but did not start. Run the Doctor recipe and share its output."

# Optional: let Pocketbox alert you when Claude Code rings the terminal bell.
if ! claude config set --global preferredNotifChannel terminal_bell </dev/null >/dev/null 2>&1; then
    # Newer versions use settings.json. Seed it only on a fresh install.
    if ! (
        umask 077
        mkdir -p "$HOME/.claude" || exit 1
        settings="$HOME/.claude/settings.json"
        [ ! -e "$settings" ] && [ ! -L "$settings" ] || exit 1
        set -C
        printf '%s\n' '{"preferredNotifChannel":"terminal_bell"}' > "$settings"
    ) 2>/dev/null; then
        pb_info "For alerts, choose Terminal bell under Local notifications in Claude Code's /config."
    fi
fi

pb_done "Claude Code is ready"
cat <<'MSG'

Next steps
  mkdir -p ~/projects/my-app
  cd ~/projects/my-app
  claude

Choose a sign-in method. Pocketbox asks
to open the sign-in page in Safari. If a
code appears, copy it, come back and
paste it here (long-press, Paste).

Update later:
  apk update && apk upgrade claude-code
MSG
