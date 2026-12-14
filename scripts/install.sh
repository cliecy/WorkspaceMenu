#!/bin/sh
# Install the verified build for the current user only.
set -eu
cd "$(dirname "$0")/.."
src=build/WorkspaceMenu.app
dir="${HOME:?}/Applications"
dest="$dir/WorkspaceMenu.app"
codesign --verify --strict "$src"
if [ -L "$dest" ] || [ -e "$dest" ]; then
    id=$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist" 2>/dev/null || true)
    if [ -L "$dest" ] || [ "$id" != local.cliecy.WorkspaceMenu ]; then
        echo "Refusing to replace an unrelated or linked app at $dest" >&2
        exit 1
    fi
    if pgrep -x -u "$(id -u)" WorkspaceMenu >/dev/null; then
        echo 'Right-click the workspace strip and quit WorkspaceMenu before updating.' >&2
        exit 1
    fi
fi
mkdir -p "$dir"
stage=$(mktemp -d "$dir/.WorkspaceMenu.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "$src" "$stage/WorkspaceMenu.app"
codesign --verify --strict "$stage/WorkspaceMenu.app"
if [ -d "$dest" ]; then
    backup="$dir/WorkspaceMenu.backup.$(date +%s).app"
    if [ -e "$backup" ]; then exit 1; fi
    mv "$dest" "$backup"
    echo "Saved previous build at $backup"
fi
if ! mv "$stage/WorkspaceMenu.app" "$dest"; then
    if [ -n "${backup:-}" ]; then mv "$backup" "$dest"; fi
    exit 1
fi
echo "Installed $dest"
