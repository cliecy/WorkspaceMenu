#!/bin/bash
# Started by .github/workflows/switch-lab-probe.yml on a hosted Mac
set -euo pipefail
app=()
if [[ -f app.zip ]]; then ditto -x -k app.zip /tmp/lab/probe-app; app=(/tmp/lab/probe-app/WorkspaceMenu.app); fi
python3 -B "$(dirname "$0")/run.py" "$1" ${app[@]+"${app[@]}"}
