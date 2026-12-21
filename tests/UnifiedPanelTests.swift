import AppKit

// The unified window mode in the panel and the Inspector (WorkspaceMenu/UI/UnifiedViews.swift): the model's
// Keep layout helpers, the layout list, and the status line. Messages depend on the system language, so
// only settings and lists are asserted, plus the parts of the status line that are not translated.

private func checkPanel(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/UnifiedPanelTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testUnifiedPanel() async {
    testUnifiedLayoutIds()
    await testKeepLayoutModel()
    await testFlagOffModel()
}

@MainActor
private func testUnifiedLayoutIds() {
    let free = WindowModeSettings.freeLayout
    let ids = (1...12).map { "l\($0)" }
    checkPanel(UnifiedLayoutCells.ids(layouts: ids, keep: false, limit: nil) == ids, "Off: every layout, no Free tiling")
    checkPanel(UnifiedLayoutCells.ids(layouts: ids, keep: true, limit: nil) == ids + [free], "On: Free tiling last")
    let capped = UnifiedLayoutCells.ids(layouts: ids, keep: true, limit: 9)
    checkPanel(capped.count == 9 && capped.last == free, "The panel's cap keeps Free tiling")
    checkPanel(UnifiedLayoutCells.ids(layouts: ids, keep: false, limit: 9) == Array(ids.prefix(9)), "Off: the cap is layouts")
    checkPanel(UnifiedLayoutCells.ids(layouts: [], keep: true, limit: 1) == [free], "Even one cell shows Free tiling")
}

@MainActor
private func unifiedModel(flag: Bool, _ body: (AppModel, WindowModeController, FeedbackCenter) async -> Void) async {
    let suite = "UnifiedPanel-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let stored = #"{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"native"},"2":{"mode":"on-demand","layout":"rows"}}}"#
    defaults.set(Data(stored.utf8), forKey: WindowModeSettings.key)
    defaults.set(flag, forKey: UnifiedMode.key)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unifiedPanel-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let feedback = FeedbackCenter()
    feedback.surface = { .window }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    model.engine = .integrated
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    model.modes = modes
    await body(model, modes, feedback)
}

@MainActor
private func testKeepLayoutModel() async {
    await unifiedModel(flag: true) { model, modes, feedback in
        checkPanel(model.unified, "Flag on and migrated: unified")
        checkPanel(model.defaultKeepLayout && model.keepLayout("7") && !model.keepLayout("1"), "Default on, Manual off")
        checkPanel(model.mode(of: "1") == .onDemand && model.mode(of: "7") == .automatic, "Behaviours follow Keep layout")
        checkPanel(model.storedKeepLayout("2") == false && model.storedKeepLayout("7") == nil, "Stored choices")

        // A workspace that isn't running: stored, reported, undoable.
        model.setKeepLayout(true, "2")
        checkPanel(model.keepLayout("2") && modes.effectiveMode(for: "2") == .automatic, "Keep layout turned on")
        feedback.performUndo()
        checkPanel(!model.keepLayout("2") && model.unifiedLayout("2") == "rows", "Undo turns it off with its layout")
        model.setKeepLayout(nil, "1")
        checkPanel(model.storedKeepLayout("1") == nil && model.keepLayout("1"), "Use default follows the default again")

        // Layouts from the unified list.
        model.setKeepLayout(true, "4")
        model.chooseUnifiedLayout("main-left", "4")
        checkPanel(model.unifiedLayout("4") == "main-left", "A kept layout is stored")
        model.chooseUnifiedLayout("cascade", "4")
        checkPanel(model.unifiedLayout("4") == "main-left", "Cascade can't be kept")
        model.chooseUnifiedLayout(WindowModeSettings.freeLayout, "4")
        checkPanel(model.unifiedLayout("4") == WindowModeSettings.freeLayout, "Free tiling")
        feedback.performUndo()
        checkPanel(model.unifiedLayout("4") == "main-left", "Undo brings the layout back")
        model.chooseUnifiedLayout("columns", "2")
        checkPanel(!model.keepLayout("2") && modes.settings.workspaces["2"]?.layout == "columns", "Off: the pick is stored")

        // The default.
        model.setDefaultKeepLayout(false)
        checkPanel(!model.defaultKeepLayout && !model.keepLayout("7"), "Default off")
        feedback.performUndo()
        checkPanel(model.defaultKeepLayout && model.keepLayout("7"), "Undo of the default")
    }
}

@MainActor
private func testFlagOffModel() async {
    await unifiedModel(flag: false) { model, _, _ in
        checkPanel(!model.unified, "Flag off: not unified")
        checkPanel(model.mode(of: "1") == .native, "Flag off: Manual is Manual")
    }
    let line = L.liveStatus(titles: [("1", "A"), ("2", "B")], stageManagerOff: false)
    checkPanel(line.hasSuffix(" · A, 2 · B") || line.hasSuffix(" · A，2 · B"), "The status line names each title: \(line)")
}
