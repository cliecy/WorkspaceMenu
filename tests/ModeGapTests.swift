import AppKit

// Gaps left by ModeTests.swift and ModeEdgeTests.swift: undo bookkeeping for arrangements that move
// nothing and for mode overrides, reapplying the preferred tiling layout on the way back to automatic,
// the focused window in the centered layout, and the reading order that breaks ties in the rows layout.
// FakeEngine is declared in ModeTests.swift. Messages from tr() depend on the system language, so only
// ok, settings and engine state are asserted.

private func checkModeGap(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/ModeGapTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

/// A fresh controller with its own defaults and layouts file, removed when `body` returns.
@MainActor
private func withModeGapController(_ body: (WindowModeController, FakeEngine) async -> Void) async {
    let suite = "WorkspaceMenu.gaps.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mode-gaps-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    modes.setDefaultLayout("columns") // The slots below are the columns layout's
    let engine = FakeEngine()
    modes.engine = engine
    await body(modes, engine)
}

private let modeGapBounds = CGRect(x: 0, y: 25, width: 1200, height: 775)

@MainActor
private func addModeGapSpace(_ engine: FakeEngine, _ name: String, _ windows: [LayoutWindow], root: String = "h_tiles") {
    engine.spaces[name] = EngineWorkspace(name: name, bounds: modeGapBounds, gapX: 0, gapY: 0,
                                          windows: windows, rootLayout: root)
}

private func modeGapLoose() -> [LayoutWindow] {
    [LayoutWindow(id: 1, frame: CGRect(x: 10, y: 100, width: 300, height: 200), focused: true),
     LayoutWindow(id: 2, frame: CGRect(x: 600, y: 100, width: 300, height: 200), focused: false)]
}

// MARK: - Arrangements that move nothing

@MainActor
private func testGapNoOpArrangement() async {
    // Windows already exactly in the default layout's slots, never arranged by this controller, so the
    // already-arranged short-circuit does not apply: the arrangement runs but moves nothing.
    await withModeGapController { modes, engine in
        let inPlace = [LayoutWindow(id: 1, frame: CGRect(x: 0, y: 25, width: 600, height: 775), focused: true),
                       LayoutWindow(id: 2, frame: CGRect(x: 600, y: 25, width: 600, height: 775), focused: false)]
        addModeGapSpace(engine, "1", inPlace)
        modes.setOverride(.onDemand, for: "1")
        let outcome = await modes.trigger(.applyLayout(nil))
        checkModeGap(outcome.ok && engine.applied.count == 1, "The arrangement runs")
        checkModeGap(engine.spaces["1"]!.windows == inPlace, "Nothing moved")
        checkModeGap(!modes.canUndo("1"), "An arrangement that moves nothing and keeps the layout name adds no step")
        checkModeGap(await modes.trigger(.undoLayout).ok == false, "Undo has nothing to restore")
    }

    // The same, with the default layout named explicitly: the pick is stored, and undo restores the
    // earlier state of following the default layout.
    await withModeGapController { modes, engine in
        let inPlace = [LayoutWindow(id: 1, frame: CGRect(x: 0, y: 25, width: 600, height: 775), focused: true),
                       LayoutWindow(id: 2, frame: CGRect(x: 600, y: 25, width: 600, height: 775), focused: false)]
        addModeGapSpace(engine, "1", inPlace)
        modes.setDefault(.onDemand)
        checkModeGap(await modes.trigger(.applyLayout("columns")).ok, "Arrange with the named default layout")
        checkModeGap(modes.settings.workspaces["1"]?.layout == "columns" && modes.canUndo("1"),
                     "The explicit pick is stored and is a step")
        checkModeGap(await modes.trigger(.undoLayout).ok && modes.settings.workspaces["1"] == nil,
                     "Undo returns to following the default layout")
    }

    // Moving nothing but changing the layout name still adds a step, so undo restores the name.
    await withModeGapController { modes, engine in
        let inPlace = [LayoutWindow(id: 1, frame: CGRect(x: 0, y: 25, width: 600, height: 775), focused: true),
                       LayoutWindow(id: 2, frame: CGRect(x: 600, y: 25, width: 600, height: 775), focused: false)]
        addModeGapSpace(engine, "1", inPlace)
        modes.setOverride(.onDemand, for: "1")
        // Grid with two windows is one row of two columns: the same frames as columns.
        checkModeGap(await modes.trigger(.applyLayout("grid")).ok, "Arrange with grid")
        checkModeGap(engine.spaces["1"]!.windows == inPlace && modes.canUndo("1"), "A new layout name is a step")
        checkModeGap(await modes.trigger(.undoLayout).ok && modes.settings.workspaces["1"]?.layout == nil,
                     "Undo restores the earlier layout name")
    }
}

// MARK: - Overrides clear the undo history

@MainActor
private func testGapOverrideClearsUndo() async {
    await withModeGapController { modes, engine in
        addModeGapSpace(engine, "1", modeGapLoose())
        modes.setOverride(.onDemand, for: "1")
        checkModeGap(await modes.trigger(.applyLayout("rows")).ok && modes.canUndo("1"), "Arrange with rows")
        modes.setOverride(.native, for: "1")
        modes.setOverride(.onDemand, for: "1")
        checkModeGap(!modes.canUndo("1"), "Changing the override from settings clears the history")
        let applied = engine.applied.count
        checkModeGap(await modes.trigger(.undoLayout).ok == false && engine.applied.count == applied,
                     "Undo after an override change restores nothing")
    }

    // Returning to the default with nil clears it too, and only for that workspace.
    await withModeGapController { modes, engine in
        addModeGapSpace(engine, "1", modeGapLoose())
        addModeGapSpace(engine, "2", modeGapLoose())
        modes.setDefault(.onDemand)
        _ = await modes.trigger(.applyLayout("rows"), workspace: "1")
        _ = await modes.trigger(.applyLayout("rows"), workspace: "2")
        modes.setOverride(nil, for: "1")
        checkModeGap(!modes.canUndo("1"), "Clearing an override clears the history")
        checkModeGap(modes.canUndo("2"), "Other workspaces keep their history")
    }
}

// MARK: - Back to automatic

@MainActor
private func testGapAutomaticReappliesTiling() async {
    await withModeGapController { modes, engine in
        addModeGapSpace(engine, "1", modeGapLoose())
        checkModeGap(await modes.trigger(.applyLayout("v_accordion")).ok
                     && engine.spaces["1"]?.rootLayout == "v_accordion", "Choose a tiling layout")
        _ = await modes.trigger(.setMode(.onDemand))
        // The tree is rebuilt while the workspace floats, for example when AeroSpace recreates it.
        engine.spaces["1"]?.rootLayout = "h_tiles"
        let outcome = await modes.trigger(.setMode(.automatic))
        checkModeGap(outcome.ok && engine.spaces["1"]?.rootLayout == "v_accordion",
                     "Switching back to automatic applies the preferred tiling layout")
        // The same through cycle and toggle, from native.
        _ = await modes.trigger(.setMode(.native))
        engine.spaces["1"]?.rootLayout = "h_tiles"
        _ = await modes.trigger(.cycleMode)
        checkModeGap(modes.settings.mode(for: "1") == .automatic && engine.spaces["1"]?.rootLayout == "v_accordion",
                     "Cycling from native to automatic applies the preferred tiling layout")
        _ = await modes.trigger(.toggleAutomaticOnDemand)
        engine.spaces["1"]?.rootLayout = "v_tiles"
        _ = await modes.trigger(.toggleAutomaticOnDemand)
        checkModeGap(engine.spaces["1"]?.rootLayout == "v_accordion",
                     "Toggling back to automatic applies the preferred tiling layout")
    }

    // Through the CLI, which runs in the caller's session.
    await withModeGapController { modes, engine in
        addModeGapSpace(engine, "3", modeGapLoose())
        modes.setPreferredTiling("h_accordion", for: "3")
        modes.setOverride(.native, for: "3")
        let cli = await modes.handle(command: "window-mode", action: "automatic", workspace: "3")
        checkModeGap(cli.ok && engine.spaces["3"]?.rootLayout == "h_accordion", "The CLI applies the preferred tiling too")
    }
}

// MARK: - Layout math

private func testGapCenteredFocus() {
    let bounds = CGRect(x: 100, y: 50, width: 1000, height: 600)
    let centered = LayoutSpec.builtIn.first { $0.kind == .centered }!
    let centre = CGRect(x: 350, y: 50, width: 500, height: 600)
    for n in 3...6 {
        for focus in [1, n] {
            let windows = (1...n).map {
                LayoutWindow(id: UInt64($0), frame: CGRect(x: $0 * 150, y: 60, width: 100, height: 100), focused: $0 == focus)
            }
            let frames = LayoutMath.frames(centered, windows: windows, bounds: bounds, gapX: 0, gapY: 0)
            checkModeGap(frames[UInt64(focus)] == centre,
                         "Centered puts the focused window \(focus) of \(n) in the centre, wherever it starts")
            checkModeGap(frames.count == n && Set(frames.values.map { [$0.minX, $0.minY, $0.width, $0.height] }).count == n, "Every window gets its own slot")
        }
    }
    // Two windows fall back to main and stack: the focused one on the right still takes the main slot.
    let two = [LayoutWindow(id: 1, frame: CGRect(x: 150, y: 60, width: 100, height: 100), focused: false),
               LayoutWindow(id: 2, frame: CGRect(x: 900, y: 60, width: 100, height: 100), focused: true)]
    let pair = LayoutMath.frames(centered, windows: two, bounds: bounds, gapX: 0, gapY: 0)
    checkModeGap(pair[2] == CGRect(x: 100, y: 50, width: 600, height: 600), "Centered with two windows: focused in the main slot")
    // Without a focused window, centered keeps the nearest-slot rule.
    let none = (1...3).map { LayoutWindow(id: UInt64($0), frame: CGRect(x: $0 * 200, y: 60, width: 100, height: 100), focused: false) }
    let plain = LayoutMath.frames(centered, windows: none, bounds: bounds, gapX: 0, gapY: 0)
    checkModeGap(plain[1]!.minX == 100 && plain[2] == centre && plain[3]!.minX == 850, "Centered without focus")
}

private func testGapRowsReadingOrder() {
    // Only a clear vertical order is checked: the sort that breaks exact cost ties cannot change the result
    // here, because two windows tie only at the same height, where both reading orders agree.
    let bounds = CGRect(x: 100, y: 50, width: 1000, height: 600)
    let rows = LayoutSpec.builtIn.first { $0.kind == .rows }!
    // A clear vertical order wins over horizontal position for any number of windows.
    for n in 2...8 {
        let staircase = (0..<n).map {
            LayoutWindow(id: UInt64($0 + 1), frame: CGRect(x: 800 - $0 * 100, y: 60 + $0 * 70, width: 200, height: 100),
                         focused: $0 == n - 1)
        }
        let frames = LayoutMath.frames(rows, windows: staircase, bounds: bounds, gapX: 0, gapY: 0)
        let order = frames.sorted { $0.value.minY < $1.value.minY }.map(\.key)
        checkModeGap(order == (1...n).map(UInt64.init), "Rows keep top-to-bottom order for \(n) windows")
    }
}

@MainActor
func testModeGaps() async {
    await testGapNoOpArrangement()
    await testGapOverrideClearsUndo()
    await testGapAutomaticReappliesTiling()
    testGapCenteredFocus()
    testGapRowsReadingOrder()
}
