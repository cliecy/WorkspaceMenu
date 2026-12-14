#!/bin/bash
# SwiftPM links the tiler directly into WorkspaceMenu. Only the CLI is a helper.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-native}" in
    native) archs=("$(uname -m)") ;;
    universal) archs=(arm64 x86_64) ;;
    *) echo "Usage: $0 [native|universal]" >&2; exit 2 ;;
esac
swift=${SWIFT_EXECUTABLE:-$(command -v swift)}
mkdir -p build
stage=$(mktemp -d "$PWD/build/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
version=$(plutil -extract CFBundleShortVersionString raw WorkspaceMenu/Info.plist)
commit=$(git rev-parse HEAD 2>/dev/null || echo source-archive)
printf '%s\n%s\n%.8s\n' "$version" "$commit" "$commit" > "$stage/build-info.txt"
apps=()
tools=()
for arch in "${archs[@]}"; do
    flags=(--configuration release --build-system native --triple "$arch-apple-macosx14.0"
           --force-resolved-versions
           -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
           -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __aero_build -Xlinker "$stage/build-info.txt"
           -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    echo "Compiling WorkspaceMenu and aerospace for $arch"
    "$swift" build "${flags[@]}"
    bin=$("$swift" build "${flags[@]}" --show-bin-path)
    apps+=("$bin/WorkspaceMenu")
    tools+=("$bin/aerospace")
done
mkdir -p "$stage/out"
xcrun lipo -create "${apps[@]}" -output "$stage/out/WorkspaceMenu"
xcrun lipo -create "${tools[@]}" -output "$stage/out/aerospace"
bash scripts/bundle.sh "$stage/out" "$swift"
