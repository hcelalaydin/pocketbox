#!/bin/sh
# name: Web dev (Node + Vite)
# summary: Node.js, npm and pnpm, plus a ready-to-run React starter in ~/projects/vite-app.
# category: Web development
# icon: globe
# size: about 90 MB download
# network: yes
# order: 30
# runs: apk add nodejs npm git
# runs: npm install -g pnpm
# runs: npm create vite@latest vite-app -- --template react
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=4

pb_step "Checking the internet connection"
pb_need_net

pb_step "Installing Node.js and git"
pb_apk nodejs npm git ca-certificates

pb_step "Installing pnpm"
npm install -g pnpm || pb_info "pnpm could not be installed; npm still works"

pb_step "Creating a Vite + React starter"
mkdir -p "$HOME/projects"
cd "$HOME/projects"
if [ -d vite-app ]; then
    pb_info "~/projects/vite-app already exists, leaving it as it is"
else
    npm create vite@latest vite-app -- --template react </dev/null || pb_fail "Could not create the starter"
    cd vite-app
    npm install || pb_fail "npm install failed"
fi

pb_done "Node.js $(node --version) is ready"
cat <<'MSG'

Start the dev server:
  cd ~/projects/vite-app && npm run dev

Pocketbox spots the server and offers to open it in Safari.
MSG
