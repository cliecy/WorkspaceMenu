import AppKit

// Window management modes: layout math, persistence, CLI parsing and the controller against a fake engine.

@MainActor
final class FakeEngine: WindowEngine {
    var installed: (WindowMode, [String: WindowMode]) = (.automatic, [:])
    var installedTiling: [String: String] = [:]
    var installedKept: (KeptLayout, [String: KeptLayout]) = (.free, [:])
    var promotions = 0
    var canPromote = true

    func installKeptLayouts(default layout: KeptLayout, workspaces: [String: KeptLayout]) {
        installedKept = (layout, workspaces)
    }

    func promoteFocusedWindow() -> Bool {
        guard canPromote else { return false }
        promotions += 1
        return true
    }
    var scrolling: Set<String> = []
    var stripActions: [StripAction] = []
    func scrolls(_ workspace: String) -> Bool { scrolling.contains(workspace) }
    func runStripAction(_ action: StripAction, workspace: String) -> Bool {
        stripActions.append(action)
        return true
    }
    var focused = "1"
    var spaces: [String: EngineWorkspace] = [:]
    var applied: [[UInt64: CGRect]] = []
    var paused = false
    var allowed = true
    func canMoveWindows() -> Bool { allowed }
    var sessions = 0
    var toggle: FloatingToggle = .floated
    /// Like an app with a minimum width: wider than requested, and pushed back inside x 0...1200.
    var minWidth: CGFloat = 0

    func install(default mode: WindowMode, workspaces: [String: WindowMode], tiling: [String: String]) {
        installed = (mode, workspaces)
        installedTiling = tiling
    }
    func focusedWorkspace() -> String { focused }
    func workspace(_ name: String) async -> EngineWorkspace? {
        await Task.yield() // Like the AX reads, let other actions run in between
        return spaces[name]
    }

    var hidden: Set<String> = []
    func framesHidden(_ ids: Set<UInt64>, workspace: String) -> Bool {
        hidden.contains(workspace) && spaces[workspace]?.windows.contains { ids.contains($0.id) } == true
    }

    func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int {
        applied.append(frames)
        guard var space = spaces[workspace] else { return 0 }
        var moved = 0
        space.windows = space.windows.map { window in
            guard var frame = frames[window.id] else { return window }
            if frame.width < minWidth {
                frame.size.width = minWidth
                if frame.maxX > 1200 { frame.origin.x = 0 }
            }
            moved += 1
            return LayoutWindow(id: window.id, frame: frame, focused: window.focused)
        }
        spaces[workspace] = space
        return moved
    }

    func setTiling(_ layout: String, workspace: String) -> Bool {
        guard spaces[workspace] != nil, LayoutSpec.tiling.contains(layout) else { return false }
        spaces[workspace]?.rootLayout = layout
        return true
    }

    func toggleFloating() async -> FloatingToggle { toggle }

    var focusedState = FocusedWindowInfo.none
    func focusedWindowState() async -> FocusedWindowInfo { focusedState }

    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)? {
        if paused { return nil }
        sessions += 1
        return await body()
    }
}

private func checkModes(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/ModeTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

private func testLayoutMath() {
    let bounds = CGRect(x: 100, y: 50, width: 1000, height: 600)
    func windows(_ count: Int, focus: Int = 0) -> [LayoutWindow] {
        // Reverse x so ordering by position is observable.
        (0..<count).map { LayoutWindow(id: UInt64($0 + 1), frame: CGRect(x: 900 - $0 * 100, y: 60, width: 50, height: 50),
                                       focused: $0 == focus) }
    }
    let columns = LayoutMath.frames(LayoutSpec.builtIn[0], windows: windows(3), bounds: bounds, gapX: 10, gapY: 10)
    checkModes(columns.count == 3, "Every window gets a frame")
    let sorted = columns.sorted { $0.value.minX < $1.value.minX }.map(\.key)
    checkModes(sorted == [3, 2, 1], "Columns keep the windows' left-to-right order")
    let left = columns[3]!, middle = columns[2]!, right = columns[1]!
    checkModes(left.minX == 100 && right.maxX == 1100, "Outer edges touch the outer gaps")
    checkModes(middle.minX - left.maxX == 10 && right.minX - middle.maxX == 10, "One inner gap between neighbours")
    checkModes(left.minY == 50 && left.height == 600, "Columns span the full height")

    let main = LayoutMath.frames(LayoutSpec.builtIn[3], windows: windows(3, focus: 2), bounds: bounds, gapX: 0, gapY: 0)
    checkModes(main[3] == CGRect(x: 100, y: 50, width: 600, height: 600), "The focused window takes the main slot")
    checkModes(main[1]!.minX == 700 && main[2]!.minX == 700, "Others stack on the right")

    let grid = LayoutMath.slots(LayoutSpec.builtIn[2], count: 5)
    checkModes(grid.count == 5 && grid[3].width == 0.5 && grid[0].width < 0.34, "Grid fills the last row")
    for kind in LayoutSpec.builtIn {
        for n in 1...9 {
            let frames = LayoutMath.frames(kind, windows: windows(n), bounds: bounds, gapX: 8, gapY: 8)
            checkModes(frames.count == n, "\(kind.id) frames every one of \(n) windows")
            checkModes(frames.values.allSatisfy { bounds.contains($0) && $0.width >= 1 && $0.height >= 1 },
                       "\(kind.id) stays inside the workspace for \(n) windows")
        }
    }

    let custom = LayoutSpec(id: "three", name: "Three", kind: .custom, columns: [1, 2, 1])
    let three = LayoutMath.slots(custom, count: 3)
    checkModes(three.map(\.width) == [0.25, 0.5, 0.25], "Custom column ratios")
    checkModes(LayoutMath.slots(custom, count: 2).map(\.width) == [1.0 / 3, 2.0 / 3], "Fewer windows keep leading ratios")
    let five = LayoutMath.slots(custom, count: 5)
    checkModes(five.count == 5 && five[2...].allSatisfy { $0.minX == 0.75 && abs($0.height - 1.0 / 3) < 1e-9 },
               "Extra windows share the last column")
    let slots = LayoutSpec(id: "r", name: "R", kind: .custom, slots: [[0, 0, 0.6, 1], [0.6, 0, 0.4, 1]])
    checkModes(LayoutMath.slots(slots, count: 1) == [CGRect(x: 0, y: 0, width: 0.6, height: 1)], "Free slots in order")
    // Applying a layout to its own result changes nothing, so repeating it never swaps windows.
    let nested = LayoutSpec(id: "nested", name: "Nested", kind: .custom, slots: [[0.25, 0.25, 0.5, 0.5], [0, 0, 1, 1]])
    for kind in LayoutSpec.builtIn + [custom, slots, nested] {
        for n in 1...7 {
            for focus in [0, n - 1] {
                let first = LayoutMath.frames(kind, windows: windows(n, focus: focus), bounds: bounds, gapX: 8, gapY: 8)
                let placed = (0..<n).map { LayoutWindow(id: UInt64($0 + 1), frame: first[UInt64($0 + 1)]!, focused: $0 == focus) }
                let second = LayoutMath.frames(kind, windows: placed, bounds: bounds, gapX: 8, gapY: 8)
                checkModes(first == second, "\(kind.id) is stable when repeated with \(n) windows")
                // Apps may refuse sizes below their minimum; the window keeps its position but stays larger.
                let clamped = (0..<n).map { i -> LayoutWindow in
                    let frame = first[UInt64(i + 1)]!
                    return LayoutWindow(id: UInt64(i + 1), frame: CGRect(origin: frame.origin, size: CGSize(
                        width: max(frame.width, 581), height: max(frame.height, 300))), focused: i == focus)
                }
                let third = LayoutMath.frames(kind, windows: clamped, bounds: bounds, gapX: 8, gapY: 8)
                checkModes(first == third, "\(kind.id) is stable for \(n) windows that keep a minimum size")
            }
        }
    }
    checkModes(LayoutMath.frames(custom, windows: [], bounds: bounds, gapX: 0, gapY: 0).isEmpty, "No windows, no frames")
    checkModes(LayoutMath.frames(custom, windows: windows(2), bounds: .zero, gapX: 0, gapY: 0).isEmpty, "Ignore empty bounds")
}

private func testParsing() {
    let json = """
        {"layouts": [
          {"id": "three-columns", "name": "Three", "columns": [1, 2, 1]},
          {"id": "columns", "columns": [1]},
          {"id": "bad slots", "slots": [[0, 0, 1, 1]]},
          {"id": "offscreen", "slots": [[0.5, 0, 0.6, 1]]},
          {"id": "both", "columns": [1], "slots": [[0, 0, 1, 1]]},
          {"id": "three-columns", "columns": [1, 1]},
          {"id": "reading", "slots": [[0, 0, 0.62, 1], [0.62, 0, 0.38, 0.5], [0.62, 0.5, 0.38, 0.5]]}
        ]}
        """
    let (layouts, errors) = CustomLayoutFile.parse(Data(json.utf8))
    checkModes(layouts.map(\.id) == ["three-columns", "reading"], "Keep valid custom layouts")
    checkModes(errors.count == 5, "Report reserved, malformed, offscreen, ambiguous and duplicate layouts")
    checkModes(CustomLayoutFile.parse(Data("[]".utf8)).errors.count == 1, "Reject the wrong top-level shape")
    checkModes(CustomLayoutFile.ratios("1:2:1") == [1, 2, 1] && CustomLayoutFile.ratios("1, 1.5") == [1, 1.5],
               "Parse column ratios")
    checkModes(CustomLayoutFile.ratios("1:0") == nil && CustomLayoutFile.ratios("") == nil &&
               CustomLayoutFile.ratios("a:b") == nil, "Reject invalid ratios")

    checkModes(ModeAction.parse(command: "window-mode", action: "on-demand") == .setMode(.onDemand), "CLI mode")
    checkModes(ModeAction.parse(command: "window-mode", action: "toggle") == .toggleAutomaticOnDemand, "CLI toggle")
    checkModes(ModeAction.parse(command: "window-mode", action: "tiling") == nil, "Reject unknown modes")
    checkModes(ModeAction.parse(command: "arrange", action: "prev") == .previousLayout, "CLI previous layout")
    checkModes(ModeAction.parse(command: "arrange", action: "three-columns") == .applyLayout("three-columns"), "CLI layout id")
    checkModes(ModeAction.parse(command: "arrange", action: "--help") == nil, "Reject flags as layout ids")
    checkModes(Set(ModeAction.bindable.map(\.key)).count == ModeAction.bindable.count, "Shortcut keys are unique")
    // The all-workspace actions keep "all.…" keys (an earlier build stored ⌃⌥⇧M as "all.cycle"); their CLI words
    // are checked in UnifiedPanelTests.
    for action in ModeAction.bindable where action != .applyLayout(nil) && !action.changesAllWorkspaces {
        let command = ["toggle", "cycle", "toggle-floating", "automatic", "on-demand", "native"].contains(action.key)
            ? "window-mode" : "arrange"
        checkModes(ModeAction.parse(command: command, action: action.key) == action, "Every shortcut action has a CLI form")
    }
    checkModes(WindowMode.automatic.next == .onDemand && WindowMode.native.next == .automatic, "Modes cycle")

    let shortcut = Shortcut(keyCode: 0x11, modifiers: [.option, .command, .capsLock])
    checkModes(shortcut.flags == [.option, .command] && shortcut.isAcceptable, "Keep only shortcut modifiers")
    checkModes(!Shortcut(keyCode: 0x11, modifiers: .shift).isAcceptable, "Require a modifier other than Shift")
    checkModes(Shortcut(keyCode: 0x7A, modifiers: []).isAcceptable && Shortcut(keyCode: 0x7A, modifiers: []).display == "F1",
               "Allow bare function keys")
    checkModes(Shortcut(keyCode: 0x7B, modifiers: [.control, .shift]).display == "⌃⇧←", "Name modifiers in macOS order")
}

@MainActor
private func testController() async {
    let suite = "WorkspaceMenu.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("modes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("layouts.json")

    let modes = WindowModeController(defaults: defaults, layoutsFile: file)
    modes.setDefaultLayout("columns") // These checks use a fixed default; the follow-screen default has its own tests
    let engine = FakeEngine()
    modes.engine = engine
    var changes = 0
    modes.changed = { changes += 1 }
    let bounds = CGRect(x: 0, y: 25, width: 1200, height: 775)
    let windows = [LayoutWindow(id: 7, frame: CGRect(x: 600, y: 100, width: 300, height: 200), focused: true),
                   LayoutWindow(id: 8, frame: CGRect(x: 10, y: 100, width: 300, height: 200), focused: false)]
    engine.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")
    engine.spaces["2"] = EngineWorkspace(name: "2", bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")

    // Automatic: layouts cycle the root container and can be undone.
    var outcome = await modes.trigger(.nextLayout)
    checkModes(outcome.ok && engine.spaces["1"]?.rootLayout == "v_tiles", "Automatic cycles the tiling layout")
    outcome = await modes.trigger(.previousLayout)
    checkModes(engine.spaces["1"]?.rootLayout == "h_tiles", "Previous tiling layout")
    outcome = await modes.trigger(.undoLayout)
    checkModes(outcome.ok && engine.spaces["1"]?.rootLayout == "v_tiles", "Undo restores the tiling layout")
    outcome = await modes.trigger(.applyLayout("columns"))
    checkModes(!outcome.ok && engine.applied.isEmpty, "Automatic refuses on-demand presets")

    // Switching modes installs the table and clears history from the other mode.
    outcome = await modes.trigger(.toggleAutomaticOnDemand)
    checkModes(outcome.ok && modes.settings.mode(for: "1") == .onDemand, "Toggle to on-demand")
    checkModes(engine.installed.1 == ["1": .onDemand] && engine.installed.0 == .automatic, "Install per-workspace overrides")
    checkModes(!modes.canUndo("1"), "Mode switches start a fresh undo history")
    checkModes(modes.settings.mode(for: "2") == .automatic, "Other workspaces keep the default")

    // On-demand arranges once and remembers the layout per workspace.
    outcome = await modes.trigger(.applyLayout(nil))
    checkModes(outcome.ok && engine.applied.count == 1, "Arrange with the preferred layout")
    checkModes(engine.spaces["1"]!.windows.first { $0.id == 8 }!.frame.minX == 0, "Leftmost window stays left")
    checkModes(engine.spaces["1"]!.windows.first { $0.id == 7 }!.frame == CGRect(x: 600, y: 25, width: 600, height: 775),
               "Columns split the workspace")
    outcome = await modes.trigger(.nextLayout)
    checkModes(outcome.ok && modes.settings.layout(for: "1") == "rows", "Next layout advances the preset")
    outcome = await modes.trigger(.undoLayout)
    checkModes(outcome.ok && modes.settings.layout(for: "1") == "columns", "Undo restores the previous preset name")
    checkModes(engine.spaces["1"]!.windows.first { $0.id == 7 }!.frame.minX == 600, "Undo restores frames")
    outcome = await modes.trigger(.undoLayout)
    checkModes(engine.spaces["1"]!.windows.first { $0.id == 7 }!.frame == windows[0].frame, "Undo reaches the original frames")
    outcome = await modes.trigger(.undoLayout)
    checkModes(!outcome.ok, "Report an empty undo history")
    outcome = await modes.trigger(.previousLayout)
    checkModes(modes.settings.layout(for: "1") == LayoutSpec.builtIn.last!.id, "Previous layout wraps around")
    outcome = await modes.trigger(.applyLayout("missing"))
    checkModes(!outcome.ok, "Reject an unknown layout")
    for _ in 0..<(WindowModeController.undoDepth + 5) { _ = await modes.trigger(.nextLayout) }
    var undone = 0
    while await modes.trigger(.undoLayout).ok { undone += 1 }
    checkModes(undone == WindowModeController.undoDepth, "Bound the undo history")

    // Native mode keeps windows as they are.
    let before = engine.applied.count
    outcome = await modes.trigger(.cycleMode)
    checkModes(modes.settings.mode(for: "1") == .native, "Cycle from on-demand to native")
    for action in [ModeAction.nextLayout, .previousLayout, .applyLayout(nil), .applyLayout("columns")] {
        outcome = await modes.trigger(action)
        checkModes(!outcome.ok, "Native mode refuses \(action.key)")
    }
    checkModes(engine.applied.count == before, "Native mode never sets frames")
    engine.toggle = .unsupported
    outcome = await modes.trigger(.toggleFloating)
    checkModes(!outcome.ok, "Native mode has nothing to toggle")

    // CLI requests name a workspace explicitly and already run in a session.
    let sessions = engine.sessions
    var announced: [WindowModeController.Outcome] = []
    modes.announce = { announced.append($0) }
    let cli = await modes.handle(command: "window-mode", action: "automatic", workspace: "2")
    checkModes(cli.ok && modes.settings.mode(for: "2") == .automatic && engine.sessions == sessions,
               "CLI actions run in the caller's session")
    checkModes(announced.count == 1, "CLI actions are announced")
    checkModes(await modes.handle(command: "arrange", action: "", workspace: "2").ok == false, "Reject an empty CLI action")

    // Returning to automatic re-applies the preferred tiling layout.
    _ = await modes.trigger(.setMode(.automatic))
    checkModes(engine.spaces["1"]?.rootLayout == "v_tiles", "Automatic restores the workspace's tiling preference")

    // Paused engine.
    engine.paused = true
    outcome = await modes.trigger(.cycleMode)
    checkModes(!outcome.ok && modes.settings.mode(for: "1") == .automatic, "Do nothing while paused")
    engine.allowed = false
    let refused = await modes.trigger(.cycleMode)
    checkModes(!refused.ok && refused.message == L.accessSentence(.current) && refused.message != outcome.message,
               "Without the permission it says that instead")
    engine.allowed = true
    engine.paused = false

    // Persistence survives a restart; defaults and per-workspace overrides are separate.
    modes.setDefault(.native)
    modes.setOverride(.onDemand, for: "4")
    modes.setPreferredLayout("grid", for: "4")
    let restored = WindowModeController(defaults: defaults, layoutsFile: file)
    checkModes(restored.settings == modes.settings, "Restore settings after a restart")
    checkModes(restored.settings.mode(for: "9") == .native && restored.settings.mode(for: "4") == .onDemand,
               "Default and override")
    restored.forget("4")
    checkModes(restored.settings.workspaces["4"] == nil, "Forget a workspace's settings")
    let empty = UserDefaults(suiteName: suite + ".empty")!
    empty.set(Data("{".utf8), forKey: WindowModeSettings.key)
    checkModes(WindowModeSettings.load(empty) == WindowModeSettings(), "Ignore corrupt settings")
    empty.removePersistentDomain(forName: suite + ".empty")

    // Custom layouts.
    do {
        let id = try modes.saveColumnLayout(name: "Three Columns", ratios: [1, 2, 1])
        checkModes(id == "three-columns" && modes.layout(id)?.columns == [1, 2, 1], "Save a column layout")
        let again = try modes.saveColumnLayout(name: "Columns", ratios: [1])
        checkModes(again == "custom-columns", "Avoid built-in ids")
        try modes.removeCustomLayout(id)
        checkModes(modes.layout(id) == nil && modes.layout(again) != nil, "Remove one custom layout")
        try FileManager.default.removeItem(at: file)
        try modes.ensureLayoutsFile()
        checkModes(modes.customLayouts.map(\.id) == ["three-columns", "reading"] && modes.layoutErrors.isEmpty,
                   "The example file is valid")
    } catch {
        checkModes(false, "Custom layout file error: \(error)")
    }
    checkModes(changes > 0, "Report changes to the UI")

    // Without the embedded engine nothing runs.
    let detached = WindowModeController(defaults: defaults, layoutsFile: file)
    checkModes(await detached.trigger(.cycleMode).ok == false, "Companion mode has no window modes")
}

@MainActor
private func testControllerRules() async {
    let suite = "WorkspaceMenu.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("modes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("layouts.json")
    let modes = WindowModeController(defaults: defaults, layoutsFile: file)
    let engine = FakeEngine()
    modes.engine = engine
    let bounds = CGRect(x: 0, y: 25, width: 1200, height: 775)
    let windows = [LayoutWindow(id: 1, frame: CGRect(x: 10, y: 100, width: 300, height: 200), focused: true),
                   LayoutWindow(id: 2, frame: CGRect(x: 600, y: 100, width: 300, height: 200), focused: false)]
    engine.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")
    engine.spaces["5"] = EngineWorkspace(name: "5", bounds: bounds, gapX: 0, gapY: 0, windows: [], rootLayout: "h_tiles")

    // An explicit pick is stored even when it equals the default, so a later default change leaves it alone.
    modes.setOverride(.automatic, for: "1")
    checkModes(modes.storedMode("1") == .automatic && !modes.followsDefault("1"), "An override equal to the default is stored")
    checkModes(engine.installed.1 == ["1": .automatic], "installModes passes overrides that equal the default")
    modes.setDefault(.onDemand)
    checkModes(modes.settings.mode(for: "1") == .automatic, "An explicit pick equal to the old default survives setDefault")
    checkModes(modes.followingWorkspaces(known: ["9", "1", "5", "5"]) == ["5", "9"], "List the workspaces that follow")
    // Use default: nil returns the workspace to following the default.
    modes.setOverride(nil, for: "1")
    checkModes(modes.followsDefault("1") && modes.settings.mode(for: "1") == .onDemand && engine.installed.1["1"] == nil,
               "setOverride(nil) follows the default again")
    let defaultId = modes.preferredLayout("1", bounds: bounds).id // Main and stack on this landscape display
    _ = await modes.trigger(.applyLayout(defaultId))
    checkModes(modes.settings.workspaces["1"]?.layout == defaultId,
               "A layout picked explicitly is stored even when it is the default")

    // Repeating an arrangement that moves nothing adds no undo step.
    _ = await modes.trigger(.applyLayout(nil))
    checkModes(await modes.trigger(.undoLayout).ok, "Undo the first arrangement")
    checkModes(engine.spaces["1"]!.windows == windows, "Undo returns to the frames before arranging")
    checkModes(!modes.canUndo("1"), "The repeated arrangement added no step")

    // An empty workspace keeps its layout preference.
    engine.focused = "5"
    checkModes(await modes.trigger(.nextLayout).ok == false, "Nothing to arrange on an empty workspace")
    checkModes(modes.settings.workspaces["5"] == nil, "A failed arrangement saves no preference")
    engine.focused = "1"

    // Undo skips steps from a mode the workspace has left through a default change.
    _ = await modes.trigger(.applyLayout("rows"))
    modes.setDefault(.automatic)
    checkModes(!modes.canUndo("1"), "Frame steps do not undo automatic tiling")
    _ = await modes.trigger(.nextLayout)
    checkModes(engine.installedTiling["1"] == "v_tiles", "The tiling preference reaches the engine")
    modes.setDefault(.onDemand)
    checkModes(modes.canUndo("1"), "Frame steps apply again in on-demand")
    checkModes(await modes.trigger(.undoLayout).ok && engine.spaces["1"]!.windows == windows,
               "Undo skips the tiling step and restores frames")
    checkModes(engine.spaces["1"]?.rootLayout == "v_tiles", "The skipped tiling step changes nothing")

    // Reapplying a layout keeps windows in their slots even when apps refuse the size.
    let crowd = (1...6).map { LayoutWindow(id: UInt64(100 + $0), frame: CGRect(x: $0 * 150, y: 60, width: 200, height: 200), focused: $0 == 1) }
    engine.spaces["7"] = EngineWorkspace(name: "7", bounds: bounds, gapX: 0, gapY: 0, windows: crowd, rootLayout: "h_tiles")
    engine.minWidth = 500
    modes.setOverride(.onDemand, for: "7")
    _ = await modes.trigger(.applyLayout("columns"), workspace: "7")
    for _ in 0 ..< 100 { await Task.yield() } // The windows are at rest, and then their frames are read
    let firstPass = engine.spaces["7"]!.windows
    let applied = engine.applied.count
    _ = await modes.trigger(.applyLayout("columns"), workspace: "7")
    checkModes(engine.applied.count == applied && engine.spaces["7"]!.windows == firstPass,
               "An arranged workspace is left alone when the same layout is applied again")
    var moved = firstPass
    moved[2] = LayoutWindow(id: moved[2].id, frame: CGRect(x: 900, y: 400, width: 500, height: 200), focused: false)
    engine.spaces["7"]!.windows = moved
    _ = await modes.trigger(.applyLayout("columns"), workspace: "7")
    checkModes(engine.spaces["7"]!.windows == firstPass, "A moved window returns to its own slot")
    engine.minWidth = 0

    // Undoing a tiling step restores the earlier preference, including none.
    modes.setDefault(.automatic)
    checkModes(modes.settings.tiling(for: "1") == "v_tiles", "Cycling stores the tiling preference")
    modes.forget("1")
    _ = await modes.trigger(.nextLayout)
    checkModes(await modes.trigger(.undoLayout).ok && modes.settings.tiling(for: "1") == nil,
               "Undo returns to the configuration's tiling layout")

    // Overlapping actions from the CLI and shortcuts run one at a time.
    modes.setDefault(.onDemand)
    let start = modes.preferredLayout("1").id
    async let first = modes.handle(command: "arrange", action: "next", workspace: "1")
    async let second = modes.trigger(.nextLayout, workspace: "1")
    _ = await (first, second)
    let ids = modes.layouts.map(\.id)
    checkModes(modes.preferredLayout("1").id == ids[(ids.firstIndex(of: start)! + 2) % ids.count],
               "Two concurrent next-layout actions advance two layouts")

    // Custom layout ids avoid arrange keywords and existing ids.
    do {
        checkModes(try modes.saveColumnLayout(name: "Next", ratios: [1, 1]) == "custom-next", "Keywords get a prefix")
        checkModes(try modes.saveColumnLayout(name: "Wide", ratios: [2, 1]) == "wide", "Plain ids")
        checkModes(try modes.saveColumnLayout(name: "Wide", ratios: [3, 1]) == "wide-2", "Suffix a taken id")
        checkModes(try modes.saveColumnLayout(name: "宽", ratios: [3, 1]) == "custom-layout", "Non-ASCII names get an ASCII id")
        modes.setPreferredLayout("wide-2", for: "1")
        try modes.removeCustomLayout("wide-2")
        checkModes(modes.settings.workspaces["1"]?.layout == nil && modes.preferredLayout("1").id == modes.defaultLayout(bounds: bounds).id,
                   "Removing a layout clears references to it")
    } catch {
        checkModes(false, "Custom layout file error: \(error)")
    }

    // A file that does not decode is never overwritten.
    let broken = Data("{\"layouts\": [".utf8)
    try? broken.write(to: file)
    modes.reloadLayouts()
    checkModes(!modes.layoutErrors.isEmpty, "Report a broken layouts file")
    checkModes((try? modes.saveColumnLayout(name: "Lost", ratios: [1, 1])) == nil, "Refuse to edit a broken file")
    checkModes((try? modes.removeCustomLayout("wide")) == nil, "Refuse to remove from a broken file")
    checkModes((try? Data(contentsOf: file)) == broken, "The broken file is left as it was")
    try? FileManager.default.removeItem(at: file)
    modes.reloadLayouts()
    checkModes(modes.customLayouts.isEmpty && modes.layoutErrors.isEmpty, "A removed file means no custom layouts")
}

@MainActor
private func testVocabulary() {
    func either(_ value: String, _ english: String, _ chinese: String) -> Bool { value == english || value == chinese }
    checkModes(either(WindowMode.automatic.title, "Auto-tile", "自动平铺") && either(WindowMode.onDemand.title, "Arrange by layout", "按布局排列")
               && either(WindowMode.native.title, "Manual", "手动摆放"), "Mode titles")
    checkModes(either(WindowMode.automatic.shortTitle, "Auto", "自动") && either(WindowMode.onDemand.shortTitle, "By layout", "按布局")
               && either(WindowMode.native.shortTitle, "Manual", "手动"), "Short titles")
    checkModes(WindowMode.allCases.map(\.symbol) == ["square.grid.2x2.fill", "rectangle.3.group", "hand.point.up.left"],
               "Mode symbols")
    checkModes(either(LayoutSpec.tilingTitle("h_tiles"), "Side by side", "左右并排")
               && either(LayoutSpec.tilingTitle("v_accordion"), "Focus, stacked", "聚焦·上下"), "Tiling titles")
    checkModes(LayoutSpec.tiling.map(LayoutSpec.tilingSymbol) == ["rectangle.split.2x1", "rectangle.split.1x2", "rectangle.stack", "square.stack"],
               "Tiling symbols")
    checkModes(!LayoutSpec.focusSummary.isEmpty, "Focus summary")
    for title in WindowMode.allCases.map(\.title) + LayoutSpec.tiling.map(LayoutSpec.tilingTitle) {
        for banned in ["Float", "float", "Accordion", "accordion", "On-Demand", "Native"] {
            checkModes(!title.contains(banned), "\(title) avoids \(banned)")
        }
    }
    checkModes(FocusedWindowState.tiled.isArranged && FocusedWindowState.arranged.isArranged
               && !FocusedWindowState.floating.isArranged && FocusedWindowState.none.phrase == nil, "Window states")
}

@MainActor
private func testCaptureAndLayoutFile() async {
    // Frames relative to the bounds, clamped, in reading order.
    let bounds = CGRect(x: 100, y: 50, width: 1000, height: 500)
    let windows = [LayoutWindow(id: 2, frame: CGRect(x: 600, y: 50, width: 500, height: 250), focused: false),
                   LayoutWindow(id: 1, frame: CGRect(x: 100, y: 50, width: 500, height: 500), focused: true),
                   LayoutWindow(id: 3, frame: CGRect(x: 600, y: 300, width: 700, height: 400), focused: false),
                   LayoutWindow(id: 4, frame: CGRect(x: -400, y: 0, width: 300, height: 300), focused: false)]
    let slots = LayoutMath.unitSlots(windows, bounds: bounds)
    checkModes(slots.count == 4, "One slot per window")
    checkModes(slots[0] == [0, 0, 0.01, 0.5], "A window left of the bounds is clamped to a tiny slot: \(slots[0])")
    checkModes(slots[1] == [0, 0, 0.5, 1] && slots[2] == [0.5, 0, 0.5, 0.5], "Slots relative to the bounds: \(slots)")
    checkModes(slots[3] == [0.5, 0.5, 0.5, 0.5], "Overhanging windows are clamped to the bounds: \(slots[3])")
    let many = (0..<30).map { LayoutWindow(id: UInt64($0), frame: CGRect(x: 100 + $0 * 10, y: 60, width: 100, height: 100), focused: false) }
    checkModes(LayoutMath.unitSlots(many, bounds: bounds).count == 24, "At most 24 slots")
    checkModes(LayoutMath.unitSlots(windows, bounds: .zero).isEmpty, "Empty bounds give no slots")
    let spec = LayoutSpec(id: "captured", name: "C", kind: .custom, slots: slots)
    checkModes(spec.problem() == nil, "Captured slots are a valid layout")

    let suite = "WorkspaceMenu.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    do {
        _ = try await modes.captureLayout(name: "X", workspace: "1")
        checkModes(false, "Capturing needs the engine")
    } catch {
        checkModes(!error.localizedDescription.isEmpty, "A localized error without the engine")
    }
    let engine = FakeEngine()
    modes.engine = engine
    engine.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")
    engine.spaces["2"] = EngineWorkspace(name: "2", bounds: bounds, gapX: 0, gapY: 0, windows: [], rootLayout: "h_tiles")
    do {
        let id = try await modes.captureLayout(name: "Arrangement 1", workspace: "1")
        checkModes(id == "arrangement-1" && modes.layout(id)?.slots == slots, "Save the captured slots")
        checkModes(try await modes.captureLayout(name: "Arrangement 1", workspace: "1") == "arrangement-1-2", "Unique ids")
        checkModes(try await modes.captureLayout(name: "Grid", workspace: "1") == "custom-grid", "Reserved ids get a prefix")
        do {
            _ = try await modes.captureLayout(name: "Empty", workspace: "2")
            checkModes(false, "An empty workspace has nothing to capture")
        } catch {}
        do {
            _ = try await modes.captureLayout(name: "Gone", workspace: "9")
            checkModes(false, "A missing workspace cannot be captured")
        } catch {}

        // Rename, usage, remove and re-add.
        try modes.renameCustomLayout(id, to: "  Desk  ")
        checkModes(modes.layout(id)?.title == "Desk", "Rename keeps the id")
        modes.setPreferredLayout(id, for: "9")
        modes.setPreferredLayout(id, for: "10")
        modes.setPreferredLayout("grid", for: "3")
        checkModes(modes.usage(of: id) == ["9", "10"], "List the workspaces that use a layout")
        let entry = modes.customEntry(id)
        checkModes(entry?.name == "Desk" && entry?.slots == slots, "Read the file entry")
        try modes.removeCustomLayout(id)
        checkModes(modes.layout(id) == nil && modes.usage(of: id).isEmpty, "Removing clears its users")
        try modes.addCustomLayout(entry!)
        checkModes(modes.layout(id)?.title == "Desk", "Re-add a removed layout")
        try modes.addCustomLayout(.init(id: id, name: "Desk 2", columns: [1, 1], slots: nil))
        checkModes(modes.layout(id)?.columns == [1, 1] && modes.customLayouts.filter { $0.id == id }.count == 1,
                   "Adding an existing id replaces it")
    } catch {
        checkModes(false, "Layout file error: \(error)")
    }

    // The focused window state comes from the engine, and nothing without one.
    engine.focusedState = FocusedWindowInfo(state: .floating, app: "Safari", bundleId: "com.apple.Safari", title: "PiP")
    checkModes(await modes.focusedWindowState() == engine.focusedState, "Read the focused window state")
    let detached = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    checkModes(await detached.focusedWindowState() == .none, "No engine, no window")

    // Toggle outcomes report what happened.
    for toggle in [FloatingToggle.floated, .excluded, .tiled, .included, .noWindow, .unsupported] {
        engine.toggle = toggle
        let outcome = await modes.trigger(.toggleFloating)
        checkModes(outcome.toggled == toggle, "The outcome carries \(toggle)")
        checkModes(outcome.ok == [.floated, .excluded, .tiled, .included].contains(toggle), "ok for \(toggle)")
    }
}

/// ⇆: Auto-tile flips the root through the engine's root layout call (which marks the orientation as the
/// user's, see Vendor/AeroSpace/UPSTREAM.md); Arrange by layout swaps to the layout's other direction and
/// stores it as the workspace's own choice.
@MainActor
private func testFlipOrientation() async {
    let suite = "WorkspaceMenu.tests.flip.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("flip-\(UUID().uuidString)/layouts.json")
    let modes = WindowModeController(defaults: defaults, layoutsFile: file)
    let engine = FakeEngine()
    modes.engine = engine
    let bounds = CGRect(x: 0, y: 25, width: 1200, height: 775)
    let windows = [LayoutWindow(id: 7, frame: CGRect(x: 600, y: 100, width: 300, height: 200), focused: true),
                   LayoutWindow(id: 8, frame: CGRect(x: 10, y: 100, width: 300, height: 200), focused: false)]
    engine.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_accordion")
    engine.spaces["9"] = EngineWorkspace(name: "9", bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")

    var outcome = await modes.trigger(.flipOrientation, workspace: "1")
    checkModes(outcome.ok && engine.spaces["1"]?.rootLayout == "v_accordion", "⇆ flips the root and keeps focus")
    checkModes(modes.settings.tiling(for: "1") == "v_accordion", "The flipped root is the workspace's chosen layout")
    checkModes(await modes.rootLayout("1") == "v_accordion", "The panel reads the root layout")
    outcome = await modes.trigger(.undoLayout, workspace: "1")
    checkModes(outcome.ok && engine.spaces["1"]?.rootLayout == "h_accordion", "⇆ can be undone")

    // Arrange by layout: workspace 9 uses the default Main and stack; ⇆ stores Main on top for it alone.
    _ = await modes.trigger(.setMode(.onDemand), workspace: "9")
    modes.setDefaultLayout("main-left")
    outcome = await modes.trigger(.flipOrientation, workspace: "9")
    checkModes(outcome.ok && modes.settings.workspaces["9"]?.layout == "main-top", "⇆ stores Main on top for the workspace")
    let top = engine.spaces["9"]!.windows.first { $0.id == 7 }!.frame
    let below = engine.spaces["9"]!.windows.first { $0.id == 8 }!.frame
    checkModes(top.minY == 25 && top.width == 1200 && below.minY > 25,
               "Main on top: the focused window across the top, the other below")
    outcome = await modes.trigger(.flipOrientation, workspace: "9")
    checkModes(outcome.ok && modes.settings.workspaces["9"]?.layout == "main-left", "⇆ again goes back to Main and stack")
    modes.setDefaultLayout("columns")
    checkModes(modes.settings.layout(for: "9") == "main-left", "A changed default does not override the ⇆ choice")
    // A workspace that follows the screen shows Main on top on a portrait display; ⇆ flips from that.
    engine.spaces["8"] = EngineWorkspace(name: "8", bounds: CGRect(x: 0, y: 25, width: 800, height: 1200),
                                         gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")
    _ = await modes.trigger(.setMode(.onDemand), workspace: "8")
    modes.setDefaultLayout(LayoutSpec.followScreen)
    outcome = await modes.trigger(.flipOrientation, workspace: "8")
    checkModes(outcome.ok && modes.settings.workspaces["8"]?.layout == "main-left",
               "⇆ on a portrait follow-screen workspace goes from Main on top to Main and stack")
    modes.setDefaultLayout("columns")
    _ = await modes.trigger(.applyLayout("grid"), workspace: "9")
    outcome = await modes.trigger(.flipOrientation, workspace: "9")
    checkModes(outcome.ok && modes.settings.layout(for: "9") == "grid" && modes.settings.workspaces["9"]?.layoutStacked == true,
               "Grid flips to its stacked version in place")
    _ = await modes.trigger(.setMode(.native), workspace: "9")
    checkModes(await modes.trigger(.flipOrientation, workspace: "9").ok == false, "Manual has no direction")
}

@MainActor
func testModes() async {
    testLayoutMath()
    testParsing()
    testVocabulary()
    await testController()
    await testControllerRules()
    await testCaptureAndLayoutFile()
    await testFlipOrientation()
    do {
        testHealthChecks()
        try await testConfigService()
    } catch {
        checkModes(false, "Config service error: \(error)")
    }
}
