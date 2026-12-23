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
        for override in [false, true] {
            checkGuide(!GuidedPermission.steps(permission, protectionOverride: override).isEmpty, "Steps for \(permission)")
        }
    }
    checkGuide(GuidedPermission.steps(.screenRecording, protectionOverride: false)
               == GuidedPermission.steps(.screenRecording, protectionOverride: true),
               "Screen Recording keeps its pane on macOS 27.3")
    checkGuide(GuidedPermission.steps(.screenRecording, protectionOverride: false).contains("+"), "Add with + below the list")
    checkGuide(GuidedPermission.steps(.screenRecording, protectionOverride: false).split(separator: "\n").first?.contains("+") == false,
               "Turning on the listed entry comes before adding it with +")
    for permission in [GuidedPermission.accessibility, .screenRecording] {
        checkGuide(GuidedPermission.oldEntry(permission).contains("−"), "Remove an old entry with − for \(permission)")
    }

    // Both guides: the steps and the old-entry line; Screen Recording adds the restart. (Building the AppKit views
    // here would wait for the main thread, which this test binary leaves to dispatchMain.)
    for override in [false, true] {
        let accessibility = GuidedPermission.accessibility.rows(protectionOverride: override)
        let screen = GuidedPermission.screenRecording.rows(protectionOverride: override)
        checkGuide(accessibility == [.text(GuidedPermission.steps(.accessibility, protectionOverride: override), secondary: false),
                                     .text(GuidedPermission.oldEntry(.accessibility), secondary: true)], "Accessibility rows: \(accessibility)")
        checkGuide(screen == [.text(GuidedPermission.steps(.screenRecording, protectionOverride: override), secondary: false),
                              .text(GuidedPermission.oldEntry(.screenRecording), secondary: true),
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
    print("PASS: the permission guide for Accessibility and Screen Recording")
}
