#!/bin/bash
# Builds and plays the probe on a hosted Mac, and writes a table. See Probe.swift.
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} != build && ${RUNNER_ENVIRONMENT:-} != github-hosted ]]; then echo "Only on a hosted Mac." >&2; exit 1; fi
out=${FRONT_APPS:-/tmp/front-apps}
mkdir -p "$out"
make_app() { # name, id, more keys
    local app="$out/$1.app"
    mkdir -p "$app/Contents/MacOS"
    cp "$out/probe" "$app/Contents/MacOS/$1"
    cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$1</string><key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleName</key><string>$1</string><key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>$3</dict></plist>
P
    codesign --force --sign - "$app"
}
swiftc -swift-version 5 -suppress-warnings -O Probe.swift -o "$out/probe"
make_app Target com.workspacemenu.lab.front.target "<key>ProbeTarget</key><true/>"
make_app Probe com.workspacemenu.lab.front.probe "<key>LSUIElement</key><true/>"
[[ ${1:-} == build ]] && exit 0
bash ../setup-mac.sh allow "$out/Probe.app" "$out/Target.app"
mkdir -p /tmp/front
open "$out/Target.app"; sleep 3
open "$out/Probe.app"
for _ in $(seq 1 400); do
    grep -q "^# done\|^# no target" /tmp/front/result.tsv 2>/dev/null && break
    pgrep -x Probe >/dev/null || { sleep 2; pgrep -x Probe >/dev/null || break; }
    sleep 1
done
/usr/bin/log show --last 20m --info --debug --predicate 'eventMessage CONTAINS "Rejecting expired request" OR eventMessage CONTAINS "SETFRONT"' > /tmp/front/system.log 2>&1 || true
cp ~/Library/Logs/DiagnosticReports/Probe* /tmp/front/ 2>/dev/null || true
screencapture -x /tmp/front/end.png || true
python3 -B table.py /tmp/front/result.tsv | tee /tmp/front/table.md
