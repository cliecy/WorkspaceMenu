import AppKit

@MainActor func testFullscreenSpaces() throws {
    let suite = "Spaces-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let config = ConfigService()
    let model = AppModel(config: config, health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .integrated
    precondition(model.showFullscreenSpaces && !model.mouseIncludeFullscreenSpaces)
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
    model.fullscreenSpaces = spaces
    config.running = { [weak model] in model?.spaces.map(\.name) ?? [] }
    precondition(model.spaces[0].apps.isEmpty && model.spaces[0].visible)
    precondition(model.entries.count == 3 && !model.entries[0].visible && !model.entries[0].focus)
    precondition(model.focusedEntry?.target == .fullscreen(2))
    model.connection = .online
    model.screens = { [ScreenSnapshot(number: 2, index: 1, name: "External", frame: screens[1], builtIn: false)] }
    model.icons = [5: NSImage(size: NSSize(width: 14, height: 14))]
    let content = MenuBarStrip.content(model)
    precondition(content.tag == nil && content.accessibilityLabel.contains("Safari"))
    var width = CGFloat.infinity
    for level in 0...MenuBarStrip.maxLevel {
        let items = MenuBarStrip.layout(content, level: level)
        let pill = items.first { $0.target == .fullscreen(2) }!
        precondition(pill.tooltip?.contains(spaces[1].label) == true)
        guard case .pill(let entry, let icons, _) = pill.kind else { preconditionFailure() }
        precondition(entry.state == .focused && icons == (level <= 1 ? 1 : 0))
        let measured = MenuBarStrip.measure(content, level: level)
        precondition(measured <= width && measured >= pill.width)
        width = measured
    }
    precondition(MenuBarStrip.click(.fullscreen(2), secondary: false, numberClick: .switchWorkspace) == .fullscreen(2))
    precondition(MenuBarStrip.click(.fullscreen(2), secondary: true, numberClick: .switchWorkspace) == .togglePanel(nil))
    precondition(MenuBarStrip.click(.fullscreen(2), secondary: false, numberClick: .openPanel) == .togglePanel(nil))
    precondition(model.focused == nil && model.liveStatus == spaces[1].label)
    let state = WindowState()
    precondition(StatusBarView(model: model, state: state).usage.contains("2"))
    precondition(PanelView(model: model, state: PanelState()).order == [.fullscreen(1), .fullscreen(2), .workspace("1")])
    precondition(PanelState.leavesPanel(.switchTo(.fullscreen(1))))
    precondition(WorkspacesPage.order(model: model, state: state).contains(.fullscreen(2)))
    model.selectedTarget = .fullscreen(2)
    precondition(model.selection == nil && model.selectedFullscreen == spaces[1])
    model.selection = "1"
    precondition(model.selectedFullscreen == nil && model.selectedTarget == .workspace("1"))
    precondition(LayoutsPage(model: model).saveBlocker != nil)
    let context = model.healthContext()
    let report = HealthModel.diagnosticReport(version: "1", build: "2", macOS: "14", architecture: "arm64",
                                              context: context, connection: .online, settings: WindowModeSettings(),
                                              displays: screens, checks: model.health.checks(context))
    precondition(report.contains("Fullscreen spaces: on | mouse: off | active: 2"))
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
    func step(_ time: Double, _ include: Bool, _ entries: [Workspace]) -> SwitchTarget? {
        cycle.mouseTarget(.next, location: CGPoint(x: 150, y: 50), frames: screens, spaces: entries,
                          now: time, includeFullscreen: include)
    }
    precondition(step(0, false, mixed + Array(model.entries.dropFirst())) == nil)
    precondition(step(1, true, model.entries) == .fullscreen(1))
    precondition(step(1.1, true, model.entries) == .fullscreen(2))
    model.spaces = mixed
    precondition(step(2, true, model.entries) == .workspace("1"))
    precondition(step(2.1, true, model.entries) == .fullscreen(1))
    model.selectedTarget = .fullscreen(2)
    model.mouseIncludeFullscreenSpaces = true
    model.mouseSideButtons = .off
    precondition(!model.mouseIncludesFullscreen && model.fullscreenMouseLock != nil)
    model.mouseSideButtons = .workspaces
    precondition(model.mouseIncludesFullscreen && model.fullscreenMouseLock == nil)
    model.showFullscreenSpaces = false
    precondition(model.selectedTarget == nil && !model.mouseIncludesFullscreen)
    model.spaces = try Workspace.parse(workspaces: rows, windows: apps)
    precondition(model.entries == mixed)
    model.showFullscreenSpaces = true
    model.engine = .companion
    precondition(model.entries == mixed)
}
