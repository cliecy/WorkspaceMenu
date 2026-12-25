#!/bin/bash
# Exercise the real parser and CLI with no accessibility prompt or active tiler.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/WorkspaceMenu.app}
main="$app/Contents/MacOS/WorkspaceMenu"
cli="$app/Contents/Helpers/aerospace"
resources="$app/Contents/Resources"
codesign --verify --deep --strict --all-architectures "$app"
# Apple silicon only, and the executables accept the same oldest macOS as Info.plist.
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
# With a 2.x number it would be offered a 2.x as an update, in place of this version.
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ ${version%%.*} -ge 3 ]] || { echo "This is 3.0 code but calls itself $version" >&2; exit 1; }
for tool in "$main" "$cli"; do
    test "$(xcrun lipo -archs "$tool")" = arm64
    test "$(xcrun otool -l "$tool" | awk '$1 == "minos" { print $2 }')" = "$minimum"
done
test -s "$resources/WorkspaceMenu.icns"
test -s "$resources/AeroSpace/LICENSE.txt"
for file in Vendor/AeroSpace/legal/third-party-license/*.txt; do
    cmp "$file" "$resources/AeroSpace/legal/third-party-license/$(basename "$file")"
done
cmp Vendor/Defi/LICENSE "$resources/Defi/LICENSE"
"$cli" --help >/dev/null
"$main" --check-config "$resources/default-config.toml"
"$main" --check-config examples/aerospace.toml
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'config-version = [\n' > "$tmp/broken.toml"
cat > "$tmp/validate-only.toml" <<EOF
after-startup-command = ['exec-and-forget touch "$tmp/unexpected"']
EOF
"$main" --check-config "$tmp/validate-only.toml"
test ! -e "$tmp/unexpected"
# WorkspaceMenu's window-mode and arrange commands parse in bindings, and a missing action is rejected.
cat > "$tmp/modes.toml" <<'TOML'
[mode.main.binding]
alt-shift-m = 'window-mode cycle'
alt-shift-n = ['arrange next', 'arrange --workspace 2 undo', 'window-mode --workspace 3 native']
alt-shift-k = ['window-mode keep-layout', 'window-mode --workspace 2 keep-layout-off', 'arrange promote', 'arrange free']
alt-shift-a = ['window-mode keep-layout-all-toggle', 'window-mode keep-layout-none', 'window-mode restore-previous', 'arrange all:columns']
TOML
"$main" --check-config "$tmp/modes.toml"
printf "[mode.main.binding]\nalt-shift-m = 'window-mode'\n" > "$tmp/no-action.toml"
if "$main" --check-config "$tmp/no-action.toml" 2>/dev/null; then
    echo "Expected window-mode without an action to be rejected." >&2
    exit 1
fi
"$cli" window-mode --help | grep -q keep-layout-on
"$cli" window-mode --help | grep -q restore-previous
"$cli" window-mode --help | grep -q on-demand
"$cli" arrange --help | grep -q promote
status=0
"$main" --check-config "$tmp/broken.toml" 2>"$tmp/errors" || status=$?
test "$status" -eq 1 && grep -q ERROR "$tmp/errors" || {
    echo "Expected the embedded parser to reject invalid TOML." >&2
    exit 1
}
echo "Verified app signature, default and example configs, invalid input, window mode commands, CLI and license files."
