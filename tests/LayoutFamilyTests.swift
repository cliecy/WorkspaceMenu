import AppKit

// The five layout families and More (WorkspaceMenu/LayoutFamily.swift), how they map to the ids of 1.3, how stored
// settings read after the upgrade, ⇆ and its way back to following the screen, the "all" actions and Restore,
// and the Panel's rule that every row fills its width (WorkspaceMenu/UI/FillRows.swift). Messages depend on the
// system language, so only settings, engine state and geometry are asserted.

private func checkFamily(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/LayoutFamilyTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testLayoutFamilies() async {
    testFamilyMapping()
    testTurning()
    testStoredSettingsReadTheSame()
    testOlderVersionsReadIt()
    testAllAndRestoreKeepTheDirection()
    await testHostFlipAndReturn()
    await testOldIdsAndCommands()
    await testArrangeOnceWithFamilies()
    await testLiveDisplayShape()
    testFillRows()
    testWindowCardsFill()
    testDisplayMapFills()
    testLayoutRowFits()
    await testScrolling()
    print("PASS: layout families, More, turning back to the screen's direction, and rows that fill the Panel")
}

private let landscape = CGRect(x: 0, y: 0, width: 1920, height: 1080)
private let portrait = CGRect(x: 1920, y: 0, width: 1080, height: 1920)

// MARK: Mapping

private func testFamilyMapping() {
    let expected: [(String, LayoutFamily?)] = [
        (WindowModeSettings.freeLayout, .free), (LayoutSpec.followScreen, .main), ("main-left", .main), ("main-top", .main),
        (LayoutFamily.evenSplit, .even), ("columns", .even), ("rows", .even), ("grid", .grid), ("centered", .centered),
        (WindowModeSettings.scrollingLayout, .scrolling),
        ("maximize", nil), ("cascade", nil), ("my-layout", nil),
    ]
    for (id, family) in expected { checkFamily(LayoutFamily.of(id) == family, "\(id) belongs to \(String(describing: family))") }
    // Every built-in layout is in a family or under More, never both and never lost.
    let builtIn = LayoutSpec.builtIn.map(\.id)
    let inFamilies = builtIn.filter { LayoutFamily.of($0) != nil }
    checkFamily(Set(inFamilies + LayoutFamily.moreIds(LayoutSpec.builtIn)) == Set(builtIn), "Every built-in layout has a place")
    // Family → ids and back.
    for family in LayoutFamily.allCases {
        checkFamily(LayoutFamily.of(family.id) == family, "\(family) chooses itself")
        for stacked in [false, true, nil] as [Bool?] {
            checkFamily(LayoutFamily.of(family.id(stacked: stacked)) == family, "\(family) \(String(describing: stacked)) maps back")
        }
    }
    checkFamily(LayoutFamily.main.id(stacked: true) == "main-top" && LayoutFamily.even.id(stacked: false) == "columns"
                && LayoutFamily.grid.id(stacked: true) == "grid", "Fixed directions use the old ids")
    // The following choices follow; the old fixed ids don't.
    checkFamily(LayoutChoice(id: LayoutSpec.followScreen).followsDisplay == true && LayoutChoice(id: LayoutFamily.evenSplit).followsDisplay == true
                && LayoutChoice(id: "grid").followsDisplay == true && LayoutChoice(id: "centered", stacked: nil).followsDisplay == true,
                "Follow screen, Even split and Grid/Centered without a direction follow the display")
    for id in ["main-left", "main-top", "columns", "rows"] {
        checkFamily(LayoutChoice(id: id).followsDisplay == false, "\(id) is a fixed direction")
    }
    checkFamily(LayoutChoice(id: "grid", stacked: false).followsDisplay == false, "Grid with a direction is fixed")
    checkFamily(LayoutChoice(id: "maximize").followsDisplay == nil && LayoutChoice(id: WindowModeSettings.freeLayout).followsDisplay == nil,
                "Maximize all and Free tiling have no direction")
    checkFamily(LayoutSpec.reserved.contains(LayoutFamily.evenSplit), "even-split can't be a custom layout id")
    // The engine's following recipe draws what the old ids draw on each shape.
    for n in 1...6 {
        checkFamily(LayoutRecipe.evenSplit.shape(n, portrait: false) == LayoutRecipe.columns.shape(n)
                    && LayoutRecipe.evenSplit.shape(n, portrait: true) == LayoutRecipe.rows.shape(n), "Even split is Columns or Rows")
    }
}

// MARK: Turning

private func testTurning() {
    // From following: the other direction, fixed.
    checkFamily(LayoutChoice(id: LayoutSpec.followScreen).turned(portrait: false) == LayoutChoice(id: "main-top"), "Follow → Main on top")
    checkFamily(LayoutChoice(id: LayoutSpec.followScreen).turned(portrait: true) == LayoutChoice(id: "main-left"), "Portrait follow → Main and stack")
    checkFamily(LayoutChoice(id: LayoutFamily.evenSplit).turned(portrait: false) == LayoutChoice(id: "rows"), "Even split → Rows")
    checkFamily(LayoutChoice(id: LayoutFamily.evenSplit).turned(portrait: true) == LayoutChoice(id: "columns"), "Portrait Even split → Columns")
    checkFamily(LayoutChoice(id: "grid").turned(portrait: false) == LayoutChoice(id: "grid", stacked: true), "Grid → stacked Grid")
    // Back to the display's direction: following again.
    checkFamily(LayoutChoice(id: "main-top").turned(portrait: false) == LayoutChoice(id: LayoutSpec.followScreen), "Back → follows")
    checkFamily(LayoutChoice(id: "rows").turned(portrait: false) == LayoutChoice(id: LayoutFamily.evenSplit), "Rows back → Even split")
    checkFamily(LayoutChoice(id: "columns").turned(portrait: true) == LayoutChoice(id: LayoutFamily.evenSplit), "Portrait Columns back → Even split")
    checkFamily(LayoutChoice(id: "centered", stacked: true).turned(portrait: false) == LayoutChoice(id: "centered"), "Centered back → follows")
    // A fixed direction that is the display's own (an upgraded Main and stack on landscape) turns away first,
    // then back to following: two presses.
    let away = LayoutChoice(id: "main-left").turned(portrait: false)
    checkFamily(away == LayoutChoice(id: "main-top") && away?.turned(portrait: false) == LayoutChoice(id: LayoutSpec.followScreen),
                "Main and stack on landscape: away, then following")
    checkFamily(LayoutChoice(id: "main-left").turned(portrait: true) == LayoutChoice(id: LayoutSpec.followScreen),
                "Main and stack on portrait turns back to the display's direction: following")
    checkFamily(LayoutChoice(id: "maximize").turned(portrait: false) == nil && LayoutChoice(id: WindowModeSettings.freeLayout).turned(portrait: false) == nil,
                "No direction, nothing to turn")
    // Turning never moves anything at that moment: the shape is the same as plain flipping.
    for id in ["main-left", "main-top", "columns", "rows", LayoutSpec.followScreen, LayoutFamily.evenSplit] {
        for vertical in [false, true] {
            let recipe = LayoutChoice(id: id).familyRecipe!
            checkFamily(recipe.turned(portrait: vertical)?.shape(4, portrait: vertical) == recipe.flipped(portrait: vertical)?.shape(4, portrait: vertical),
                        "\(id) turns to the same shape as a flip")
        }
    }
}

// MARK: Upgrade

/// Settings as 1.3.8 wrote them: every layout and direction of the old list, on landscape and portrait.
private let stored138 = #"""
{"defaultMode":"automatic","defaultLayout":"follow-screen","version":3,"newWorkspaceKeepLayout":true,"newWorkspaceLayout":"follow-screen",
 "defaultKeepLayout":true,
 "workspaces":{
  "1":{"keepLayout":true,"layout":"main-left","freeTiling":false},
  "2":{"keepLayout":true,"layout":"follow-screen","freeTiling":false},
  "3":{"keepLayout":true,"layout":"columns","freeTiling":false},
  "4":{"keepLayout":true,"layout":"rows","freeTiling":false},
  "5":{"keepLayout":true,"layout":"grid","freeTiling":false},
  "6":{"keepLayout":true,"layout":"grid","layoutStacked":true,"freeTiling":false},
  "7":{"keepLayout":false,"layout":"maximize","freeTiling":false},
  "8":{"keepLayout":true,"freeTiling":true},
  "9":{"keepLayout":true,"layout":"main-top","freeTiling":false}}}
"""#

private func decoded(_ json: String) -> WindowModeSettings {
    try! JSONDecoder().decode(WindowModeSettings.self, from: Data(json.utf8))
}

private func testStoredSettingsReadTheSame() {
    let old = decoded(stored138)
    // Each workspace reads as the same layout and direction, on landscape and on portrait.
    let expected: [String: (LayoutFamily?, follows: Bool?, landscape: Bool?, portrait: Bool?)] = [
        "1": (.main, false, false, false), // Main and stack stays Main and stack on a portrait display: fixed, not following
        "2": (.main, true, false, true),
        "3": (.even, false, false, false), "4": (.even, false, true, true),
        "5": (.grid, true, false, true), "6": (.grid, false, true, true),
        "7": (nil, nil, nil, nil), "8": (.free, nil, nil, nil), "9": (.main, false, true, true),
    ]
    for (name, want) in expected {
        let choice = old.layoutChoice(for: name)
        checkFamily(choice.family == want.0 && choice.followsDisplay == want.follows
                    && choice.isStacked(portrait: false) == want.landscape && choice.isStacked(portrait: true) == want.portrait,
                    "Workspace \(name) reads as before: \(choice)")
    }
    // The upgrade writes nothing: the stored settings are the same after a round trip.
    let again = decoded(String(decoding: try! JSONEncoder().encode(old), as: UTF8.self))
    checkFamily(again == old, "Nothing is rewritten on the first launch")
    checkFamily(old.unifiedLayout(for: "1") == "main-left" && old.unifiedLayout(for: "3") == "columns", "Old ids keep their meaning")
}

/// A following Even split is stored as Columns or Rows plus a key that 1.3.8 doesn't know.
private func testOlderVersionsReadIt() {
    var settings = WindowModeSettings()
    settings.migrateToUnifiedMode()
    settings.setUnifiedLayout(LayoutFamily.evenSplit, for: "1", portrait: false)
    settings.setUnifiedLayout(LayoutFamily.evenSplit, for: "2", portrait: true)
    settings.setKeepLayout(true, for: "3")
    settings.setLayoutForAll(LayoutFamily.evenSplit, names: ["1", "2", "3"])
    settings.setUnifiedLayout(LayoutFamily.evenSplit, for: "2", portrait: true)
    checkFamily(settings.unifiedLayout(for: "1") == LayoutFamily.evenSplit && settings.unifiedLayout(for: "2") == LayoutFamily.evenSplit,
                "Even split reads back")
    checkFamily(settings.workspaces["1"]?.layout == "columns" && settings.workspaces["2"]?.layout == "rows",
                "…stored as what the display shows: \(String(describing: settings.workspaces["2"]))")
    checkFamily(settings.newWorkspaceLayout == "columns" && settings.newWorkspaceChoice == LayoutFamily.evenSplit
                && settings.defaultLayout == "columns", "New workspaces: Columns for older versions, Even split here")
    let data = try! JSONEncoder().encode(settings)
    let json = String(decoding: data, as: UTF8.self)
    checkFamily(!json.contains(LayoutFamily.evenSplit + "\""), "No unknown layout id reaches the stored settings: \(json)")
    // What 1.3.8 decodes: the same keys without followsDisplay. It reads Columns or Rows and keeps the rest.
    var older = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    older.removeValue(forKey: "newWorkspaceFollowsDisplay")
    var spaces = older["workspaces"] as! [String: [String: Any]]
    for key in spaces.keys { spaces[key]?.removeValue(forKey: "followsDisplay") }
    older["workspaces"] = spaces
    let read = try! JSONDecoder().decode(WindowModeSettings.self, from: JSONSerialization.data(withJSONObject: older))
    checkFamily(read.unifiedLayout(for: "1") == "columns" && read.unifiedLayout(for: "2") == "rows" && read.keepLayout(for: "3"),
                "Without the new key: Columns, Rows and every other setting")
    // And a setting with a layout id this version doesn't know (from a newer one) keeps everything else.
    let unknown = decoded(#"{"version":3,"newWorkspaceKeepLayout":true,"newWorkspaceLayout":"spiral","workspaces":{"1":{"keepLayout":true,"layout":"spiral","followsDisplay":true},"2":{"keepLayout":false}}}"#)
    checkFamily(unknown.workspaces["1"]?.layout == "spiral" && unknown.keepLayout(for: "1") && !unknown.keepLayout(for: "2")
                && unknown.unifiedLayout(for: "1") == "spiral", "Unknown ids decode and keep the other settings")
}

// MARK: All and Restore

private func testAllAndRestoreKeepTheDirection() {
    var settings = decoded(stored138)
    let names = (1...9).map(String.init)
    // "Use this layout" from a stacked Grid gives every workspace a stacked Grid.
    settings.setLayoutForAll("grid", stacked: true, names: names)
    checkFamily(names.allSatisfy { settings.layoutChoice(for: $0) == LayoutChoice(id: "grid", stacked: true) }, "All: stacked Grid everywhere")
    checkFamily(settings.usesLayoutEverywhere("grid", stacked: true, names) && !settings.usesLayoutEverywhere("grid", names),
                "Uses it everywhere, in that direction only")
    // A following Even split everywhere, then back to stacked Grid with Restore.
    settings.setLayoutForAll(LayoutFamily.evenSplit, names: names)
    checkFamily(names.allSatisfy { settings.unifiedLayout(for: $0) == LayoutFamily.evenSplit }, "All: Even split everywhere")
    checkFamily(settings.restorePrevious(), "Restore previous")
    let restored = settings
    checkFamily(restored.layoutChoice(for: "1") == LayoutChoice(id: "main-left") && restored.layoutChoice(for: "6") == LayoutChoice(id: "grid", stacked: true)
                && restored.layoutChoice(for: "2") == LayoutChoice(id: LayoutSpec.followScreen), "Restore puts back each layout and direction")
    // A change of direction alone is a different state for Restore.
    var a = WindowModeSettings(), b = WindowModeSettings()
    a.migrateToUnifiedMode(); b.migrateToUnifiedMode()
    a.setLayoutChoice(LayoutChoice(id: LayoutFamily.evenSplit), for: "1")
    b.setLayoutChoice(LayoutChoice(id: "columns"), for: "1")
    checkFamily(!WindowModeSettings.behaves(a.states, like: b.states), "Even split and Columns are different states for Restore")
    // "All" stores a following Even split as what each display shows, for older versions.
    var shaped = decoded(stored138)
    shaped.setLayoutForAll(LayoutFamily.evenSplit, names: ["1", "2"], portrait: { $0 == "2" })
    checkFamily(shaped.workspaces["1"]?.layout == "columns" && shaped.workspaces["2"]?.layout == "rows"
                && shaped.unifiedLayout(for: "2") == LayoutFamily.evenSplit, "All: Even split stored as Rows on portrait")
    // The three behaviours' layout setter leaves no following flag behind.
    shaped.update("2") { $0.layout = "rows"; $0.followsDisplay = nil }
    checkFamily(shaped.layoutChoice(for: "2").followsDisplay == false, "A plain Rows is fixed")
}

// MARK: Host

@MainActor
private func withController(_ stored: String, _ body: (WindowModeController, FakeEngine) async -> Void) async {
    let suite = "WorkspaceMenu.families.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data(stored.utf8), forKey: WindowModeSettings.key)
    defaults.set(true, forKey: UnifiedMode.key)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("families-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    modes.engine = engine
    modes.installModes()
    await body(modes, engine)
}

private func windows(_ count: Int, in bounds: CGRect) -> [LayoutWindow] {
    (0..<count).map { LayoutWindow(id: UInt64($0 + 1), frame: CGRect(x: bounds.minX + CGFloat($0) * 50, y: 100, width: 400, height: 300),
                                   focused: $0 == 0) }
}

@MainActor
private func testHostFlipAndReturn() async {
    await withController(stored138) { modes, engine in
        for (name, bounds) in [("1", landscape), ("2", portrait), ("3", landscape), ("4", portrait), ("5", landscape)] {
            engine.spaces[name] = EngineWorkspace(name: name, bounds: bounds, gapX: 0, gapY: 0, windows: windows(3, in: bounds), rootLayout: "h_tiles")
        }
        // The upgrade installs what 1.3.8 installed.
        checkFamily(engine.installedKept.1["1"] == .shaped(.main) && engine.installedKept.1["2"] == .shaped(.followScreen)
                    && engine.installedKept.1["3"] == .shaped(.columns) && engine.installedKept.1["6"] == .shaped(.grid(stacked: true)),
                    "Kept layouts as before: \(engine.installedKept.1)")
        // Even split from the list follows; on a portrait display it is stored as Rows for older versions.
        _ = await modes.handle(command: "arrange", action: LayoutFamily.evenSplit, workspace: "4")
        checkFamily(engine.installedKept.1["4"] == .shaped(.evenSplit) && modes.settings.workspaces["4"]?.followsDisplay == true,
                    "Even split is kept following the display")
        // ⇆ on landscape: fixed Rows, then back to following.
        _ = await modes.handle(command: "arrange", action: LayoutFamily.evenSplit, workspace: "3")
        _ = await modes.handle(command: "arrange", action: "flip", workspace: "3")
        checkFamily(engine.installedKept.1["3"] == .shaped(.rows) && modes.directionState("3") == .fixed(stacked: true, likeDisplay: false),
                    "⇆ fixes the other direction")
        _ = await modes.handle(command: "arrange", action: "flip", workspace: "3")
        checkFamily(engine.installedKept.1["3"] == .shaped(.evenSplit) && modes.directionState("3") == .follows(stacked: false),
                    "⇆ back to the screen's direction follows the screen again")
        // Portrait Main and stack (upgraded): fixed; one ⇆ turns it to the display's direction, which follows.
        engine.spaces["1"] = EngineWorkspace(name: "1", bounds: portrait, gapX: 0, gapY: 0, windows: windows(3, in: portrait), rootLayout: "h_tiles")
        _ = await modes.readWorkspace("1")
        checkFamily(modes.directionState("1") == .fixed(stacked: false, likeDisplay: false), "Upgraded Main and stack on portrait is fixed")
        _ = await modes.handle(command: "arrange", action: "flip", workspace: "1")
        checkFamily(modes.settings.unifiedLayout(for: "1") == LayoutSpec.followScreen && engine.installedKept.1["1"] == .shaped(.followScreen),
                    "…and ⇆ makes it follow the screen")
        // Grid follows, turns to fixed, and back.
        _ = await modes.handle(command: "arrange", action: "flip", workspace: "5")
        checkFamily(engine.installedKept.1["5"] == .shaped(.grid(stacked: true)), "Grid turned")
        _ = await modes.handle(command: "arrange", action: "flip", workspace: "5")
        checkFamily(engine.installedKept.1["5"] == .shaped(.grid(stacked: nil)) && modes.settings.workspaces["5"]?.layoutStacked == nil,
                    "Grid back: following")
        // The engine reports a toggle's result (⌥\): stored as the panel would.
        modes.engineChose(.shaped(.evenSplit), for: "4")
        checkFamily(modes.settings.unifiedLayout(for: "4") == LayoutFamily.evenSplit, "An engine toggle back stores Even split")
        modes.engineChose(.shaped(.columns), for: "4")
        checkFamily(modes.settings.unifiedLayout(for: "4") == "columns" && modes.settings.workspaces["4"]?.followsDisplay == nil,
                    "A command naming a direction stores it fixed")
        // Undo of a single change puts the direction back too.
        let before = modes.settings.workspaces["3"]
        _ = await modes.handle(command: "arrange", action: "flip", workspace: "3")
        modes.restoreChoice(before, for: "3")
        checkFamily(modes.settings.unifiedLayout(for: "3") == LayoutFamily.evenSplit, "Undo restores following")
        // All and Restore through the controller cover the direction.
        _ = modes.setLayoutForAll("centered", stacked: true, names: ["1", "2", "3"])
        checkFamily(engine.installedKept.1["2"] == .shaped(.centered(stacked: true)), "All: stacked Centered main")
        _ = modes.restorePrevious()
        checkFamily(engine.installedKept.1["2"] == .shaped(.followScreen) && engine.installedKept.1["3"] == .shaped(.evenSplit),
                    "Restore: each layout and direction back")
    }
}

@MainActor
private func testOldIdsAndCommands() async {
    await withController(stored138) { modes, engine in
        engine.spaces["3"] = EngineWorkspace(name: "3", bounds: landscape, gapX: 0, gapY: 0, windows: windows(2, in: landscape), rootLayout: "h_tiles")
        for (id, recipe) in [("main-left", LayoutRecipe.main), ("main-top", .mainTop), ("columns", .columns), ("rows", .rows),
                             ("grid", .grid(stacked: nil)), ("centered", .centered(stacked: nil)), ("maximize", .maximize),
                             (LayoutSpec.followScreen, .followScreen), (LayoutFamily.evenSplit, .evenSplit)] {
            let result = await modes.handle(command: "arrange", action: id, workspace: "3")
            checkFamily(result.ok && engine.installedKept.1["3"] == .shaped(recipe), "arrange \(id) keeps \(recipe)")
        }
        // Old ids are fixed directions: they don't turn when the display does.
        _ = await modes.handle(command: "arrange", action: "rows", workspace: "3")
        checkFamily(modes.settings.layoutChoice(for: "3").followsDisplay == false, "arrange rows is fixed")
        checkFamily(ModeAction.parse(command: "arrange", action: "all:rows") == .allLayout("rows")
                    && ModeAction.parse(command: "arrange", action: "all:even-split") == .allLayout(LayoutFamily.evenSplit)
                    && ModeAction.parse(command: "arrange", action: "even-split") == .applyLayout(LayoutFamily.evenSplit),
                    "CLI: arrange all:<id> and the new id")
        _ = await modes.handle(command: "arrange", action: "all:main-top", workspace: "3")
        checkFamily(modes.settings.unifiedLayout(for: "1") == "main-top", "arrange all:main-top still works")
        // Next and Previous walk the families, a fixed direction counting as its family.
        _ = await modes.handle(command: "arrange", action: "rows", workspace: "3")
        _ = await modes.handle(command: "arrange", action: "next", workspace: "3")
        checkFamily(modes.settings.unifiedLayout(for: "3") == "grid", "Next after Rows (Even split) is Grid")
    }
}

/// Keep layout off: picking a family arranges once in the display's direction and stores the choice.
@MainActor
private func testArrangeOnceWithFamilies() async {
    await withController(stored138) { modes, engine in
        engine.spaces["7"] = EngineWorkspace(name: "7", bounds: portrait, gapX: 0, gapY: 0, windows: windows(2, in: portrait), rootLayout: "h_tiles")
        var result = await modes.handle(command: "arrange", action: LayoutFamily.evenSplit, workspace: "7")
        checkFamily(result.ok && modes.settings.unifiedLayout(for: "7") == LayoutFamily.evenSplit, "Off: Even split arranges once and is stored")
        let frames = engine.applied.last ?? [:]
        checkFamily(frames.count == 2 && frames.values.allSatisfy { abs($0.width - portrait.width) < 1 }, "…as Rows on portrait: \(frames)")
        result = await modes.handle(command: "arrange", action: LayoutSpec.followScreen, workspace: "7")
        checkFamily(result.ok && modes.settings.unifiedLayout(for: "7") == LayoutSpec.followScreen, "Off: Main window works too")
        result = await modes.handle(command: "arrange", action: "flip", workspace: "7")
        checkFamily(result.ok && modes.settings.unifiedLayout(for: "7") == "main-left", "Off: ⇆ fixes the other direction")
        result = await modes.handle(command: "arrange", action: "flip", workspace: "7")
        checkFamily(result.ok && modes.settings.unifiedLayout(for: "7") == LayoutSpec.followScreen, "Off: ⇆ back follows")
        result = await modes.handle(command: "arrange", action: WindowModeSettings.freeLayout, workspace: "7")
        checkFamily(!result.ok, "Off: Free tiling needs Keep layout")
        result = await modes.handle(command: "arrange", action: "rows", workspace: "7")
        checkFamily(modes.settings.workspaces["7"]?.followsDisplay == nil && modes.settings.unifiedLayout(for: "7") == "rows",
                    "Off: an old id stores a fixed direction")
        // Arranging once keeps a free tree and its proportions for later, and Undo puts the choice back.
        modes.editSettings { $0.update("7") { $0.freeTiling = true; $0.ratios = [0.3, 0.7]; $0.layout = "columns" } }
        _ = await modes.handle(command: "arrange", action: LayoutFamily.evenSplit, workspace: "7")
        checkFamily(modes.settings.workspaces["7"]?.freeTiling == true && modes.settings.workspaces["7"]?.ratios == [0.3, 0.7]
                    && modes.settings.workspaces["7"]?.followsDisplay == true, "Off: arranging once leaves the free tree")
        _ = await modes.handle(command: "arrange", action: "undo", workspace: "7")
        checkFamily(modes.settings.workspaces["7"]?.layout == "columns" && modes.settings.workspaces["7"]?.followsDisplay == nil
                    && modes.settings.workspaces["7"]?.freeTiling == true, "Off: Undo puts it back whole")
    }
}

/// The direction line reads the display the workspace is on now, also before anything was arranged there.
@MainActor
private func testLiveDisplayShape() async {
    await withController(stored138) { modes, _ in
        checkFamily(modes.directionState("2") == .follows(stacked: false), "Unknown display: landscape")
        modes.displayPortrait = { $0 == "2" || $0 == "1" ? true : nil }
        checkFamily(modes.directionState("2") == .follows(stacked: true), "Follow screen on a portrait display reads stacked")
        checkFamily(modes.directionState("1") == .fixed(stacked: false, likeDisplay: false), "Main and stack on portrait reads fixed")
        checkFamily(modes.isPortrait("3") == false, "Other workspaces fall back to their last bounds")
    }
    // Unbounded widths (an ideal-size probe) never trap.
    checkFamily(FillRows.perRow(width: .infinity, minimum: 0, spacing: 0) == 1
                && FillRows.perRow(width: 460, minimum: 0, spacing: 0) >= 1, "perRow with no minimum or an unbounded width")
}

// MARK: Rows that fill

private let panelWidths: [CGFloat] = [460, 570, 720]

private func testFillRows() {
    for count in 0...20 {
        for perRow in 1...7 {
            let rows = FillRows.split(count, perRow: perRow)
            checkFamily(rows.reduce(0, +) == count && rows.allSatisfy { $0 <= perRow }, "Every item placed once: \(rows)")
            checkFamily(rows.count == (count + perRow - 1) / perRow, "As few rows as fit")
            checkFamily((rows.max() ?? 0) - (rows.min() ?? 0) <= 1 && rows == rows.sorted(by: >), "Rows even, longer first: \(rows)")
        }
    }
    checkFamily(FillRows.split(5, perRow: 3) == [3, 2] && FillRows.split(4, perRow: 3) == [2, 2] && FillRows.split(7, perRow: 3) == [3, 2, 2],
                "Five as 3 and 2, four as 2 and 2")
    for width in stride(from: CGFloat(100), through: 700, by: 7) {
        for count in 1...8 {
            let widths = FillRows.widths(count, width: width, spacing: 4)
            checkFamily(abs(widths.reduce(0, +) + 4 * CGFloat(count - 1) - width) < 0.01, "A row fills \(width) exactly")
            checkFamily(widths.max()! - widths.min()! <= 1, "…evenly: \(widths)")
        }
    }
}

/// For 1 to 8 windows at every Panel width, with and without pictures: every row fills the width, rows are even,
/// and one window is a wide card, not a giant one.
private func testWindowCardsFill() {
    let shapes: [CGFloat] = [1.6, 0.6, 1.0, 2.2, 1.4, 0.8, 1.7, 1.2]
    for panel in panelWidths {
        let width = panel - 2 * DS.Space.l
        for count in 1...8 {
            for pictures in [false, true] {
                let options = WindowCardLayout.options(count: count, shapes: pictures ? Array(shapes.prefix(count)) : nil, width: width)
                for option in options {
                    for row in option.rows {
                        let used = row.cards.reduce(0) { $0 + $1.width } + WindowCardLayout.gap * CGFloat(row.cards.count - 1)
                        checkFamily(used >= width - 0.5 && used <= width + 0.5,
                                    "\(count) windows at \(panel) pt\(pictures ? " with pictures" : ""): a row fills \(used / width * 100)%")
                    }
                    if !pictures {
                        let counts = option.rows.map(\.cards.count)
                        checkFamily(counts.max()! - counts.min()! <= 1, "\(count) at \(panel): no half-empty last row \(counts)")
                    }
                    if count == 1 { checkFamily(option.height <= 150, "One window is a wide card: \(option.height)") }
                }
            }
        }
    }
}

/// 1 to 5 displays at every Panel width: the boxes of a row of the map fill it, no box is taller than its chips
/// unless it spans rows, and the chips of each box fill its rows.
private func testDisplayMapFills() {
    let row = (0..<5).map { CGRect(x: CGFloat($0) * 1920, y: 0, width: 1920, height: 1080) }
    let side = [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: -400, width: 1080, height: 1920)]
    for count in 1...5 {
        for frames in [Array(row.prefix(count)), count == 2 ? side : Array(row.prefix(count))] {
            let named = frames.enumerated().map { ("\($0.offset)", $0.element) }
            for chips in [1, 2, 5, 9] {
                let counts = Dictionary(uniqueKeysWithValues: named.enumerated().map { ($0.element.0, $0.offset == 0 ? 2 : chips) })
                for panel in panelWidths {
                    let width = panel - 2 * DS.Space.l
                    let map = Overview.boxes(frames: named, chips: counts, width: width)
                    let right = map.boxes.map(\.rect.maxX).max() ?? 0
                    checkFamily(abs(right - width) < 1, "\(count) displays at \(panel): the map fills the width (\(right) of \(width))")
                    for box in map.boxes {
                        let chips = counts[box.display] ?? 0
                        let lines = CGFloat(max(1, FillRows.split(chips, perRow: box.columns).count))
                        let need = 2 * Overview.padding + Overview.header + lines * (32) - Overview.gap
                        checkFamily(box.rect.height <= need + 0.5 || frames.count == 2 && box.display == "1",
                                    "No tall empty box: \(box.rect.height) for \(need)")
                        let inner = box.rect.width - 2 * Overview.padding
                        for frame in FillRows.frames(chips, perRow: box.columns, width: inner, spacing: Overview.gap,
                                                     rowSpacing: Overview.gap, height: { _, _ in 26 })
                            where frame.minX == 0 {
                            let rowEnd = FillRows.frames(chips, perRow: box.columns, width: inner, spacing: Overview.gap,
                                                         rowSpacing: Overview.gap, height: { _, _ in 26 })
                                .filter { $0.minY == frame.minY }.map(\.maxX).max() ?? 0
                            checkFamily(abs(rowEnd - inner) < 0.5, "Chips fill their row: \(rowEnd) of \(inner)")
                        }
                    }
                }
            }
        }
    }
}

/// The six families and More fit one row at every Panel width, with one-line names in English and Chinese.
private func testLayoutRowFits() {
    let font = NSFont.systemFont(ofSize: 11)
    let titles = [
        ["Free tiling", "Main window", "Even split", "Grid", "Centered", "Scrolling", "More"],
        ["自由平铺", "主窗口", "平分", "网格", "居中主窗口", "卷轴", "更多"],
    ]
    checkFamily(LayoutFamily.allCases.map(\.title) + [LayoutFamily.moreTitle] == titles[0]
                || LayoutFamily.allCases.map(\.title) + [LayoutFamily.moreTitle] == titles[1], "The titles tested are the ones shown")
    for panel in panelWidths {
        let cells = FillRows.widths(LayoutChoices.perRow, width: panel - 2 * DS.Space.l, spacing: DS.Space.xs)
        checkFamily(cells.reduce(0, +) + DS.Space.xs * CGFloat(LayoutChoices.perRow - 1) == panel - 2 * DS.Space.l, "The row fills \(panel) pt")
        for language in titles {
            for (title, cell) in zip(language, cells) {
                let title = title == "Main window" && cell < 68 ? "Main" : title // `narrowTitle`
                let needed = (title as NSString).size(withAttributes: [.font: font]).width
                checkFamily(needed <= cell, "“\(title)” fits one line at \(panel) pt: \(needed) of \(cell)")
            }
        }
        checkFamily(min(cells.min()!, LayoutThumb.maxElastic) >= 58, "Pictures grow with the Panel: \(cells)")
    }
}

/// Scrolling is a layout like the others: chosen, stepped to, kept, undone with "Restore previous", and stored so that an
/// older version goes back to the layout before it.
@MainActor
private func testScrolling() async {
    let id = WindowModeSettings.scrollingLayout
    let language = AppLanguage.current
    AppLanguage.current = .english
    checkFamily(L.windowsAside(WindowsAside(left: 1, right: 0)) == "1 more window on the left"
                && L.windowsAside(WindowsAside(left: 0, right: 2)) == "2 more windows on the right"
                && L.windowsAside(WindowsAside(left: 2, right: 1)) == "2 more windows on the left, 1 on the right", "Windows out of view")
    AppLanguage.current = language
    checkFamily(LayoutSpec.reserved.contains(id) && LayoutFamily.allCases.last == .scrolling, "The last family, and no custom layout's id")
    var settings = decoded(stored138)
    settings.setUnifiedLayout(id, for: "4")
    checkFamily(settings.unifiedLayout(for: "4") == id && settings.keepLayout(for: "4"), "Chosen")
    let again = try! JSONDecoder().decode(WindowModeSettings.self, from: JSONEncoder().encode(settings))
    checkFamily(again == settings, "Read back as written")
    // 1.x reads every key but the new one
    var json = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
    var spaces = json["workspaces"] as! [String: [String: Any]]
    checkFamily(spaces["4"]!.removeValue(forKey: "scrolling") as? Bool == true, "Its own key")
    json["workspaces"] = spaces
    checkFamily(decoded(String(data: try! JSONSerialization.data(withJSONObject: json), encoding: .utf8)!).unifiedLayout(for: "4") == "rows", "An older version has Rows again")
    settings.setUnifiedLayout("grid", for: "4")
    checkFamily(settings.unifiedLayout(for: "4") == "grid" && settings.workspaces["4"]?.scrolling == nil, "Another layout ends it")
    settings.setLayoutForAll(id, names: ["1", "4", "new"])
    checkFamily(["1", "4", "8", "new", "later"].allSatisfy { settings.unifiedLayout(for: $0) == id } && settings.usesLayoutEverywhere(id, ["1", "4"]), "Everywhere, and in new workspaces")
    checkFamily(try! JSONDecoder().decode(WindowModeSettings.self, from: JSONEncoder().encode(settings)) == settings, "All of it is stored")
    checkFamily(settings.restorePrevious() && settings.unifiedLayout(for: "1") == "main-left" && settings.unifiedLayout(for: "4") == "grid"
                && settings.unifiedLayout(for: "later") == LayoutSpec.followScreen, "Restore previous")

    await withController(stored138) { modes, engine in
        var result = await modes.handle(command: "arrange", action: id, workspace: "5")
        checkFamily(result.ok && engine.installedKept.1["5"] == .scrolling && modes.shownLayout(for: "5") == id, "arrange scrolling")
        checkFamily(modes.directionState("5") == .none, "It has no direction line")
        result = await modes.handle(command: "arrange", action: "prev", workspace: "5")
        checkFamily(result.ok && modes.settings.unifiedLayout(for: "5") == "centered", "It comes after Centered main")
        result = await modes.handle(command: "arrange", action: "next", workspace: "5")
        result = await modes.handle(command: "arrange", action: "next", workspace: "5")
        checkFamily(result.ok && modes.settings.unifiedLayout(for: "5") == "maximize" && engine.installedKept.1["5"] == .shaped(.maximize), "Then Maximize all")
        // Without Keep layout nobody would scroll it
        let before = modes.settings
        result = await modes.handle(command: "arrange", action: id, workspace: "7")
        checkFamily(!result.ok && !result.message.isEmpty && modes.settings == before, "It says that it needs Keep layout")
        checkFamily(!modes.cycleIds(keep: false).contains(id), "Next layout skips it then")
    }
}
