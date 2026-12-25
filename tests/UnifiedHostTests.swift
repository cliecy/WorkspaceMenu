import AppKit

// The unified window mode on the host side (WorkspaceMenu/UnifiedHost.swift): what the controller installs
// into the engine and how mode and layout actions map onto Keep layout. Messages depend on the system
// language, so only ok, settings and engine state are asserted.

private func checkHost(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/UnifiedHostTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
private func withUnifiedController(_ stored: String, _ body: (WindowModeController, FakeEngine) async -> Void) async {
    let suite = "WorkspaceMenu.unifiedHost.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data(stored.utf8), forKey: WindowModeSettings.key)
    defaults.set(true, forKey: UnifiedMode.key)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unifiedHost-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    modes.engine = engine
    modes.installModes()
    await body(modes, engine)
}

@MainActor
func testUnifiedHost() async {
    testKeptRecipes()
    await testInstall()
    await testModeActions()
    await testLayoutActions()
    await testEngineChoices()
    await testFlagOffInstallsAsBefore()
    await testUndoRestoresTheChoice()
    await testManualFoldsIntoSnapping()
    await testFlagTurnedOffAfterMigration()
    checkHost(LayoutSpec.reserved.contains("promote") && LayoutSpec.reserved.contains(WindowModeSettings.freeLayout),
              "promote and free can't be custom layout ids")
}

@MainActor
private func testKeptRecipes() {
    let builtIn = Dictionary(uniqueKeysWithValues: LayoutSpec.builtIn.map { ($0.id, $0) })
    checkHost(builtIn["main-left"]?.keptRecipe(stacked: nil) == .main, "Main and stack is kept as main")
    checkHost(builtIn["grid"]?.keptRecipe(stacked: nil) == .grid(stacked: nil), "Grid without a direction follows the display")
    checkHost(builtIn["grid"]?.keptRecipe(stacked: true) == .grid(stacked: true), "Grid with a stored direction keeps it")
    checkHost(builtIn["cascade"]?.canBeKept == false, "Cascade can only be arranged once")
    for spec in LayoutSpec.builtIn where spec.kind != .cascade {
        checkHost(spec.canBeKept, "\(spec.id) can be kept")
        if let recipe = spec.keptRecipe(stacked: nil), let choice = recipe.layoutChoice {
            checkHost(choice.id == spec.id, "\(spec.id) maps back to itself")
        }
    }
    checkHost(LayoutRecipe.followScreen.layoutChoice?.id == LayoutSpec.followScreen, "Follow screen maps back")
}

private let mixed = #"""
{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"native"},"2":{"mode":"on-demand","layout":"rows"},"3":{"mode":"automatic","tiling":"v_tiles"}}}
"""#

@MainActor
private func testInstall() async {
    await withUnifiedController(mixed) { modes, engine in
        checkHost(engine.installed.0 == .automatic, "Default Keep layout on → tiling by default")
        checkHost(engine.installed.1["1"] == .onDemand, "Manual becomes floating with snapping, not native")
        checkHost(engine.installed.1["2"] == .onDemand && engine.installed.1["3"] == .automatic, "Keep layout off/on")
        checkHost(engine.installedKept.0 == .free, "A migrated Auto-tile default keeps free trees")
        checkHost(engine.installedKept.1["3"] == .free, "A migrated Auto-tile workspace keeps a free tree")
        checkHost(engine.installedTiling["3"] == "v_tiles", "A free tree keeps its root layout")
        _ = modes
    }
}

@MainActor
private func testModeActions() async {
    await withUnifiedController(mixed) { modes, engine in
        var result = await modes.handle(command: "window-mode", action: "keep-layout", workspace: "2")
        checkHost(result.ok && modes.settings.keepLayout(for: "2") && engine.installed.1["2"] == .automatic, "Toggle turns Keep layout on")
        checkHost(engine.installedKept.1["2"] == .shaped(.rows), "…keeping the workspace's own layout")
        result = await modes.handle(command: "window-mode", action: "toggle", workspace: "2")
        checkHost(result.ok && !modes.settings.keepLayout(for: "2") && engine.installed.1["2"] == .onDemand, "⌃⌥M toggles it off")
        result = await modes.handle(command: "window-mode", action: "automatic", workspace: "1")
        checkHost(result.ok && modes.settings.keepLayout(for: "1"), "window-mode automatic turns it on")
        result = await modes.handle(command: "window-mode", action: "native", workspace: "1")
        checkHost(result.ok && !modes.settings.keepLayout(for: "1") && engine.installed.1["1"] == .onDemand,
                  "window-mode native turns it off, and the windows still snap")
        result = await modes.handle(command: "window-mode", action: "keep-layout-on", workspace: "1")
        checkHost(result.ok && modes.settings.keepLayout(for: "1"), "keep-layout-on")
        result = await modes.handle(command: "window-mode", action: "keep-layout-off", workspace: "1")
        checkHost(result.ok && !modes.settings.keepLayout(for: "1"), "keep-layout-off")

        result = await modes.handle(command: "arrange", action: "promote", workspace: "1")
        checkHost(!result.ok && engine.promotions == 0, "Promote needs Keep layout")
        result = await modes.handle(command: "arrange", action: "promote", workspace: "3")
        checkHost(result.ok && engine.promotions == 1, "Promote asks the engine")

        // Scrolling workspaces
        var announced: [WindowModeController.Outcome] = []
        modes.announce = { announced.append($0) }
        for action in StripAction.allCases {
            checkHost(ModeAction.parse(command: "arrange", action: action.rawValue) == .strip(action), "arrange \(action.rawValue)")
            checkHost(LayoutSpec.reserved.contains(action.rawValue), "\(action.rawValue) can't be a custom layout id")
            checkHost(ModeAction.bindable.contains(.strip(action)), "\(action.rawValue) can have a shortcut, a button or a gesture")
        }
        result = await modes.handle(command: "arrange", action: "width-next", workspace: "3")
        checkHost(!result.ok && engine.stripActions.isEmpty && announced.count == 1, "Elsewhere it says why not")
        engine.scrolling = ["3"]
        result = await modes.handle(command: "arrange", action: "width-next", workspace: "3")
        checkHost(result.ok && engine.stripActions == [.nextWidth] && announced.count == 1, "width-next goes to the engine, without a message")
        result = await modes.handle(command: "arrange", action: "promote", workspace: "3")
        checkHost(!result.ok && engine.promotions == 1 && announced.count == 2, "No main window in a scrolling workspace")
        result = await modes.handle(command: "arrange", action: "flip", workspace: "3")
        checkHost(!result.ok && announced.count == 3, "No direction in a scrolling workspace")
    }
}

@MainActor
private func testLayoutActions() async {
    await withUnifiedController(mixed) { modes, engine in
        var result = await modes.handle(command: "arrange", action: "main-left", workspace: "3")
        checkHost(result.ok && engine.installedKept.1["3"] == .shaped(.main), "Choosing a layout keeps it")
        result = await modes.handle(command: "arrange", action: "flip", workspace: "3")
        checkHost(result.ok && engine.installedKept.1["3"] == .shaped(.mainTop), "Flip keeps the other direction")
        result = await modes.handle(command: "arrange", action: "cascade", workspace: "3")
        checkHost(!result.ok && engine.installedKept.1["3"] == .shaped(.mainTop), "Cascade can't be kept")
        result = await modes.handle(command: "arrange", action: "free", workspace: "3")
        checkHost(result.ok && engine.installedKept.1["3"] == .free, "arrange free keeps a free tree")
        result = await modes.handle(command: "arrange", action: "flip", workspace: "3")
        checkHost(!result.ok, "A free tree has no direction")

        // Next and Previous walk the list the panel shows: the families (Free tiling first), then the keepable
        // layouts under More.
        let ids = modes.keepableLayoutIds
        checkHost(ids.prefix(6) == LayoutFamily.allCases.map(\.id)[...] && ids.contains("maximize") && !ids.contains("cascade")
                  && !ids.contains("columns"), "Keepable layouts: \(ids)")
        result = await modes.handle(command: "arrange", action: "next", workspace: "3")
        checkHost(result.ok && modes.settings.unifiedLayout(for: "3") == ids[1], "Next after free goes to Main window")
        result = await modes.handle(command: "arrange", action: "prev", workspace: "3")
        checkHost(result.ok && modes.settings.unifiedLayout(for: "3") == WindowModeSettings.freeLayout, "Previous goes back")

        // Keep layout off: arranging once, as before.
        result = await modes.handle(command: "arrange", action: "columns", workspace: "2")
        checkHost(!modes.settings.keepLayout(for: "2") && engine.installed.1["2"] == .onDemand, "Keep layout off arranges once")
        checkHost(!result.ok || modes.settings.unifiedLayout(for: "2") == "columns", "…and stores the pick when it arranged")
    }
}

@MainActor
private func testEngineChoices() async {
    await withUnifiedController(mixed) { modes, _ in
        modes.engineChose(.shaped(.grid(stacked: true)), for: "3")
        checkHost(modes.settings.unifiedLayout(for: "3") == "grid" && modes.settings.workspaces["3"]?.layoutStacked == true,
                  "An engine layout command is stored with its direction")
        modes.engineChose(.free, for: "3")
        checkHost(modes.settings.unifiedLayout(for: "3") == WindowModeSettings.freeLayout, "join-with/split store a free tree")
    }
}

@MainActor
private func testFlagOffInstallsAsBefore() async {
    let suite = "WorkspaceMenu.unifiedHost.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data(mixed.utf8), forKey: WindowModeSettings.key)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unifiedHost-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    modes.engine = engine
    modes.installModes()
    checkHost(engine.installed.1["1"] == .native, "Flag off: Manual stays Manual")
    checkHost(engine.installedKept.1.isEmpty, "Flag off: no kept layouts are installed")
    let result = await modes.handle(command: "window-mode", action: "keep-layout", workspace: "1")
    checkHost(!result.ok, "Flag off: keep-layout is not available")
}

@MainActor
private func testUndoRestoresTheChoice() async {
    await withUnifiedController(mixed) { modes, engine in
        _ = await modes.handle(command: "arrange", action: "main-left", workspace: "3")
        let before = modes.settings.workspaces["3"]
        _ = await modes.handle(command: "window-mode", action: "keep-layout-off", workspace: "3")
        checkHost(!modes.settings.keepLayout(for: "3"), "Keep layout off")
        modes.restoreChoice(before, for: "3")
        checkHost(modes.settings.keepLayout(for: "3") && modes.settings.unifiedLayout(for: "3") == "main-left",
                  "Undo brings back Keep layout with Main and stack, not a free tree")
        checkHost(engine.installed.1["3"] == .automatic && engine.installedKept.1["3"] == .shaped(.main), "…installed again")
        modes.restoreChoice(nil, for: "3")
        checkHost(modes.settings.workspaces["3"] == nil, "Undo can return a workspace to the default")
    }
}

@MainActor
private func testManualFoldsIntoSnapping() async {
    await withUnifiedController(mixed) { modes, _ in
        checkHost(modes.effectiveMode(for: "1") == .onDemand, "A migrated Manual workspace snaps like Keep layout off")
        checkHost(modes.effectiveMode(for: "2") == .onDemand && modes.effectiveMode(for: "3") == .automatic, "Off and on")
        _ = await modes.handle(command: "window-mode", action: "native", workspace: "3")
        checkHost(modes.effectiveMode(for: "3") == .onDemand, "Choosing Manual turns Keep layout off")
    }
}

@MainActor
private func testFlagTurnedOffAfterMigration() async {
    let suite = "WorkspaceMenu.unifiedHost.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data(mixed.utf8), forKey: WindowModeSettings.key)
    defaults.set(true, forKey: UnifiedMode.key)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unifiedHost-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    // The first launch with the flag migrates and saves version 3 settings.
    _ = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    defaults.set(false, forKey: UnifiedMode.key)
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    modes.engine = engine
    modes.installModes()
    checkHost(modes.settings.isUnified && !modes.unifiedActive, "Migrated settings, flag off: not unified")
    checkHost(engine.installed.1["1"] == .native && engine.installedKept.1.isEmpty, "Flag off again: the three behaviours")
    checkHost(modes.effectiveMode(for: "1") == .native, "…and Manual is Manual again")
    let result = await modes.handle(command: "window-mode", action: "keep-layout", workspace: "2")
    checkHost(!result.ok, "Flag off again: keep-layout is not available")
}
