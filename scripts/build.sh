#!/bin/sh
# Build a self-contained menu bar application with the macOS SDK.
set -eu
cd "$(dirname "$0")/.."
case "${1:-native}" in
    native) archs=$(uname -m) ;;
    universal) archs="arm64 x86_64" ;;
    *) echo "Usage: $0 [native|universal]" >&2; exit 2 ;;
esac

mkdir -p build
stage=$(mktemp -d "$PWD/build/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/WorkspaceMenu.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
cp WorkspaceMenu/Info.plist "$app/Contents/"
cp LICENSE "$resources/LICENSE"
plutil -lint "$app/Contents/Info.plist"
minimum=$(plutil -extract LSMinimumSystemVersion raw WorkspaceMenu/Info.plist)

xcrun swift -module-cache-path "$PWD/build/modules" scripts/Icon.swift \
    assets/WorkspaceMenu.png "$resources/WorkspaceMenu.icns"

set --
for arch in $archs; do
    echo "Building WorkspaceMenu ($arch)"
    xcrun swiftc -parse-as-library -O -target "$arch-apple-macosx$minimum" \
        -module-cache-path "$PWD/build/modules" -file-prefix-map "$PWD=." \
        -import-objc-header WorkspaceMenu/Notify.h WorkspaceMenu/*.swift \
        -o "$stage/$arch"
    set -- "$@" "$stage/$arch"
done
bin="$app/Contents/MacOS/WorkspaceMenu"
if [ "$#" -gt 1 ]; then
    xcrun lipo -create "$@" -output "$bin"
else
    mv "$1" "$bin"
fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
rm -rf build/WorkspaceMenu.app
mv "$app" build/
echo "Built build/WorkspaceMenu.app"
