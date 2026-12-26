import AppKit

@MainActor
func testCleanInstall() async throws {
    let files = FileManager.default
    let suite = testSuite("CleanInstall")
    let home = files.temporaryDirectory.appendingPathComponent(suite)
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? files.removeItem(at: home)
    }

    precondition(!EngineMode.seedFreshWindowMode(defaults, hasUserConfig: true))
    precondition(WindowModeSettings.load(defaults).defaultMode == .automatic)
    for key in [EngineMode.preference, EngineMode.onboardedKey, WindowModeSettings.key] {
        defaults.set(false, forKey: key)
        precondition(!EngineMode.seedFreshWindowMode(defaults, hasUserConfig: false))
        defaults.removeObject(forKey: key)
    }
    precondition(EngineMode.seedFreshWindowMode(defaults, hasUserConfig: false))
    precondition(WindowModeSettings.load(defaults).defaultMode == .native)
    defaults.removeObject(forKey: WindowModeSettings.key)

    let template = URL(fileURLWithPath: "WorkspaceMenu/default-config.toml")
    let document = try TOMLDocument(String(contentsOf: template, encoding: .utf8))
    let expected = WorkspaceConfig(document)
    precondition(document.value(["config-version"])?.integer == 2)
    precondition(document.value(["after-startup-command"]) == nil)
    precondition(expected.innerGap == 8 && expected.outerGap == 8)
    precondition(expected.workspaces == (1...9).map(String.init))
    let bindings = expected.bindings
    let hintsForSetup = WorkspaceKeys(app: [:], bindings: bindings)
    precondition(hintsForSetup.go["1"] == "⌥1" && hintsForSetup.go["2"] == "⌥2")
    precondition(hintsForSetup.move["2"] == "⌥⇧2")
    for n in 1...9 {
        precondition(bindings["alt-\(n)"] == ["workspace \(n)"])
        precondition(bindings["alt-shift-\(n)"] == ["move-node-to-workspace --focus-follows-window \(n)"])
        precondition(ShortcutsPage.configKeys(verb: "move-node-to-workspace", workspace: "\(n)", in: bindings)
                     == ["alt-shift-\(n)"])
    }
    precondition(bindings["alt-f"] == ["fullscreen"] && bindings["alt-t"] == ["layout floating tiling"])
    precondition(bindings["alt-slash"] == ["layout tiles accordion"])
    precondition(bindings["alt-backslash"] == ["layout horizontal vertical"])
    precondition(document.value(["mode", "service", "binding", "esc"])?.strings == ["reload-config", "mode main"])
    let covered = ConfigActionMap.coveredActionKeys(in: bindings)
    precondition(covered.contains(ModeAction.nextLayout.key) && covered.contains(ModeAction.flipOrientation.key))
    // Previous layout has no default key: not in the starter config, and not seeded by the app.
    precondition(!covered.contains(ModeAction.previousLayout.key) && bindings["alt-shift-slash"] == nil)
    precondition(HotkeyCenter.defaultShortcuts[ModeAction.previousLayout.key] == nil)

    let service = ConfigService()
    service.environment = [:]
    service.home = home
    service.template = template
    service.validate = { _ in nil }
    service.coalesce = 0.01
    service.loadNow()
    precondition(service.state == .missing && service.config.bindings.isEmpty, "Separate engine has its own defaults")
    service.useTemplateFallback = true
    service.load()
    for _ in 0..<200 where service.config != expected {
        try await Task.sleep(for: .milliseconds(5))
    }
    precondition(service.state == .missing && service.config == expected)
    service.loadNow()
    precondition(service.state == .missing && service.config == expected && !files.fileExists(atPath: home.path))
    let model = AppModel(config: service, health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.feedback.surface = { .window }
    model.hotkeys = HotkeyCenter(defaults: defaults)
    precondition(model.fullscreenTip.contains(Shortcut(aerospace: "alt-f")!.display))
    precondition(model.fillableWorkspaceBindings.isEmpty)

    // An outstanding background lookup cannot displace the first write.
    service.load()
    precondition(service.state == .missing && service.config == expected)
    let result: Result<ConfigService.Change, Error> = await withCheckedContinuation { continuation in
        service.change({ $0.innerGap = 13 }) { continuation.resume(returning: $0) }
    }
    let change = try result.get()
    let file = service.newConfigFile
    precondition(change.created && change.written && service.state == .ready(file))
    let saved = try TOMLDocument(String(contentsOf: file, encoding: .utf8))
    precondition(WorkspaceConfig(saved).innerGap == 13 && WorkspaceConfig(saved).bindings == bindings)
    precondition(saved.value(["mode", "service", "binding", "r"])?.strings == ["flatten-workspace-tree", "mode main"])

    try Data("[mode.main.binding]\nalt-a = 'workspace 1'\nalt-2 = 'fullscreen'\n".utf8).write(to: file)
    service.loadNow()
    precondition(service.config.bindings.count == 2 && service.config.bindings["alt-f"] == nil)
    precondition(model.fullscreenTip.contains(Shortcut(aerospace: "alt-2")!.display))
    precondition(!model.fullscreenTip.contains(Shortcut(aerospace: "alt-f")!.display))
    model.hotkeys.reserved = { [Shortcut(aerospace: "alt-3")!] }
    model.hotkeys.set("workspace.go.4", Shortcut(aerospace: "alt-b"))
    model.hotkeys.set("panel", Shortcut(aerospace: "alt-5"))
    precondition(model.fillableWorkspaceBindings.map(\.0) == (6...9).map { "workspace.go.\($0)" })
    precondition(model.addWorkspaceBindings() == 4 && model.fillableWorkspaceBindings.isEmpty)
    let undo = Shortcut(aerospace: "ctrl-alt-u")!
    let hints = GuidePage.KeyHints(bindings: service.config.bindings, shortcuts: [ModeAction.undoLayout.key: undo])
    precondition(hints.label("undo", "Undo").contains(undo.display))
    precondition(hints.label("fullscreen", "Maximize").contains(Shortcut(aerospace: "alt-2")!.display))
    precondition(hints.label("focus", "Focus") == "Focus")
    try Data("broken = [".utf8).write(to: file)
    service.loadNow()
    guard case .broken = service.state else { fatalError("Template masked broken file") }
    precondition(!service.editable && service.config.bindings.isEmpty)
    try Data().write(to: home.appendingPathComponent(".aerospace.toml"))
    let duplicate = ConfigService.read(cli: nil, environment: [:], home: home, fallbackTemplate: template)
    guard case .duplicate = duplicate.state else { fatalError("Template masked duplicate files") }
    precondition(duplicate.config.bindings.isEmpty)

    var setupOpens = 0
    model.perform = { action in
        if case .showWindow(.workspaces(display: nil), _, _) = action { setupOpens += 1 }
    }
    model.setOnboarded(true)
    model.openSetup()
    model.openSetup()
    precondition(!model.onboarded && setupOpens == 2, "The guide is reachable even while the checklist is already shown")
    var trial = SetupSwitch()
    precondition(!trial.observe(nil) && !trial.observe("1") && !trial.observe(nil))
    precondition(trial.target(current: "1", available: ["1", "3", "2"]) == "2")
    precondition(trial.target(current: "1", available: ["1", "2", "work"], keys: ["work": "⌥W"]) == "work")
    precondition(trial.target(current: "1", available: ["1", "2"], keys: ["1": "⌥1"]) == "2")
    precondition(trial.observe("2") && trial.target(current: "2", available: ["1", "2"]) == "1")
    var second = SetupSwitch()
    precondition(!second.observe("2") && second.target(current: "2", available: ["1", "2"]) == "1")
    precondition(second.target(current: "2", available: ["2"]) == nil)

    let key = AppModel.mouseSideButtonsKey
    defaults.set(EngineMode.integrated.rawValue, forKey: EngineMode.preference)
    EngineMode.seedMousePreference(defaults)
    precondition(defaults.object(forKey: key) == nil && model.mouseSideButtons == .workspaces)
    defaults.removeObject(forKey: EngineMode.preference)
    defaults.set(false, forKey: EngineMode.onboardedKey)
    EngineMode.seedMousePreference(defaults)
    precondition(defaults.object(forKey: key) == nil)
    defaults.removeObject(forKey: EngineMode.onboardedKey)
    EngineMode.seedMousePreference(defaults)
    precondition(defaults.string(forKey: key) == MouseSideButtonsMode.off.rawValue)
    defaults.set(MouseSideButtonsMode.forwardOnly.rawValue, forKey: key)
    EngineMode.seedMousePreference(defaults)
    precondition(defaults.string(forKey: key) == MouseSideButtonsMode.forwardOnly.rawValue)
    await testMouseRouting()
}

@MainActor
private func testMouseRouting() async {
    let frames = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: -10, y: 100, width: 100, height: 100)]
    let spaces = [(1, "1"), (1, "A"), (2, "2"), (2, "3")].map { screen, name in
        Workspace(screen: screen, name: name, visible: name == "2", focus: name == "2", display: "", apps: ["Safari"])
    }
    var cycle = WorkspaceCycle()
    let mouse = MouseButtonsController()
    // Drive the callback directly without installing a system tap.
    mouse.sync(bindings: .workspaces, canIntercept: true, axTrusted: false)
    mouse.resolveTarget = { action, point in
        cycle.mouseTarget(action, location: point, frames: frames, spaces: spaces, now: 1)
    }
    let event = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
    event.flags = []
    event.setIntegerValueField(.mouseEventButtonNumber, value: MouseSideButtons.forwardButton)
    event.location = CGPoint(x: 30, y: 40)
    precondition(mouse.handle(type: .otherMouseDown, event: event) != nil)
    precondition(mouse.handle(type: .otherMouseUp, event: event) != nil)
    event.location = CGPoint(x: -5, y: -40)
    var selected: [SwitchTarget] = []
    mouse.onSelect = { selected.append($0) }
    precondition(mouse.handle(type: .otherMouseDown, event: event) == nil)
    event.location = .zero
    precondition(mouse.handle(type: .otherMouseUp, event: event) == nil)
    await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    precondition(selected == [.workspace("3")])

    // Custom: the middle button runs a shortcut action anywhere, and its release is swallowed too.
    var shortcuts: [String] = []
    mouse.onShortcut = { shortcuts.append($0) }
    mouse.sync(bindings: MouseButtonBindings(back: .nextWorkspace, middle: .shortcut("panel")),
               canIntercept: true, axTrusted: false)
    let middle = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
    middle.flags = [] // Synthetic events copy the live modifier state.
    middle.setIntegerValueField(.mouseEventButtonNumber, value: MouseSideButtons.middleButton)
    precondition(mouse.handle(type: .otherMouseDown, event: middle) == nil)
    precondition(mouse.handle(type: .otherMouseUp, event: middle) == nil)
    // Forward now keeps its normal click; Back steps forward through the workspaces.
    event.location = CGPoint(x: -5, y: -40)
    precondition(mouse.handle(type: .otherMouseDown, event: event) != nil)
    event.setIntegerValueField(.mouseEventButtonNumber, value: MouseSideButtons.backButton)
    precondition(mouse.handle(type: .otherMouseDown, event: event) == nil)
    await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    precondition(shortcuts == ["panel"] && selected.count == 2)

    // Last used workspace: with none the click goes to the app; otherwise it goes back, wherever the pointer is.
    var history = WorkspaceHistory()
    var wentBack = 0
    mouse.canGoBack = { history.canGoBack }
    mouse.onGoBack = { wentBack += 1 }
    mouse.sync(bindings: MouseButtonBindings(back: .lastWorkspace), canIntercept: true, axTrusted: false)
    func focus(_ name: String?) {
        history.note(["2", "5"].map { Workspace(screen: 1, name: $0, visible: $0 == name, focus: $0 == name, display: "") })
    }
    func press() -> Bool {
        let swallowed = mouse.handle(type: .otherMouseDown, event: event) == nil
        let released = mouse.handle(type: .otherMouseUp, event: event) == nil
        precondition(swallowed == released)
        return swallowed
    }
    precondition(!press())
    focus("2")
    focus("2")
    focus(nil) // A native fullscreen window has the focus
    focus("2")
    precondition(!press())
    focus("5")
    event.location = CGPoint(x: 9999, y: 9999)
    precondition(press())
    focus("2")
    precondition(press())
    event.flags = .maskCommand
    precondition(!press())
    event.flags = []
    mouse.sync(bindings: MouseButtonBindings(back: .lastWorkspace), canIntercept: false, axTrusted: false)
    precondition(!press())
    await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    precondition(wentBack == 2 && selected.count == 2)
    await testStoppedMouseTap(middle)
}

@MainActor
private final class FakeMouseTap: MouseTap {
    let handler: @MainActor (CGEventType, CGEvent) -> Unmanaged<CGEvent>?
    var isEnabled = true, isStopped = false

    init(_ handler: @escaping @MainActor (CGEventType, CGEvent) -> Unmanaged<CGEvent>?) { self.handler = handler }
    func post(_ event: CGEvent) {}

    func enable() { isEnabled = true }
    func stop() { (isEnabled, isStopped) = (false, true) }
}

/// macOS stops the listener after a click that it held up for too long. Once the permission is gone every click does that,
/// and macOS can go on saying that all is well. So the listener waits until an app has let us in.
@MainActor
private func testStoppedMouseTap(_ middle: CGEvent) async {
    var taps: [FakeMouseTap] = [], questions: [CheckedContinuation<Bool, Never>] = [], pauses: [CheckedContinuation<Void, Never>] = []
    var lost = 0, shortcuts = 0, trusted = true, follow = true
    let mouse = MouseButtonsController()
    mouse.makeTap = { events, handler in
        let tap = FakeMouseTap(handler)
        if events == .buttons { taps.append(tap) } // The one for movement comes and goes with each press
        return tap
    }
    mouse.confirmAccess = { await withCheckedContinuation { questions.append($0) } }
    mouse.pause = { await withCheckedContinuation { pauses.append($0) } }
    mouse.onShortcut = { _ in shortcuts += 1 }
    func sync() {
        mouse.sync(bindings: MouseButtonBindings(middle: .shortcut("panel")), canIntercept: true, axTrusted: trusted)
    }
    // The app looks at the permission then, and at the listener too.
    mouse.onAccessLost = { lost += 1; if follow { sync() } }
    func settle() async {
        for _ in 1...20 { await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } } }
    }
    func answer(_ isAllowed: Bool) async {
        precondition(questions.count == 1, "\(questions.count) questions")
        questions.removeFirst().resume(returning: isAllowed)
        await settle()
    }
    func click(_ type: CGEventType) -> Bool { taps.last!.handler(type, middle) == nil }

    sync()
    precondition(taps.count == 1 && mouse.isRunning && questions.isEmpty)
    precondition(click(.otherMouseDown) && click(.otherMouseDragged) && click(.otherMouseUp), "A click of ours reaches no app")

    // Stopped while a button is down. If its release is heard after all, it is held back too: no app has seen the press. Whatever else changes meanwhile, nothing turns the listener on.
    for reason in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        precondition(click(.otherMouseDown))
        taps[0].isEnabled = false
        precondition(!click(reason) && click(.otherMouseUp) && !click(.otherMouseUp))
        sync()
        sync()
        await settle()
        precondition(!taps[0].isEnabled && taps.count == 1 && questions.count == 1)
        await answer(true)
        precondition(taps[0].isEnabled && taps.count == 1 && mouse.isRunning && lost == 0 && questions.isEmpty)
        // With that the matter is closed. This runs with every change of the engine.
        sync()
        await settle()
        precondition(taps[0].isEnabled && questions.isEmpty, "Asked although an app has answered")
    }
    // The message about it can come after something else has changed.
    taps[0].isEnabled = false
    sync()
    await settle()
    precondition(!taps[0].isEnabled)
    await answer(true)
    precondition(!click(.tapDisabledByTimeout))
    await settle()
    await answer(true)
    precondition(taps[0].isEnabled && taps.count == 1 && mouse.isRunning)

    // No app lets us in, though macOS says that all is well: no listener, and they are asked again and again.
    taps[0].isEnabled = false
    precondition(!click(.tapDisabledByTimeout))
    await settle()
    for time in 1...3 {
        await answer(false)
        precondition(taps[0].isStopped && taps.count == 1 && !mouse.isRunning && lost == time && questions.isEmpty && pauses.count == 1)
        pauses.removeFirst().resume()
        await settle()
    }
    await answer(true)
    precondition(taps.count == 2 && mouse.isRunning && lost == 3)

    // The permission is gone: nobody is asked any more.
    trusted = false
    precondition(!click(.tapDisabledByTimeout))
    await settle()
    await answer(false)
    precondition(taps[1].isStopped && !mouse.isRunning && lost == 4)
    pauses.removeFirst().resume()
    await settle()
    precondition(questions.isEmpty, "Asked without the permission")
    // Back, an app has to say so first. It goes once more just then, so what that app says afterwards doesn't count.
    trusted = true
    sync()
    await settle()
    let late = questions.removeFirst()
    trusted = false
    sync()
    trusted = true
    sync()
    await settle()
    late.resume(returning: true)
    await settle()
    precondition(taps.count == 2 && !mouse.isRunning, "An old answer")
    await answer(true)
    precondition(taps.count == 3 && mouse.isRunning)

    // Turned off while an app is asked.
    precondition(!click(.tapDisabledByTimeout))
    await settle()
    follow = false
    mouse.stop()
    await answer(true)
    precondition(taps.count == 3 && taps[2].isStopped && !mouse.isRunning)
    precondition(shortcuts == 3)
}
