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
    testKeepableCustomLayouts()
    await testKeepLayoutModel()
    await testShownLayout()
    await testUndoOfAStoredBehaviour()
    await testFlagOffModel()
    await testUnifiedSettings()
}

@MainActor
private func testUnifiedLayoutIds() {
    let more = ["maximize", "cascade", "mine"]
    let keepable: Set<String> = ["maximize", "mine"]
    func cells(_ shown: String?, keep: Bool = true, open: Bool = false) -> (row: [LayoutCell], more: [LayoutCell]) {
        LayoutChoices.cells(shown: shown, keep: keep, more: more, keepable: keepable, open: open)
    }
    // One row: the six families and More, whatever the number of layouts.
    let row = cells(LayoutSpec.followScreen).row
    checkPanel(row.count == LayoutChoices.perRow, "Six families and More in one row: \(row)")
    checkPanel(row.first == .family(.free, chosen: false, dimmed: false) && row[1] == .family(.main, chosen: true, dimmed: false),
               "Free tiling first; Follow screen is the Main window family: \(row)")
    checkPanel(row.last == .more(inUse: nil, open: false), "More last, nothing under it in use")
    // A fixed direction is its family.
    for (id, family) in [("main-top", LayoutFamily.main), ("rows", .even), ("columns", .even), (LayoutFamily.evenSplit, .even),
                         ("grid", .grid), ("centered", .centered), (WindowModeSettings.freeLayout, .free),
                         (WindowModeSettings.scrollingLayout, .scrolling)] {
        let chosen = cells(id).row.compactMap { cell -> LayoutFamily? in
            if case .family(let family, true, _) = cell { return family }
            return nil
        }
        checkPanel(chosen == [family], "\(id) ticks \(family): \(chosen)")
    }
    // A layout under More in use shows in More's place, so it is visible without opening More.
    checkPanel(cells("maximize").row.last == .more(inUse: "maximize", open: false), "Maximize all shows in More's place")
    checkPanel(!cells("maximize").row.contains { if case .family(_, true, _) = $0 { return true }; return false },
               "…and no family is ticked")
    // Opened in place: every layout without a family, then Custom….
    checkPanel(cells("maximize", open: true).row.last == .more(inUse: nil, open: true), "Open, More shows itself; the row below ticks it")
    let opened = cells("cascade", keep: false, open: true)
    checkPanel(opened.more == [.layout("maximize", chosen: false, dimmed: false), .layout("cascade", chosen: true, dimmed: false),
                               .layout("mine", chosen: false, dimmed: false), .custom], "More holds the rest: \(opened.more)")
    checkPanel(cells(nil, open: true).more.contains(.layout("cascade", chosen: false, dimmed: true)), "On: Cascade is dimmed")
    checkPanel(LayoutChoices.cells(shown: nil, keep: true, more: more, keepable: keepable, open: true, custom: false).more.last
               == .layout("mine", chosen: false, dimmed: false), "Settings › Layouts leaves Custom… out")
    // Free tiling needs Keep layout: dimmed, not moved, so the row never shifts.
    checkPanel(cells("columns", keep: false).row.first == .family(.free, chosen: false, dimmed: true), "Off: Free tiling dimmed in place")
    checkPanel(cells("columns", keep: false).row.contains(.family(.scrolling, chosen: false, dimmed: true)), "…and Scrolling")
    checkPanel(LayoutFamily.moreIds(LayoutSpec.builtIn) == ["maximize", "cascade"], "Built-in layouts under More")
}

@MainActor
private func testKeepableCustomLayouts() {
    let data = try! JSONEncoder().encode(CustomLayoutFile.example)
    let layouts = CustomLayoutFile.parse(data).layouts
    let columns = layouts.first { $0.id == "three-columns" }
    let reading = layouts.first { $0.id == "reading" }
    checkPanel(columns?.canBeKept == true, "Custom column widths can be kept")
    checkPanel(reading?.canBeKept == false, "A custom slot layout whose first slot leaves a gap is arranged once")
    checkPanel(LayoutSpec.builtIn.filter { !$0.canBeKept }.map(\.id) == ["cascade"], "Of the built-in layouts only Cascade can't be kept")
}

@MainActor
private let mixedStored = #"{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"native"},"2":{"mode":"on-demand","layout":"rows"}}}"#

@MainActor
private func unifiedModel(flag: Bool, stored: String? = nil,
                          _ body: (AppModel, WindowModeController, FeedbackCenter) async -> Void) async {
    let suite = testSuite("UnifiedPanel")
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data((stored ?? mixedStored).utf8), forKey: WindowModeSettings.key)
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
        checkPanel(model.keepLayout("7") && !model.keepLayout("1"), "A new workspace keeps its layout like the Auto-tile default; Manual is off")
        checkPanel(model.mode(of: "1") == .onDemand && model.mode(of: "7") == .automatic, "Behaviours follow Keep layout")
        checkPanel(modes.settings.workspaces["2"]?.keepLayout == false && modes.settings.workspaces["7"] == nil, "Stored states")

        // A workspace that isn't running: stored, reported, undoable.
        model.setKeepLayout(true, "2")
        checkPanel(model.keepLayout("2") && modes.effectiveMode(for: "2") == .automatic, "Keep layout turned on")
        feedback.performUndo()
        checkPanel(!model.keepLayout("2") && model.unifiedLayout("2") == "rows", "Undo turns it off with its layout")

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

        // All workspaces at once, while the engine isn't running: stored, reported, undoable.
        model.spaces = ["1", "2", "3"].map { Workspace(screen: 1, name: $0, visible: $0 == "1", focus: $0 == "1", display: "") }
        let before = modes.settings.states
        checkPanel(model.keepLayoutEverywhere == nil && !model.canRestorePrevious, "Mixed; nothing to restore")
        model.performForAll(.allKeepLayout(false))
        checkPanel(["1", "2", "3", "4", "7"].allSatisfy { !model.keepLayout($0) } && model.keepLayoutEverywhere == false,
                   "Keep none: every workspace, and new ones")
        checkPanel(model.canRestorePrevious, "Restore is offered")
        model.setKeepLayout(true, "3")
        checkPanel(model.keepLayout("3") && !model.keepLayout("2"), "Changing one workspace changes only that one")
        model.performForAll(.restorePrevious)
        checkPanel(modes.settings.states == before && !model.canRestorePrevious, "Restore puts every workspace back")
        feedback.performUndo()
        checkPanel(!model.keepLayout("2") && model.keepLayout("3") && model.canRestorePrevious, "Undo of Restore")
        feedback.performUndo() // nothing more to undo: one step
        model.performForAll(.allKeepLayout(nil))
        checkPanel(model.keepLayoutEverywhere == false, "The toggle turns all off while any workspace keeps its layout")
        model.performForAll(.allKeepLayout(nil))
        checkPanel(model.keepLayoutEverywhere == true, "…and all on when none does")
        feedback.performUndo()
        checkPanel(model.keepLayoutEverywhere == false, "Undo of an \"all\" action")
        model.performForAll(.allLayout("columns"))
        checkPanel(model.usesLayoutEverywhere(LayoutChoice(id: "columns")) && model.unifiedLayout("2") == "columns", "Use this layout for all")
    }
}

/// The list ticks what the windows do: Follow screen when the workspace follows it, Free tiling when a layout that
/// can't be kept is stored with Keep layout on, and the layout Arrange takes when Free tiling is stored with it off.
@MainActor
private func testShownLayout() async {
    let fresh = #"{"defaultMode":"on-demand","version":2,"workspaces":{"3":{"mode":"on-demand","layout":"cascade"}}}"#
    await unifiedModel(flag: true, stored: fresh) { model, modes, _ in
        checkPanel(model.unifiedLayout("5") == LayoutSpec.followScreen, "A workspace following a Follow screen default ticks it")
        model.chooseUnifiedLayout("columns", "5")
        model.chooseUnifiedLayout(LayoutSpec.followScreen, "5")
        checkPanel(model.unifiedLayout("5") == LayoutSpec.followScreen, "Follow screen can be picked again")

        checkPanel(model.unifiedLayout("3") == "cascade", "Off: Cascade is what Arrange takes")
        model.setKeepLayout(true, "3")
        checkPanel(modes.keptLayout(for: "3") == .free && model.unifiedLayout("3") == WindowModeSettings.freeLayout,
                   "On: a stored Cascade shows as the free tree the engine keeps")
        _ = await modes.handle(command: "arrange", action: "next", workspace: "3")
        checkPanel(modes.settings.unifiedLayout(for: "3") == LayoutSpec.followScreen, "Next from the free tree wraps to Follow screen")
        _ = await modes.handle(command: "arrange", action: "prev", workspace: "3")
        checkPanel(modes.settings.unifiedLayout(for: "3") == WindowModeSettings.freeLayout, "Previous goes back to the free tree")

        model.setKeepLayout(true, "4")
        model.chooseUnifiedLayout("main-left", "4")
        model.chooseUnifiedLayout(WindowModeSettings.freeLayout, "4")
        model.setKeepLayout(false, "4")
        checkPanel(model.unifiedLayout("4") == "main-left", "Off after Free tiling: the layout Arrange takes is ticked")

        // A new layout starts from the display's direction; the same layout keeps the stored one.
        _ = modes.setKeptChoice(LayoutChoice(id: "grid", stacked: true), for: "6")
        _ = modes.setKeptLayout("grid", for: "6")
        checkPanel(modes.settings.workspaces["6"]?.layoutStacked == true, "Choosing the same layout keeps its direction")
        _ = modes.setKeptLayout("columns", for: "6")
        checkPanel(modes.settings.workspaces["6"]?.layoutStacked == nil, "A new layout drops the old direction")
    }
}

/// Undo after a stored behaviour change (Inspector, workspace menu, Use default) puts back the whole choice.
@MainActor
private func testUndoOfAStoredBehaviour() async {
    await unifiedModel(flag: true) { model, modes, feedback in
        model.setKeepLayout(true, "4")
        model.chooseUnifiedLayout("main-left", "4")
        model.setOverride(.onDemand, "4")
        checkPanel(!model.keepLayout("4"), "A stored behaviour turns Keep layout off")
        feedback.performUndo()
        checkPanel(model.keepLayout("4") && modes.settings.unifiedLayout(for: "4") == "main-left",
                   "Undo brings Keep layout back with its layout, not a free tree")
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

@MainActor
private func testUnifiedSettings() async {
    // Titles and terminal commands.
    checkPanel(ModeAction.setMode(.native).title(unified: true) == ModeAction.keepLayout(false).title, "Manual → off")
    checkPanel(ModeAction.toggleAutomaticOnDemand.title(unified: true) == ModeAction.keepLayout(nil).title, "Toggle")
    checkPanel(ModeAction.nextLayout.title(unified: true) == ModeAction.nextLayout.title, "Other titles unchanged")
    checkPanel(ModeAction.setMode(.native).title(unified: false) == ModeAction.setMode(.native).title, "Flag off: unchanged")
    let commands = BindingText.terminalCommands(unified: true).map(\.command)
    checkPanel(commands.contains("window-mode keep-layout") && commands.contains("arrange promote")
               && !commands.contains("window-mode native"), "Unified terminal commands")
    checkPanel(BindingText.terminalCommands(unified: false).map(\.command) == BindingText.terminalCommands.map(\.command),
               "Flag off: the same terminal commands")
    // Former behaviour shortcuts stay visible (and can be cleared) while bound, and say what they were.
    checkPanel(ShortcutsPage.directModeActions(unified: true, isBound: { _ in false }) == ShortcutsPage.unifiedExtraActions,
               "Unbound former behaviour shortcuts are hidden")
    checkPanel(ShortcutsPage.directModeActions(unified: true, isBound: { $0 == .cycleMode })
                   == ShortcutsPage.unifiedExtraActions + [.cycleMode], "A bound Next window behaviour stays visible")
    checkPanel(ShortcutsPage.directModeActions(unified: false, isBound: { _ in false }) == ShortcutsPage.extraModeActions,
               "Flag off: the four behaviour shortcuts")
    checkPanel(ShortcutsPage.rowTitle(.setMode(.native), unified: true).contains(ModeAction.setMode(.native).title)
                   && ShortcutsPage.rowTitle(.setMode(.native), unified: false) == ModeAction.setMode(.native).title,
               "A former behaviour row names what it was")
    for (command, _) in BindingText.terminalCommands(unified: true) where !command.contains("<") {
        let words = command.split(separator: " ").map(String.init)
        checkPanel(words[0] == "arrange" || ModeAction.parse(command: words[0], action: words[1]) != nil, "\(command) parses")
    }

    // The "all" actions: CLI words, shortcut keys (⌃⌥⇧M keeps the key an earlier build stored), Settings rows.
    checkPanel(ModeAction.parse(command: "window-mode", action: "keep-layout-all") == .allKeepLayout(true)
               && ModeAction.parse(command: "window-mode", action: "keep-layout-none") == .allKeepLayout(false)
               && ModeAction.parse(command: "window-mode", action: "keep-layout-all-toggle") == .allKeepLayout(nil)
               && ModeAction.parse(command: "window-mode", action: "restore-previous") == .restorePrevious
               && ModeAction.parse(command: "arrange", action: "all:rows") == .allLayout("rows")
               && ModeAction.parse(command: "arrange", action: "all:") == .applyLayout("all:"), "All-workspace commands parse")
    checkPanel(ModeAction.allKeepLayout(nil).key == "all.cycle" && ModeAction.bindable.contains(.allKeepLayout(nil))
               && ModeAction.bindable.contains(.restorePrevious), "⌃⌥⇧M's stored key, and Restore can be bound")
    checkPanel(HotkeyCenter.defaultShortcuts["all.cycle"] != nil && HotkeyCenter.defaultShortcuts["all.restore"] == nil,
               "⌃⌥⇧M by default; Restore has no default key")
    checkPanel(ShortcutsPage.mainActions(unified: true).prefix(2) == [.toggleAutomaticOnDemand, .allKeepLayout(nil)]
               && ShortcutsPage.mainActions(unified: false) == ShortcutsPage.coreActions, "The all-workspace toggle sits under ⌃⌥M")

    await unifiedModel(flag: true) { model, modes, _ in
        // The health report: counts, never names.
        let report = HealthModel.diagnosticReport(version: "1", build: "2", macOS: "14", architecture: "arm64",
                                                  context: model.healthContext(), connection: .online,
                                                  settings: modes.settings, displays: [], checks: [])
        checkPanel(report.contains("Keep layout: 0 on, 2 off | new workspaces: on, free tiling | restore available: false"),
                   "Keep layout counts in the report")
    }
    let plainSuite = testSuite("UnifiedPanel-plain")
    defer { UserDefaults.standard.removePersistentDomain(forName: plainSuite) }
    let plain = HealthModel.diagnosticReport(version: "1", build: "2", macOS: "14", architecture: "arm64",
                                             context: AppModel(config: ConfigService(), health: HealthModel(),
                                                               feedback: FeedbackCenter(),
                                                               defaults: UserDefaults(suiteName: plainSuite)!).healthContext(),
                                             connection: .online, settings: WindowModeSettings(), displays: [], checks: [])
    checkPanel(!plain.contains("Keep layout:"), "No Keep layout line before the migration")
}
