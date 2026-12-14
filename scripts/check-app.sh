#!/bin/bash
# Exercise the real parser and CLI with no accessibility prompt or active tiler.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/WorkspaceMenu.app}
main="$app/Contents/MacOS/WorkspaceMenu"
cli="$app/Contents/Helpers/aerospace"
resources="$app/Contents/Resources"
codesign --verify --deep --strict --all-architectures "$app"
test -s "$resources/WorkspaceMenu.icns"
test -s "$resources/AeroSpace/LICENSE.txt"
for file in Vendor/AeroSpace/legal/third-party-license/*.txt; do
    cmp "$file" "$resources/AeroSpace/legal/third-party-license/$(basename "$file")"
done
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
status=0
"$main" --check-config "$tmp/broken.toml" 2>"$tmp/errors" || status=$?
test "$status" -eq 1 && grep -q ERROR "$tmp/errors" || {
    echo "Expected the embedded parser to reject invalid TOML." >&2
    exit 1
}
echo "Verified app signature, default and example configs, invalid input, CLI and license files."
