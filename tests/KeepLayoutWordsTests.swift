import AppKit

// With Keep layout on, nothing may name the three former behaviours, a default to follow or settings of a
// workspace's own. Texts depend on the system language, so every one is checked against both languages.

private func checkWords(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/KeepLayoutWordsTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

/// Words of the three behaviours and of the default they followed, in English and Chinese.
let formerBehaviourWords = ["Auto-tile", "Arrange by layout", "Manual", "default", "own setting", "prefer",
                            "自动平铺", "按布局排列", "手动摆放", "默认", "自己的设置", "单独设置", "首选"]

func formerBehaviourWord(in text: String) -> String? {
    formerBehaviourWords.first { text.range(of: $0, options: .caseInsensitive) != nil }
}

@MainActor
func testKeepLayoutWords() async {
    let suite = testSuite("KeepLayoutWords")
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    // A 1.3.8 store: Manual, Arrange by layout with Rows, Auto-tile as the default.
    defaults.set(Data(#"{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"native"},"2":{"mode":"on-demand","layout":"rows"}}}"#.utf8),
                 forKey: WindowModeSettings.key)
    defaults.set(true, forKey: UnifiedMode.key)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keepLayoutWords-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let feedback = FeedbackCenter()
    feedback.surface = { .window }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    model.engine = .integrated
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    model.modes = modes
    checkWords(model.unified, "Keep layout is active")

    // The workspace cards of the main window: the layout kept, after a lock, or Free placement.
    checkWords(model.keptLayoutName("7") == LayoutFamily.free.title, "The former Auto-tile default keeps Free tiling")
    checkWords(model.keptLayoutName("1") == nil && model.workspaceCardLine("1") == L.keepLayoutTitle(false),
               "A workspace that doesn't keep its layout says Free placement")
    model.chooseUnifiedLayout("grid", "7")
    checkWords(model.workspaceCardLine("7") == LayoutFamily.grid.title, "A kept Grid: \(model.workspaceCardLine("7"))")

    var texts: [(String, String)] = ["1", "2", "7", "S"].map { ("card \($0)", model.workspaceCardLine($0)) }
    texts += [("not open", L.notRunningCardCaption), ("not connected", L.goBackWhenConnected)]
    texts += ModeAction.bindable.map { ("shortcut \($0.key)", $0.title(unified: true)) }
    // A move-slot key in a workspace that keeps its layout answers without naming Auto-tile.
    let moved = await modes.execute(.moveSlot(.left), workspace: "7")
    texts.append(("move slot", moved.message))

    var context = HealthContext(integrated: true, accessibility: true, engine: .running, config: .missing,
                                configChangedOutside: false, stageManagerWorkspace: nil, mouseSideButtons: .off)
    context.unified = true
    let report = HealthModel.diagnosticReport(version: "2.0", build: "1", macOS: "15.0", architecture: "arm64",
                                              context: context, connection: .online, settings: modes.settings,
                                              displays: [], checks: [])
    texts.append(("report", report))

    for (place, text) in texts {
        checkWords(formerBehaviourWord(in: text) == nil, "\(place) names a former behaviour or a default: \(text)")
    }
    print("PASS: no former behaviour or default named while Keep layout is active")
}
