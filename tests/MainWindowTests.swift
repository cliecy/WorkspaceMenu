import AppKit

// Tests for the main-window unit: Esc steps, command keys, sidebar search with its synonyms, the Workspaces
// page's tiles, Empty row, layout and arrow keys, setup progress, and the header, caption and status texts.

private func checkWindow(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/MainWindowTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testMainWindow() {
    testWindowKeys()
    testSidebarSearch()
    testWorkspaceTiles()
    testSetupProgress()
    testWindowTexts()
}

@MainActor
private func testWindowKeys() {
    checkWindow(WindowEscape.step(pendingChoice: true, pendingReset: true, inspectorOpen: true, searching: true)
                == .cancelChoice, "Esc cancels a pending choice first")
    checkWindow(WindowEscape.step(pendingChoice: false, pendingReset: true, inspectorOpen: true, searching: true)
                == .cancelReset, "Then a pending reset confirmation")
    checkWindow(WindowEscape.step(pendingChoice: false, pendingReset: false, inspectorOpen: true, searching: true)
                == .closeInspector, "Then it closes the Inspector")
    checkWindow(WindowEscape.step(pendingChoice: false, pendingReset: false, inspectorOpen: false, searching: true)
                == .clearSearch, "Then it clears the search")
    checkWindow(WindowEscape.step(pendingChoice: false, pendingReset: false, inspectorOpen: false, searching: false)
                == .hide, "Finally it hides the window")

    func key(_ key: String, option: Bool = false, shift: Bool = false) -> WindowCommand? {
        WindowCommand.of(key: key, command: true, option: option, shift: shift, control: false)
    }
    checkWindow(key("f") == .search && key("0") == .allDisplays && key(",") == .general && key("/") == .guide, "⌘F, ⌘0, ⌘, and ⌘/")
    checkWindow(key("i", option: true) == .toggleInspector && key("i") == nil, "⌥⌘I toggles the Inspector; ⌘I is not ours")
    checkWindow(key("r") == .reload && key("z") == .undo && key("w") == .hide && key("q") == .quit, "⌘R, ⌘Z, ⌘W and ⌘Q")
    checkWindow(key("z", shift: true) == nil, "⇧⌘Z is left to text fields")
    checkWindow(WindowCommand.of(key: "f", command: false, option: false, shift: false, control: false) == nil,
                "Plain keys are not commands")
}

@MainActor
private func testSidebarSearch() {
    for term in ["fullscreen", "全屏"] {
        let pages = SidebarSearch.settings(matching: term)
        checkWindow(pages.contains(.guide) && pages.contains(.shortcuts), "Find maximize and fullscreen guidance by \(term)")
        checkWindow(!pages.contains(.menuBar) && !pages.contains(.general), "No retired fullscreen controls for \(term)")
    }
    for term in ["space", "空间"] {
        checkWindow(SidebarSearch.settings(matching: term).contains(.guide), "Find Spaces guidance by \(term)")
    }
    for term in ["update", "更新"] {
        let pages = SidebarSearch.settings(matching: term)
        checkWindow(pages.contains(.general) && pages.contains(.guide), "Find update controls by \(term)")
        checkWindow(!pages.contains(.menuBar) && !pages.contains(.shortcuts), "No unrelated update matches for \(term)")
    }
    checkWindow(SidebarSearch.settings(matching: "").count == 10, "An empty search lists every settings page")
    checkWindow(SidebarSearch.settings(matching: "guide").contains(.guide), "guide finds Quick guide")
    checkWindow(SidebarSearch.settings(matching: "手册").contains(.guide), "手册 finds Quick guide")
    checkWindow(SidebarSearch.settings(matching: "吸附").contains(.guide), "吸附 finds Quick guide")
    checkWindow(SidebarSearch.settings(matching: "gap").contains(.behaviour), "gap finds Window behaviour")
    checkWindow(SidebarSearch.settings(matching: "间距").contains(.behaviour), "间距 finds Window behaviour")
    checkWindow(SidebarSearch.settings(matching: "Accordion").contains(.behaviour), "Search ignores case")
    checkWindow(SidebarSearch.settings(matching: "手风琴").contains(.behaviour), "手风琴 finds Window behaviour")
    checkWindow(SidebarSearch.settings(matching: "manual").contains(.behaviour), "manual finds Window behaviour")
    checkWindow(SidebarSearch.settings(matching: "monitor").contains(.displays), "monitor finds Displays")
    checkWindow(SidebarSearch.settings(matching: "显示器").contains(.displays), "显示器 finds Displays")
    checkWindow(SidebarSearch.settings(matching: "hotkey").contains(.shortcuts), "hotkey finds Shortcuts")
    checkWindow(SidebarSearch.settings(matching: "快捷键").contains(.shortcuts), "快捷键 finds Shortcuts")
    checkWindow(SidebarSearch.settings(matching: "pip").contains(.rules), "PiP finds App rules")
    checkWindow(SidebarSearch.settings(matching: "画中画").contains(.rules), "画中画 finds App rules")
    checkWindow(SidebarSearch.settings(matching: "float title").contains(.rules), "Every word must match")
    checkWindow(SidebarSearch.settings(matching: "zzzz-nothing").isEmpty, "Nonsense matches nothing")
    checkWindow(SidebarSearch.matches("men", title: "Menu bar", keywords: []), "Titles match by substring")
}

private func space(_ name: String, screen: Int = 1, apps: [String] = [], visible: Bool = false, focus: Bool = false) -> Workspace {
    var space = Workspace(screen: screen, name: name, visible: visible, focus: focus, display: "Display \(screen)")
    space.apps = apps
    space.pids = apps.indices.map { Int32($0 + 100) }
    return space
}

@MainActor
private func testWorkspaceTiles() {
    let spaces = [space("1", apps: ["Safari"], visible: true, focus: true), space("2"), space("3", apps: ["Mail"]),
                  space("4", visible: true)]
    let hidden = WorkspacesPage.split(spaces, showEmpty: false)
    checkWindow(hidden.tiles.map(\.name) == ["1", "3", "4"], "Occupied, focused and shown workspaces are tiles")
    checkWindow(hidden.empty.map(\.name) == ["2"], "Other empty workspaces go in the Empty row")
    let shown = WorkspacesPage.split(spaces, showEmpty: true)
    checkWindow(shown.tiles.count == 4 && shown.empty.isEmpty, "Show empty makes every workspace a tile")

    checkWindow(WorkspacesPage.sideBySide(displays: 2, width: 600, inspector: true), "Two displays sit side by side at 600 pt")
    checkWindow(!WorkspacesPage.sideBySide(displays: 2, width: 599, inspector: true), "Narrower content stacks the cards")
    checkWindow(!WorkspacesPage.sideBySide(displays: 1, width: 1200, inspector: true), "One display is one card")
    // Issue 43: opening the Inspector takes its width from the page, and no display moves, whatever the window's size
    let taken = DS.Width.inspector + DS.Space.gutter
    for window in stride(from: CGFloat(760), through: 2400, by: 20) {
        let closed = window - DS.Width.sidebar - DS.Space.gutter - 2 * DS.Space.xl
        checkWindow(WorkspacesPage.sideBySide(displays: 2, width: closed, inspector: false)
                        == WorkspacesPage.sideBySide(displays: 2, width: closed - taken, inspector: true), "The displays stay where they are at \(window)")
    }

    // Two cards beside each other: 1 2 / 3 and 4 5 / 6, with 7 as an empty pill under the first
    func tile(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 160, height: 88) }
    let map = ["1": tile(0, 0), "2": tile(170, 0), "3": tile(0, 98), "4": tile(400, 0), "5": tile(570, 0), "6": tile(400, 98),
               "7": CGRect(x: 40, y: 200, width: 30, height: 20)], all = ["1", "2", "3", "7", "4", "5", "6"]
    func go(_ from: String, _ dx: Int, _ dy: Int) -> String? { WorkspacesPage.neighbour(of: from, dx: dx, dy: dy, frames: map, order: all) }
    checkWindow(go("2", 1, 0) == "4" && go("4", -1, 0) == "2", "→ and ← go on to the card beside")
    checkWindow(go("1", 0, 1) == "3" && go("4", 0, 1) == "6" && go("6", 0, -1) == "4", "↓ and ↑ stay in their column")
    checkWindow(go("5", 0, 1) == "6" && go("3", 0, 1) == "7" && go("7", 0, -1) == "3", "↓ finds the nearest one, and an empty workspace too")
    checkWindow(go("1", 0, -1) == nil && go("7", 0, 1) == nil, "Nothing above the first row or under the last")
    checkWindow(go("5", 1, 0) == "6" && go("1", -1, 0) == "1", "At the end of a row → goes on, and ← stops at the start")
    checkWindow(WorkspacesPage.neighbour(of: "9", dx: 1, dy: 0, frames: map, order: all) == nil, "One that isn't there has no neighbour")

    let order = ["1", "2", "3"]
    checkWindow(WorkspacesPage.step(order, from: nil, by: 1) == "1", "→ with nothing selected starts at the first")
    checkWindow(WorkspacesPage.step(order, from: nil, by: -1) == "3", "← with nothing selected starts at the last")
    checkWindow(WorkspacesPage.step(order, from: "2", by: 1) == "3", "→ moves to the next workspace")
    checkWindow(WorkspacesPage.step(order, from: "3", by: 4) == "3", "Moves stop at the end")
    checkWindow(WorkspacesPage.step(order, from: "2", by: -4) == "1", "Moves stop at the start")
    checkWindow(WorkspacesPage.step([], from: "2", by: 1) == nil, "Nothing to move through")
}

@MainActor
private func testSetupProgress() {
    checkWindow(SetupProgress.Step.allCases == [.behaviour, .accessibility, .switching], "Choose before granting access")
    let manual = SetupProgress.of(integrated: true, axTrusted: true, picked: false, tried: true, current: .native)
    checkWindow(manual.complete, "Keeping the preselected Manual option completes setup")
    let fresh = SetupProgress.of(integrated: true, axTrusted: false, picked: false, tried: false)
    checkWindow(fresh.done == 0 && !fresh.complete, "A fresh install has done nothing")
    let granted = SetupProgress.of(integrated: true, axTrusted: true, picked: true, tried: false)
    checkWindow(manual.dismissTitle == L.done && fresh.dismissTitle != L.done && granted.dismissTitle != L.done,
                "Done is reserved for a finished checklist, even when only the trial is missing")
    checkWindow(granted.accessibility && granted.pickedDefault && granted.done == 2, "Steps tick off as they happen")
    let companion = SetupProgress.of(integrated: false, axTrusted: false, picked: false, tried: true)
    checkWindow(companion.complete, "The separate app needs neither permission nor a default behaviour")
    let unified = SetupProgress.of(integrated: true, axTrusted: false, picked: false, tried: false, current: .automatic,
                                   unified: true)
    checkWindow(unified.pickedDefault && unified.done == 1,
                "With the unified mode, keeping the preselected Keep layout default completes the first step")
}

@MainActor
private func testWindowTexts() {
    let displays = [
        DisplayInfo(id: "cg:1", screen: 1, name: "Built-in Retina Display", builtIn: true, portrait: false, main: true,
                    connected: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), pattern: "Built-in"),
        DisplayInfo(id: "name:LG", screen: nil, name: "LG", builtIn: false, portrait: false, main: false,
                    connected: false, frame: nil, pattern: "LG"),
    ]
    checkWindow(MainView.title(of: .workspaces(display: nil), displays: displays) == L.allDisplays, "All displays title")
    checkWindow(MainView.title(of: .workspaces(display: "cg:1"), displays: displays) == "Built-in Retina Display",
                "A display page is titled with the display's name, not its id")
    checkWindow(MainView.title(of: .workspaces(display: "cg:9"), displays: displays) == L.allDisplays,
                "An unknown display falls back to All displays")
    checkWindow(MainView.title(of: .rules, displays: displays) == Page.rules.title, "Settings pages use their title")

    checkWindow(InspectorView.caption(nil, display: nil) == L.notRunningCaption, "A workspace that is not running")
    checkWindow(InspectorView.caption(space("6", visible: true, focus: true), display: "Built-in")
                == L.onDisplay("Built-in", focused: true), "A focused workspace")
    checkWindow(InspectorView.caption(space("6", visible: true), display: "Built-in")
                == L.onDisplay("Built-in", focused: false), "A shown workspace")
    checkWindow(InspectorView.caption(space("6"), display: nil).contains("Display 1"),
                "A hidden workspace names the display the engine reports")

    checkWindow(StatusBarView.issues(1) != StatusBarView.issues(2), "The issue pill counts in words")
}
