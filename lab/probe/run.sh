#!/bin/bash
# Started by .github/workflows/switch-lab-probe.yml on a hosted Mac
set -euo pipefail
failed=0
python3 -B "$(dirname "$0")/run-endslide.py" "$1" || failed=1  # First: it wants no window manager
app=()
if [[ -f app.zip ]]; then ditto -x -k app.zip /tmp/lab/probe-app; app=(/tmp/lab/probe-app/WorkspaceMenu.app); fi
python3 -B "$(dirname "$0")/run.py" "$1" ${app[@]+"${app[@]}"} || failed=1
exit $failed
