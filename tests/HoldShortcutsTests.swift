import AppKit

// Hold a modifier or a mouse button to see the shortcuts: when the panel shows, what it lists and how it fits.

private func checkHold(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/HoldShortcutsTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testHoldShortcuts() {
    let language = AppLanguage.current
    defer { AppLanguage.current = language }
    AppLanguage.current = .english
    testHoldHint()
    testHoldSettings()
    testHoldController()
    testDroppedKeys()
    testHeldBindings()
    testCollapsing()
    testSheetFit()
    testHoldMouseAction()
}

// MARK: When it shows

private func held(_ trigger: NSEvent.ModifierFlags = .option) -> HoldHint {
    var hint = HoldHint()
    _ = hint.setTrigger(trigger)
    return hint
}

private func testHoldHint() {
    // Hold, show, let go.
    var hint = held()
    checkHold(hint.flagsChanged(.option, buttonDown: false) == .wait && hint.phase == .waiting, "Holding ⌥ starts the delay")
    checkHold(hint.delayPassed(flags: .option, interrupted: false, available: true) == .show(.option), "It shows after the delay")
    checkHold(hint.check(flags: .option, interrupted: false) == .none, "Holding on changes nothing")
    checkHold(hint.flagsChanged([], buttonDown: false) == .end && hint.phase == .idle, "Letting go hides it")

    // Early release.
    checkHold(hint.flagsChanged(.option, buttonDown: false) == .wait && hint.flagsChanged([], buttonDown: false) == .end,
              "Letting go early stops the delay")
    checkHold(hint.delayPassed(flags: [], interrupted: false, available: true) == .none, "A late delay does nothing")

    // A key, mouse press, drag or scroll during the wait and while showing: gone until the modifier is released.
    _ = hint.flagsChanged(.option, buttonDown: false)
    checkHold(hint.input() == .end && hint.phase == .blocked, "⌥1 never shows the panel")
    checkHold(hint.delayPassed(flags: .option, interrupted: false, available: true) == .none
              && hint.flagsChanged([.option, .shift], buttonDown: false) == .none && hint.input() == .none, "It stays away during this hold")
    checkHold(hint.flagsChanged([], buttonDown: false) == .none && hint.flagsChanged(.option, buttonDown: false) == .wait, "The next hold works")
    _ = hint.delayPassed(flags: .option, interrupted: false, available: true)
    checkHold(hint.input() == .end && hint.phase == .blocked, "A key press hides it")

    // A press no monitor saw, and a mouse button that was already down (dragging a window, then ⌥ for every slot).
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    checkHold(hint.delayPassed(flags: .option, interrupted: true, available: true) == .end && hint.phase == .blocked, "Unseen press before showing")
    hint = held()
    checkHold(hint.flagsChanged(.option, buttonDown: true) == .none && hint.phase == .blocked, "⌥ during a drag belongs to the drag")

    // A second modifier restarts the wait, then changes what shows; more or fewer modifiers follow.
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    checkHold(hint.flagsChanged([.option, .shift], buttonDown: false) == .wait, "⇧ during the wait starts it over")
    checkHold(hint.delayPassed(flags: [.option, .shift], interrupted: false, available: true) == .show([.option, .shift]), "⌥⇧ shows ⌥⇧")
    checkHold(hint.flagsChanged(.option, buttonDown: false) == .show(.option)
              && hint.flagsChanged([.option, .control], buttonDown: false) == .show([.option, .control]), "It follows the modifiers")
    checkHold(hint.flagsChanged([.option, .control, .capsLock], buttonDown: false) == .none, "Caps lock is not one of them")
    checkHold(hint.flagsChanged(.control, buttonDown: false) == .end, "Letting go of ⌥ hides it though ⌃ is still down")
    checkHold(hint.flagsChanged([.control, .shift], buttonDown: false) == .none, "Other modifiers alone do nothing")

    // Nothing to show.
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    checkHold(hint.delayPassed(flags: .option, interrupted: false, available: false) == .end && hint.phase == .blocked, "Never an empty panel")

    // Lost key-up: at the delay, while showing, and on sleep or lock.
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    checkHold(hint.delayPassed(flags: [], interrupted: false, available: true) == .end && hint.phase == .idle, "Released unseen before showing")
    _ = hint.flagsChanged(.option, buttonDown: false)
    _ = hint.delayPassed(flags: .option, interrupted: false, available: true)
    checkHold(hint.check(flags: [], interrupted: false) == .end && hint.phase == .idle, "Released unseen while showing")
    _ = hint.flagsChanged(.option, buttonDown: false)
    _ = hint.delayPassed(flags: .option, interrupted: false, available: true)
    checkHold(hint.check(flags: .option, interrupted: true) == .end && hint.phase == .blocked, "Another app's shortcut while showing")
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    _ = hint.delayPassed(flags: .option, interrupted: false, available: true)
    checkHold(hint.reset() == .end && hint.phase == .idle && hint.flagsChanged(.option, buttonDown: false) == .wait, "Sleep hides it")

    // Off, and turned off while it shows.
    var off = HoldHint()
    checkHold(off.flagsChanged(.option, buttonDown: false) == .none && off.phase == .idle, "Off does nothing")
    _ = hint.delayPassed(flags: .option, interrupted: false, available: true)
    checkHold(hint.setTrigger(nil) == .end, "Turning it off hides it")

    // Two modifiers to hold.
    hint = held([.control, .option])
    checkHold(hint.flagsChanged(.option, buttonDown: false) == .none && hint.flagsChanged([.control, .option], buttonDown: false) == .wait,
              "⌃⌥ needs both")

    // The mouse button shows everything at once, also with the setting off, and a key press hides it.
    off = HoldHint()
    checkHold(off.mouseDown() == .show(nil) && off.mouseUp() == .end && off.phase == .idle, "Down shows, up hides")
    _ = off.mouseDown()
    checkHold(off.input() == .end && off.phase == .idle && off.input() == .none && off.mouseUp() == .none && off.phase == .idle,
              "A key hides it until the button is pressed again")
    _ = off.mouseDown()
    checkHold(off.check(flags: [], interrupted: false, mouseReleased: true) == .end && !off.mouse, "A lost button-up")
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    checkHold(hint.mouseDown() == .show(nil) && hint.flagsChanged([.option, .shift], buttonDown: true) == .none
              && hint.mouseUp() == .end && hint.phase == .blocked, "With ⌥ still down after the button, nothing flashes")

    // A key ends a button's hold, and the button-up never arrives.
    for unseen in [false, true] {
        hint = HoldHint()
        _ = hint.setTrigger(.option)
        _ = hint.mouseDown()
        checkHold((unseen ? hint.check(flags: [], interrupted: true) : hint.input()) == .end && !hint.mouse, "Hidden")
        checkHold(hint.flagsChanged(.option, buttonDown: true) == .none && hint.phase == .blocked, "Not while the button is still down")
        _ = hint.flagsChanged([], buttonDown: false)
        checkHold(hint.flagsChanged(.option, buttonDown: false) == .wait, "⌥ works again without the button-up")
        checkHold(hint.mouseUp() == .none && hint.phase == .waiting, "A late button-up changes nothing")
    }
    hint = held()
    _ = hint.flagsChanged(.option, buttonDown: false)
    _ = hint.mouseDown()
    checkHold(hint.input() == .end && hint.phase == .blocked, "With ⌥ down too, ⌥ has to be let go first")
}

// MARK: Settings

private func testDefaults() -> (UserDefaults, String) {
    let suite = "HoldShortcutsTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    AppLanguage.english.save(defaults) // A new model reads the language again.
    return (defaults, suite)
}

@MainActor
private func holdModel(_ defaults: UserDefaults) -> AppModel {
    let feedback = FeedbackCenter()
    feedback.hud = { _, _, _ in }
    feedback.hudEnabled = { false }
    feedback.surface = { .panel }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    model.hotkeys = HotkeyCenter(defaults: defaults)
    return model
}

@MainActor
private func testHoldSettings() {
    let (defaults, suite) = testDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = holdModel(defaults)
    checkHold(model.holdShortcuts && model.holdModifier == .option && model.holdDelay == .normal, "On with ⌥ by default, for upgrades too")
    model.hotkeys.set("panel", Shortcut(aerospace: "alt-p"))
    for integrated in [true, false] {
        model.engine = integrated ? .integrated : .companion
        model.noteAccess(.none)
        checkHold(!model.holdShortcutsWorks, "Not taught without Accessibility, integrated: \(integrated)")
        model.noteAccess(.all)
        checkHold(model.holdShortcutsWorks, "Taught with it, integrated: \(integrated)")
    }
    model.setHoldShortcuts(false)
    model.setHoldModifier(.control)
    model.setHoldDelay(.long)
    let again = holdModel(defaults)
    checkHold(!again.holdShortcuts && again.holdModifier == .control && again.holdDelay == .long, "The settings are stored")
    checkHold(model.feedback.performUndo() && model.holdDelay == .normal, "With Undo")
    defaults.set("hyper", forKey: AppModel.holdModifierKey)
    defaults.set("forever", forKey: AppModel.holdDelayKey)
    checkHold(holdModel(defaults).holdModifier == .option && holdModel(defaults).holdDelay == .normal, "Unknown values fall back")
    checkHold(HoldModifier(rawValue: "") == nil && HoldModifier(rawValue: "shift") == nil && HoldModifier([]) == nil, "Not a modifier to hold")
    checkHold(HoldModifier([.control, .option])?.rawValue == "ctrl-alt" && HoldModifier(rawValue: "ctrl-alt")?.symbols == "⌃⌥", "Combinations")
    checkHold(HoldDelay.short.seconds < HoldDelay.normal.seconds && HoldDelay.normal.seconds < HoldDelay.long.seconds, "Delays")

    checkHold(HoldModifier.mostUsed([.option, [.option, .shift], .control]) == .option, "⇧ variants count for their modifier")
    checkHold(HoldModifier.mostUsed([.option, [.control, .option], [.control, .option, .shift]])?.symbols == "⌃⌥", "Mostly ⌃⌥")
    checkHold(HoldModifier.mostUsed([.command, .option]) == .option && HoldModifier.mostUsed([.shift, []]) == nil, "A tie, and none")
}

// MARK: The controller

@MainActor
private final class MockSheet: ShortcutSheetShowing {
    var shown: [ShortcutSheet] = []
    var visible = false
    func show(_ sheet: ShortcutSheet) { shown.append(sheet); visible = true }
    func hide() { visible = false }
}

@MainActor
private func testHoldController() {
    let (defaults, suite) = testDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = holdModel(defaults)
    let panel = MockSheet()
    var running = 0
    var flags: NSEvent.ModifierFlags = []
    var lastPress: TimeInterval = 0
    var buttonDown = true
    let system = HoldShortcutsController.System(
        flags: { flags }, hardwareFlags: { flags }, keyDown: { false }, tap: { _ in nil }, buttonsDown: { false }, buttonDown: { _ in buttonDown }, lastPress: { _ in lastPress },
        monitor: { _, _ in running += 1; return [running] }, remove: { _ in running -= 1 })
    let hold = HoldShortcutsController(model: model, system: system, panel: panel)
    checkHold(running == 0, "Nothing runs before the window manager does")
    hold.sync(canRun: true)
    checkHold(running == 1, "Idle: only the modifier monitor")
    model.hotkeys.set("panel", Shortcut(aerospace: "alt-p"))

    flags = .option
    hold.flagsChanged(flags, at: 10)
    checkHold(running == 2 && !panel.visible, "Keys and mouse are watched during a hold only")
    hold.delayPassed()
    checkHold(panel.visible && panel.shown.last?.held == "⌥", "It shows")
    flags = [.option, .shift]
    hold.flagsChanged(flags, at: 11)
    checkHold(panel.shown.last?.held == "⌥⇧", "It follows ⇧")
    flags = []
    hold.check()
    checkHold(!panel.visible && running == 1, "A lost release: hidden, and nothing but the modifier monitor left")

    flags = .option
    hold.flagsChanged(flags, at: 20)
    lastPress = 20.2
    hold.delayPassed()
    checkHold(!panel.visible && running == 1 && hold.hint.phase == .blocked, "A press only the system counted")
    flags = []
    hold.flagsChanged(flags, at: 21)

    // No shortcut with this modifier; recording a shortcut.
    model.holdModifier = .command
    hold.sync(canRun: true)
    flags = .command
    hold.flagsChanged(flags, at: 30)
    hold.delayPassed()
    checkHold(!panel.visible, "No shortcut uses ⌘, so no empty panel")
    flags = []
    hold.flagsChanged(flags, at: 31)
    model.holdModifier = .option
    hold.sync(canRun: true)
    model.hotkeys.suspend(true)
    flags = .option
    hold.flagsChanged(flags, at: 40)
    hold.delayPassed()
    checkHold(!panel.visible, "Not while recording a shortcut")
    model.hotkeys.suspend(false)
    hold.flagsChanged([], at: 41)

    // Off.
    model.holdShortcuts = false
    hold.sync(canRun: true)
    checkHold(running == 0, "Off: no monitor")
    lastPress = 0
    hold.mouse(.middle)
    checkHold(panel.visible && panel.shown.last?.held == "" && running == 1, "The mouse button works with the setting off")
    buttonDown = false
    hold.check()
    checkHold(!panel.visible && running == 0, "A lost button-up")
    // A software mouse button the hardware never reports stays until its button-up.
    hold.mouse(.middle)
    hold.check()
    checkHold(panel.visible, "A software button stays")
    hold.mouse(nil)
    checkHold(!panel.visible && running == 0, "Until it goes up")
    hold.stop()
    hold.mouse(.middle)
    checkHold(!panel.visible, "Paused: the button does nothing")
}

/// A keyboard whose events other apps may drop: each source is told on its own what it gets to know.
@MainActor
private final class MockKeyboard: HoldKeyTapping {
    let panel = MockSheet()
    var clock: TimeInterval = 100
    var session: NSEvent.ModifierFlags = []
    var hardware: NSEvent.ModifierFlags = []
    var keyDown = false
    var lastPress: TimeInterval = 0
    var allowsTap = true
    var isListening = true
    private(set) var tapped: ((HoldKeyTap.Event) -> Void)?
    private(set) var hold: HoldShortcutsController!
    private let model: AppModel

    init(_ defaults: UserDefaults) {
        model = holdModel(defaults)
        model.hotkeys.set("panel", Shortcut(aerospace: "alt-p"))
        hold = HoldShortcutsController(model: model, system: .init(
            flags: { [unowned self] in session }, hardwareFlags: { [unowned self] in hardware },
            keyDown: { [unowned self] in keyDown }, now: { [unowned self] in clock },
            tap: { [unowned self] handler in
                guard allowsTap else { return nil }
                tapped = handler
                isListening = true
                return self
            },
            buttonsDown: { false }, buttonDown: { _ in true }, lastPress: { [unowned self] _ in lastPress },
            monitor: { _, _ in [] }, remove: { _ in }), panel: panel)
        hold.sync(canRun: true)
    }

    func stop() { tapped = nil }

    /// ⌥ goes down and everyone sees it.
    func optionDown(late: TimeInterval = 0) {
        clock += 1
        session = .option
        hardware = .option
        hold.flagsChanged(.option, at: clock - late)
    }

    /// ⌥ goes up and everyone sees it.
    func optionUp() {
        clock += 1
        session = []
        hardware = []
        tapped?(.modifiers([], at: clock))
        hold.flagsChanged([], at: clock)
    }

    func show() {
        optionDown()
        hold.delayPassed()
        checkHold(panel.visible, "A plain hold shows it")
    }
}

/// Another app's shortcut with ⌥: it drops the events, so no monitor hears of them and the system's state may be stale.
@MainActor
private func testDroppedKeys() {
    let (defaults, suite) = testDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let keys = MockKeyboard(defaults)
    let hold = keys.hold!, panel = keys.panel
    func idle(_ message: String, line: UInt = #line) {
        checkHold(!panel.visible && hold.hint.phase == .idle && keys.tapped == nil, message, line: line)
    }
    func blocked(_ message: String, line: UInt = #line) {
        checkHold(!panel.visible && hold.hint.phase == .blocked && keys.tapped != nil, message, line: line)
        keys.optionUp()
        idle(message + ", until ⌥ is up", line: line)
    }

    // A plain hold, and the next one.
    checkHold(keys.tapped == nil, "Nothing listens while no modifier is down")
    for _ in 0..<2 {
        keys.show()
        hold.check()
        checkHold(panel.visible && keys.tapped != nil, "It stays while ⌥ is held")
        keys.optionUp()
        idle("Letting go hides it")
    }

    // Both keys down and up before the delay. Only the tap hears of it; the system still says ⌥ is down.
    keys.optionDown()
    keys.tapped?(.key(down: true, flags: .option, at: keys.clock))
    keys.tapped?(.key(down: false, flags: .option, at: keys.clock))
    keys.tapped?(.modifiers([], at: keys.clock))
    hold.delayPassed()
    idle("⌥V pressed once and released")
    keys.show()
    keys.optionUp()

    // The same, and not even the tap heard anything: whichever state noticed the release counts.
    typealias State = ReferenceWritableKeyPath<MockKeyboard, NSEvent.ModifierFlags>
    let states: [(stale: State, right: State)] = [(\.session, \.hardware), (\.hardware, \.session)]
    for (stale, right) in states {
        keys.optionDown()
        keys.session = []
        keys.hardware = []
        keys[keyPath: stale] = .option
        hold.delayPassed()
        idle("Released before the delay, one state is stale")

        keys.show()
        keys[keyPath: right] = []
        hold.check()
        idle("Released while it shows, one state is stale")
    }

    // The release while it shows reaches only the tap.
    keys.show()
    keys.tapped?(.modifiers([], at: keys.clock))
    idle("A dropped release hides it")
    hold.check()
    idle("And a stale state doesn't bring it back")

    // A dropped key while ⌥ stays down: heard by the tap, or seen down by the state only.
    keys.optionDown()
    keys.tapped?(.key(down: true, flags: .option, at: keys.clock))
    hold.delayPassed()
    blocked("A dropped key before the delay")
    keys.show()
    keys.tapped?(.key(down: true, flags: .option, at: keys.clock))
    blocked("A dropped key while it shows")
    keys.optionDown()
    keys.tapped?(.key(down: false, flags: .option, at: keys.clock))
    blocked("Only the key's release was heard")
    keys.optionDown()
    keys.keyDown = true
    hold.delayPassed()
    keys.keyDown = false
    blocked("A key is down at the delay")
    keys.show()
    keys.keyDown = true
    hold.check()
    keys.keyDown = false
    blocked("A key goes down while it shows")

    // A key from before ⌥, still down or stuck in the system's state: letting it go is not a press.
    keys.keyDown = true
    keys.show()
    keys.tapped?(.key(down: false, flags: .option, at: keys.clock))
    hold.check()
    checkHold(panel.visible, "The last letter typed doesn't count")
    keys.tapped?(.key(down: true, flags: .option, at: keys.clock))
    keys.keyDown = false
    blocked("Its repeats do")

    // A release nobody heard, after a key: the next key without ⌥ tells.
    keys.optionDown()
    keys.tapped?(.key(down: true, flags: .option, at: keys.clock))
    keys.tapped?(.key(down: true, flags: nil, at: keys.clock))
    checkHold(hold.hint.phase == .blocked, "A posted key says nothing about ⌥")
    keys.tapped?(.key(down: true, flags: [], at: keys.clock))
    idle("Typing on without ⌥")
    keys.show()

    // ⇧ is heard before the system's state knows; an older report from a monitor changes nothing.
    let before = keys.clock
    keys.clock += 1
    keys.tapped?(.modifiers([.option, .shift], at: keys.clock))
    hold.check()
    checkHold(panel.shown.last?.held == "⌥⇧", "It follows ⇧")
    keys.tapped?(.modifiers([], at: keys.clock))
    hold.flagsChanged(.option, at: before)
    idle("A late report doesn't start a new hold")

    // The tap missed something, or came too late to know.
    keys.show()
    keys.tapped?(.lost)
    blocked("macOS turned the tap off")
    keys.show()
    keys.isListening = false
    hold.check()
    blocked("The tap is off")
    keys.optionDown(late: 0.5)
    hold.delayPassed()
    blocked("Heard of ⌥ too late to know what followed")

    // ⌥ held by software, as in remote control: the hardware never reports it.
    keys.optionDown()
    keys.hardware = []
    keys.optionUp()
    keys.clock += 1
    keys.session = .option
    hold.flagsChanged(.option, at: keys.clock)
    hold.delayPassed()
    hold.check()
    checkHold(panel.visible, "A software modifier shows it")
    keys.optionUp()
    idle("Until it goes up")

    // Without a tap it works as before.
    keys.allowsTap = false
    keys.show()
    keys.session = []
    hold.check()
    idle("No tap: the state still hides it")
    keys.allowsTap = true

    // The mouse button's panel: a dropped key hides it, modifiers don't matter.
    hold.mouse(.middle)
    keys.tapped?(.modifiers(.shift, at: keys.clock))
    hold.check()
    checkHold(panel.visible, "The mouse button shows it")
    keys.tapped?(.key(down: true, flags: [], at: keys.clock))
    idle("A dropped key hides the mouse button's panel")
    hold.mouse(nil)
    hold.mouse(.middle)
    hold.mouse(nil)
    idle("The button goes up")

    keys.show()
    hold.stop()
    idle("Paused")
}

// MARK: What it lists

private let bindings: [String: [String]] = {
    var result: [String: [String]] = [
        "alt-tab": ["workspace-back-and-forth"], "alt-f": ["fullscreen"], "alt-t": ["layout floating tiling"],
        "alt-slash": ["layout tiles accordion"], "alt-backslash": ["layout horizontal vertical"],
        "alt-h": ["focus left"], "alt-j": ["focus down"], "alt-k": ["focus up"], "alt-l": ["focus right"],
        "alt-shift-h": ["move left"], "alt-shift-j": ["move down"], "alt-shift-k": ["move up"], "alt-shift-l": ["move right"],
        "alt-minus": ["resize smart -50"], "alt-equal": ["resize smart +50"], "alt-shift-semicolon": ["mode service"],
    ]
    for number in 1...9 {
        result["alt-\(number)"] = ["workspace \(number)"]
        result["alt-shift-\(number)"] = ["move-node-to-workspace --focus-follows-window \(number)"]
    }
    return result
}()

private func sheet(_ bindings: [String: [String]], app: [String: Shortcut] = [:], mouse: MouseButtonBindings = .off,
                   mode: String = "main", held: NSEvent.ModifierFlags? = .option) -> ShortcutSheet {
    let catalogue = ShortcutCatalogue(bindings: mode == "main" ? bindings : [:], otherModes: mode == "main" ? [:] : [mode: bindings], app: app, unified: true)
    return ShortcutSheet(catalogue, mouse: mouse, mode: mode, held: held)
}

private func rows(_ sheet: ShortcutSheet, _ kind: ShortcutSheet.Kind) -> [String] {
    (sheet.groups.first { $0.kind == kind }?.rows ?? []).map { $0.keys.joined(separator: " | ") + " = " + $0.title }
}

private func testHeldBindings() {
    let app = [ModeAction.toggleAutomaticOnDemand.key: Shortcut(aerospace: "ctrl-alt-m")!, "panel": Shortcut(aerospace: "alt-p")!]
    let mouse = MouseButtonBindings(back: .previousWorkspace, middle: .holdShortcuts)
    let option = sheet(bindings, app: app, mouse: mouse)
    checkHold(option.groups.map(\.kind) == [.workspaces, .windows, .layout, .other, .mouse], "Groups in the order of use")
    checkHold(rows(option, .workspaces) == ["⌥1–⌥9 = Go to workspace 1–9", "⌥⇥ = Last used workspace"], "\(rows(option, .workspaces))")
    checkHold(rows(option, .windows).first == "⌥H J K L = Focus the window left, down, up, right" && rows(option, .windows).count == 2,
              "\(rows(option, .windows))")
    checkHold(rows(option, .layout).count == 4 && rows(option, .layout).contains("⌥/ = Next layout") && rows(option, .layout).first == "⌥F = Maximize or restore window", "\(rows(option, .layout))")
    checkHold(rows(option, .other) == ["⌥P = Open the panel"], "WorkspaceMenu's own shortcuts are listed")
    checkHold(rows(option, .mouse) == ["Back button = Previous workspace (by number)", "Middle button = Show shortcuts while held"], "Mouse buttons that do something")
    checkHold(option.more == [.init(symbols: "⇧", count: 14), .init(symbols: "⌃", count: 1)], "More one modifier further")

    let shift = sheet(bindings, app: app, held: [.option, .shift])
    checkHold(rows(shift, .workspaces) == ["⌥⇧1–⌥⇧9 = Move window to workspace 1–9 and follow it"], "\(rows(shift, .workspaces))")
    checkHold(rows(shift, .other).first?.contains("service") == true && shift.more.isEmpty, "\(rows(shift, .other))")
    checkHold(rows(sheet(bindings, app: app, held: [.control, .option]), .layout) == ["⌃⌥M = Keep layout on or off"],
              "The current name of the Keep layout shortcut")

    // Unused modifiers, and ones only used with more.
    checkHold(!sheet(bindings, app: app, mouse: mouse, held: .command).hasShortcuts, "Mouse buttons alone don't make a panel")
    let further = sheet(["alt-shift-1": ["workspace 1"]])
    checkHold(further.hasShortcuts && further.groups.isEmpty && further.more.count == 1, "⌥ alone points to ⌥⇧")

    // The user's own bindings: chained, launching, unknown, and a key we don't know.
    let own = sheet(["alt-enter": ["exec-and-forget open -na Ghostty"], "alt-b": ["exec-and-forget open '/Applications/Safari.app'"],
                     "alt-x": ["exec-and-forget ~/bin/x.sh now"], "alt-u": ["some-new-command --flag"], "alt-ö": ["close"],
                     "alt-left": ["focus --boundaries all-monitors-outer-frame left"]])
    let other = rows(own, .other)
    checkHold(other.contains("⌥↩ = Open Ghostty") && other.contains("⌥B = Open Safari") && other.contains("⌥X = Run x.sh: now"), "\(other)")
    checkHold(other.contains("⌥U = some-new-command --flag"), "Unknown commands as written")
    checkHold(rows(own, .windows) == ["⌥← = Focus the window left", "⌥Ö = Close window"], "\(rows(own, .windows))")

    // The service mode: its own keys whatever is held, and none of main's.
    let document = try! TOMLDocument("""
    mode.main.binding.alt-1 = 'workspace 1'
    [mode.service.binding]
    esc = ['reload-config', 'mode main']
    r = ['flatten-workspace-tree', 'mode main']
    """)
    let config = WorkspaceConfig(document)
    checkHold(config.otherModes == ["service": ["esc": ["reload-config", "mode main"], "r": ["flatten-workspace-tree", "mode main"]]]
              && config.bindings.count == 1, "Other modes are read from the config")
    let service = sheet(config.otherModes["service"]!, mode: "service")
    checkHold(service.heading == L.keys("service") && rows(service, .layout) == ["R = Reset the workspace layout, then Back to normal keys"]
              && rows(service, .other).count == 1, "\(service)")

    let everything = sheet(bindings, app: app, mouse: mouse, held: nil)
    checkHold(rows(everything, .workspaces).count == 3 && rows(everything, .layout).count == 5 && everything.more.isEmpty
              && everything.held.isEmpty, "The mouse button lists every group")
}

private func testCollapsing() {
    func goRows(_ map: [String: String]) -> [String] {
        rows(sheet(Dictionary(uniqueKeysWithValues: map.map { ($0.key, ["workspace \($0.value)"]) })), .workspaces)
    }
    checkHold(goRows(["alt-1": "1", "alt-2": "2", "alt-4": "4"]) == ["⌥1–⌥2 = Go to workspace 1–2", "⌥4 = Go to workspace 4"], "A gap ends a run")
    checkHold(goRows(["alt-8": "8", "alt-9": "9", "alt-0": "10"]) == ["⌥8–⌥0 = Go to workspace 8–10"], "⌥0 for workspace 10")
    checkHold(goRows(["alt-1": "mail", "alt-2": "2"]) == ["⌥1 = Go to workspace mail", "⌥2 = Go to workspace 2"]
              || goRows(["alt-1": "mail", "alt-2": "2"]).count == 2, "Another name is not a run")
    checkHold(goRows(["alt-a": "A", "alt-b": "B", "alt-c": "C", "alt-e": "E", "alt-z": "9"])
              == ["⌥letter = Go to workspace A–C, E", "⌥Z = Go to workspace 9"], "Letters")
    let chained = Dictionary(uniqueKeysWithValues: (1...3).map { ("alt-\($0)", ["move-node-to-workspace \($0)", "workspace \($0)"]) })
    checkHold(rows(sheet(chained), .workspaces) == ["⌥1–⌥3 = Move window to workspace 1–3 and follow it"], "Move, then go")
    let twice = sheet(["alt-h": ["focus left"], "alt-l": ["focus right"], "alt-left": ["focus left"], "alt-right": ["focus right"]])
    checkHold(rows(twice, .windows) == ["⌥H L | ⌥← → = Focus the window left, right"] && twice.groups[0].rows[0].count == 4, "\(rows(twice, .windows))")
    let uneven = sheet(["alt-h": ["focus left"], "alt-l": ["focus right"], "alt-left": ["focus left"]])
    checkHold(uneven.groups[0].rows.reduce(0) { $0 + $1.count } == 3, "No key is lost")
    checkHold(rows(sheet(["alt-1": ["workspace 1"]], app: ["workspace.go.1": Shortcut(aerospace: "alt-q")!]), .workspaces)
              == ["⌥1 | ⌥Q = Go to workspace 1"], "The same action on two keys is one line")
    // However it collapses, every shortcut is counted once.
    for flags in [NSEvent.ModifierFlags.option, [.option, .shift]] {
        let count = sheet(bindings, held: flags).groups.flatMap(\.rows).reduce(0) { $0 + $1.count }
        checkHold(count == bindings.keys.filter { Shortcut.modifiers(aerospace: $0) == flags }.count, "\(count) shortcuts")
    }
}

// MARK: How it fits

private func testSheetFit() {
    let displays = [CGSize(width: 1512, height: 944), CGSize(width: 2560, height: 1415), CGSize(width: 1080, height: 1895),
                    CGSize(width: 1280, height: 695)]
    var many = bindings
    for (index, key) in "abcdegimnopqrsuvwxyz".enumerated() { many["alt-\(key)"] = ["exec-and-forget open -a 'App number \(index)'"] }
    var hundreds = many
    for number in 1...20 {
        for modifier in ["alt", "alt-shift", "alt-ctrl", "alt-cmd", "ctrl", "cmd-ctrl"] {
            hundreds["\(modifier)-f\(number)"] = ["exec-and-forget open -a 'A long application name \(modifier) \(number)'"]
        }
    }
    let mouse = MouseButtonBindings(back: .previousWorkspace, forward: .nextWorkspace, middle: .holdShortcuts)
    let sheets = [sheet(bindings, mouse: mouse), sheet(bindings, held: [.option, .shift]), sheet(many, mouse: mouse),
                  sheet(bindings, mouse: mouse, held: nil), sheet(hundreds, mouse: mouse, held: nil), sheet(["alt-shift-1": ["workspace 1"]])]
    for scale in [CGFloat(1), 1.6] {
        let metrics = SheetFit.Metrics(scale: scale)
        for display in displays {
            for sheet in sheets {
                let fit = SheetFit(sheet, visible: display, metrics: metrics)
                let name = "\(display) x\(scale) \(sheet.held)"
                checkHold(fit.size.width <= display.width && fit.size.height <= display.height, "\(name) fits: \(fit.size)")
                let shown = fit.columns.flatMap(\.sections).flatMap(\.rows).reduce(0) { $0 + $1.count }
                checkHold(shown + fit.hidden == sheet.groups.flatMap(\.rows).reduce(0) { $0 + $1.count }, "\(name): shown and hidden add up")
                let used = fit.columns.map { $0.width }.reduce(0, +) + metrics.columnGap * CGFloat(max(0, fit.columns.count - 1))
                checkHold(used <= fit.size.width - metrics.padding * 2 + 0.5, "\(name): columns inside the panel")
                for column in fit.columns {
                    let height = column.sections.reduce(-metrics.sectionGap) {
                        $0 + metrics.sectionGap + metrics.header + $1.rows.reduce(0) { $0 + fit.height($1, metrics) }
                    }
                    checkHold(height <= fit.size.height - metrics.padding * 2 - metrics.heading, "\(name): a column inside the panel")
                }
            }
        }
    }
    let landscape = SheetFit(sheets[2], visible: displays[0]), portrait = SheetFit(sheets[2], visible: displays[2])
    checkHold(landscape.hidden == 0 && portrait.hidden == 0 && landscape.columns.count >= portrait.columns.count,
              "Columns by width: \(landscape.columns.count), \(portrait.columns.count)")
    let full = SheetFit(sheets[4], visible: displays[3])
    let kinds = full.columns.flatMap(\.sections).map(\.kind)
    checkHold(full.hidden > 0 && kinds.first == .workspaces && kinds.contains(.windows) && kinds.contains(.layout) && kinds.last == .mouse,
              "Too many: the most used groups stay, \(full.hidden) hidden")
    checkHold(SheetFit.hiddenText(full.hidden).contains("\(full.hidden)") && SheetFit.hiddenText(1).contains("Settings"), "It says how many and where")
    checkHold(SheetFit.caps(.init(keys: ["1", "2", "3", "4"], title: "")) == ["1", "2", "+2"], "Long key lists are cut")
}

// MARK: The mouse action

private func testHoldMouseAction() {
    let action = MouseButtonAction.holdShortcuts
    checkHold(action.rawValue == "hold-shortcuts" && MouseButtonAction(rawValue: "hold-shortcuts") == action, "Stored form")
    checkHold(action.isAvailable(integrated: true) && action.isAvailable(integrated: false), "Offered with both engines")
    checkHold(MouseSideButtonsMode.allCases.allSatisfy { mode in
        MouseButtonBindings.preset(mode).map { preset in MouseButton.usual.allSatisfy { preset[$0] != action } } ?? true
    }, "Not a default")
    let bindings = MouseButtonBindings(back: .previousWorkspace, middle: action)
    let data = try! JSONEncoder().encode(bindings)
    checkHold((try? JSONDecoder().decode(MouseButtonBindings.self, from: data)) == bindings, "Round trip")
    // 1.3.8 accepts pass, previous, next and key:<known action>; anything else keeps the normal click there.
    let stored = try! JSONDecoder().decode([String: String].self, from: data)
    checkHold(stored == ["back": "previous", "forward": "pass", "middle": "hold-shortcuts"], "Plain strings, so 1.3.8 reads the other buttons")

    let last = MouseButtonAction.lastWorkspace
    checkHold(last.rawValue == "last-workspace" && MouseButtonAction(rawValue: "last-workspace") == last, "Stored form")
    checkHold(last.isAvailable(integrated: true) && last.isAvailable(integrated: false), "Offered with both engines")
    checkHold(MouseSideButtonsMode.allCases.allSatisfy { mode in
        MouseButtonBindings.preset(mode).map { preset in MouseButton.usual.allSatisfy { preset[$0] != last } } ?? true
    }, "Not a default")
    let withLast = try! JSONEncoder().encode(MouseButtonBindings(back: last, forward: .nextWorkspace))
    checkHold((try? JSONDecoder().decode(MouseButtonBindings.self, from: withLast)) == MouseButtonBindings(back: last, forward: .nextWorkspace), "Round trip")
    // Like any value a version doesn't know, 2.0.3 reads it as the normal click and keeps the other buttons.
    checkHold(try! JSONDecoder().decode([String: String].self, from: withLast) == ["back": "last-workspace", "forward": "next", "middle": "pass"], "Plain strings")
    let newer = Data(#"{"back":"something-newer","forward":"next","middle":"pass"}"#.utf8)
    checkHold((try? JSONDecoder().decode(MouseButtonBindings.self, from: newer)) == MouseButtonBindings(forward: .nextWorkspace), "An unknown value keeps the normal click")
    // The names tell "by number" from "last used", and the keyboard's lists use the same ones.
    let language = AppLanguage.current
    defer { AppLanguage.current = language }
    for (chosen, names) in [(AppLanguage.english, ["Previous workspace (by number)", "Last used workspace"]),
                            (.chinese, ["上一个工作区（按编号）", "回到刚才的工作区"])] {
        AppLanguage.current = chosen
        checkHold([MouseButtonAction.previousWorkspace, last].map(\.ownTitle) == names, "\(chosen) mouse names")
        checkHold(["workspace prev", "workspace-back-and-forth"].map { BindingText.describe([$0]) } == names, "\(chosen) keyboard names")
    }
}
