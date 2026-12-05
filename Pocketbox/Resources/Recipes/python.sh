#!/bin/sh
# name: Python
# summary: Python 3 with pip and a virtual environment, plus a small FastAPI starter in ~/projects/hello-api.
# category: Languages
# icon: chevron.left.forwardslash.chevron.right
# size: about 60 MB download
# network: yes
# order: 40
# runs: apk add python3 py3-pip
# runs: python3 -m venv ~/.venv
# runs: pip install fastapi uvicorn
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=4

pb_step "Checking the internet connection"
pb_need_net

pb_step "Installing Python"
pb_apk python3 py3-pip ca-certificates

pb_step "Creating a virtual environment in ~/.venv"
[ -d "$HOME/.venv" ] || python3 -m venv "$HOME/.venv"
grep -q 'venv/bin/activate' "$HOME/.profile" 2>/dev/null || echo '. "$HOME/.venv/bin/activate"' >> "$HOME/.profile"
. "$HOME/.venv/bin/activate"

pb_step "Installing FastAPI and creating a starter"
pip install --quiet fastapi uvicorn || pb_fail "pip install failed"
mkdir -p "$HOME/projects/hello-api"
if [ ! -f "$HOME/projects/hello-api/main.py" ]; then
cat > "$HOME/projects/hello-api/main.py" <<'PY'
from fastapi import FastAPI

app = FastAPI()


@app.get("/")
def hello():
    return {"message": "Hello from Pocketbox"}
PY
fi

pb_done "$(python3 --version) is ready"
cat <<'MSG'

Run the starter:
  cd ~/projects/hello-api && uvicorn main:app --port 8000

New shells activate ~/.venv automatically.
MSG
