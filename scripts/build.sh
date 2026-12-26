#!/bin/bash
# SwiftPM links the tiler directly into WorkspaceMenu. Only the CLI is a helper.
# WorkspaceMenu 3 is built for Apple silicon only; the minimum macOS comes from Info.plist.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-native}" in
    native) ;;
    *) echo "Usage: $0 [native]" >&2; exit 2 ;;
esac
swift=${SWIFT_EXECUTABLE:-$(command -v swift)}
mkdir -p build
stage=$(mktemp -d "$PWD/build/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
# A test version (3.0.0-beta.1) is named by its tag, not by a commit: Info.plist keeps the last released version,
# because the commit that changes it is what the Release workflow publishes.
version=${WORKSPACEMENU_VERSION:-$(plutil -extract CFBundleShortVersionString raw WorkspaceMenu/Info.plist)}
[[ -z ${WORKSPACEMENU_VERSION:-} || $version =~ ^[0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]*$ ]] \
    || { echo "WORKSPACEMENU_VERSION is for test versions like 3.0.0-beta.1, not $version" >&2; exit 2; }
minimum=$(plutil -extract LSMinimumSystemVersion raw WorkspaceMenu/Info.plist)
version=$(bash scripts/version.sh "$version")
commit=$(git rev-parse HEAD 2>/dev/null || echo source-archive)
printf '%s\n%s\n%.8s\n' "$version" "$commit" "$commit" > "$stage/build-info.txt"
flags=(--configuration release --build-system native --triple "arm64-apple-macosx$minimum"
       --force-resolved-versions
       -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
       -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __aero_build -Xlinker "$stage/build-info.txt"
       -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
echo "Compiling WorkspaceMenu $version and aerospace for arm64, macOS $minimum or later"
"$swift" build "${flags[@]}"
bin=$("$swift" build "${flags[@]}" --show-bin-path)
mkdir -p "$stage/out"
cp "$bin/WorkspaceMenu" "$bin/aerospace" "$stage/out/"
bash scripts/bundle.sh "$stage/out" "$swift" "$version"
