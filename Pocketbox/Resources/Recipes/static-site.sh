#!/bin/sh
# name: Static website
# summary: A small HTML site in ~/projects/my-site, served by the tiny BusyBox web server.
# category: Web development
# icon: doc.richtext
# network: yes
# order: 35
# runs: create ~/projects/my-site/index.html
# runs: apk add busybox-extras (only if httpd is missing)
# runs: httpd -f -p 127.0.0.1:8080
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=3

pb_step "Creating ~/projects/my-site"
mkdir -p "$HOME/projects/my-site"
if [ ! -f "$HOME/projects/my-site/index.html" ]; then
cat > "$HOME/projects/my-site/index.html" <<'HTML'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>My site</title>
  <style>
    body { font-family: -apple-system, system-ui, sans-serif; margin: 3rem auto; max-width: 40rem; padding: 0 1rem; line-height: 1.5; }
    code { background: #f2f2f2; padding: .1rem .3rem; border-radius: .3rem; }
  </style>
</head>
<body>
  <h1>Hello from Pocketbox</h1>
  <p>Edit <code>~/projects/my-site/index.html</code> in the terminal or in the Files tab, then reload.</p>
</body>
</html>
HTML
fi

pb_step "Checking for a web server"
if ! pb_has httpd; then
    pb_need_net
    pb_apk busybox-extras
fi

pb_step "Starting the web server on port 8080"
pb_done "Your site is at http://localhost:8080 (Ctrl-C stops the server)"
cd "$HOME/projects/my-site"
exec httpd -f -v -p 127.0.0.1:8080 -h .
