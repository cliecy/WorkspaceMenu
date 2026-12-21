import AppKit

// An Auto-tile workspace whose windows are stacked in a Focus (accordion) container says so once, with the key
// that puts them side by side again, so a layout set long ago never looks like broken tiling.

private func checkStacked(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/StackedHintTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor func testStackedHint() {
    var hint = StackedWindowsHint()
    checkStacked(!hint.update(focused: "1", stacked: false), "a tiled workspace says nothing")
    checkStacked(hint.update(focused: "1", stacked: true), "the workspace in front becoming stacked says so")
    checkStacked(!hint.update(focused: "1", stacked: true), "staying on it repeats nothing")
    checkStacked(!hint.update(focused: "2", stacked: false), "leaving for a tiled workspace says nothing")
    checkStacked(hint.update(focused: "1", stacked: true), "coming back to a stacked workspace says so again")
    checkStacked(hint.update(focused: "3", stacked: true), "arriving at another stacked workspace says so")
    checkStacked(!hint.update(focused: nil, stacked: false), "no focused workspace says nothing")

    var fresh = StackedWindowsHint()
    checkStacked(fresh.update(focused: "1", stacked: true), "a workspace already stacked at launch says so")

    let bindings = [
        "alt-slash": ["layout tiles accordion"],
        "alt-t": ["layout floating tiling"],
        "alt-backslash": ["layout horizontal vertical"],
        "alt-a": ["layout accordion"],
    ]
    checkStacked(StackedWindowsHint.tilesKeys(in: bindings) == ["⌥/"], "only layout bindings that bring tiles back")
    checkStacked(StackedWindowsHint.tilesKeys(in: ["alt-y": ["mode main", "layout --root h_tiles"]]) == ["⌥Y"],
                 "any command of a binding counts")
    checkStacked(StackedWindowsHint.tilesKeys(in: [:]).isEmpty, "no binding, no key")
    checkStacked(L.windowsStacked("⌥/").contains("⌥/") && !L.windowsStacked(nil).isEmpty, "the message names the key")
}
