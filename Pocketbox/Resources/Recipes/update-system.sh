#!/bin/sh
# name: Update everything
# summary: Refreshes the package index and upgrades every installed package, including Claude Code if you installed it with apk.
# category: System
# icon: arrow.triangle.2.circlepath
# network: yes
# order: 70
# runs: apk update
# runs: apk upgrade
# ---
set -e
. /opt/pocketbox/recipes/lib.sh
PB_STEPS=2

pb_step "Refreshing the package index"
pb_need_net
apk update || pb_fail "apk update failed"

pb_step "Upgrading packages"
apk upgrade --no-progress || pb_fail "apk upgrade failed"

pb_done "Everything is up to date"
