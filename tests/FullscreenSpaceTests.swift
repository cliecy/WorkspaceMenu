import AppKit

@MainActor func testFullscreenSpaces() async throws {
    let suite = "Spaces-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let config = ConfigService()
    let model = AppModel(config: config, health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .integrated
    let screens = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 100, y: 0, width: 200, height: 100)]
    let keys = [WindowKey(pid: 5, id: 11): CGRect(x: 95, y: 0, width: 105, height: 100),
                WindowKey(pid: 5, id: 12): CGRect(x: 200, y: 0, width: 100, height: 100)]
    let windows = [2, 1].map { id in
        FullscreenSpace(windowId: UInt64(id), nativeWindowId: UInt32(id + 10), originWorkspace: "1",
                        title: "private", screen: 1, appName: "Safari", pid: 5)
    }
    let spaces = FullscreenSpace.resolve(windows, frames: keys, screens: screens, focusedID: 2,
                                         panelActive: false, previous: nil)
    precondition(spaces.map(\.windowId) == [1, 2] && spaces.allSatisfy { $0.visible && $0.screen == 2 })
    precondition(spaces.filter(\.focused).map(\.windowId) == [2])
    precondition(FullscreenSpace.resolve(windows, frames: keys, screens: screens, focusedID: nil,
                                         panelActive: true, previous: 2) == spaces)
    let off = FullscreenSpace.resolve(windows, frames: [WindowKey(pid: 99, id: 12): screens[1]], screens: screens,
                                      focusedID: nil, panelActive: true, previous: 2)
    precondition(off.allSatisfy { !$0.visible && !$0.focused && $0.screen == 1 })

    let rows = Data(#"[{"monitor-appkit-nsscreen-screens-id":2,"workspace":"1","workspace-is-visible":true,"workspace-is-focused":true,"monitor-name":"External"}]"#.utf8)
    let apps = Data(#"[{"workspace":"1","app-name":"Safari","app-pid":5,"window-id":1},{"workspace":"1","app-name":"Safari","app-pid":5,"window-id":2}]"#.utf8)
    model.spaces = try Workspace.parse(workspaces: rows, windows: apps, excluding: [1, 2])
    precondition(!model.showsFullscreenBar && model.showsDesktopControls)
    model.fullscreenSpaces = spaces
    config.running = { [weak model] in model?.spaces.map(\.name) ?? [] }
    precondition(model.spaces[0].apps.isEmpty && model.spaces[0].visible)
    precondition(model.showsFullscreenBar && !model.showsDesktopControls)
    precondition(model.collectionTargets(preferredScreen: nil) == model.spaces)
    precondition(model.collectionTargets(preferredScreen: 1).isEmpty)
    let other = Workspace(screen: 1, name: "3", visible: true, focus: false, display: "Built-in")
    model.spaces.append(other)
    precondition(model.collectionTargets(preferredScreen: nil).count == 2)
    precondition(model.collectionTargets(preferredScreen: 1) == [other])
    model.spaces.append(Workspace(screen: 1, name: "4", visible: true, focus: false, display: "Built-in"))
    precondition(model.collectionTargets(preferredScreen: 1).isEmpty)
    model.spaces.removeLast(2)
    model.connection = .online
    model.screens = { [ScreenSnapshot(number: 2, index: 1, name: "External", frame: screens[1], builtIn: false)] }
    model.icons = [5: NSImage(size: NSSize(width: 14, height: 14))]
    let content = MenuBarStrip.content(model)
    precondition(content.groups.flatMap(\.spaces).allSatisfy { $0.name == "1" && $0.apps.isEmpty })
    for level in 0...MenuBarStrip.maxLevel {
        for item in MenuBarStrip.layout(content, level: level) {
            if case .workspace(let name) = item.target { precondition(name == "1") }
        }
    }
    precondition(model.focused == nil && model.liveStatus == spaces[1].label)
    let state = WindowState()
    precondition(StatusBarView(model: model, state: state).usage.contains("2"))
    precondition(PanelView(model: model, state: PanelState()).order == ["1"])
    precondition(PanelState.leavesPanel(.switchTo(.fullscreen(1))))
    precondition(!PanelState.leavesPanel(.exitAllFullscreen(targetWorkspace: "1")))
    model.fullscreenSpaces = off
    precondition(model.showsFullscreenBar && model.showsDesktopControls)
    model.fullscreenSpaces = spaces
    precondition(WorkspacesPage.order(model: model, state: state) == ["1"])
    model.selection = "1"
    precondition(model.selection == "1")
    precondition(LayoutsPage(model: model).saveBlocker != nil)
    let context = model.healthContext()
    let report = HealthModel.diagnosticReport(version: "1", build: "2", macOS: "14", architecture: "arm64",
                                              context: context, connection: .online, settings: WindowModeSettings(),
                                              displays: screens, checks: model.health.checks(context))
    precondition(report.contains("Fullscreen windows: 2"))
    precondition(report.contains("Auto-check updates: true"))
    for secret in ["Safari", "private", "/Users/", "windowId", "window-id", "External"] {
        precondition(!report.contains(secret))
    }
    precondition(!model.knownWorkspaces.contains("Safari") && !config.workspaces.contains("Safari"))
    var setup = SetupSwitch()
    _ = setup.observe("1")
    precondition(setup.target(current: "1", available: model.spaces.map(\.name)) == nil)
    let mixed = try Workspace.parse(workspaces: rows, windows: apps, excluding: [1])
    precondition(mixed[0].apps == ["Safari"])
    var cycle = WorkspaceCycle()
    precondition(cycle.mouseTarget(.next, location: CGPoint(x: 150, y: 50), frames: screens,
                                   spaces: mixed, now: 0) == nil)
    model.spaces = mixed
    precondition(model.beginFullscreenExit("missing") == nil)
    precondition(model.beginFullscreenExit("1") == 2)
    precondition(model.beginFullscreenExit("1") == nil)
    model.endFullscreenExit()
    precondition(!model.exitingAllFullscreen)
    await testCollection(defaults)
    model.engine = .companion
    precondition(!model.showsFullscreenBar && model.showsDesktopControls && model.spaces == mixed)
}

@MainActor private func testCollection(_ defaults: UserDefaults) async {
    var requests = [UInt64]()
    var moves = [UInt64]()
    var passes = 0
    var restored = Set<UInt64>()
    let batch = FullscreenCollection(valid: { true }, state: { id in
        if id == 4 { return .restoring }
        return restored.contains(id) ? .desktop : .fullscreen
    }, requestExit: { id in
        requests.append(id)
        if id == 2 { restored.formUnion([1, 2]) } // Both Split View partners leave.
    }, move: { moves.append($0); return true }, contains: { moves.contains($0) },
       finish: { ids in
           precondition(ids == [1, 2])
           passes += 1
           return true
       }, wait: {})
    let partial = await batch.run(ids: [1, 2, 3, 4], focused: 2)
    precondition(partial == .init(moved: 2, exitedOnly: 1, failed: 1))
    precondition(requests == [2, 3] && moves == [2, 1] && passes == 1)
    let complete = await batch.run(ids: [1, 2], focused: nil)
    precondition(complete.success && complete.moved == 2 && passes == 2)

    var attempted = false
    let invalidated = FullscreenCollection(valid: { !attempted }, state: { _ in .fullscreen },
        requestExit: { _ in attempted = true }, move: { _ in preconditionFailure() },
        contains: { _ in false }, finish: { _ in preconditionFailure() }, wait: {})
    let aborted = await invalidated.run(ids: [1, 2], focused: nil)
    precondition(attempted && aborted.failed == 2 && !aborted.success)

    let controller = WindowModeController(defaults: defaults)
    let fake = FakeEngine()
    controller.engine = fake
    let frame = CGRect(x: -500, y: 500, width: 150, height: 120)
    let bounds = CGRect(x: 200, y: -50, width: 600, height: 400)
    fake.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0,
        windows: [LayoutWindow(id: 1, frame: frame, focused: true)], rootLayout: "h_tiles")
    for mode in [WindowMode.automatic, .native, .onDemand] {
        controller.setDefault(mode)
        let ok = await controller.finishCollection("1", ids: [1], valid: { true })
        precondition(ok)
        switch mode {
        case .automatic: precondition(fake.applied.isEmpty)
        case .native: precondition(fake.applied == [[1: CGRect(x: 200, y: 230, width: 150, height: 120)]])
        case .onDemand: precondition(fake.applied.count == 2)
        }
    }
}
