#!/bin/bash
# Started by .github/workflows/switch-lab-probe.yml on a hosted Mac, to ask macOS itself something, without WorkspaceMenu. With "all" everything,
# otherwise only who is in front after an app hides, quits or ends. Older questions are in the history of this folder.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=/tmp/lab/probe
mkdir -p $work
swiftc -swift-version 5 -suppress-warnings "$here/keys.swift" -o $work/keys || exit 1
sw_vers -productVersion
[[ ${1:-} != all ]] || echo "== How late and how exactly macOS says that a key went down"
[[ ${1:-} != all ]] || $work/keys measure
echo "== Who is in front"; python3 -B "$here/front.py" "${1:-}"
