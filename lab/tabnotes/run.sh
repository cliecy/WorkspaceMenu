#!/bin/bash
# Builds and plays the probe of what apps say about their tabs on a hosted Mac. See Probe.swift.
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} != build && ${RUNNER_ENVIRONMENT:-} != github-hosted ]]; then echo "Only on a hosted Mac." >&2; exit 1; fi
out=${FRONT_APPS:-/tmp/tabs-apps}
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
make_app TabTarget com.workspacemenu.lab.tabs.target "<key>TabTarget</key><true/>"
make_app TabProbe com.workspacemenu.lab.tabs.probe "<key>LSUIElement</key><true/>"
[[ ${1:-} == build ]] && exit 0
bash ../setup-mac.sh allow "$out/TabProbe.app" "$out/TabTarget.app"
mkdir -p /tmp/front /tmp/tabs /tmp/tabs-docs
open "$out/TabTarget.app"
defaults write com.apple.TextEdit AppleWindowTabbingMode -string always
for name in a b c; do echo "$name" > /tmp/tabs-docs/$name.txt; done
open -a TextEdit /tmp/tabs-docs/a.txt /tmp/tabs-docs/b.txt /tmp/tabs-docs/c.txt
open /tmp; open -a Terminal; sleep 8
open "$out/TabProbe.app"
for _ in $(seq 1 90); do grep -q "^# done" /tmp/tabs/result.txt 2>/dev/null && break; sleep 1; done
screencapture -x /tmp/front/end.png || true
cp /tmp/tabs/result.txt /tmp/front/ || true
{ echo '```'; cat /tmp/tabs/result.txt; echo '```'; } | tee /tmp/front/table.md
