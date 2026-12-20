import AppKit

// The "follow screen" default layout for Arrange by layout: main and stack on landscape displays, main on
// top on portrait displays, for workspaces that have no layout of their own.

private func checkFollow(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/FollowScreenTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

private let landscape = CGRect(x: 0, y: 25, width: 1920, height: 1055)
private let portrait = CGRect(x: 1920, y: 0, width: 1080, height: 1920)

private func followWindows() -> [LayoutWindow] {
    [LayoutWindow(id: 1, frame: CGRect(x: 2000, y: 100, width: 300, height: 200), focused: true),
     LayoutWindow(id: 2, frame: CGRect(x: 2400, y: 100, width: 300, height: 200), focused: false)]
}

@MainActor
private func withFollowController(_ stored: String? = nil,
                                  _ body: (WindowModeController, FakeEngine, UserDefaults) async -> Void) async {
    let suite = "WorkspaceMenu.follow.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    if let stored { defaults.set(Data(stored.utf8), forKey: WindowModeSettings.key) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("follow-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    modes.engine = engine
    await body(modes, engine, defaults)
}

@MainActor
private func put(_ engine: FakeEngine, _ name: String, on bounds: CGRect, windows: [LayoutWindow]? = nil) {
    engine.spaces[name] = EngineWorkspace(name: name, bounds: bounds, gapX: 0, gapY: 0,
                                          windows: windows ?? engine.spaces[name]?.windows ?? followWindows(),
                                          rootLayout: "h_tiles")
}

@MainActor
private func frame(_ engine: FakeEngine, _ name: String, _ id: UInt64) -> CGRect {
    engine.spaces[name]?.windows.first { $0.id == id }?.frame ?? .null
}

/// Main and stack: the focused window fills the left 60 %.
@MainActor
private func isMainLeft(_ engine: FakeEngine, _ name: String, _ bounds: CGRect) -> Bool {
    let main = frame(engine, name, 1)
    return main.minX == bounds.minX && main.height == bounds.height && abs(main.width - bounds.width * 0.6) < 1
}

/// Main on top: the focused window fills the top 60 % and the other window sits below it.
@MainActor
private func isMainTop(_ engine: FakeEngine, _ name: String, _ bounds: CGRect) -> Bool {
    let main = frame(engine, name, 1)
    let other = frame(engine, name, 2)
    return main.minY == bounds.minY && main.width == bounds.width && abs(main.height - bounds.height * 0.6) < 1
        && other.minY >= main.maxY && other.width == bounds.width
}

/// What the engine reports after a workspace lands on a display of the other shape, then the auto-snap delay.
@MainActor
private func moveDisplay(_ modes: WindowModeController, _ engine: FakeEngine, _ name: String, to bounds: CGRect) async {
    put(engine, name, on: bounds)
    modes.displayShapeChanged(name)
    try? await Task.sleep(nanoseconds: 400_000_000)
}

@MainActor
func testFollowScreen() async {
    // The shared side by side ⇄ stacked pairs, also used by the menu bar's ⇆ button.
    checkFollow(LayoutSpec.counterpart("main-left") == "main-top" && LayoutSpec.counterpart("main-top") == "main-left",
                "Main and stack pairs with main on top")
    checkFollow(LayoutSpec.counterpart("columns") == "rows" && LayoutSpec.counterpart("rows") == "columns", "Columns pair with rows")
    checkFollow(LayoutSpec.counterpart("grid") == nil && LayoutSpec.counterpart("centered") == nil, "Grid and centered have no pair")
    checkFollow(LayoutSpec.isStackedLayout("main-top") && !LayoutSpec.isStackedLayout("main-left"), "Stacked layouts")
    checkFollow(LayoutSpec.followScreenLayout(bounds: landscape) == "main-left", "Landscape follows to main and stack")
    checkFollow(LayoutSpec.followScreenLayout(bounds: portrait) == "main-top", "Portrait follows to main on top")
    checkFollow(LayoutSpec.followScreenLayout(bounds: CGRect(x: 0, y: 0, width: 900, height: 900)) == "main-left",
                "A square display counts as landscape")
    checkFollow(LayoutSpec.followScreenLayout(bounds: nil) == "main-left", "Unknown bounds count as landscape")
    checkFollow(LayoutSpec.builtIn.contains { $0.id == "main-top" && $0.kind == .mainTop }, "Main on top is built in")
    let top = LayoutMath.slots(LayoutSpec.builtIn.first { $0.id == "main-top" }!, count: 3)
    checkFollow(top == [CGRect(x: 0, y: 0, width: 1, height: 0.6), CGRect(x: 0, y: 0.6, width: 0.5, height: 0.4),
                        CGRect(x: 0.5, y: 0.6, width: 0.5, height: 0.4)], "Main on top slots")

    // Factory default and settings
    checkFollow(WindowModeSettings().defaultLayout == LayoutSpec.followScreen, "New installs follow the screen")

    // Landscape: main and stack, not stored as the workspace's own pick.
    await withFollowController { modes, engine, _ in
        modes.setDefault(.onDemand)
        put(engine, "1", on: landscape)
        engine.focused = "1"
        checkFollow(await modes.trigger(.applyLayout(nil)).ok, "Arrange on landscape")
        checkFollow(isMainLeft(engine, "1", landscape), "Landscape arranges main and stack")
        checkFollow(modes.settings.workspaces["1"]?.layout == nil && modes.followsScreen("1"), "Nothing is stored for the workspace")
        checkFollow(modes.preferredLayout("1").id == "main-left", "The last known display resolves without bounds")
    }

    // Portrait: main on top.
    await withFollowController { modes, engine, _ in
        modes.setDefault(.onDemand)
        put(engine, "9", on: portrait)
        engine.focused = "9"
        checkFollow(await modes.trigger(.applyLayout(nil)).ok, "Arrange on portrait")
        checkFollow(isMainTop(engine, "9", portrait), "Portrait arranges main on top")
        checkFollow(modes.preferredLayout("9").id == "main-top" && modes.preferredLayout("9", bounds: landscape).id == "main-left",
                    "The preferred layout depends on the display")
    }

    // Moving between displays of different shapes re-arranges workspaces that follow the screen.
    await withFollowController { modes, engine, _ in
        modes.setDefault(.onDemand)
        put(engine, "9", on: landscape)
        _ = await modes.trigger(.applyLayout(nil), workspace: "9")
        checkFollow(isMainLeft(engine, "9", landscape), "Starts side by side on the built-in display")
        await moveDisplay(modes, engine, "9", to: portrait) // Lid closed: workspace 9 moves to the portrait LG
        checkFollow(isMainTop(engine, "9", portrait), "Stacked after moving to the portrait display")
        await moveDisplay(modes, engine, "9", to: landscape) // Lid opened again
        checkFollow(isMainLeft(engine, "9", landscape), "Side by side after moving back")
        checkFollow(modes.settings.workspaces["9"]?.layout == nil, "Following the screen stores nothing")
    }

    // Auto-snap off: nothing moves by itself, but the next arrangement uses the new shape.
    await withFollowController { modes, engine, _ in
        modes.setDefault(.onDemand)
        modes.setDefaultAutoSnap(false)
        put(engine, "9", on: landscape)
        _ = await modes.trigger(.applyLayout(nil), workspace: "9")
        let applied = engine.applied.count
        await moveDisplay(modes, engine, "9", to: portrait)
        checkFollow(engine.applied.count == applied, "Without auto-snap a display change moves nothing")
        _ = await modes.trigger(.applyLayout(nil), workspace: "9")
        checkFollow(isMainTop(engine, "9", portrait), "Arrange now uses the portrait layout")
    }

    // Workspaces with a layout of their own keep it on every display.
    await withFollowController { modes, engine, _ in
        modes.setDefault(.onDemand)
        // Workspace 6 picked rows in Settings, 7 picked columns in the Inspector, 8 used ⌥\ (previous layout)
        modes.setPreferredLayout("rows", for: "6")
        put(engine, "7", on: portrait)
        _ = await modes.trigger(.applyLayout("columns"), workspace: "7")
        put(engine, "8", on: portrait)
        _ = await modes.trigger(.previousLayout, workspace: "8") // From main on top on portrait to main and stack
        checkFollow(modes.settings.workspaces["8"]?.layout == "main-left", "⌥\\ stores the previous layout")
        // ⇆ in the menu bar stores the counterpart the same way
        put(engine, "10", on: landscape)
        _ = await modes.trigger(.applyLayout(LayoutSpec.counterpart(modes.preferredLayout("10", bounds: landscape).id)), workspace: "10")
        checkFollow(modes.settings.workspaces["10"]?.layout == "main-top", "⇆ stores the counterpart")
        for name in ["6", "7", "8", "10"] {
            checkFollow(!modes.followsScreen(name), "Workspace \(name) has its own layout")
        }
        for bounds in [landscape, portrait, landscape] {
            for name in ["6", "7", "8", "10"] {
                let before = engine.applied.count
                await moveDisplay(modes, engine, name, to: bounds)
                checkFollow(engine.applied.count == before, "Workspace \(name) is not re-arranged by a display change")
            }
            checkFollow(modes.preferredLayout("6", bounds: bounds).id == "rows"
                        && modes.preferredLayout("7", bounds: bounds).id == "columns"
                        && modes.preferredLayout("8", bounds: bounds).id == "main-left"
                        && modes.preferredLayout("10", bounds: bounds).id == "main-top", "Own layouts are kept on every display")
        }
    }

    // A fixed default layout does not follow the screen.
    await withFollowController { modes, engine, _ in
        modes.setDefault(.onDemand)
        modes.setDefaultLayout("main-left")
        checkFollow(!modes.followsScreen("9") && modes.defaultLayoutTitle == LayoutSpec.builtIn.first { $0.id == "main-left" }!.title,
                    "A fixed default is shown by its title")
        put(engine, "9", on: portrait)
        _ = await modes.trigger(.applyLayout(nil), workspace: "9")
        checkFollow(isMainLeft(engine, "9", portrait), "A fixed default is used on portrait too")
        let before = engine.applied.count
        await moveDisplay(modes, engine, "9", to: landscape)
        checkFollow(engine.applied.count == before, "A fixed default is not re-arranged by a display change")
        modes.setDefaultLayout(LayoutSpec.followScreen)
        checkFollow(modes.settings.defaultLayout == LayoutSpec.followScreen && modes.followsScreen("9")
                    && modes.defaultLayoutTitle == LayoutSpec.followScreenShortTitle, "Choose Follow screen again in Settings")
    }

    // Upgrades: settings before version 2 always stored "columns", so "columns" there is the factory default.
    func decode(_ json: String) -> WindowModeSettings? { try? JSONDecoder().decode(WindowModeSettings.self, from: Data(json.utf8)) }
    checkFollow(decode(#"{"defaultMode":"on-demand","defaultLayout":"columns"}"#)?.defaultLayout == LayoutSpec.followScreen,
                "The old factory default becomes Follow screen")
    checkFollow(decode(#"{"defaultMode":"on-demand"}"#)?.defaultLayout == LayoutSpec.followScreen, "A missing default follows the screen")
    checkFollow(decode(#"{"defaultMode":"on-demand","defaultLayout":"main-left","workspaces":{"6":{"layout":"rows"}}}"#)
                    .map { $0.defaultLayout == "main-left" && $0.layout(for: "6") == "rows" } == true,
                "A default picked in Settings is kept, and so are workspace picks")
    checkFollow(decode(#"{"defaultLayout":"grid"}"#)?.defaultLayout == "grid", "Other old picks are kept")
    checkFollow(decode(#"{"defaultLayout":"columns","version":2}"#)?.defaultLayout == "columns",
                "Columns chosen after the upgrade is kept")
    // The owner's settings as stored by 1.2.0, loaded by the controller and saved again
    let owner = #"{"defaultLayout":"main-left","workspaces":{"2":{"layout":"main-left"},"3":{"layout":"maximize"},"6":{"layout":"rows"},"1":{"layout":"centered"},"8":{"layout":"rows"},"7":{"layout":"rows"}},"dragSnap":true,"defaultMode":"on-demand","autoSnap":true}"#
    await withFollowController(owner) { modes, _, defaults in
        checkFollow(modes.settings.defaultLayout == "main-left" && modes.settings.layout(for: "7") == "rows", "1.2.0 settings load unchanged")
        modes.setDefaultLayout("columns")
        checkFollow(WindowModeSettings.load(defaults).defaultLayout == "columns", "A columns pick survives a reload")
        modes.setDefaultLayout(LayoutSpec.followScreen)
        checkFollow(WindowModeSettings.load(defaults).defaultLayout == LayoutSpec.followScreen, "Follow screen survives a reload")
    }
    let untouched = #"{"defaultLayout":"columns","workspaces":{},"dragSnap":true,"defaultMode":"on-demand","autoSnap":true}"#
    await withFollowController(untouched) { modes, _, defaults in
        checkFollow(modes.settings.defaultLayout == LayoutSpec.followScreen, "An untouched 1.2.0 default follows the screen")
        modes.setDefaultAutoSnap(true) // Any save writes version 2
        checkFollow(WindowModeSettings.load(defaults).defaultLayout == LayoutSpec.followScreen, "The migration is saved")
    }

    print("PASS: follow-screen default layout")
}
