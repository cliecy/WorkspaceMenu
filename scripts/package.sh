#!/bin/sh
set -eu
cd "${1:-$(dirname "$0")/../build}"
version=$(plutil -extract CFBundleShortVersionString raw WorkspaceMenu.app/Contents/Info.plist)
name="WorkspaceMenu-$version-macOS-universal.zip"
for arch in arm64 x86_64; do
    xcrun lipo WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu -verify_arch "$arch"
    xcrun lipo WorkspaceMenu.app/Contents/Helpers/aerospace -verify_arch "$arch"
done
ditto -c -k --norsrc --keepParent WorkspaceMenu.app "$name"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
