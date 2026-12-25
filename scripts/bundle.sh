#!/bin/bash
# Assemble only the two release executables, runtime libraries, icon and licenses.
set -euo pipefail
cd "$(dirname "$0")/.."
input=${1:?Expected a directory of linked executables}
swift=${2:-$(command -v swift)}
source_version=$(plutil -extract CFBundleShortVersionString raw WorkspaceMenu/Info.plist)
version=${3:-$source_version}
stage=$(mktemp -d "$PWD/build/bundle.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/WorkspaceMenu.app"
contents="$app/Contents"
res="$contents/Resources"
mkdir -p "$contents"/{MacOS,Helpers,Frameworks} "$res"/{AeroSpace,Defi}
# Only a test version differs from Info.plist, and only in this line. scripts/sign-package.sh checks that.
sed "s|<string>$source_version</string>|<string>$version</string>|" WorkspaceMenu/Info.plist > "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
[[ $(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist") == "$version" ]]
cp LICENSE "$res/"
cp WorkspaceMenu/default-config.toml "$res/"
cp Vendor/AeroSpace/{LICENSE.txt,UPSTREAM.md} "$res/AeroSpace/"
cp -R Vendor/AeroSpace/legal "$res/AeroSpace/"
cp Vendor/Defi/{LICENSE,UPSTREAM.md} "$res/Defi/"
xcrun swift -module-cache-path "$PWD/build/modules" scripts/Icon.swift \
    assets/WorkspaceMenu.png "$res/WorkspaceMenu.icns"
# Sign with the local identity from scripts/local-signing.sh when it exists, so privacy permissions
# such as Accessibility survive rebuilds. WORKSPACEMENU_SIGN_IDENTITY overrides it; "-" is ad-hoc.
identity=${WORKSPACEMENU_SIGN_IDENTITY:-$(security find-identity -p codesigning 2>/dev/null \
    | awk '/"WorkspaceMenu Local Signing"/ { print $2; exit }')}
identity=${identity:--}
main="$contents/MacOS/WorkspaceMenu"
cli="$contents/Helpers/aerospace"
install -m 755 "$input/WorkspaceMenu" "$main"
install -m 755 "$input/aerospace" "$cli"
for tool in "$main" "$cli"; do
    xcrun strip -S -x "$tool"
    # The Swift runtime is provided by macOS, except back-deployed compatibility libraries.
    for lib in $(xcrun otool -L "$tool" | awk '/@rpath\/libswift.*dylib/ { sub(/^@rpath\//, "", $1); print $1 }' | sort -u); do
        target="$contents/Frameworks/$lib"
        if [[ ! -e "$target" ]]; then
            for root in "$(dirname "$swift")" "$(dirname "$(xcrun --find swiftc)")"; do
                for candidate in "$root/../lib/swift/macosx/$lib" "$root"/../lib/swift-*/macosx/"$lib"; do
                    if [[ -f "$candidate" ]]; then
                        cp "$candidate" "$target"
                        break 2
                    fi
                done
            done
            [[ -f "$target" ]] || { echo "Missing Swift runtime $lib" >&2; exit 1; }
            codesign --force --sign "$identity" --timestamp=none "$target"
        fi
    done
done
codesign --force --sign "$identity" --timestamp=none "$cli"
codesign --force --sign "$identity" --timestamp=none "$app"
codesign --verify --deep --strict --all-architectures "$app"
[[ $identity == - ]] && echo "Signed ad-hoc. Run scripts/local-signing.sh once to keep permissions across rebuilds."
bash scripts/check-app.sh "$app"
rm -rf build/WorkspaceMenu.app
mv "$app" build/
echo "Built build/WorkspaceMenu.app"
