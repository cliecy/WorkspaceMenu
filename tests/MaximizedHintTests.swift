import AppKit
import SwiftUI

// A maximized window that covers others: when coming back to it is announced (injected clock), what ⌥F announces,
// the panel's line and its button, and that no text is cut.

private func checkMax(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/MaximizedHintTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testMaximizedHint() {
    testReturnWatch()
    testKeyAndCommand()
    testMessages()
    testLine()
    testNothingIsCut()
    AppLanguage.current = .english
    print("PASS: a maximized window that covers others is announced on return, and the panel restores it")
}

private func testReturnWatch() {
    let all: Set<String> = ["1", "2", "3"]
    var watch = ReturnWatch()
    var now: TimeInterval = 1000
    func see(_ visible: Set<String>, after seconds: TimeInterval = 0) -> Set<String> {
        now += seconds
        return watch.observe(all: all, visible: visible, now: now)
    }
    checkMax(see(["3"]).isEmpty, "Launch is not a return")
    checkMax(see(["1"], after: 5).isEmpty, "1 was hidden for five seconds only")
    checkMax(see(["3"], after: 60).isEmpty, "Exactly a minute away is not more than a minute")
    checkMax(see(["1"], after: 61) == ["1"], "1 was away for 61 seconds")
    checkMax(see(["3"], after: 61) == ["3"], "Away for more than a minute")
    checkMax(see(["3"]).isEmpty && see(["3"], after: 600).isEmpty, "Once per return, however long it then shows")
    checkMax(see(["1"]).isEmpty == false && see(["3"], after: 59).isEmpty, "A quick look elsewhere is no absence")
    // Snapshots while it is away don't restart the minute.
    _ = see(["1"]); _ = see(["1"], after: 30); _ = see(["2"], after: 25)
    checkMax(see(["3"], after: 10) == ["3"], "65 seconds over several snapshots")

    // The screen: asleep or locked and back, whatever time passed, once.
    func wake(locked: Bool = false, paused: Bool = false) -> Bool { watch.screenReturned(locked: locked, paused: paused, now: now) }
    checkMax(!wake(), "Waking without an absence is nothing")
    watch.screenLeft()
    checkMax(see(["3"], after: 5).isEmpty, "Nothing while the screen is off")
    checkMax(!wake(locked: true) && see(["3"]).isEmpty, "Woke to the lock screen: not yet")
    checkMax(wake() && see(["3"]) == ["3"], "Unlocked with 3 showing")
    // The engine can need a few seconds to find the windows again, so the return stays open until it is announced.
    checkMax(see(["3"], after: 5) == ["3"], "Still open while nothing was said")
    watch.settled()
    checkMax(!wake() && see(["3"]).isEmpty, "Announced: unlock and wake together count once")
    watch.screenLeft()
    checkMax(wake() && see(["3"], after: 13).isEmpty && see(["3"]).isEmpty, "Open for twelve seconds at most")
    watch.screenLeft()
    checkMax(wake() && see(["3"]) == ["3"] && see(["1"], after: 2).isEmpty, "1 did not show at the unlock")
    checkMax(see(["3"], after: 2).isEmpty, "Left and came back at once: the unlock no longer counts")
    watch.screenLeft(); watch.screenLeft()
    checkMax(wake(), "Woke without a lock")
    watch.screenLeft()
    checkMax(see(["3"]).isEmpty, "Off again before the message: nothing")
    // Paused: neither then nor when tiling resumes.
    checkMax(!wake(paused: true) && see(["3"]).isEmpty, "Woke while paused")
    watch.screenLeft()
    checkMax(wake(), "Woke")
    watch.settled()
    checkMax(see(["3"]).isEmpty, "Paused before the message, then resumed")
    // Woke before the first snapshot: still launch.
    var fresh = ReturnWatch()
    fresh.screenLeft()
    _ = fresh.screenReturned(locked: false, paused: false, now: 0)
    checkMax(fresh.observe(all: all, visible: ["3"], now: 0).isEmpty, "The first snapshot is never a return")
    let first = ReturnWatch.now()
    checkMax(first > 0 && ReturnWatch.now() >= first, "The clock runs")
}

private func testKeyAndCommand() {
    checkMax(MaximizedWindow.restoreCommand(7) == ["fullscreen", "off", "--window-id", "7"], "The button never toggles")
    checkMax(MaximizedWindow.key(in: ["alt-f": ["fullscreen"], "alt-t": ["layout floating tiling"]]) == "⌥F", "⌥F")
    checkMax(MaximizedWindow.key(in: ["alt-shift-f": ["fullscreen --no-outer-gaps"]]) == "⌥⇧F", "Options are fine")
    checkMax(MaximizedWindow.key(in: ["alt-f": ["fullscreen on"], "alt-g": ["macos-native-fullscreen"],
                                      "alt-h": ["fullscreen off"], "alt-j": ["fullscreen --window-id 3"]]) == nil,
             "Keys that don't toggle the focused window are not named")
    checkMax(MaximizedWindow.key(in: [:]) == nil, "No key")
}

private let builtIn = "Built-in"
private func space(_ name: String, visible: Bool = false, focus: Bool = false, screen: Int = 1,
                   maximized: MaximizedWindow? = nil) -> Workspace {
    var space = Workspace(screen: screen, name: name, visible: visible, focus: focus, display: builtIn)
    space.maximized = maximized
    return space
}

@MainActor
private func testMessages() {
    let suite = "WorkspaceMenu.maximized.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try! Data("[mode.main.binding]\nalt-f = 'fullscreen'\n".utf8).write(to: home.appendingPathComponent(".aerospace.toml"))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }
    let config = ConfigService()
    config.environment = [:]
    config.home = home
    config.validate = { _ in nil }
    config.loadNow()
    let feedback = FeedbackCenter()
    var surface = FeedbackCenter.Surface.none, enabled = true
    feedback.surface = { surface }
    feedback.hudEnabled = { enabled }
    var hud: [String] = [], keys: [FeedbackCenter.KeyAction?] = [], durations: [TimeInterval?] = []
    feedback.hud = { text, _, _ in hud.append(text); keys.append(nil); durations.append(nil) }
    feedback.hudWithKey = { text, _, _, key, duration in hud.append(text); keys.append(key); durations.append(duration) }
    let model = AppModel(config: config, health: HealthModel(), feedback: feedback, defaults: defaults)
    model.engine = .integrated
    model.connection = .online
    var now: TimeInterval = 0
    model.clock = { now }
    let music = MaximizedWindow(id: 31, app: "YouTube Music", covered: 2, focused: true)
    let back = FeedbackCenter.KeyAction(key: "⌥F", label: "还原")
    func show(_ spaces: [Workspace], after seconds: TimeInterval) {
        now += seconds
        model.spaces = spaces
        model.noteReturns()
    }
    let away = [space("1", visible: true, focus: true), space("3", maximized: music)]
    let here = [space("1"), space("3", visible: true, focus: true, maximized: music)]
    AppLanguage.current = .chinese

    show(here, after: 0)
    checkMax(hud.isEmpty, "Nothing at launch")
    show(away, after: 1); show(here, after: 30)
    checkMax(hud.isEmpty, "Nothing after half a minute")
    show(away, after: 1); show(here, after: 61)
    checkMax(hud == ["YouTube Music 已最大化，盖住了 2 个窗口"] && keys == [back], "Back after a minute: \(hud) \(keys)")
    checkMax(durations == [4], "Long enough to read on arrival")
    show(here, after: 300)
    checkMax(hud.count == 1, "Once per return")
    show([space("1", visible: true, focus: true), space("3")], after: 1)
    show([space("1"), space("3", visible: true, focus: true)], after: 61)
    checkMax(hud.count == 1, "Nothing covered: no message")

    // Without the focus the key would act on another window, and in another key mode it does nothing.
    var unfocused = music
    unfocused.focused = false
    show(away, after: 1)
    show([space("1"), space("3", visible: true, focus: true, maximized: unfocused)], after: 61)
    checkMax(hud.count == 2 && keys.last == .some(nil), "Not focused: no key")
    model.keyMode = "resize"
    show(away, after: 1); show(here, after: 61)
    checkMax(hud.count == 3 && keys.last == .some(nil), "Another key mode: no key")
    model.keyMode = "main"

    // The screen came back with workspaces on two displays: one message, for the focused one.
    let mail = MaximizedWindow(id: 51, app: "Mail", covered: 1)
    let two = [space("5", visible: true, screen: 2, maximized: mail), space("3", visible: true, focus: true, maximized: music)]
    show(two, after: 1)
    model.returnWatch.screenLeft()
    checkMax(model.returnWatch.screenReturned(locked: false, paused: false, now: now), "Unlocked")
    show(two, after: 5)
    checkMax(hud.count == 4 && hud.last == "YouTube Music 已最大化，盖住了 2 个窗口", "One message, the focused workspace: \(hud)")

    // After the unlock the engine finds the windows a little later: announced then, once.
    model.returnWatch.screenLeft()
    _ = model.returnWatch.screenReturned(locked: false, paused: false, now: now)
    show([space("1"), space("3", visible: true, focus: true)], after: 1)
    show(here, after: 3); show(here, after: 1)
    checkMax(hud.count == 5, "Windows found late: \(hud)")
    // Maximizing right after the unlock says only that.
    model.returnWatch.screenLeft()
    _ = model.returnWatch.screenReturned(locked: false, paused: false, now: now)
    show([space("1"), space("3", visible: true, focus: true)], after: 1)
    model.windowMaximizedChanged(31, app: "YouTube Music", maximized: true, focused: true)
    show(here, after: 1)
    checkMax(hud.count == 6 && hud.last == "YouTube Music 已最大化", "One message, not two: \(hud)")

    // A native fullscreen Space hides the workspace of its display; leaving it is a return.
    let video = FullscreenSpace(windowId: 9, nativeWindowId: nil, originWorkspace: "3", title: "", screen: 1, appName: "TV",
                                pid: 9, visible: true, focused: true)
    model.fullscreenSpaces = [video]
    show(here, after: 1)
    model.returnWatch.screenLeft()
    _ = model.returnWatch.screenReturned(locked: false, paused: false, now: now)
    show(here, after: 1)
    checkMax(hud.count == 6, "Unlocked with native fullscreen in front")
    model.fullscreenSpaces = []
    show(here, after: 70)
    checkMax(hud.count == 7, "Back from native fullscreen")

    // Paused: snapshots stop, and nothing is said.
    show(away, after: 1)
    model.connection = .paused
    show(here, after: 61)
    checkMax(hud.count == 7, "Paused")
    model.connection = .online

    // ⌥F: maximizing says so with the key, going back says nothing.
    model.windowMaximizedChanged(31, app: "YouTube Music", maximized: true, focused: true)
    checkMax(hud.count == 8 && hud.last == "YouTube Music 已最大化" && keys.last == back, "⌥F: \(hud) \(keys)")
    checkMax(durations.last == .some(nil), "As long as other messages")
    model.windowMaximizedChanged(31, app: "YouTube Music", maximized: false, focused: true)
    checkMax(hud.count == 8, "Restoring is visible by itself")
    model.windowMaximizedChanged(31, app: "", maximized: true, focused: false)
    checkMax(hud.last == "窗口 已最大化" || hud.last == "窗口已最大化", "No app name: \(hud)")
    checkMax(keys.last == .some(nil), "Another window than the focused one: no key")

    // The panel's message row while it is open; the setting turns only the heads-up off.
    enabled = false
    let quiet = hud.count
    model.windowMaximizedChanged(31, app: "YouTube Music", maximized: true, focused: true)
    show(away, after: 1); show(here, after: 61)
    checkMax(hud.count == quiet, "The setting turns the messages off")
    surface = .panel
    show(away, after: 1); show(here, after: 61)
    checkMax(feedback.current?.text == "YouTube Music 已最大化，盖住了 2 个窗口" && feedback.current?.keyAction == back
             && hud.count == quiet, "In the open panel")
    feedback.clear()

    AppLanguage.current = .english
    checkMax(L.maximizedCovers("Mail", 1) == "Mail is maximized and covers 1 window"
             && L.maximizedCovers("Mail", 2) == "Mail is maximized and covers 2 windows"
             && L.windowMaximized("Mail") == "Mail is maximized" && L.restoreWindow == "Restore", "English")
}

@MainActor
private func testLine() {
    let music = MaximizedWindow(id: 31, app: "YouTube Music", covered: 2)
    checkMax(MaximizedLine.window(space("3", maximized: music), connection: .online) == music, "The line needs no absence, nor a visible workspace")
    checkMax(MaximizedLine.window(space("3"), connection: .online) == nil, "Nothing covered")
    checkMax(MaximizedLine.window(space("3", maximized: music), connection: .paused) == nil, "Paused")
    var parked = music
    parked.restorable = false
    checkMax(MaximizedLine.window(space("3", maximized: parked), connection: .online) == nil, "No button that can't work")
    let marked = Workspace.markingMaximized([space("1"), space("3")], ["3": music])
    checkMax(marked.map(\.maximized) == [nil, music], "Each workspace gets its own")
}

@MainActor
private func testNothingIsCut() {
    let room = DS.Width.panel - 2 * DS.Space.l
    func width(_ text: String) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: DS.NSFonts.caption]).size().width)
    }
    for language in [AppLanguage.english, .chinese] {
        AppLanguage.current = language
        // Icon, gaps, text and the button.
        let around = 14 + 3 * DS.Space.s + width(L.restoreWindow)
        let usual = around + width(L.maximizedCovers("YouTube Music", 12))
        checkMax(usual <= room, "\(language): one line at 460 points (\(usual))")
        let long = width(L.maximizedCovers("Microsoft Remote Desktop Beta for Mac (Preview)", 12))
        checkMax(long <= 1.8 * (room - around), "\(language): a long name fits the two lines (\(long))")
        // The message, with its key.
        for app in ["YouTube Music", "Visual Studio Code - Insiders"] {
            // Measured by text, as this runs off the main thread, where no panel can be made: margins, icon, text, key cap, word.
            func wide(_ text: String, _ font: NSFont) -> CGFloat {
                ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width) + 4
            }
            let size = 2 * DS.Space.xl + 20 + DS.Space.m + wide(L.maximizedCovers(app, 12), .systemFont(ofSize: 13, weight: .medium))
                + DS.Space.l + wide(" ⌃⌥⇧F ", .monospacedSystemFont(ofSize: 12, weight: .medium)) + DS.Space.xs
                + wide(L.restoreWindow, .systemFont(ofSize: 13))
            checkMax(size <= Hud.maxWidth, "\(language): the heads-up is not cut (\(app): \(size))")
        }
    }
}
