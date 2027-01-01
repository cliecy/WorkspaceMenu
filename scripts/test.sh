#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

# The tests keep their preferences in a folder of their own (tests/TestDefaults.swift), and it goes however they end.
WORKSPACEMENU_TEST_PREFERENCES=$(mktemp -d "${TMPDIR:-/tmp}/workspacemenu-tests.XXXXXX")
export WORKSPACEMENU_TEST_PREFERENCES
trap 'rm -rf "$WORKSPACEMENU_TEST_PREFERENCES"' EXIT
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
