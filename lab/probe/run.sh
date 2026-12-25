#!/bin/bash
# Started by .github/workflows/switch-lab-probe.yml on a hosted Mac. What it asks changes; the older questions are in run.py and
# run-endslide.py.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=/tmp/lab/probe
mkdir -p $work
swiftc -swift-version 5 -suppress-warnings "$here/touches.swift" -o $work/touches &
clang -fobjc-arc -w -framework AppKit "$here/displays.m" -o $work/displays &
wait
echo "== System"; sw_vers -productVersion; csrutil status; sysctl -n kern.hv_vmm_present
echo "== Pointing devices"; hidutil list | head -30; ioreg -r -c AppleMultitouchDevice -d 1 | head -30; ioreg -r -c IOHIDInterface -d 1 | grep -i '"Product"\|PrimaryUsage' | head -20
echo "== Touches"; $work/touches
echo "== Touches as root"; sudo -E $work/touches | head -5
for some in "1280x800@right" "1280x800@right 1024x768@left" "1280x800@above" "1280x800@right 2560x1080@below"; do
    echo "== Displays $some"
    mkfifo $work/in; $work/displays $some < $work/in > $work/out.txt 2>&1 & pid=$!
    exec 3> $work/in; sleep 6
    cat $work/out.txt; system_profiler SPDisplaysDataType | grep -i "lab\|resolution\|main\|mirror"
    for i in 1 2 3; do screencapture -x -D $i "$1/displays-$(wc -w <<< "$some" | tr -d ' ')-$i.png" 2>&1; done
    exec 3>&-; for i in 1 2 3 4 5; do kill -0 $pid 2>/dev/null || break; sleep 1; done; kill -9 $pid 2>/dev/null && echo "had to be killed"; rm $work/in; sleep 3
done
exit 0
