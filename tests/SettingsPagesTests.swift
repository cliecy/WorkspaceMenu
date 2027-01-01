import AppKit
import SwiftUI

// Tests for the non-UI logic of the settings pages: binding sentences, shortcut decisions, rule shadowing
// and the rule form, display helpers and small labels.

private func checkPages(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/SettingsPagesTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testSettingsPages() {
    let english = !interfaceIsChinese
    checkPages(WindowMode.progressiveOrder == [.native, .onDemand, .automatic], "Progressive control order")
    checkPages(WindowMode.progressiveOrder.map(\.rawValue) == ["native", "on-demand", "automatic"], "Stored mode compatibility")
    testBindingText(english: english)
    testDiagnosticReport()
    testShortcutDecisions()
    testRuleShadows()
    testRuleForm()
    testUnwrappingBinding()
    testDisplayHelpers()
    testPageLabels(english: english)
    testSwitchStyle()
    testPointerAndWallpaper()
    testLicenses()
}

@MainActor
private func testDiagnosticReport() {
    let secret = "/Users/private/Documents/window-title exec-and-forget org.example.private"
    let url = URL(fileURLWithPath: secret)
    var context = HealthContext(integrated: true, accessibility: true, engine: .problem(secret),
                                config: .broken(url, secret), configChangedOutside: false,
                                stageManagerWorkspace: secret, mouseSideButtons: .off)
    func report() -> String {
        let checks = HealthModel().checks(context) + ["arrangement." + secret, secret].map {
            HealthCheck(id: $0, status: .warn, title: secret, detail: secret, details: secret)
        }
        return HealthModel.diagnosticReport(version: "1.2", build: "42", macOS: "14.5", architecture: "arm64",
                                            context: context, connection: .offline, settings: WindowModeSettings(),
                                            displays: [CGRect(x: -1440, y: 20, width: 1440, height: 900)], checks: checks)
    }
    context.fullscreenCount = 2
    context.autoUpdates = false
    let text = report()
    for field in ["WorkspaceMenu 1.2 (build 42)", "macOS 14.5 | arm64", "integrated", "offline", "accessibility: true",
                  "Fullscreen windows: 2", "Auto-check updates: false",
                  "Mouse: off", "tap active: false", "Default: automatic", "drag-snap: true", "auto-snap: true",
                  "1440x900 at (-1440, 20)", "config [error] Config file: broken", "arrangement [warn]"] {
        checkPages(text.contains(field), "Diagnostic report missing \(field)")
    }
    checkPages(text == report(), "Deterministic report")
    context.refusedApps = [secret, secret]
    context.accessProblem = .replaced
    checkPages(report().contains("accessibility: true (app replaced on disk)") && report().contains("refused [warn] Apps that refuse: 2"),
               "How many apps refuse")
    context.accessProblem = .chosenApps
    checkPages(report().contains("accessibility: true (chosen apps only)"), "Chosen apps")
    for state in [ConfigService.State.ready(url), .broken(url, secret), .duplicate([url]), .missing] {
        context.config = state
        let output = report()
        for token in ["/Users", "private", "window-title", "exec-and-forget", "org.example"] {
            checkPages(!output.contains(token), "Diagnostic report leaked \(token)")
        }
    }
}

@MainActor
private func testBindingText(english: Bool) {
    checkPages(BindingText.describe(["unknown-command --flag"]) == "unknown-command --flag", "Unknown commands stay as written")
    checkPages(BindingText.describe(command: "") == "", "An empty command stays empty")
    checkPages(BindingText.describe(["window-mode cycle"]) == ModeAction.cycleMode.title, "WorkspaceMenu's own commands use action titles")
    checkPages(BindingText.describe(["arrange next"]) == ModeAction.nextLayout.title, "Arrange commands use action titles")
    checkPages(BindingText.describe(["workspace 3"]) == L.goToWorkspace("3"), "Workspace switching")
    checkPages(BindingText.describe(["workspace \"my desk\""]) == L.goToWorkspace("my desk"), "Quoted names stay together")
    checkPages(BindingText.tokens("exec-and-forget open -a 'Google Chrome'") == ["exec-and-forget", "open", "-a", "Google Chrome"],
               "Single quotes group words too")
    checkPages(BindingText.describe(["mode service"]) == L.keys("service"), "Key modes use the Keys word")
    let snapOff = GuidePage.snapStatus(drag: false, auto: true, unified: true), former = GuidePage.snapStatus(drag: false, auto: true, unified: false)
    let newWindows = tr("Auto-snap", "新窗口")
    checkPages(!snapOff.isOn && GuidePage.snapStatus(drag: true, auto: false, unified: true).isOn
               && !(snapOff.title + snapOff.detail).contains(newWindows) && former.isOn && former.title.contains(newWindows),
               "The guide doesn't show the former switch for new windows")
    func windowTitle(_ unified: Bool) -> String {
        GuidePage.cheatsheetSections(appShortcuts: [:], configBindings: [:], unified: unified)[1].title
    }
    checkPages(windowTitle(true) == tr("Window control", "窗口控制") && windowTitle(false) != windowTitle(true), "Without modes the guide names none")
    guard english else { return }
    checkPages(BindingText.describe(["move-node-to-workspace 3"]) == "Move window to workspace 3", "Moving a window")
    checkPages(BindingText.describe(["move-node-to-workspace --focus-follows-window 3"]) == "Move window to workspace 3",
               "Flags are skipped")
    checkPages(BindingText.describe(["move-node-to-workspace 3", "workspace 3"])
               == "Move window to workspace 3, then Go to workspace 3", "Several commands read in order")
    checkPages(BindingText.describe(["focus left"]) == "Focus the window left", "Focus direction")
    checkPages(BindingText.describe(["layout floating tiling"]) == "Float / Return to layout"
               && ShortcutTitles.title(for: ModeAction.toggleFloating.key) == "Float / Return to layout"
               && ShortcutSheet(ShortcutCatalogue(bindings: ["alt-t": ["layout floating tiling"]], unified: true), mouse: .off, held: nil)
                   .groups.first?.rows.first?.title == "Float / Return to layout", "Float toggle, one name everywhere")
    checkPages(BindingText.describe(["window-mode toggle"], unified: true) == "Keep layout on or off", "Config rows use the current name")
    func guide(_ unified: Bool) -> [GuidePage.CheatsheetSection] {
        GuidePage.cheatsheetSections(appShortcuts: [:], configBindings: [:], mouseSideButtons: .custom,
                                     mouseBindings: MouseButtonBindings(back: .shortcut("toggle")), unified: unified)
    }
    checkPages(guide(true)[0].items[0].label == "Keep layout on or off"
               && guide(true)[2].items.first { $0.id == "ws-mouse" }?.keys == ["Back button: Keep layout on or off"]
               && guide(false)[0].items[0].label == ModeAction.toggleAutomaticOnDemand.title, "The guide names ⌃⌥M as the panel does")
    func menu(_ current: MouseButtonAction, unified: Bool = true) -> [ShortcutCatalogue.Choice] {
        ShortcutCatalogue(actions: ShortcutCatalogue.actions(integrated: true, workspaces: []), unified: unified)
            .choices(for: MouseSlot(MouseTrigger(button: .back)), current: current).flatMap(\.choices)
    }
    checkPages(Set(menu(.passThrough).map(\.title)).count == menu(.passThrough).count, "No two mouse choices share a name")
    checkPages(menu(.shortcut("cycle")).contains { $0.id == .shortcut("cycle") } && !menu(.passThrough).contains { $0.id == .shortcut("cycle") }
               && ModeAction.bindable.allSatisfy { action in menu(.passThrough, unified: false).contains { $0.id == .shortcut(action.key) } },
               "A former action stays listed while a button has it")
    checkPages(BindingText.describe(["layout accordion horizontal vertical"]) == "Focus layout",
               "The accordion layout is called Focus")
    checkPages(BindingText.describe(["mode main"]) == "Back to normal keys", "Leaving a key mode")
    checkPages(BindingText.describe(["workspace next"]) == "Next workspace (by number)", "Next workspace")
}

@MainActor
private func testShortcutDecisions() {
    let optionT = Shortcut(keyCode: 17, modifiers: [.option, .shift])
    let optionOne = Shortcut(keyCode: 18, modifiers: [.option])
    checkPages(KeyRecorder.decide(optionT, for: "next", current: [:], reserved: []) == .save, "A free combination is saved")
    checkPages(KeyRecorder.decide(optionT, for: "next", current: ["next": optionT], reserved: []) == .unchanged,
               "Recording the same combination changes nothing")
    checkPages(KeyRecorder.decide(optionT, for: "prev", current: ["next": optionT], reserved: []) == .move("next"),
               "Taking another action's combination asks first")
    checkPages(KeyRecorder.decide(optionOne, for: "workspace.go.1", current: [:], reserved: [optionOne]) == .reserved,
               "The config's own bindings keep their keys")
    checkPages(KeyRecorder.decide(optionT, for: "a", current: ["c": optionT, "b": optionT], reserved: []) == .move("b"),
               "The owner is picked deterministically")
    checkPages(ShortcutTitles.title(for: "workspace.go.3") == L.goToWorkspace("3"), "Go-to titles")
    checkPages(ShortcutTitles.title(for: "next") == ModeAction.nextLayout.title, "Mode action titles")
    checkPages(ShortcutTitles.title(for: "mystery") == "mystery", "Unknown keys stay as they are")
}

@MainActor
private func testRuleShadows() {
    let steamTile = WindowRule.make(.tile, appId: "com.valve.steam")
    let steamFloat = WindowRule.make(.float, appId: "com.valve.steam")
    let safariPip = WindowRule.make(.float, appId: "com.apple.Safari", title: "Picture in Picture")
    let safariAll = WindowRule.make(.tile, appId: "com.apple.Safari")
    var further = steamTile
    further.checkFurther = true
    checkPages(RulesPage.blocker(of: 1, in: [steamTile, steamFloat]) == 0, "An earlier rule for the same app shadows a later one")
    checkPages(RulesPage.blocker(of: 0, in: [steamTile, steamFloat]) == nil, "The first rule is never shadowed")
    checkPages(RulesPage.blocker(of: 1, in: [safariPip, safariAll]) == nil, "A title rule doesn't catch every window")
    checkPages(RulesPage.blocker(of: 1, in: [safariAll, safariPip]) == 0, "An app-wide rule catches the title rule's windows")
    checkPages(RulesPage.blocker(of: 1, in: [further, steamFloat]) == nil, "A rule that keeps checking shadows nothing")
    checkPages(RulesPage.blocker(of: 2, in: [safariPip, steamTile, steamFloat]) == 1, "The nearest blocking rule is found")
    checkPages(RulesPage.blocker(of: 5, in: [steamTile]) == nil, "Out of range is ignored")
}

/// Closing the rule form sets it to nil while its controls may still read their bindings once more.
/// `Binding($form)` traps there (the 2026-12-20 crash); `.unwrapping` must not, and must not reopen it.
@MainActor
private func testUnwrappingBinding() {
    final class Box { var form: RuleForm? = RuleForm() }
    let box = Box()
    let base = Binding(get: { box.form }, set: { box.form = $0 })
    var open = RuleForm()
    open.title = "Picture"
    box.form = open
    let form: Binding<RuleForm> = .unwrapping(base, fallback: open)
    let field: Binding<String> = form.title
    checkPages(field.wrappedValue == "Picture", "Reads the open form")
    field.wrappedValue = "Picture in Picture"
    checkPages(box.form?.title == "Picture in Picture", "Writes through while the form is open")
    box.form = nil
    checkPages(field.wrappedValue == "Picture", "Reads the last value instead of trapping once closed")
    field.wrappedValue = "late commit"
    checkPages(box.form == nil, "A late write doesn't reopen the closed form")
}

@MainActor
private func testRuleForm() {
    var form = RuleForm()
    checkPages(form.rule == nil, "No app, no rule")
    form.appId = "com.apple.Safari"
    checkPages(form.rule?.action == .float && form.rule?.title == nil, "Float every window by default")
    form.some = true
    checkPages(form.rule == nil, "Only some windows needs title text")
    form.title = "  Picture in Picture "
    checkPages(form.rule?.title == "Picture in Picture", "The title is trimmed")
    form.some = false
    checkPages(form.rule?.title == nil, "All its windows drops the title")
    form.kind = .workspace
    checkPages(form.rule == nil, "Open on workspace needs a name")
    form.workspace = "3"
    checkPages(form.rule?.action == .workspace("3"), "Open on workspace 3")
    form.workspace = "-x"
    checkPages(form.rule == nil, "A name that reads as a flag is refused")

    let draft = RuleForm(draft: RuleDraft(appId: "com.apple.Safari", appName: "Safari", title: "Picture in Picture", action: .float))
    checkPages(draft.some && draft.title == "Picture in Picture" && draft.kind == .float && draft.applyNow,
               "A draft prefills the form and applies now by default")
    var existing = WindowRule.make(.workspace("chat"), appId: "com.tinyspeck.slackmacgap")
    existing.id = 42
    existing.checkFurther = true
    var edit = RuleForm(editing: existing)
    checkPages(edit.kind == .workspace && edit.workspace == "chat", "Editing reads the rule")
    edit.kind = .float
    checkPages(edit.rule?.id == 42 && edit.rule?.checkFurther == true && edit.rule?.action == .float,
               "An edit keeps the rule's place and its other settings")
}

@MainActor
private func testDisplayHelpers() {
    checkPages(DisplayPicker.isNumbered("DELL U2723QE (1)"), "Numbered display names")
    checkPages(!DisplayPicker.isNumbered("DELL U2723QE"), "Plain display names")
    checkPages(!DisplayPicker.isNumbered("Studio (Left)"), "Only numbers count")
    checkPages(PatternFields.patterns(from: [" LG ", "", "LG", "main"]) == ["LG", "main"],
               "Pattern fields are trimmed, deduplicated and empty ones dropped")

    let built = DisplayInfo(id: "cg:1", screen: 1, name: "Built-in Retina Display", builtIn: true, portrait: false,
                            main: true, connected: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), pattern: "built-in")
    let dell = DisplayInfo(id: "cg:2", screen: 2, name: "DELL U2723QE", builtIn: false, portrait: false, main: false,
                           connected: true, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), pattern: "DELL")
    let displays = [built, dell]
    checkPages(DisplaysPage.effectiveDisplay(["LG", "DELL"], displays: displays)?.id == "cg:2",
               "The first connected entry decides")
    checkPages(DisplaysPage.effectiveDisplay(["secondary"], displays: displays)?.id == "cg:2", "Secondary is not the main display")
    checkPages(DisplaysPage.effectiveDisplay(["main"], displays: displays)?.id == "cg:1", "Main display")
    checkPages(DisplaysPage.effectiveDisplay(["LG"], displays: displays) == nil, "Nothing connected matches")
}

@MainActor
private func testPageLabels(english: Bool) {
    let known = BehaviourPage.shapes
    checkPages(BehaviourPage.options(known, current: "tiles").count == known.count, "Known values add nothing")
    checkPages(BehaviourPage.options(known, current: "weird").last?.0 == "weird", "Unknown config values show as an option")
    checkPages(LayoutsPage.nextArrangementName(taken: []) == tr("Arrangement 1", "排列 1"), "First arrangement name")
    checkPages(LayoutsPage.nextArrangementName(taken: [tr("Arrangement 1", "排列 1"), tr("Arrangement 2", "排列 2")])
               == tr("Arrangement 3", "排列 3"), "Taken arrangement names are skipped")
    checkPages(GeneralPage.caption(.integrated) != GeneralPage.caption(.companion), "Each engine has its own caption")
    for title in [GeneralPage.title, MenuBarPage.title, BehaviourPage.title, DisplaysPage.title, LayoutsPage.title,
                  RulesPage.title, ShortcutsPage.title, HealthPage.title, AdvancedPage.title, GuidePage.title] {
        checkPages(!title.isEmpty, "Every page has a title")
    }
    checkPages(ShortcutsPage.searchKeywords.contains("hotkey") && RulesPage.searchKeywords.contains("PiP")
               && BehaviourPage.searchKeywords.contains("间距") && DisplaysPage.searchKeywords.contains("monitor")
               && GuidePage.searchKeywords.contains("manual") && GuidePage.searchKeywords.contains("手册"),
               "The §4.2 synonyms and Guide keywords are searchable")
    // The Quick guide's panel card: both languages say the same number of things, the panel leaves every display unchanged, and
    // switching stays on shortcuts and mouse buttons.
    let points = GuidePage.panelPoints
    checkPages(points.count >= 5 && points.allSatisfy { !$0.en.isEmpty && !$0.zh.isEmpty },
               "The panel card has an English and a Chinese line for every point")
    checkPages(points.contains { $0.en.contains("leaves every display unchanged") && $0.zh.contains("所有屏幕都保持原来的工作区") }
               && points.contains { $0.en.contains("shortcuts and mouse buttons") && $0.zh.contains("快捷键和鼠标按键") }
               && points.contains { $0.en.contains("changes the direction") && $0.zh.contains("改方向") },
               "The panel card covers looking, the direction button and switching with shortcuts")
    checkPages(!points.contains { $0.en.lowercased().contains("switch from the menu bar") || $0.zh.contains("从菜单栏切换") },
               "The panel card never tells people to switch from the menu bar")
    checkPages(GuidePage.searchKeywords.contains("panel") && GuidePage.searchKeywords.contains("面板"),
               "Searching for the panel finds the Quick guide")
    // The Quick guide explains stacked windows with the key that puts them side by side again.
    let stackedBindings = [
        "alt-slash": ["layout tiles accordion"],
        "alt-t": ["layout floating tiling"],
        "alt-backslash": ["layout horizontal vertical"],
        "alt-a": ["layout accordion"],
    ]
    checkPages(GuidePage.tilesKeys(in: stackedBindings) == ["⌥/"], "Only layout bindings that bring tiles back")
    checkPages(GuidePage.tilesKeys(in: ["alt-y": ["mode main", "layout --root h_tiles"]]) == ["⌥Y"],
               "Any command of a binding counts")
    checkPages(GuidePage.tilesKeys(in: [:]).isEmpty, "No binding, no key")
    checkPages(GuidePage.stackedWindowsText(key: "⌥/", unified: true).contains(tr("Free tiling", "自由平铺"))
               && !GuidePage.stackedWindowsText(key: "⌥/", unified: true).contains(tr("Focus layout", "聚焦布局")),
               "With Keep layout, stacked windows are explained as Free tiling, without the Focus layout")
    checkPages(GuidePage.stackedWindowsText(key: "⌥/").contains("⌥/")
               && GuidePage.stackedWindowsText(key: nil).contains("layout tiles accordion"),
               "The stacked windows text names the key, or the command without one")
    checkPages(GuidePage.searchKeywords.contains("stacked") && GuidePage.searchKeywords.contains("叠放"),
               "Searching for stacked windows finds the Quick guide")
    let sampleBindings: [String: [String]] = [
        "alt-f": ["fullscreen"],
        "alt-h": ["focus left"],
        "alt-shift-l": ["move right"],
        "alt-equal": ["resize smart +50"],
        "alt-slash": ["layout tiles accordion"],
        "alt-backslash": ["layout horizontal vertical"],
        "alt-shift-slash": ["arrange prev"],
        "alt-t": ["layout floating tiling"],
    ]
    let nonDuplicateAppShortcuts: [String: Shortcut] = [
        ModeAction.toggleAutomaticOnDemand.key: HotkeyCenter.defaultShortcuts[ModeAction.toggleAutomaticOnDemand.key]!,
        ModeAction.applyLayout(nil).key: HotkeyCenter.defaultShortcuts[ModeAction.applyLayout(nil).key]!,
        ModeAction.undoLayout.key: HotkeyCenter.defaultShortcuts[ModeAction.undoLayout.key]!,
    ]
    let adapted = ShortcutsPage.modeAdaptationRows(bindings: sampleBindings, appShortcuts: nonDuplicateAppShortcuts)
    checkPages(adapted.count == 9 && adapted.allSatisfy { !$0.keys.isEmpty },
               "Mode adaptation table maps all 9 categories without missing keys")
    checkPages(adapted.first { $0.id == "next-layout" }?.keys == ["⌥/"]
               && adapted.first { $0.id == "flip" }?.keys == ["⌥\\"]
               && adapted.first { $0.id == "prev-layout" }?.keys == ["⌥⇧/"],
               "⌥\\ is the direction flip, not previous layout")
    checkPages(adapted.first { $0.id == "reset" }?.keys == ["⌃⌥\\"],
               "Reset / Arrange now row resolves app shortcut ⌃⌥\\ instead of showing unbound")
    let workspaceBindings = [
        "alt-2": ["workspace 2"], "alt-1": ["workspace 1", "layout tiles"], "alt-n": ["workspace next"],
        "alt-w": ["workspace 'my desk'"], "alt-shift-2": ["move-node-to-workspace --focus-follows-window 2"],
    ]
    let custom = Shortcut(aerospace: "ctrl-alt-k")!
    let keys = WorkspaceKeys(app: ["workspace.go.2": custom], bindings: workspaceBindings)
    checkPages(keys.go == ["2": custom.display, "my desk": "⌥W"] && keys.move == ["2": "⌥⇧2"],
               "Teach direct destinations, prefer custom keys and skip chains and relative commands")
    let examples = GuidePage.cheatsheetSections(appShortcuts: [:], configBindings: workspaceBindings)[2].items
    checkPages(examples[0].keys == ["⌥2"] && examples[0].label.contains("2")
               && examples[1].keys == ["⌥⇧2"] && examples[1].label.contains("2"),
               "Workspace examples pair a real key with its destination")
    let sections = GuidePage.cheatsheetSections(
        appShortcuts: nonDuplicateAppShortcuts,
        configBindings: sampleBindings,
        mouseSideButtons: .forwardOnly
    )
    checkPages(sections[2].items.prefix(2).allSatisfy { $0.keys.isEmpty },
               "No workspace bindings means no invented shortcut examples")
    checkPages(sections.count == 4 && sections[0].items.allSatisfy { !$0.keys.isEmpty },
               "Guide live cheatsheet populates all sections from single unified shortcut set")
    checkPages(sections[0].items.first { $0.id == "next" }?.keys == ["⌥/"]
               && sections[0].items.first { $0.id == "prev" }?.keys == ["⌥⇧/"]
               && sections[0].items.first { $0.id == "flip" }?.keys == ["⌥\\"],
               "Guide cheatsheet shows config ⌥/, ⌥⇧/ and ⌥\\ without duplicate ⌃⌥[/⌃⌥]")
    checkPages(sections[1].items.count == 5
               && !sections[1].items.contains { $0.id == "next-layout" || $0.id == "prev-layout" || $0.id == "reset" },
               "Guide window section does not duplicate layout or arrange actions")
    checkPages(sections[2].items.first { $0.id == "ws-mouse" }?.keys.first?.contains("Forward") == true
               || sections[2].items.first { $0.id == "ws-mouse" }?.keys.first?.contains("前进键") == true,
               "Guide mouse side button row reflects live mouseSideButtons mode")
    guard english else { return }
    checkPages(AdvancedPage.backupCount(12) == "12 backups next to your config", "Backup count")
    checkPages(AdvancedPage.backupCount(1) == "1 backup next to your config", "One backup")
}

/// The Licenses button shows everything whose license the app carries.
@MainActor
private func testLicenses() {
    let files = FileManager.default, bundle = files.temporaryDirectory.appendingPathComponent("licenses-\(UUID())")
    defer { try? files.removeItem(at: bundle) }
    let script = (try? String(contentsOfFile: "scripts/bundle.sh", encoding: .utf8)) ?? ""
    for part in ["AeroSpace", "Defi"] {
        checkPages(script.contains("\"$res/\(part)/\""), "The bundle carries \(part)")
        try? files.createDirectory(at: bundle.appendingPathComponent(part), withIntermediateDirectories: true)
    }
    checkPages(GeneralPage.licenses(in: bundle).map(\.lastPathComponent) == ["AeroSpace", "Defi"], "Only what is there")
    files.createFile(atPath: bundle.appendingPathComponent("LICENSE").path, contents: nil)
    checkPages(GeneralPage.licenses(in: bundle).map(\.lastPathComponent) == ["LICENSE", "AeroSpace", "Defi"], "All three")
}

private final class FakeWallpaperClick: WallpaperClickSwitch {
    var isOn = true
    func set(_ on: Bool) { isOn = on }
}

/// Issues 78 and 90: the pointer stays unless somebody turns that off, and nothing of macOS changes without the user.
@MainActor
private func testPointerAndWallpaper() {
    let suite = testSuite("WorkspaceMenuTests.pointerAndWallpaper"), defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }
    let feedback = FeedbackCenter()
    feedback.surface = { .window } // No heads-up on screen
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    let wallpaper = FakeWallpaperClick()
    model.wallpaperClick = wallpaper
    var told: [Bool] = []
    model.pointerStaysChanged = { told.append($0) }
    checkPages(model.pointerStaysOnSwitch && !model.pointerFollowsFocus(), "The pointer stays, and there is nothing to choose without move-mouse")
    model.setPointerStaysOnSwitch(true)
    checkPages(told.isEmpty, "Nothing changed")
    model.setPointerStaysOnSwitch(false)
    checkPages(!model.pointerStaysOnSwitch && told == [false], "The engine hears it")
    feedback.current?.undo?()
    checkPages(model.pointerStaysOnSwitch && told == [false, true], "Undo")

    checkPages(wallpaper.isOn, "Opening the app changes nothing")
    model.setWallpaperClick(false)
    checkPages(!wallpaper.isOn, "Off when the user says so")
    feedback.current?.undo?()
    checkPages(wallpaper.isOn, "And back")
}

/// Switching workspaces: Slide, Soft or Instant (stored as off).
@MainActor
private func testSwitchStyle() {
    let language = AppLanguage.current
    defer { AppLanguage.current = language }
    AppLanguage.current = .english
    checkPages(SwitchStyle.standard == .soft, "Nobody gets pictures of all windows without choosing them")
    for style in SwitchStyle.allCases {
        let line = SwitchStyle.caption(style, allowed: true, reduceMotion: false)
        checkPages((line == nil) == (style == .soft), "Slide and Instant have a line")
    }
    checkPages(SwitchStyle.off.title == "Instant" && SwitchStyle.off.rawValue == "off", "A name people find, stored as before")
    for transparency in [false, true] {
        checkPages(SwitchStyle.caption(.off, allowed: false, reduceMotion: true, reduceTransparency: transparency) == "Windows change at once, as before 3.0.",
                   "Instant says that it is as before")
    }
    let pictures = SwitchStyle.caption(.slide, allowed: true, reduceMotion: false)!
    for word in ["pictures of your windows", "only in memory", "dot"] { checkPages(pictures.contains(word), "Slide says: \(word)") }
    checkPages(SwitchStyle.caption(.slide, allowed: false, reduceMotion: false)!.hasPrefix(pictures), "Before the permission too")
    // Whatever keeps the choice from doing what it says is named, with what happens instead
    func line(_ style: SwitchStyle, allowed: Bool = true, motion: Bool = false, power: Bool = false, transparency: Bool = false) -> String {
        SwitchStyle.caption(style, allowed: allowed, reduceMotion: motion, lowPower: power, reduceTransparency: transparency) ?? ""
    }
    for (text, cause) in [(line(.slide, allowed: false), "Screen Recording"), (line(.slide, motion: true), "Reduce Motion"), (line(.slide, power: true), "Low Power Mode")] {
        checkPages(text.contains(cause) && text.hasSuffix("Soft is used."), "Slide falls back: \(text)")
    }
    for text in [line(.slide, allowed: false, transparency: true), line(.slide, motion: true, transparency: true), line(.slide, power: true, transparency: true),
                 line(.soft, transparency: true)] {
        checkPages(text.hasSuffix("windows change at once.") && !text.contains("Soft"), "No blur with Reduce Transparency: \(text)")
    }
    checkPages(line(.slide, transparency: true) == pictures, "Pictures don't need it")
    checkPages(line(.soft, allowed: false, motion: true, power: true).isEmpty, "Soft does what it says")
    checkPages(SwitchStyle.caption(.slide, allowed: true, reduceMotion: true) != SwitchStyle.caption(.slide, allowed: false, reduceMotion: true),
               "The missing permission goes before Reduce Motion")

    let suite = testSuite("WorkspaceMenuTests.switchStyle"), defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }
    let feedback = FeedbackCenter()
    feedback.surface = { .window } // No heads-up on screen
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    var told: [SwitchStyle?] = [], asked = 0
    model.switchStyleChanged = { told.append($0) }
    model.perform = { if case .allowSliding = $0 { asked += 1 } }
    checkPages(model.switchStyle == nil, "Nothing is stored before the user chooses")
    model.setSwitchStyle(.slide)
    model.setSwitchStyle(.slide)
    model.setSwitchStyle(.off)
    checkPages(told == [.slide, .off] && model.switchStyle == .off && SwitchStyle.load(defaults) == .off, "The engine hears each change once")
    feedback.current?.undo?()
    checkPages(told.last == .slide && model.switchStyle == .slide, "Undo brings the last choice back")
    checkPages(asked == 0, "Choosing Slide asks for nothing")
    checkPages(PanelState.leavesPanel(.allowSliding), "Like the button for window pictures")
    defaults.set("something newer", forKey: SwitchStyle.key)
    checkPages(model.switchStyle == nil, "An unknown value counts as no choice")
}
