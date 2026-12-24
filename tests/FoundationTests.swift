import AppKit

// Tests for the UI 2.0 foundation: vocabulary, the pin rule [R3], rule helpers, the app model's edits and
// the feedback channel.

private func checkFoundation(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/FoundationTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testFoundation() async throws {
    testVocabulary()
    testPinRule()
    testRuleHelpers()
    testFeedbackRouting()
    try await testModelEdits()
}

@MainActor
private func testVocabulary() {
    checkFoundation(L.shortName("12345678") == "12345678", "Keep names of 8 characters")
    checkFoundation(L.shortName("123456789") == "1234567…", "Cut longer names to 7 characters and an ellipsis")
    checkFoundation(L.shortName("工作区一二三四五六") == "工作区一二三四…", "Count characters, not bytes")
    let english = !interfaceIsChinese
    // The live status names what each visible workspace does, so "running" never reads as "tiling".
    let manual = L.liveStatus([("1", .native)], stageManagerOff: false)
    checkFoundation(manual == tr("Workspace 1 · Manual", "工作区 1 · 手动摆放"), "Live status says the visible workspace is Manual: \(manual)")
    let mixed = L.liveStatus([("1", .native), ("11", .automatic)], stageManagerOff: true)
    checkFoundation(mixed == tr("Workspace 1 · Manual, 11 · Auto-tile · Stage Manager off", "工作区 1 · 手动摆放，11 · 自动平铺 · 台前调度已关闭"),
                    "Live status lists every visible workspace and the Stage Manager change: \(mixed)")
    if english {
        checkFoundation(L.orderSentence("chat", names: ["LG ULTRAFINE", "DELL U2723QE", "Main display"])
                        == "Workspace chat opens on LG ULTRAFINE, then DELL U2723QE, then Main display.",
                        "The order sentence")
        checkFoundation(L.orderSentence("6", names: []) == "Workspace 6 can open on any display.", "No pins")
        checkFoundation(L.defaultChanged(.onDemand, following: 8, own: 3)
                        == "Default is now Arrange by layout · affects 8 workspaces · 3 keep their own setting",
                        "Default change counts")
        checkFoundation(L.ruleAdded(L.ruleSummary(app: "Safari", title: "Picture in Picture", action: .float), applied: 1)
                        == "Added: When Safari opens, title contains “Picture in Picture” → float · applied to 1 open window",
                        "Rule added message")
        checkFoundation(L.ruleSentence(app: "Steam", title: nil, action: .float) == "When Steam opens → float (never arranged)",
                        "Rule row sentence")
        checkFoundation(L.followLine(stored: .automatic, default: .automatic) == "Set for this workspace",
                        "A stored value equal to the default is still its own setting")
        checkFoundation(L.followLine(stored: nil, default: .automatic) == "Follows the default (Auto-tile)", "Follow line")
        checkFoundation(L.windowStateLine(FocusedWindowInfo(state: .floating, app: "Safari"), mode: .automatic)
                        == "Safari · this window floats", "Window state line")
        checkFoundation(L.windowStateLine(FocusedWindowInfo(state: .tiled, app: "Safari"), mode: .native)
                        == "Manual workspaces don't arrange any window.", "Manual reason wins")
        checkFoundation(L.windowStateLine(FocusedWindowInfo.none, mode: .automatic) == "No window is focused", "No window reason")
        checkFoundation(L.pinDetail(.addFallback, target: "DELL", current: ["LG"]) == "Keep LG first, then DELL", "Fallback detail")
        checkFoundation(L.pinDetail(.only, target: "DELL", current: ["LG", "DELL"]) == "LG will no longer be used", "Only detail")
        checkFoundation(L.stageManagerSuffix(before: false, after: true) == " · Stage Manager turned off"
                        && L.stageManagerSuffix(before: true, after: false) == " · Stage Manager restored"
                        && L.stageManagerSuffix(before: true, after: true).isEmpty, "Stage Manager suffixes")
    } else {
        checkFoundation(L.orderSentence("chat", names: ["LG ULTRAFINE", "DELL U2723QE", "主显示器"])
                        == "工作区 chat 依次在 LG ULTRAFINE、DELL U2723QE、主显示器上打开。", "The order sentence (zh)")
        checkFoundation(L.defaultChanged(.onDemand, following: 8, own: 3) == "默认已改为按布局排列 · 影响 8 个工作区 · 3 个保留单独设置",
                        "Default change counts (zh)")
        checkFoundation(L.followLine(stored: .automatic, default: .automatic) == "本工作区单独设置", "Follow line (zh)")
    }
    checkFoundation(AppAction.windowMode(.nextLayout, workspace: nil).modeKey == "next", "modeKey for bindable actions")
    checkFoundation(AppAction.windowMode(.applyLayout("grid"), workspace: nil).modeKey == nil, "No modeKey for a named layout")
    checkFoundation(AppAction.reload.modeKey == nil, "No modeKey for other actions")

    let suite = "FoundationTests.hints.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    for _ in 0..<3 { L.hintShown(0, defaults) }
    checkFoundation(L.nextHint(defaults)?.index == 1, "A hint retires after 3 showings")
    for index in 1...2 { for _ in 0..<3 { L.hintShown(index, defaults) } }
    checkFoundation(L.nextHint(defaults) == nil, "All hints retire")
}

private func testPinRule() {
    let connected: (String) -> Bool = { ["DELL", "main", "Built-in"].contains($0) }
    func decide(_ current: [String], _ target: [String]) -> AppModel.PinDecision {
        AppModel.pinDecision(current: current, target: target, connected: connected)
    }
    checkFoundation(decide([], ["DELL"]) == .apply(["DELL"]), "An empty pin applies at once")
    checkFoundation(decide(["main"], ["DELL"]) == .apply(["DELL"]), "A single connected pin moves at once")
    checkFoundation(decide(["DELL"], ["DELL"]) == .already, "The same pin says so")
    checkFoundation(decide(["LG"], ["DELL"]) == .ask([.addFallback, .makeFirst, .only], defaultIndex: 0),
                    "A single unplugged pin asks, defaulting to a fallback")
    checkFoundation(decide(["DELL", "LG"], ["main"]) == .ask([.addFallback, .makeFirst, .only], defaultIndex: 1),
                    "Two entries ask, defaulting to first choice")
    checkFoundation(decide(["DELL", "LG"], ["LG"]) == .ask([.makeFirst, .only], defaultIndex: 0),
                    "No fallback offered for a pin that is already there")
    checkFoundation(decide(["LG", "DELL"], ["DELL"]) == .ask([.makeFirst, .only], defaultIndex: 0),
                    "An existing fallback can become first")
    checkFoundation(decide(["DELL", "LG"], ["DELL"]) == .ask([.only], defaultIndex: 0), "Only offer what changes something")
    checkFoundation(decide([], []) == .nothing, "Any display with no pin does nothing")
    checkFoundation(decide(["DELL"], []) == .apply([]), "Any display drops a single connected pin")
    checkFoundation(decide(["LG"], []) == .ask([.removeAll], defaultIndex: 0), "Any display asks before dropping an unplugged pin")
    checkFoundation(decide(["DELL", "main"], []) == .ask([.removeAll], defaultIndex: 0), "Any display asks for two entries")

    let current = ["LG", "main"]
    checkFoundation(AppModel.pinResult(.addFallback, current: current, target: ["DELL"]) == ["LG", "main", "DELL"], "Fallback order")
    checkFoundation(AppModel.pinResult(.makeFirst, current: current, target: ["main"]) == ["main", "LG"], "First choice order")
    checkFoundation(AppModel.pinResult(.only, current: current, target: ["DELL"]) == ["DELL"], "Only")
    checkFoundation(AppModel.pinResult(.removeAll, current: current, target: []) == [], "Remove all")
}

private func testRuleHelpers() {
    let output = "12\tPicture in Picture\n13\tSafari — Start\n\n14\tpicture IN picture extra\nbad\tline\n15\n"
    checkFoundation(AppModel.matchingWindows(output, title: "Picture in Picture") == ["12", "14"],
                    "Match titles ignoring case")
    checkFoundation(AppModel.matchingWindows(output, title: nil) == ["12", "13", "14", "15"], "No title matches every window")
    checkFoundation(AppModel.ruleCommand(.float, window: "12") == ["layout", "floating", "--window-id", "12"], "Float command")
    checkFoundation(AppModel.ruleCommand(.workspace("3"), window: "12") == ["move-node-to-workspace", "--window-id", "12", "3"],
                    "Workspace command")
    let titles = AppModel.windowTitles("A\n\nB\nA\n  \n" + (1...30).map { "T\($0)" }.joined(separator: "\n"))
    checkFoundation(titles.prefix(2) == ["A", "B"] && titles.count == 20 && !titles.contains(""), "Titles: unique, non-empty, at most 20")
}

@MainActor
private func testFeedbackRouting() {
    let center = FeedbackCenter()
    var huds: [(String, Bool)] = []
    center.hud = { text, _, failed in huds.append((text, failed)) }
    var surface = FeedbackCenter.Surface.none
    var hudOn = false
    center.surface = { surface }
    center.hudEnabled = { hudOn }

    center.post("quiet", undo: {})
    checkFoundation(huds.isEmpty && center.current == nil, "No surface and no heads-up: nothing shows")
    center.post("broken", kind: .error)
    checkFoundation(huds.count == 1 && huds[0] == ("broken", true), "Errors always reach the Hud")
    hudOn = true
    center.post("shown", undo: {})
    checkFoundation(huds.count == 2 && center.current == nil && !center.canUndo, "The Hud drops Undo")

    surface = .panel
    var undone = 0
    center.post("changed", kind: .success, undo: { undone += 1 })
    checkFoundation(center.current?.text == "changed" && center.current?.duration == 8 && center.canUndo, "Undo stays 8 s")
    checkFoundation(center.performUndo() && undone == 1 && center.current?.text == L.undone && !center.canUndo,
                    "Undo runs once and reports it")
    checkFoundation(!center.performUndo() && undone == 1, "Nothing more to undo")

    center.post("rule", undo: { undone += 1 }, undoMessage: L.ruleRemovedNote)
    center.performUndo()
    checkFoundation(center.current?.text == L.ruleRemovedNote, "A custom undo message replaces Undone")

    var followed = 0
    center.post("follow", followUps: [("a", { followed += 1 }), ("b", {}), ("c", {})])
    checkFoundation(center.current?.followUps.count == 2 && center.current?.duration == 10, "At most two follow-ups, 10 s")
    center.performFollowUp(0)
    checkFoundation(followed == 1 && center.current == nil, "A follow-up runs and clears the message")
    center.post("plain")
    checkFoundation(center.current?.duration == 6, "Plain messages stay 6 s")
    center.hovering = true
    center.hovering = false
    checkFoundation(center.current?.text == "plain", "Hovering keeps the message")
    center.clear()
    checkFoundation(center.current == nil, "Clear")
}

@MainActor
private func testModelEdits() async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("Foundation \(UUID().uuidString)")
    try files.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: home) }
    let template = home.appendingPathComponent("default-config.toml")
    try Data("# defaults\n".utf8).write(to: template)
    let suite = "FoundationTests.model.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let config = ConfigService()
    config.environment = [:]
    config.home = home
    config.template = template
    config.coalesce = 0.01
    config.validate = { _ in nil }
    config.loadNow()
    let feedback = FeedbackCenter()
    feedback.surface = { .window }
    let model = AppModel(config: config, health: HealthModel(), feedback: feedback, defaults: defaults)
    model.screens = {
        [ScreenSnapshot(number: 2, index: 1, name: "DELL U2723QE", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), builtIn: false),
         ScreenSnapshot(number: 1, index: 0, name: "Built-in Retina Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), builtIn: true)]
    }
    var commands: [[String]] = []
    model.runCommand = { args, done in
        commands.append(args)
        if args.first == "list-windows" {
            done(Data(args.last == "%{window-title}" ? "PiP\nMain\nPiP\n".utf8 : "7\tPicture in Picture\n8\tMain\n".utf8))
        } else {
            done(Data())
        }
    }

    // Preferences persist and default sensibly.
    checkFoundation(!model.showEmpty && !model.currentOnly && model.onboarded, "Preference defaults")
    model.setShowEmpty(true)
    model.setCurrentOnly(true)
    checkFoundation(defaults.bool(forKey: AppModel.showEmptyKey) && defaults.bool(forKey: AppModel.currentOnlyKey),
                    "Preferences are stored")
    checkFoundation(model.stripIcons == 2, "Two app icons per workspace by default")
    model.setStripIcons(9)
    checkFoundation(model.stripIcons == 3 && defaults.integer(forKey: AppModel.stripIconsKey) == 3,
                    "The icon count is clamped to 3 and stored")
    model.setStripIcons(0)
    checkFoundation(defaults.object(forKey: AppModel.stripIconsKey) as? Int == 0, "Icons off is stored as 0")
    checkFoundation(model.stripSelects == .display, "A click on the strip selects its display's workspace by default")
    // The removed menu bar preferences are ignored, not migrated.
    let oldSuite = "FoundationTests.old.\(UUID().uuidString)"
    let old = UserDefaults(suiteName: oldSuite)!
    defer { old.removePersistentDomain(forName: oldSuite) }
    for (key, value) in [("density", "current" as Any), ("width", 640), ("workspaceMenu.strip.showModeTag", false),
                         ("workspaceMenu.strip.numberClick", "openPanel")] { old.set(value, forKey: key) }
    let oldModel = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: old)
    checkFoundation(!oldModel.currentOnly && !oldModel.showEmpty, "Old density, width, tag and click preferences are ignored")

    // Displays in physical order; a pin to an unplugged display adds a not-connected entry.
    var displays = model.displays
    checkFoundation(displays.map(\.id) == ["cg:1", "cg:2"] && displays[0].builtIn && displays[0].main && displays[0].screen == 1
                    && displays[1].screen == 2 && displays.allSatisfy(\.connected), "Connected displays in physical order")

    func settle() async {
        for _ in 0..<100 where config.saving || config.config != config.config {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    // The first pin creates the config and applies at once.
    model.requestPin("chat", MonitorChoice(patterns: ["LG ULTRAFINE"], title: "LG ULTRAFINE", detail: ""))
    checkFoundation(model.pinRequest == nil && model.pinnedPatterns("chat") == ["LG ULTRAFINE"], "An empty pin applies at once")
    checkFoundation(feedback.current?.text.contains(".config/aerospace/aerospace.toml") == true, "Say the config was created")
    await settle()
    displays = model.displays
    checkFoundation(displays.count == 3 && displays[2].id == "name:LG ULTRAFINE" && !displays[2].connected,
                    "A pinned, unplugged display is listed after the connected ones")
    checkFoundation(model.orderSentence("chat").contains("LG ULTRAFINE"), "Order sentence names the display")

    // Dragging onto DELL while LG is unplugged asks, with the fallback as default.
    let dell = displays[1].choice
    model.requestPin("chat", dell, origin: .panel)
    guard let request = model.pinRequest else { return checkFoundation(false, "Ask before replacing an unplugged pin") }
    checkFoundation(request.options == [.addFallback, .makeFirst, .only] && request.defaultIndex == 0 && request.origin == .panel,
                    "Fallback is the default")
    let choice = model.choice(for: request)
    checkFoundation(choice.options.count == 3 && choice.options[2].role == .destructive, "Only is destructive")
    model.cancelPin(from: .window)
    checkFoundation(model.pinRequest != nil, "Closing another surface keeps the request")
    choice.options[0].action()
    checkFoundation(model.pinRequest == nil && model.pinnedPatterns("chat") == ["LG ULTRAFINE", dell.patterns[0]],
                    "Add as a fallback keeps LG first")
    await settle()
    feedback.performUndo()
    checkFoundation(model.pinnedPatterns("chat") == ["LG ULTRAFINE"], "Undo restores the previous order")
    await settle()

    // Cancelling writes nothing.
    model.requestPin("chat", dell)
    model.resolvePin(nil)
    checkFoundation(model.pinRequest == nil && model.pinnedPatterns("chat") == ["LG ULTRAFINE"], "Cancel writes nothing")

    // A workspace dropped on a display in the Panel: that display first, the others stay as fallbacks. It asks
    // only when a current entry is not connected.
    model.requestPanelPin("chat", displays[1])
    guard let panelRequest = model.pinRequest else { return checkFoundation(false, "Ask when a pin is unplugged") }
    checkFoundation(panelRequest.options == [.makeFirst, .only] && panelRequest.defaultIndex == 0
                    && panelRequest.origin == .panel, "The Panel asks with Make first as the default")
    model.resolvePin(.makeFirst)
    checkFoundation(model.pinnedPatterns("chat") == [displays[1].pattern, "LG ULTRAFINE"], "Make first keeps LG as a fallback")
    await settle()
    feedback.performUndo()
    await settle()
    model.requestPanelPin("web", displays[0])
    checkFoundation(model.pinRequest == nil && model.pinnedPatterns("web") == [displays[0].pattern],
                    "A first Panel drop applies at once")
    await settle()
    model.requestPanelPin("web", displays[1])
    checkFoundation(model.pinRequest == nil && model.pinnedPatterns("web") == [displays[1].pattern, displays[0].pattern],
                    "With every display connected the drop applies at once, the old display as a fallback")
    await settle()
    model.requestPanelPin("web", displays[1])
    checkFoundation(feedback.current?.text == L.alreadyKeptThere, "Dropping on the first display changes nothing")

    // The same through the Panel's drop routing, as the overview runs it: a workspace dropped on the display
    // box or on any chip of that display writes the pin; a window dropped on a chip moves to that workspace.
    let panelState = PanelState()
    var panelActions: [AppAction] = []
    panelState.perform = { panelActions.append($0) }
    PanelDrop.perform(PanelDrag(text: "web"), onChip: "chat", display: displays[0], model: model, state: panelState)
    checkFoundation(model.pinRequest == nil && model.pinnedPatterns("web") == [displays[0].pattern, displays[1].pattern],
                    "A workspace dropped on another display's chip keeps it on that display")
    await settle()
    PanelDrop.perform(PanelDrag(text: "web"), onChip: nil, display: displays[1], model: model, state: panelState)
    checkFoundation(model.pinnedPatterns("web") == [displays[1].pattern, displays[0].pattern],
                    "A workspace dropped on the display box keeps it on that display")
    await settle()
    PanelDrop.perform(PanelDrag(text: "web"), onChip: "web", display: displays[0], model: model, state: panelState)
    checkFoundation(model.pinnedPatterns("web") == [displays[1].pattern, displays[0].pattern],
                    "A workspace dropped on its own chip changes nothing")
    PanelDrop.perform(PanelDrag(text: PanelDrag.window(42).text), onChip: "chat", display: displays[0], model: model,
                      state: panelState)
    if case .moveWindowById(42, to: "chat")? = panelActions.last {} else {
        checkFoundation(false, "A window dropped on a chip moves to that workspace: \(panelActions)")
    }
    checkFoundation(panelActions.count == 1, "Only the window drop runs an action")
    PanelDrop.perform(PanelDrag(text: PanelDrag.window(42).text), onChip: nil, display: displays[0], model: model,
                      state: panelState)
    checkFoundation(panelActions.count == 1, "A window dropped on the box outside a chip does nothing")

    // "Always put it here": an app rule for the window's app.
    let window = Workspace.WindowEntry(id: 9, app: "Safari", pid: 1, bundleId: "com.apple.Safari", title: "Main")
    model.ruleForWindow(window, workspace: "web")
    checkFoundation(config.config.rules.first?.appId == "com.apple.Safari" && config.config.rules.first?.action == .workspace("web"),
                    "A rule moves the app's new windows to the workspace")
    await settle()
    feedback.performUndo()
    await settle()
    checkFoundation(config.config.rules.isEmpty, "Undo removes the window rule")
    model.ruleForWindow(Workspace.WindowEntry(id: 10, app: "Helper", pid: 2), workspace: "web")
    checkFoundation(config.config.rules.isEmpty && feedback.current?.text == L.noBundleForRule("Helper"),
                    "No rule without a bundle id")

    // Rules go first, apply to matching open windows, and Undo removes them.
    model.addRule(.make(.float, appId: "com.apple.Safari", title: "Picture in Picture"), applyNow: true)
    checkFoundation(config.config.rules.first?.title == "Picture in Picture", "New rules go first")
    checkFoundation(commands.contains(["layout", "floating", "--window-id", "7"])
                    && !commands.contains(["layout", "floating", "--window-id", "8"]), "Apply only to matching windows")
    checkFoundation(feedback.current?.text.contains("1") == true && feedback.canUndo, "Report how many windows changed")
    await settle()
    feedback.performUndo()
    checkFoundation(config.config.rules.isEmpty && feedback.current?.text == L.ruleRemovedNote, "Undo removes the rule")
    await settle()
    let titles = await model.openWindowTitles(appId: "com.apple.Safari")
    checkFoundation(titles == ["PiP", "Main"], "Open window titles")

    // Follow-ups after a toggle, and the session's suggestions.
    let info = FocusedWindowInfo(state: .floating, app: "Safari", bundleId: "com.apple.Safari", title: "PiP")
    checkFoundation(model.floatRuleFollowUps(info).count == 2, "Two follow-ups with a title")
    checkFoundation(model.floatRuleFollowUps(FocusedWindowInfo(state: .floating, app: "X", bundleId: "x", title: " ")).count == 1,
                    "No title, no 'Windows like this one'")
    for title in ["a", "b", "c", "d", "b"] {
        model.recordFloated(FocusedWindowInfo(state: .floating, app: "Safari", bundleId: "com.apple.Safari", title: title))
    }
    checkFoundation(model.floatedThisSession.map(\.title) == ["c", "d", "b"], "Keep the last three, newest last")

    // Window behaviour: explicit storage, Use default and their Undo.
    let modes = WindowModeController(defaults: defaults, layoutsFile: home.appendingPathComponent("layouts.json"))
    model.modes = modes
    model.setOverride(.automatic, "9")
    checkFoundation(modes.storedMode("9") == .automatic && !model.followsDefault("9"), "A pick equal to the default is stored")
    checkFoundation(model.overrideCount == 1, "Count workspaces with their own setting")
    model.useDefault("9")
    checkFoundation(modes.storedMode("9") == nil && model.followsDefault("9"), "Use default clears the stored value")
    feedback.performUndo()
    checkFoundation(modes.storedMode("9") == .automatic, "Undo restores the stored value")
    model.setDefaultMode(.onDemand)
    checkFoundation(modes.settings.defaultMode == .onDemand && feedback.canUndo, "Default change")
    feedback.performUndo()
    checkFoundation(modes.settings.defaultMode == .automatic, "Undo the default change")

    // Reset clears behaviour and pins; Undo restores both.
    model.reset("9")
    model.reset("chat")
    checkFoundation(modes.storedMode("9") == nil, "Reset clears the behaviour")
    checkFoundation(model.pinnedPatterns("chat").isEmpty, "Reset clears the pins")
    await settle()
    feedback.performUndo()
    checkFoundation(model.pinnedPatterns("chat") == ["LG ULTRAFINE"], "Undo the reset restores the pins")
    await settle()

    // Health mapping.
    model.connection = .offline
    model.problem = .cliMissing
    guard case .problem(let sentence) = model.healthContext().engine else {
        return checkFoundation(false, "Offline maps to a problem")
    }
    checkFoundation(sentence == L.problemSentence(.cliMissing), "The problem sentence")
    checkFoundation(model.action(for: .resume).map { if case .togglePause = $0 { return true } else { return false } } == true,
                    "Resume maps to togglePause")
}
