#!/bin/bash
# Builds and plays the key probe on a hosted Mac. See Probe.swift.
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} != build && ${RUNNER_ENVIRONMENT:-} != github-hosted ]]; then echo "Only on a hosted Mac." >&2; exit 1; fi
out=${FRONT_APPS:-/tmp/keys-apps}
mkdir -p "$out"
swiftc -swift-version 5 -suppress-warnings -O Probe.swift -o "$out/probe"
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
make_app KeyProbe com.workspacemenu.lab.keys.probe "<key>LSUIElement</key><true/>"
[[ ${1:-} == build ]] && exit 0
bash ../setup-mac.sh allow "$out/KeyProbe.app"
mkdir -p /tmp/front
echo text > /tmp/a.txt; open -a Terminal; sleep 3; open -a TextEdit /tmp/a.txt; sleep 6
open -g "$out/KeyProbe.app"
for _ in $(seq 1 200); do grep -q "^# done" /tmp/front/result.txt 2>/dev/null && break; sleep 1; done
{ echo "\`\`\`"; cat /tmp/front/result.txt; echo "\`\`\`"; } | tee /tmp/front/table.md
