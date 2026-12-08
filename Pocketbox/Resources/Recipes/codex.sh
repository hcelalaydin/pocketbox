#!/bin/sh
# name: Codex CLI
# summary: OpenAI's coding agent, installed from npm. You sign in with your own account.
# category: AI coding
# icon: brain
# size: about 150 MB download
# network: yes
# data: Codex CLI is made by OpenAI, not by Pocketbox. When you use it, it sends your prompts
# data: and the files and command output it reads to OpenAI, under your own account and
# data: OpenAI's terms. Pocketbox does not see or store any of it.
# order: 20
# runs: apk add bash git ripgrep nodejs npm procps
# runs: npm install -g @openai/codex
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=3

pb_step "Checking the internet connection"
pb_need_net

pb_step "Installing Node.js, git and ripgrep"
pb_apk bash git ripgrep nodejs npm ca-certificates procps

pb_step "Installing Codex"
npm install -g @openai/codex || pb_fail "Could not install Codex"
mkdir -p "$HOME/projects"

pb_done "Codex is ready"
cat <<'MSG'

Next steps
  cd ~/projects
  codex

Sign-in opens in Safari and returns to
a local address inside Pocketbox. Keep
the Session Journal on (or use Split
View on iPad) while you sign in.

Pocketbox uses Codex's terminal bell
for approvals and finished turns.
MSG
