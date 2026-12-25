#!/bin/bash
# Started by .github/workflows/switch-lab-probe.yml on a hosted Mac. What it asks changes; the older questions are in the history
# of this file, run.py and run-endslide.py.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=/tmp/lab/probe
mkdir -p $work
swiftc -swift-version 5 -suppress-warnings "$here/keys.swift" -o $work/keys || exit 1
sw_vers -productVersion
echo "== How late and how exactly macOS says that a key went down"; $work/keys measure
echo "== Who is in front"; python3 -B "$here/front.py"
