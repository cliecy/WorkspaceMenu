import AppKit

// The guide beside System Settings (WorkspaceMenu/Permission.swift): one panel for Accessibility and Screen
// Recording. Texts depend on the system language, so only what doesn't is asserted. Showing the panel orders a
// window in, so these tests build its content without showing it.

private func checkGuide(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/PermissionGuideTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testPermissionGuide() {
    checkGuide(GuidedPermission.accessibility.pane.hasSuffix("Privacy_Accessibility"), "Accessibility pane")
    checkGuide(GuidedPermission.screenRecording.pane.hasSuffix("Privacy_ScreenCapture"), "Screen Recording pane")
    for permission in [GuidedPermission.accessibility, .screenRecording] {
        for pane in Permission.Pane.allCases {
            checkGuide(!GuidedPermission.steps(permission, pane: pane).isEmpty, "Steps for \(permission)")
        }
    }
    checkGuide(GuidedPermission.steps(.screenRecording, pane: .accessibility)
               == GuidedPermission.steps(.screenRecording, pane: .protectionOverride, access: .chosenApps),
               "Screen Recording keeps its pane on macOS 27.3")
    checkGuide(GuidedPermission.steps(.screenRecording, pane: .accessibility).contains("+"), "Add with + below the list")
    checkGuide(GuidedPermission.steps(.screenRecording, pane: .accessibility).split(separator: "\n").first?.contains("+") == false,
               "Turning on the listed entry comes before adding it with +")
    for permission in [GuidedPermission.accessibility, .screenRecording] {
        for pane in Permission.Pane.allCases {
            checkGuide(GuidedPermission.oldEntry(permission, pane: pane).contains("−"), "Remove an old entry with − for \(permission), \(pane)")
        }
    }

    // Both guides: the steps and the old-entry line, and the restart once it may help. (Building the AppKit views
    // here would wait for the main thread, which this test binary leaves to dispatchMain.)
    for (permission, access) in [(GuidedPermission.accessibility, Permission.Access.none), (.screenRecording, .chosenApps)] {
        for pane in Permission.Pane.allCases {
            let text: [GuidedPermission.Row] = [.text(GuidedPermission.steps(permission, pane: pane), secondary: false),
                                                .text(GuidedPermission.oldEntry(permission, pane: pane), secondary: true)]
            checkGuide(permission.rows(pane: pane, access: access, offersRestart: false) == text, "\(permission), \(pane)")
            checkGuide(permission.rows(pane: pane, access: access, offersRestart: true)
                       == text + [.text(GuidedPermission.restartCaption(permission), secondary: true), .button(GuidedPermission.restartButton)],
                       "\(permission), \(pane), with the restart")
        }
    }
    checkGuide(GuidedPermission.restartCaption(.accessibility) != GuidedPermission.restartCaption(.screenRecording), "Pictures or tiling")

    // It closes when the permission is on, when what needs it is turned off, or when System Settings quits after
    // it was open. Before System Settings has opened, it stays.
    checkGuide(PermissionGuide.shouldClose(allowed: true, wanted: true, settingsRunning: true, settingsSeen: true), "Allowed")
    checkGuide(PermissionGuide.shouldClose(allowed: false, wanted: false, settingsRunning: true, settingsSeen: true), "Pictures off")
    checkGuide(PermissionGuide.shouldClose(allowed: false, wanted: true, settingsRunning: false, settingsSeen: true), "Settings quit")
    checkGuide(!PermissionGuide.shouldClose(allowed: false, wanted: true, settingsRunning: false, settingsSeen: false),
               "Settings still opening")
    checkGuide(!PermissionGuide.shouldClose(allowed: false, wanted: true, settingsRunning: true, settingsSeen: true), "Waiting")
    checkGuide(PermissionGuide.shared.shown == nil, "Nothing shows the guide by itself")
    testChosenApps()
    testPermissionWait()
    testReplacedFiles()
    testAccessProblems()
    testLossMessage()
    print("PASS: the permission guide for Accessibility and Screen Recording, and what is said while the permission is missing")
}

/// macOS 27.3 says yes to "may I control some app?" when the user allowed a single one. Nothing here asks macOS.
@MainActor
private func testChosenApps() {
    for pane in Permission.Pane.allCases {
        checkGuide(Permission.access(all: true, any: false, pane: pane) == .all, "All apps, \(pane)")
        checkGuide(Permission.access(all: false, any: false, pane: pane) == .none, "Nothing, \(pane)")
    }
    checkGuide(Permission.access(all: false, any: true, pane: .protectionOverride) == .chosenApps, "Some apps")
    for pane in [Permission.Pane.accessibility, .deviceControl] {
        // Before 27.3 the permission is for all apps. A yes right after a no means it was given in between.
        checkGuide(Permission.access(all: false, any: true, pane: pane) == .none, "No chosen apps in \(pane)")
    }
    checkGuide(Set(Permission.Pane.allCases.map(\.name)).count == 3, "Three names")
    checkGuide(GuidedPermission.oldEntry(.accessibility, pane: .protectionOverride) != GuidedPermission.oldEntry(.accessibility, pane: .deviceControl),
               "The list of 27.3 has no switch to speak of")
    for pane in [Permission.Pane.accessibility, .deviceControl] {
        checkGuide(GuidedPermission.steps(.accessibility, pane: pane).contains(pane.name), "The steps name the list in \(pane)")
    }

    // Another entry can't be added while the limited one is there, so that one goes first, and it isn't an old one.
    func steps(_ access: Permission.Access) -> [Substring] {
        GuidedPermission.steps(.accessibility, pane: .protectionOverride, access: access).split(separator: "\n")
    }
    let limited = steps(.chosenApps)
    checkGuide(limited.count == steps(.none).count + 1 && limited[0].contains("−") && limited[1].contains("+"), "Remove, then add: \(limited)")
    checkGuide(limited.enumerated().allSatisfy { $1.hasPrefix("\($0 + 1). ") }, "Numbered: \(limited)")
    checkGuide(GuidedPermission.accessibility.rows(pane: .protectionOverride, access: .chosenApps, offersRestart: false).count == 1, "Only the steps")

    let defaults = UserDefaults(suiteName: "WorkspaceMenuTests-\(UUID().uuidString)")!
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .integrated
    model.connection = .offline
    model.problem = .accessibility
    func panel() -> PanelBody { PanelBody.of(connection: model.connection, problem: model.problem, integrated: true, axTrusted: model.axTrusted) }
    func row() -> HealthCheck { model.health.checks(model.healthContext())[0] }
    model.noteAccess(.none, isReplaced: false)
    checkGuide(!model.axTrusted && model.accessProblem == .notAllowed && panel() == .accessibility && row().status == .error, "Not allowed")
    model.noteAccess(.chosenApps, isReplaced: false)
    checkGuide(!model.axTrusted && model.accessProblem == .chosenApps && panel() == .accessibility, "Some apps are not enough")
    checkGuide(row().status == .error && row().detail == L.accessSentence(.chosenApps) && row().fix == .openAccessibility, "And Health says why")
    // WorkspaceMenu was removed from the list: macOS says yes, but every app refuses.
    model.noteAccess(.all, isReplaced: false)
    checkGuide(!model.axTrusted && model.accessProblem == .notAllowed && panel() == .accessibility && row().status == .error, "The engine knows better")
    model.connection = .connecting
    model.problem = .none
    model.noteAccess(.all, isReplaced: false)
    checkGuide(model.axTrusted && panel() == .connecting && row().status == .ok, "Allowed again")
}

/// What the user hears when the permission goes and comes back, look by look.
private func testPermissionWait() {
    let start = Date(timeIntervalSinceReferenceDate: 1000)
    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    func lost() -> PermissionWait {
        var wait = PermissionWait()
        checkGuide(wait.missing(wasManaging: true, now: at(0)) == nil && !wait.isKnown, "One look is not enough")
        return wait
    }
    var wait = lost()
    checkGuide(wait.missing(wasManaging: false, now: at(2)) == .lost && wait.isKnown, "Still missing: now it is said")
    for seconds in [4, 6, 8, 60] { checkGuide(wait.missing(wasManaging: false, now: at(TimeInterval(seconds))) == nil, "Once") }
    checkGuide(wait.shortcutRefused() == .reason, "The first shortcut afterwards says why it did nothing")
    for _ in 1...3 { checkGuide(wait.shortcutRefused() == nil, "Not every one") }
    checkGuide(wait.missing(wasManaging: false, now: at(62)) == nil, "Nor the look after it")

    // A shortcut before the second look: that is when the user notices, so it is said at once, and only then.
    wait = lost()
    checkGuide(wait.shortcutRefused() == .lost && wait.isKnown, "The shortcut reports the loss")
    checkGuide(wait.missing(wasManaging: false, now: at(2)) == nil && wait.shortcutRefused() == nil, "And that is all")
    // The shortcut can come before the host has looked at all.
    wait = PermissionWait()
    checkGuide(wait.shortcutRefused() == .lost && wait.missing(wasManaging: true, now: at(0)) == nil
               && wait.missing(wasManaging: false, now: at(2)) == nil && wait.shortcutRefused() == nil, "Before the first look")

    // At the start the window and the panel ask for the permission, so its loss is no news.
    wait = PermissionWait()
    checkGuide(wait.missing(wasManaging: false, now: at(0)) == nil && wait.isKnown
               && wait.missing(wasManaging: false, now: at(2)) == nil, "Never there")
    checkGuide(wait.shortcutRefused() == .reason && wait.shortcutRefused() == nil, "A shortcut says why")

    // macOS's no can be an old one.
    wait = PermissionWait()
    checkGuide(!wait.offersRestart(now: at(0)), "Nothing is missing")
    _ = wait.missing(wasManaging: true, now: at(0))
    _ = wait.missing(wasManaging: false, now: at(8))
    checkGuide(!wait.offersRestart(now: at(8)) && wait.offersRestart(now: at(10)) && wait.offersRestart(now: at(500)),
               "Ten seconds after the first look, not after the last")
}

/// Every place says the same reason and offers what helps against it.
@MainActor
private func testAccessProblems() {
    checkGuide(AccessProblem.of(.none, isReplaced: false) == .notAllowed && AccessProblem.of(.chosenApps, isReplaced: false) == .chosenApps
               && AccessProblem.of(.all, isReplaced: false) == .notAllowed, "macOS says yes but the apps refuse: not allowed")
    for access in [Permission.Access.none, .chosenApps, .all] {
        checkGuide(AccessProblem.of(access, isReplaced: true) == .replaced, "Only a restart helps, whatever System Settings shows: \(access)")
    }
    checkGuide(Set(AccessProblem.allCases.map(L.accessSentence)).count == 3 && Set(AccessProblem.allCases.map(L.permissionLost)).count == 3
               && Set(AccessProblem.allCases.map { L.accessMessage($0, offersRestart: false) }).count == 3, "Three reasons")

    let defaults = UserDefaults(suiteName: "WorkspaceMenuTests-\(UUID().uuidString)")!
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .integrated
    model.connection = .offline
    model.problem = .accessibility
    model.setMouseSideButtons(.workspaces)
    func rows() -> [HealthCheck] { model.health.checks(model.healthContext()) }
    func row(_ id: String) -> HealthCheck { rows().first { $0.id == id }! }
    func mouse() -> HealthCheck {
        var context = model.healthContext()
        context.engine = .running
        return HealthModel.mouseCheck(context)
    }
    for (access, wasReplaced, problem) in [(Permission.Access.none, false, AccessProblem.notAllowed), (.chosenApps, false, .chosenApps),
                                           (.all, true, .replaced), (.none, true, .replaced)] {
        model.noteAccess(access, isReplaced: wasReplaced)
        let sentence = L.accessSentence(problem)
        checkGuide(model.accessProblem == problem && model.liveStatus(stageManager: true) == sentence, "\(problem): the status")
        checkGuide(row("engine").detail == sentence, "\(problem): the engine's row, \(row("engine").detail)")
        checkGuide((row("accessibility").detail == sentence) == (problem != .notAllowed)
                   && (mouse().detail == sentence) == (problem != .notAllowed), "\(problem): Health's rows")
        // Restart comes first where nothing else helps.
        let isReplaced = problem == .replaced
        switch model.accessFix.action {
        case .relaunch: checkGuide(isReplaced, "\(problem): a restart")
        case .openAccessibilitySettings: checkGuide(!isReplaced, "\(problem): System Settings")
        default: checkGuide(false, "\(problem): \(model.accessFix)")
        }
        checkGuide(row("accessibility").fix == (isReplaced ? .restart : .openAccessibility)
                   && mouse().fix == (isReplaced ? .restart : .openAccessibility), "\(problem): what helps")
        checkGuide([row("accessibility").fixTitle, mouse().fixTitle].allSatisfy { $0 == model.accessFix.title }, "\(problem): its name")

        // After ten seconds every place that asks for the permission says that a restart may help.
        checkGuide(row("accessibility").link == nil, "\(problem): not at once")
        let before = row("accessibility").detail
        model.accessOffersRestart = true
        checkGuide((row("accessibility").link == .restart) == !isReplaced && (row("accessibility").detail != before) == !isReplaced,
                   "\(problem): \(row("accessibility").detail)")
        checkGuide((L.accessMessage(problem, offersRestart: true) != L.accessMessage(problem, offersRestart: false)) == (problem == .notAllowed),
                   "\(problem): the panel")
        model.accessOffersRestart = false
    }
    checkGuide(L.accessTitle(.replaced) != L.accessTitle(.notAllowed) && L.accessTitle(.chosenApps) == L.accessTitle(.notAllowed),
               "The panel asks for a restart or for the permission")

    // The report names the reason in the same words on every system.
    model.noteAccess(.all, isReplaced: true)
    let report = HealthModel.diagnosticReport(version: "3", build: "1", macOS: "27.3", architecture: "arm64", context: model.healthContext(),
                                              connection: .offline, settings: WindowModeSettings(), displays: [], checks: rows())
    checkGuide(report.contains("accessibility: false (app replaced on disk)")
               && report.contains("accessibility [error] Accessibility permission: not granted (app replaced on disk)"), report)
}

/// The message that the permission is gone also says what quitting would do now. It is longer than one line, so it has to be
/// readable wherever it appears. Measured by text, as no panel can be made off the main thread.
@MainActor
private func testLossMessage() {
    let language = AppLanguage.current
    defer { AppLanguage.current = language }
    func lines(_ text: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
        func height(_ text: String) -> CGFloat {
            NSAttributedString(string: text, attributes: [.font: font])
                .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin).height
        }
        return (height(text) / height("x")).rounded()
    }
    for chosen in [AppLanguage.english, .chinese] {
        AppLanguage.current = chosen
        for problem in AccessProblem.allCases {
            let text = L.permissionLost(problem)
            // The panel's message row: the text beside an icon, two lines at most.
            let panel = lines(text, DS.NSFonts.caption, DS.Width.panel - 2 * DS.Space.l - 16 - 2 * DS.Space.s)
            checkGuide(panel <= 2, "\(chosen), \(problem): \(panel) lines in the panel")
            let isLong = problem != .replaced
            checkGuide((Hud.wrapped(text) != nil) == isLong && Hud.duration(text) == (isLong ? 6 : Hud.visible), "\(chosen), \(problem): the heads-up")
            if let size = Hud.wrapped(text) {
                checkGuide(size.width + 2 * DS.Space.xl + 20 + DS.Space.m <= Hud.maxWidth, "\(chosen), \(problem): \(size)")
                checkGuide(lines(text, .systemFont(ofSize: 13, weight: .medium), size.width - 4) == 2
                           && size.height >= 2 * NSFont.systemFont(ofSize: 13, weight: .medium).boundingRectForFont.height * 0.8,
                           "\(chosen), \(problem): two lines, \(size)")
            }
        }
        checkGuide(L.permissionLost(.notAllowed).contains(tr("before you quit", "再退出")), "What quitting would do")
        checkGuide(L.permissionLost(.replaced).contains(tr("Restart it", "重新启动")), "What helps after an update")
        checkGuide(L.accessMessage(.chosenApps, offersRestart: false).contains(tr("all of them", "所有 App")), "Chosen apps are not enough")
        checkGuide(Hud.wrapped(L.permissionGranted) == nil && Hud.duration(L.permissionGranted) == Hud.visible, "Other messages stay as they were")
    }
}

/// macOS keeps newly opened apps from a WorkspaceMenu whose files were replaced while it runs.
private func testReplacedFiles() {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenuTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let app = folder.appendingPathComponent("app"), new = folder.appendingPathComponent("new")
    func replaced(since before: AppFiles?) -> Bool { AppFiles.wasReplaced(before, now: AppFiles(path: app.path)) }
    try? Data("one".utf8).write(to: app)
    let launch = AppFiles(path: app.path)
    checkGuide(launch != nil && !replaced(since: launch), "The same file")
    try? FileManager.default.moveItem(at: app, to: new)
    checkGuide(!replaced(since: launch), "Moved away is not replaced")
    try? FileManager.default.moveItem(at: new, to: app)
    checkGuide(!replaced(since: launch), "And back")
    try? Data("two".utf8).write(to: new)
    _ = try? FileManager.default.replaceItemAt(app, withItemAt: new)
    checkGuide(replaced(since: launch), "Another file of the same size")
    checkGuide(!replaced(since: nil), "Nothing to compare with")
}
