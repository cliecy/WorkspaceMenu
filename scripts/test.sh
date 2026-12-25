#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

# The tests keep their preferences in a folder of their own (tests/TestDefaults.swift). However they end, the folder goes,
# and nothing of theirs may be left in ~/Library/Preferences.
WORKSPACEMENU_TEST_PREFERENCES=$(mktemp -d "${TMPDIR:-/tmp}/workspacemenu-tests.XXXXXX")
export WORKSPACEMENU_TEST_PREFERENCES
preferences() {
    ls "$HOME/Library/Preferences" 2>/dev/null |
        grep -E '^WorkspaceMenu.*Tests|[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}.*\.plist$' || true
}
preferences >"$WORKSPACEMENU_TEST_PREFERENCES/before"
finish() {
    status=$?
    trap - EXIT
    left=$(preferences | grep -vxF -f "$WORKSPACEMENU_TEST_PREFERENCES/before" || true)
    rm -rf "$WORKSPACEMENU_TEST_PREFERENCES"
    if [ -n "$left" ]; then
        echo "error: the tests left preferences in ~/Library/Preferences; name the suite with testSuite():" >&2
        echo "$left" >&2
        [ "$status" -ne 0 ] || status=1
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

plutil -lint WorkspaceMenu/Info.plist
python3 -B scripts/check_defi.py
mkdir -p build/modules
# These are shared with the engine and have no engine dependencies.
xcrun swiftc -D TESTING -module-cache-path "$PWD/build/modules" \
    $(find WorkspaceMenu -name '*.swift') tests/*.swift \
    Vendor/AeroSpace/Sources/Common/workspaceMenu/*.swift \
    -o build/test-menu
# In both languages, whatever this Mac speaks: some cases read the English words, others the Chinese ones.
build/test-menu -AppleLanguages '(en)'
build/test-menu -AppleLanguages '(zh-Hans)'
# The engine needs the Swift toolchain from .swift-version (see CONTRIBUTING.md)
"${SWIFT_EXECUTABLE:-swift}" test --scratch-path build/swiftpm-test
sh tests/handoff/check.sh

python3 -B -m unittest discover -s tests -v

karabiner=$(command -v karabiner_cli || true)
if [ -z "$karabiner" ]; then
    karabiner=/Applications/Karabiner-Elements.app/Contents/Helpers/karabiner_cli
fi
if [ ! -x "$karabiner" ]; then
    karabiner="/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli"
fi
if [ -x "$karabiner" ]; then
    "$karabiner" --lint-complex-modifications examples/karabiner/workspace.json
else
    echo "Skipping Karabiner lint (karabiner_cli unavailable)."
fi
