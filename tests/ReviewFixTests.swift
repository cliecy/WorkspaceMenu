import AppKit

// Regression tests for the UI 2.0 review fixes: config saves, undo and the not-running workspaces.

private func checkFix(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/ReviewFixTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testReviewFixes() async throws {
    try await testConfigServiceFixes()
    testRuleLookup()
    testUndoReporting()
    await testRecordedUndo()
    checkFix(WorkspacesPage.notRunning(known: ["1", "2", "3", "web"], running: ["1"], shownElsewhere: ["3"]) == ["2", "web"],
             "Not running lists known workspaces that no card shows")
}

@MainActor
private func testConfigServiceFixes() async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("ReviewFixes \(UUID().uuidString)")
    try files.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: home) }
    let file = home.appendingPathComponent(".config/aerospace/aerospace.toml")
    try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("start-at-login = false\n".utf8).write(to: file)

    let service = ConfigService()
    service.environment = [:]
    service.home = home
    service.coalesce = 60
    service.validate = { _ in nil }
    service.loadNow()
    checkFix(service.state == .ready(file), "Read the config")

    // A second file makes the lookup ambiguous; the known file is still the one read again.
    let other = home.appendingPathComponent(".aerospace.toml")
    try Data("x = 1\n".utf8).write(to: other)
    service.loadNow()
    checkFix(service.state == .ready(file), "Re-read the known file instead of looking it up again: \(service.state)")

    // A reload while an edit is pending keeps the edit, and the save still writes it.
    var result: Result<ConfigService.Change, Error>?
    service.change({ $0.layout = "accordion" }) { result = $0 }
    service.loadNow()
    checkFix(service.config.layout == "accordion", "A reload keeps pending edits")

    // Quitting saves pending edits before returning.
    service.flushNow()
    let text = try String(contentsOf: file, encoding: .utf8)
    checkFix(text.contains("default-root-container-layout = 'accordion'"), "Flush synchronously on quit:\n\(text)")
    _ = result
}

private func testRuleLookup() {
    var a = WindowRule.make(.float, appId: "com.a")
    a.id = 100
    var b = WindowRule.make(.float, appId: "com.b")
    b.id = 160
    var c = WindowRule.make(.tile, appId: "com.c")
    c.id = 220
    // After A was removed, B and C moved up: B is found by content, not by its old offset.
    var movedB = b
    movedB.id = 100
    var movedC = c
    movedC.id = 160
    checkFix(AppModel.ruleIndex(of: b, in: [movedB, movedC]) == 0, "Find the edited rule by content")
    checkFix(AppModel.ruleIndex(of: a, in: [movedB, movedC]) == nil, "A removed rule is not found")
    var twin = b
    twin.id = 300
    checkFix(AppModel.ruleIndex(of: twin, in: [movedB, twin]) == 1, "The id breaks ties between identical rules")
}

@MainActor
private func testUndoReporting() {
    let center = FeedbackCenter()
    center.surface = { .window }
    center.post("changed", kind: .success, undo: { center.post("failed", kind: .error) })
    center.performUndo()
    checkFix(center.current?.text == "failed", "A failed Undo is not reported as Undone")
}

@MainActor
private func testRecordedUndo() async {
    let suite = "ReviewFixes.modes.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ReviewFixes layouts \(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    engine.spaces["1"] = EngineWorkspace(name: "1", bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), gapX: 0, gapY: 0,
                                         windows: [], rootLayout: "h_tiles")
    modes.engine = engine
    modes.setOverride(.automatic, for: "1")
    var outcome = await modes.trigger(.applyLayout("v_tiles"), workspace: "1")
    checkFix(outcome.ok && outcome.recordedUndo, "A changed tiling records an undo step")
    outcome = await modes.trigger(.applyLayout("v_tiles"), workspace: "1")
    checkFix(outcome.ok && !outcome.recordedUndo, "Picking the active tiling records nothing, so no Undo is offered")
}
