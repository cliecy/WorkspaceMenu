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
    checkGuide(!GuidedPermission.accessibility.offersRestart && GuidedPermission.screenRecording.offersRestart,
               "Only Screen Recording offers a restart")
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

    // Both guides: the steps and the old-entry line; Screen Recording adds the restart. (Building the AppKit views
    // here would wait for the main thread, which this test binary leaves to dispatchMain.)
    for pane in Permission.Pane.allCases {
        let accessibility = GuidedPermission.accessibility.rows(pane: pane)
        let screen = GuidedPermission.screenRecording.rows(pane: pane, access: .chosenApps)
        checkGuide(accessibility == [.text(GuidedPermission.steps(.accessibility, pane: pane), secondary: false),
                                     .text(GuidedPermission.oldEntry(.accessibility, pane: pane), secondary: true)], "Accessibility rows: \(accessibility)")
        checkGuide(screen == [.text(GuidedPermission.steps(.screenRecording, pane: pane), secondary: false),
                              .text(GuidedPermission.oldEntry(.screenRecording, pane: pane), secondary: true),
                              .text(GuidedPermission.restartCaption, secondary: true),
                              .button(GuidedPermission.restartButton)], "Screen Recording rows: \(screen)")
    }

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
    print("PASS: the permission guide for Accessibility and Screen Recording, and the permission for chosen apps")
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
    checkGuide(GuidedPermission.accessibility.rows(pane: .protectionOverride, access: .chosenApps).count == 1, "Only the steps")

    let defaults = UserDefaults(suiteName: "WorkspaceMenuTests-\(UUID().uuidString)")!
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .integrated
    model.connection = .offline
    model.problem = .accessibility
    func panel() -> PanelBody { PanelBody.of(connection: model.connection, problem: model.problem, integrated: true, axTrusted: model.axTrusted) }
    func row() -> HealthCheck { model.health.checks(model.healthContext())[0] }
    model.noteAccess(.none)
    checkGuide(!model.axTrusted && !model.axChosenAppsOnly && panel() == .accessibility && row().status == .error, "Not allowed")
    model.noteAccess(.chosenApps)
    checkGuide(!model.axTrusted && model.axChosenAppsOnly && panel() == .accessibility, "Some apps are not enough")
    checkGuide(row().status == .error && row().detail == L.chosenAppsOnly && row().fix == .openAccessibility, "And Health says why")
    checkGuide(L.allowMessage(chosenAppsOnly: true) == L.chosenAppsOnly && L.allowMessage(chosenAppsOnly: false) != L.chosenAppsOnly,
               "So does the panel")
    // WorkspaceMenu was removed from the list: macOS says yes, but every app refuses.
    model.noteAccess(.all)
    checkGuide(!model.axTrusted && !model.axChosenAppsOnly && panel() == .accessibility && row().status == .error, "The engine knows better")
    model.connection = .connecting
    model.problem = .none
    model.noteAccess(.all)
    checkGuide(model.axTrusted && panel() == .connecting && row().status == .ok, "Allowed again")
}

/// What the user hears when the permission goes and comes back.
private func testPermissionWait() {
    var wait = PermissionWait.none
    checkGuide(!wait.missing(wasManaging: true) && wait == .unconfirmed, "One look is not enough")
    // Back at the next look: nobody noticed, so nothing is said about the return either.
    wait = .none
    checkGuide(!wait.missing(wasManaging: true) && wait.missing(wasManaging: false) && wait == .known, "Still missing: now it is said")
    checkGuide(!wait.missing(wasManaging: false) && wait == .known, "Once")
    // At the start the window and the panel ask for the permission, so its loss is no news, but its return is.
    wait = .none
    checkGuide(!wait.missing(wasManaging: false) && wait == .known && !wait.missing(wasManaging: false), "Never there")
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
