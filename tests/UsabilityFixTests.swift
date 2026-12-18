import AppKit

// Regression tests for the UI 2.0 usability fixes: first-choice display attribution, the health issues,
// drop-to-pin choices, title-only app rules, config bindings on the Shortcuts page and shared wording.

private func checkUsability(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/UsabilityFixTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testUsabilityFixes() async throws {
    let english = !(Locale.preferredLanguages.first?.hasPrefix("zh") ?? false)
    testFirstChoice()
    try await testUnpluggedAttribution(english: english)
    testDropDecision()
    try testTitleOnlyRules()
    testShortcutBindings(english: english)
    testWording(english: english)
}

// MARK: - First choice

private func testFirstChoice() {
    let connected: Set<String> = ["main", "Built-in Retina Display"]
    func first(_ patterns: [String]) -> String? {
        AppModel.firstChoice(patterns) { connected.contains($0) }
    }
    checkUsability(first(["EV3895", "LG ULTRAFINE (2)", "main"]) == "EV3895",
                   "A workspace pinned to several unplugged displays belongs only to the first")
    checkUsability(first(["main", "EV3895"]) == nil, "A workspace on its first choice is not attributed to an unplugged one")
    checkUsability(first([]) == nil, "No pins, no first choice")
    checkUsability(first(["secondary", "EV3895"]) == "EV3895", "An unusable keyword is skipped, as AeroSpace skips it")
    checkUsability(first(["secondary", "main"]) == nil, "A keyword that cannot match falls through to a connected entry")
}

@MainActor
private func testUnpluggedAttribution(english: Bool) async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("Usability \(UUID().uuidString)")
    try files.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: home) }
    let folder = home.appendingPathComponent(".config/aerospace")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("""
        [workspace-to-monitor-force-assignment]
        1 = ['EV3895', 'LG ULTRAFINE', 'main']
        2 = ['EV3895', 'LG ULTRAFINE', 'main']
        3 = ['EV3895', 'LG ULTRAFINE', 'main']
        4 = ['LG ULTRAFINE']
        5 = ['main']

        """.utf8).write(to: folder.appendingPathComponent("aerospace.toml"))
    let suite = "UsabilityFixTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let config = ConfigService()
    config.environment = [:]
    config.home = home
    config.validate = { _ in nil }
    config.loadNow()
    let model = AppModel(config: config, health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.screens = {
        [ScreenSnapshot(number: 1, index: 0, name: "Built-in Retina Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                        builtIn: true)]
    }
    model.spaces = [Workspace(screen: 1, name: "1", visible: true, focus: true, display: "Built-in Retina Display"),
                    Workspace(screen: 1, name: "2", visible: false, focus: false, display: "Built-in Retina Display")]

    let displays = model.displays
    guard let ev = displays.first(where: { $0.name == "EV3895" }), let lg = displays.first(where: { $0.name == "LG ULTRAFINE" })
    else { return checkUsability(false, "Both unplugged displays are listed: \(displays.map(\.name))") }
    checkUsability(model.kept(for: ev) == ["1", "2", "3"], "EV3895 keeps the workspaces that prefer it: \(model.kept(for: ev))")
    checkUsability(model.kept(for: lg) == ["4"], "LG keeps only the workspace that prefers it first: \(model.kept(for: lg))")
    checkUsability(SidebarView.pinCount(model, ev) == 3 && SidebarView.pinCount(model, lg) == 1,
                   "The sidebar counts the same workspaces as the cards")
    checkUsability(model.isFallback("1") && model.isFallback("3") && !model.isFallback("5"),
                   "Workspaces away from their first choice are fallbacks")

    let note = model.unpluggedNote(for: ev)
    if english {
        checkUsability(note == "Workspaces 1, 2 prefer EV3895, then LG ULTRAFINE, then Main display; now on Built-in Retina Display. "
                       + "Workspace 3 prefers EV3895, then LG ULTRAFINE, then Main display; for now it opens on Built-in Retina Display.",
                       "One sentence per order and place: \(note)")
        checkUsability(!note.contains("not connected"), "The sentence uses the bare display name")
    } else {
        checkUsability(note.hasPrefix("工作区 1、2 首选 EV3895，其次 LG ULTRAFINE、主显示器；现在在 Built-in Retina Display 上。"),
                       "Chinese order sentence: \(note)")
        checkUsability(!note.contains("未连接"), "The sentence uses the bare display name")
    }
    checkUsability(model.fallbackTooltip("1").contains("EV3895") && model.fallbackTooltip("1").contains("Built-in Retina Display"),
                   "The fallback tooltip gives the order and where it is now")
}

// MARK: - Drops

private func testDropDecision() {
    let connected: (String) -> Bool = { $0 != "LG" }
    checkUsability(AppModel.pinDecision(current: ["DELL"], target: ["main"], connected: connected) == .apply(["main"]),
                   "A menu pick still replaces a single connected pin at once")
    checkUsability(AppModel.pinDecision(current: ["DELL"], target: ["main"], connected: connected, dropped: true)
                   == .ask([.replace, .addFallback], defaultIndex: 0), "A drop asks Replace / Add as a fallback")
    checkUsability(AppModel.pinDecision(current: [], target: ["main"], connected: connected, dropped: true) == .apply(["main"]),
                   "Dropping an unpinned workspace applies at once")
    checkUsability(AppModel.pinDecision(current: ["DELL"], target: ["DELL"], connected: connected, dropped: true) == .already,
                   "Dropping on the same display changes nothing")
    checkUsability(AppModel.pinResult(.replace, current: ["DELL"], target: ["main"]) == ["main"]
                   && AppModel.pinResult(.addFallback, current: ["DELL"], target: ["main"]) == ["DELL", "main"], "Drop results")
    checkUsability(L.pinTitle(.replace, target: "main") == tr("Replace", "替换"), "Replace uses the spec's word")
}

// MARK: - App rules

private func testTitleOnlyRules() throws {
    let rule = WindowRule.make(.float, appId: nil, title: "Picture")
    checkUsability(rule.appId == nil && !rule.entries.contains { $0.key == ["if", "app-id"] }
                   && rule.entries.contains { $0.key == ["if", "window-title-regex-substring"] },
                   "A rule for any app writes no if.app-id")
    var document = try TOMLDocument("# mine\n")
    let old = WorkspaceConfig(document)
    var new = old
    new.rules = [rule]
    try WorkspaceConfig.apply(from: old, to: new, in: &document)
    let text = document.text
    checkUsability(!text.contains("app-id") && text.contains("window-title-regex-substring = 'Picture'"),
                   "Title-only rule in the file:\n\(text)")
    let parsed = try WorkspaceConfig(TOMLDocument(text))
    checkUsability(parsed.rules.count == 1 && parsed.rules[0].editable && parsed.rules[0].appId == nil
                   && parsed.rules[0].title == "Picture", "A title-only rule reads back as editable")

    var form = RuleForm()
    form.anyApp = true
    checkUsability(form.rule == nil, "Any app needs a title")
    form.title = "  Picture-in-Picture "
    checkUsability(form.rule?.appId == nil && form.rule?.title == "Picture-in-Picture", "Any app with a title makes a rule")
    checkUsability(RuleForm(editing: parsed.rules[0]).anyApp, "Editing a title-only rule opens with Any app")
    checkUsability(AppModel.matchingWindows("1\tPicture in Picture\n2\tpicture-in-picture\n3\tMain\n", title: "picture") == ["1", "2"],
                   "The hint's example matches both spellings, ignoring case")
}

// MARK: - Shortcuts

private func testShortcutBindings(english: Bool) {
    let bindings = ["alt-3": ["workspace 3"], "alt-shift-3": ["move-node-to-workspace 3"],
                    "alt-4": ["workspace 4", "layout tiles"], "alt-w": ["workspace 'my desk'"]]
    checkUsability(ShortcutsPage.configKeys(verb: "workspace", workspace: "3", in: bindings) == ["alt-3"],
                   "The config's go-to binding belongs to its workspace row")
    checkUsability(ShortcutsPage.configKeys(verb: "move-node-to-workspace", workspace: "3", in: bindings) == ["alt-shift-3"],
                   "The config's move binding belongs to its row")
    checkUsability(ShortcutsPage.configKeys(verb: "workspace", workspace: "4", in: bindings).isEmpty,
                   "A binding that does more than switching is not shown as the row's shortcut")
    checkUsability(ShortcutsPage.configKeys(verb: "workspace", workspace: "my desk", in: bindings) == ["alt-w"],
                   "Quoted workspace names match")
    guard let altThree = Shortcut(aerospace: "alt-3") else { return checkUsability(false, "Parse alt-3") }
    let message = KeyRecorder.reservedMessage(altThree, bindings: bindings)
    checkUsability(message.contains(altThree.display) && message.contains("workspace 3"),
                   "A refused key names what the config uses it for: \(message)")
    checkUsability(KeyRecorder.reservedMessage(altThree, bindings: [:]) == KeyRecorder.usedByConfig,
                   "Without a matching binding, the general sentence")
}

// MARK: - Wording

private func testWording(english: Bool) {
    checkUsability(L.nameList(["1", "2", "3", "4", "5", "web"]) == tr("1–5, web", "1–5、web"), "Runs of numbers are joined")
    checkUsability(L.nameList(["1", "2", "7"]) == tr("1, 2, 7", "1、2、7"), "Two in a row stay separate")
    checkUsability(L.notConnected("LG ULTRAFINE (2)") == tr("LG ULTRAFINE (2) · not connected", "LG ULTRAFINE (2) · 未连接"),
                   "No two bracket pairs in a row")
    checkUsability(L.notConnected("EV3895") == tr("EV3895 (not connected)", "EV3895（未连接）"), "Plain names keep the brackets")
    checkUsability(L.zhName("DELL U2723QE") == "DELL U2723QE " && L.zhName("主显示器") == "主显示器",
                   "A space between a Latin name and the next Chinese character")
    if !english {
        checkUsability(L.orderSentence("3", names: ["LG ULTRAFINE", "DELL U2723QE"]) == "工作区 3 依次在 LG ULTRAFINE、DELL U2723QE 上打开。",
                       "Order sentence spacing")
        checkUsability(L.showing("1") == "正在显示 1", "The Panel header reads 正在显示")
    }
    checkUsability(L.mediumName("chat-room") == "chat-room" && L.mediumName(String(repeating: "a", count: 20)).count == 16,
                   "Non-compact pills show up to 16 characters")
    checkUsability(StatusBarView.issues(2) == L.needsAttentionCount(2) && L.needsAttentionCount(2).contains("2"),
                   "The status bar and the sidebar share one wording")
    checkUsability(Page.behaviour.symbol != Page.workspaces(display: nil).symbol, "All displays and Window behaviour differ")
    checkUsability(BehaviourPage.shapeSummary("tiles") != WindowMode.automatic.summary,
                   "The shape description doesn't repeat the mode summary")
    checkUsability(GeneralPage.caption(.companion).contains(tr("Not available", "不可用")), "Companion says what it turns off")
}
