#!/bin/sh
# Exercise the bridge in the patch without compiling or opening the window manager.
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/modules
git apply --stat integrations/aerospace-menu.patch >/dev/null
(
    cat tests/handoff/Mocks.swift
    # The only new file in the patch is WorkspaceMenuBridge.swift.
    sed -n '/^+++ b\/Sources\/AppBundle\/ui\/WorkspaceMenuBridge.swift$/,/^diff --git /p' \
        integrations/aerospace-menu.patch |
        sed -n 's/^+\([^+].*\)$/\1/p' |
        sed -e '/^import AppKit/d' -e 's/NSWorkspace/MockWorkspace/g' \
            -e 's/NSRunningApplication/MockApplication/g' \
            -e 's/DistributedNotificationCenter/TestNotificationCenter/g'
    cat tests/handoff/Cases.swift
) > build/HandoffTests.swift
xcrun swiftc -module-cache-path "$PWD/build/modules" -parse-as-library \
    build/HandoffTests.swift -o build/test-handoff
build/test-handoff
