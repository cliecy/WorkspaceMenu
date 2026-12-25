import AppKit
import Carbon.HIToolbox

// Mouse buttons and the shortcuts they stand for: what is stored, what can be chosen, and a made-up mouse whose movement,
// second buttons, locks and pauses come in the middle of a hold. No tap, no pointer, no key of this Mac is touched.

private func check(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/MouseShortcutsTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

extension ShortcutSheet {
    init(bindings: [String: [String]], app: [String: Shortcut], mouse: MouseButtonBindings, held: NSEvent.ModifierFlags?,
         unified: Bool, notes: [String: String] = [:]) {
        self.init(ShortcutCatalogue(bindings: bindings, notes: ["main": notes], app: app, unified: unified), mouse: mouse, held: held)
    }
}

private func decode(_ json: String) -> MouseButtonBindings? { try? JSONDecoder().decode(MouseButtonBindings.self, from: Data(json.utf8)) }
private func stored(_ bindings: MouseButtonBindings) -> [String: String] {
    try! JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(bindings))
}
private func chord(_ keys: String, _ mode: String = "main") -> MouseButtonAction { .config(ConfigChord(mode: mode, keys: keys)) }
private func slot(_ text: String) -> MouseSlot { MouseSlot(rawValue: text)! }

/// The decoder of 2.x, as far as it matters: a dictionary of strings, three buttons, and the actions it knows.
private func readBy2x(_ data: [String: String]) -> [String: String] {
    let known = Set(["pass", "previous", "next", "last-workspace", "hold-shortcuts", "key:panel"] + ModeAction.bindable.map { "key:\($0.key)" })
    return Dictionary(uniqueKeysWithValues: ["back", "forward", "middle"].map { ($0, data[$0].flatMap { known.contains($0) ? $0 : nil } ?? "pass") })
}

private let config: [String: [String]] = [
    "alt-h": ["focus left"], "alt-j": ["focus down"], "alt-k": ["focus up"], "alt-l": ["focus right"],
    "alt-left": ["focus left"], "alt-1": ["workspace 1"], "alt-tab": ["workspace-back-and-forth"], "alt-slash": ["layout tiles accordion"],
    "alt-t": ["exec-and-forget open -a Ghostty"], "alt-shift-semicolon": ["mode service"],
]
private let service: [String: [String: [String]]] = ["service": ["esc": ["reload-config", "mode main"], "r": ["flatten-workspace-tree", "mode main"]]]

private func catalogue(_ bindings: [String: [String]] = config, app: [String: Shortcut] = [:], integrated: Bool = true) -> ShortcutCatalogue {
    ShortcutCatalogue(bindings: bindings, otherModes: service, notes: ["main": ["alt-t": "Terminal"]], app: app,
                      actions: ShortcutCatalogue.actions(integrated: integrated, workspaces: ["1", "2"]), unified: true)
}

@MainActor
func testMouseShortcuts() {
    let language = AppLanguage.current
    AppLanguage.current = .english
    defer { AppLanguage.current = language }

    // What 2.x stored comes back as it was, and goes out as it was.
    for values in [["back": "previous", "forward": "next", "middle": "pass"], ["back": "key:undo", "forward": "last-workspace", "middle": "hold-shortcuts"],
                   ["back": "key:panel", "forward": "key:all.cycle", "middle": "key:toggle-floating"]] {
        let json = String(decoding: try! JSONEncoder().encode(values), as: UTF8.self)
        check(decode(json).map(stored) == values, "Carried over: \(values)")
    }
    check(decode(#"{"back":"previous","forward":"next"}"#)?.mode == .workspaces && decode("{}") == .off, "Presets are recognized")

    // Everything new, there and back; 2.x reads the buttons it knows and takes the rest as a normal click.
    var bindings = MouseButtonBindings(back: chord("alt-shift-semicolon"), forward: .nextWorkspace, middle: .press(Shortcut(aerospace: "cmd-c")!))
    bindings[slot("shift-alt-back")] = chord("r", "my:mode")
    bindings.add(MouseTrigger(button: MouseButton(number: 5)!))
    bindings.setDirections(MouseTrigger(button: .forward), [.left: chord("alt-h"), .up: .press(Shortcut(aerospace: "ctrl-up")!)])
    let data = stored(bindings)
    check(data == ["back": "config:main:alt-shift-semicolon", "forward": "next", "middle": "press:cmd-#8", "alt-shift-back": "config:my:mode:r",
                   "button5": "pass", "forward.left": "config:main:alt-h", "forward.up": "press:ctrl-#126", "forward.down": "pass",
                   "forward.right": "pass"], "Stored form: \(data)")
    check(decode(String(decoding: try! JSONEncoder().encode(data), as: UTF8.self)) == bindings, "Round trip")
    check(readBy2x(data) == ["back": "pass", "forward": "next", "middle": "pass"], "2.x keeps the normal click for what it doesn't know")
    check(decode(#"{"back":"config:main:","forward":"press:hyper-#8","middle":"press:cmd-c","left":"next","button1":"next","alt-back.sideways":"next","button99":"next"}"#)
          == .off, "Nonsense is a normal click, and left and right can't be taken")
    check(ConfigChord(mode: "main", keys: "shift-alt-h") == ConfigChord(mode: "main", keys: "alt-shift-h"), "The order of modifiers doesn't matter")
    check(bindings.report == "back=config-shortcut forward=next middle=key-press alt-shift-back=config-shortcut button5=pass "
          + "forward.down=pass forward.left=config-shortcut forward.right=pass forward.up=key-press", "No keys or modes in the report: \(bindings.report)")
    check(bindings.triggers.map(\.title) == ["Back button", "Forward button", "Middle button", "⌥⇧ Back button", "Button 6"], "\(bindings.triggers.map(\.title))")

    // Rows come and go.
    let extra = MouseTrigger(button: .back, modifiers: .option)
    var rows = MouseButtonBindings.workspaces
    rows.add(extra)
    check(rows.has(extra) && rows.mode == .custom && rows[MouseSlot(extra)] == .passThrough, "A new row does nothing yet")
    rows.setDirections(extra, [:])
    check(rows.hasDirections(extra), "Directions without an action are on")
    rows.setDirections(extra, nil)
    check(!rows.hasDirections(extra) && rows.has(extra), "Off again, the row stays")
    rows.remove(extra)
    check(rows == .workspaces && rows.mode == .workspaces, "Without it, the preset again")

    // Modifiers: exactly these, or the button by itself; ⌘ always passes.
    rows = MouseButtonBindings(back: .previousWorkspace)
    rows[slot("alt-back")] = .shortcut("panel")
    rows[slot("shift-back")] = .passThrough
    func action(_ flags: CGEventFlags) -> MouseButtonAction? {
        MouseSideButtons.action(buttonNumber: 3, bindings: rows, modifiers: flags, enabled: true)
    }
    check(action([]) == .previousWorkspace && action(.maskAlternate) == .shortcut("panel") && action(.maskShift) == nil, "Each its own")
    check(action(.maskControl) == .previousWorkspace && action([.maskAlternate, .maskControl]) == .previousWorkspace, "As before 3.0")
    check(action([.maskCommand, .maskAlternate]) == nil && action([.maskAlternate, .maskAlphaShift, .maskNonCoalesced]) == .shortcut("panel"), "⌘ and Caps Lock")

    // The catalogue: every binding of every mode, main first, then every action of WorkspaceMenu.
    let list = catalogue(app: ["undo": Shortcut(aerospace: "ctrl-alt-z")!])
    check(list.modes == ["main", "service"] && list.config("main").count == config.count && list.config("service").count == 2, "Modes")
    check(list.title(chord("alt-t")) == "Terminal" && list.title(chord("alt-h")) == "Focus the window left" && list.keys(chord("alt-h")) == "⌥H", "Names")
    let groups = list.choices(for: slot("back"), current: .passThrough)
    check(groups.map(\.title) == ["Mouse buttons", "Workspaces", "Focus and move windows", "Layout", "Other", "Keys: service"], "\(groups.map(\.title))")
    let choices = groups.flatMap(\.choices)
    for key in config.keys { check(choices.contains { $0.id == chord(key) }, "\(key) can be chosen") }
    for key in service["service"]!.keys { check(choices.contains { $0.id == chord(key, "service") }, "\(key) of service can be chosen") }
    check(Set(choices.map(\.id)).count == choices.count, "Nothing twice")
    check(choices.filter { $0.title == "Go to workspace 1" }.map(\.id) == [chord("alt-1")] && choices.contains { $0.id == .shortcut("workspace.go.2") },
          "The config's workspace 1, WorkspaceMenu's 2")
    check(choices.filter { $0.title == "Next layout" }.map(\.id) == [chord("alt-slash")] && !choices.contains { $0.id == .lastWorkspace }, "The config has them")
    check(choices.first { $0.id == .shortcut("undo") }?.keys == "⌃⌥Z", "WorkspaceMenu's own keys")
    check(list.choices(for: slot("back"), current: .lastWorkspace).flatMap(\.choices).contains { $0.id == .lastWorkspace }, "What a button has is listed")
    let titles = Set(choices.map(\.title))
    check(ModeAction.bindable.allSatisfy { titles.contains($0.title(unified: true)) }, "Every action of WorkspaceMenu")
    let direction = list.choices(for: slot("back.left"), current: .passThrough)[0].choices
    check(direction[0].title == "Nothing" && !direction.contains { $0.id == .holdShortcuts }, "A direction can do nothing, and can't be held")
    func found(_ text: String) -> [MouseButtonAction] {
        list.choices(for: slot("back"), current: .passThrough, search: text).flatMap(\.choices).map(\.id)
    }
    check(found("alt-h") == [chord("alt-h")] && found("⌥h") == [chord("alt-h")] && found("focus LEFT").count == 2 && found("ghostty") == [chord("alt-t")]
          && found("zzz").isEmpty, "Search by keys, name and command")

    // A new line of the config is there by itself; a changed one has its new name, and one that is gone says so.
    var changed = config
    changed["alt-g"] = ["exec-and-forget open -a Notes"]
    changed["alt-h"] = ["workspace 7"]
    changed["alt-l"] = nil
    let after = catalogue(changed)
    check(after.choices(for: slot("back"), current: .passThrough).flatMap(\.choices).contains { $0.id == chord("alt-g") && $0.title == "Open Notes" }, "New line")
    check(after.title(chord("alt-h")) == "Go to workspace 7" && after.title(chord("alt-l")) == nil, "Changed and gone")
    let gone = MouseButtonsCard.label(chord("alt-l"), slot("back"), after)
    check(gone.isGone && gone.title == "⌥L isn't in your config" && !MouseButtonsCard.label(chord("alt-l"), slot("back"), after, isLoading: true).isGone, gone.title)
    check(MouseButtonsCard.label(chord("alt-h"), slot("back"), list) == ("Focus the window left", "⌥H", false), "Name and keys")

    // Four directions as the config has them, letters first; and one row for them in the panel.
    check(list.focusDirections == [.left: chord("alt-h"), .down: chord("alt-j"), .up: chord("alt-k"), .right: chord("alt-l")], "H, J, K, L")
    check(after.focusDirections == [.left: chord("alt-left"), .down: chord("alt-j"), .up: chord("alt-k")], "What there is")
    rows = MouseButtonBindings(back: chord("alt-1"))
    rows.setDirections(MouseTrigger(button: .back), list.focusDirections)
    rows[slot("ctrl-middle")] = .press(Shortcut(aerospace: "cmd-c")!)
    func panel(_ catalogue: ShortcutCatalogue) -> [String] {
        ShortcutSheet(catalogue, mouse: rows, held: .option).groups.last!.rows.map { $0.keys.joined() + " = " + $0.title }
    }
    check(panel(list) == ["Back button = Go to workspace 1", "Back button ← ↓ ↑ → = Focus the window left, down, up, right", "⌃ Middle button = Press ⌘C"], "\(panel(list))")
    check(panel(after) == ["Back button = Go to workspace 1", "Back button ← = Go to workspace 7", "Back button ↓ = Focus the window down",
                           "Back button ↑ = Focus the window up", "⌃ Middle button = Press ⌘C"], "\(panel(after))")

    // Recorded keys: the shortcut they already are, or a real press.
    let own = catalogue(app: ["undo": Shortcut(aerospace: "ctrl-alt-z")!])
    check(own.action(for: Shortcut(aerospace: "alt-h")!) == chord("alt-h") && own.action(for: Shortcut(aerospace: "ctrl-alt-z")!) == .shortcut("undo")
          && own.action(for: Shortcut(aerospace: "cmd-c")!) == .press(Shortcut(aerospace: "cmd-c")!), "What was recorded")
    check(KeyCapture.shortcut(UInt16(kVK_Escape), []) == nil && KeyCapture.shortcut(UInt16(kVK_Escape), .command) != nil
          && KeyCapture.shortcut(UInt16(kVK_PageDown), .function) == Shortcut(keyCode: UInt32(kVK_PageDown), modifiers: []), "Escape alone cancels")
    check(MouseCapture.trigger(5, [.control, .capsLock])?.rawValue == "ctrl-button5" && MouseCapture.trigger(3, .command) == nil
          && MouseCapture.trigger(0, .option) == nil && MouseCapture.trigger(1, []) == nil, "Which buttons can be taken")

    // Keys that became a shortcut after they were recorded: the row says so. Pressing them runs that shortcut, and no shortcut
    // presses a button or makes a gesture, so it can't go round.
    let copy = MouseButtonAction.press(Shortcut(aerospace: "cmd-c")!)
    check(own.note(copy) == nil && own.note(chord("alt-h")) == nil && own.note(.shortcut("undo")) == nil, "Nothing to say")
    var taken = config
    taken["cmd-c"] = ["focus left"]
    check(catalogue(taken).note(copy) == "⌘C is your shortcut for “Focus the window left”, so it does that", "\(catalogue(taken).note(copy) ?? "nil")")
    check(catalogue(app: ["undo": Shortcut(aerospace: "cmd-c")!]).note(copy)?.contains("⌘C") == true, "WorkspaceMenu's own too")
    check(catalogue(taken).action(for: Shortcut(aerospace: "cmd-c")!) == chord("cmd-c"), "Recorded now, it is the config's")

    // Arrow keys in the list
    let ids = choices.map(\.id)
    check(MouseActionList.next(nil, from: ids[4], by: 1, in: ids) == ids[4] && MouseActionList.next(nil, from: copy, by: -1, in: ids) == ids[0], "Where they begin")
    check(MouseActionList.next(ids[4], from: ids[0], by: 1, in: ids) == ids[5] && MouseActionList.next(ids[0], from: ids[0], by: -1, in: ids) == ids[0]
          && MouseActionList.next(ids.last, from: ids[0], by: 1, in: ids) == ids.last && MouseActionList.next(nil, from: copy, by: 1, in: []) == nil, "Not past the ends")

    // A press is down and up, with its own modifiers only. Nothing is sent here.
    let events = KeySender.events(Shortcut(aerospace: "ctrl-up")!)
    check(events.map(\.type) == [.keyDown, .keyUp] && events.allSatisfy {
        $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_UpArrow) && $0.flags.contains([.maskControl, .maskSecondaryFn, .maskNumericPad])
            && $0.flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskShift])
    }, "⌃↑ as a keyboard sends it")
    for keys in ["cmd-c", "alt-shift-5", "ctrl-alt-cmd-shift-f5", "a"] {
        let shortcut = Shortcut(aerospace: keys)!, events = KeySender.events(shortcut)
        let own = CGEventFlags(rawValue: UInt64(shortcut.flags.rawValue)), all: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl]
        // No event for a modifier: what the user holds stays held, and nothing is let go for them
        check(events.map(\.type) == [.keyDown, .keyUp] && events.allSatisfy { $0.flags.intersection(all) == own }, "\(keys), down before up, with its own modifiers")
    }
    check(KeySender.flags(Shortcut(aerospace: "cmd-c")!) == .maskCommand && KeySender.flags(Shortcut(aerospace: "f5")!) == .maskSecondaryFn, "fn only where it belongs")

    // A separate AeroSpace: no layout actions, but its config's keys.
    let layout = MouseButtonBindings(back: .shortcut("undo"), forward: chord("alt-h"), middle: .shortcut("workspace.go.1"))
    check(layout.usable(integrated: false) == MouseButtonBindings(forward: chord("alt-h"), middle: .shortcut("workspace.go.1")), "With a separate AeroSpace")

    testStrokes()
    testPointerMovement()
    testMouseModel()
    testMouseUpdate()
    testPointerHolder()
    testEveryButton()
}

// MARK: Directions

private func strokes(_ moves: [(CGFloat, CGFloat)]) -> (found: [MouseDirection], isClick: Bool) {
    var stroke = MouseStroke()
    return (moves.compactMap { stroke.move($0.0, $0.1) }, stroke.isClick)
}

private func testStrokes() {
    func line(_ x: CGFloat, _ y: CGFloat, _ count: Int) -> [(CGFloat, CGFloat)] { Array(repeating: (x, y), count: count) }
    for (direction, x, y) in [(MouseDirection.left, CGFloat(-1), CGFloat(0)), (.right, 1, 0), (.up, 0, -1), (.down, 0, 1)] {
        check(strokes(line(x * 4, y * 4, 5)).found.isEmpty && strokes(line(x * 4, y * 4, 6)).found == [direction], "\(direction) after 24 points")
        // A shaky hand: up to a third of each step to every side.
        var random: UInt32 = 7
        func noise() -> CGFloat { random = random &* 1_103_515_245 &+ 12345; return CGFloat((random >> 16) % 5) - 2 }
        for _ in 0..<200 {
            let noisy = (0..<12).map { _ in (x * 5 + noise(), y * 5 + noise()) }
            check(strokes(noisy).found == [direction], "\(direction) with a shaky hand")
        }
    }
    check(strokes(line(4, 4, 30)).found.isEmpty, "A diagonal is no direction")
    check(strokes(line(5, 1, 5)).found == [.right], "Slightly aslant is one")
    let zigzag = line(5, 0, 4) + line(-5, 0, 8) + line(5, 0, 8) + line(-5, 0, 8)
    check(strokes(zigzag).found.isEmpty, "A zigzag is no direction")
    check(strokes(zigzag + line(-6, 0, 30)).found.first == .left, "Until it becomes one")
    // Trembling on the spot for a long time takes nothing away from the stroke after it.
    let tremble = (0..<400).map { (CGFloat($0 % 2 == 0 ? 2 : -2), CGFloat($0 % 3 == 0 ? 1 : -0.5)) }
    check(strokes(tremble).isClick && strokes(tremble + line(-5, 0, 6)).found == [.left], "Trembling")

    check(strokes([]).isClick && strokes([(3, -4), (2, 3)]).isClick, "A click may shake")
    check(!strokes([(8, 0), (8, 0)]).isClick && !strokes([(10, 0), (5, 0), (-15, 0)]).isClick, "Neither a click nor a direction")
    check(!strokes(line(6, 0, 5)).isClick, "A direction is no click")

    // Going on: again every 80 points, only the same way. The way back does nothing.
    check(strokes(line(4, 0, 6 + 19)).found == [.right] && strokes(line(4, 0, 6 + 20)).found == [.right, .right]
          && strokes(line(4, 0, 6 + 60)).found.count == 4, "In steps")
    check(strokes(line(4, 0, 8) + line(-4, 0, 60)).found == [.right], "And back")
    check(strokes(line(4, 0, 8) + line(0, 4, 60)).found == [.right], "And down")
    check(strokes([(300, 0)]).found == [.right], "One event, one step")
}

/// The pointer goes back to where it was after every event. Whether macOS counts that as movement or not, the hand's
/// movement comes out.
private func testPointerMovement() {
    let start = CGPoint(x: 500, y: 300)
    for counts in [true, false] {
        for late in 1...4 { // Events until the pointer is back
            for hand in [CGVector(dx: 6, dy: 0), CGVector(dx: 0, dy: -7), CGVector(dx: -9, dy: 1)] {
                var movement = PointerMovement(rest: start)
                var pointer = start, jump = CGVector.zero, sum = CGVector.zero
                for number in 1...20 {
                    if number == late {
                        jump = counts ? CGVector(dx: start.x - pointer.x, dy: start.y - pointer.y) : .zero
                        pointer = start
                    } else if number < late {
                        pointer.x += hand.dx
                        pointer.y += hand.dy
                    }
                    let move = movement.move(CGVector(dx: hand.dx + jump.dx, dy: hand.dy + jump.dy), at: pointer)
                    jump = .zero
                    sum.dx += move.dx
                    sum.dy += move.dy
                }
                check(sum == CGVector(dx: hand.dx * 20, dy: hand.dy * 20), "\(hand), counted \(counts), late \(late): \(sum)")
            }
        }
    }
}

// MARK: The settings

@MainActor
private func testMouseModel() {
    let suite = "WorkspaceMenuMouseTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    func model() -> AppModel {
        let feedback = FeedbackCenter()
        feedback.surface = { .panel } // Nothing on the screen
        return AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    }
    defaults.set(Data(#"{"back":"key:undo","forward":"next","middle":"hold-shortcuts"}"#.utf8), forKey: AppModel.mouseButtonsKey)
    defaults.set("custom", forKey: AppModel.mouseSideButtonsKey)
    let first = model()
    check(first.mouseBindings == MouseButtonBindings(back: .shortcut("undo"), forward: .nextWorkspace, middle: .holdShortcuts), "2.x settings")
    let extra = MouseTrigger(button: MouseButton(number: 7)!, modifiers: .control)
    first.addMouse(extra)
    first.setMouse(MouseSlot(extra), chord("alt-h"))
    first.setMouseDirections(MouseTrigger(button: .middle), true)
    let second = model()
    check(second.mouseBindings == first.mouseBindings && second.mouseBindings[MouseSlot(extra)] == chord("alt-h")
          && second.mouseBindings.hasDirections(MouseTrigger(button: .middle)) && second.mouseBindings[.middle] == .holdShortcuts, "They persist")
    second.setMouseSideButtons(.workspaces)
    check(second.mouseBindings == .workspaces && second.customMouseButtons.has(extra), "A preset keeps the rest for later")
    second.setMouseSideButtons(.custom)
    second.removeMouse(extra)
    check(!second.mouseBindings.has(extra) && second.feedback.performUndo() && second.mouseBindings[MouseSlot(extra)] == chord("alt-h"), "Undo")
}

/// From 2.1.3: the same buttons do the same, and nothing is written until the user changes something.
@MainActor
private func testMouseUpdate() {
    let all = ["pass", "previous", "next", "last-workspace", "hold-shortcuts", "key:panel"] + ModeAction.bindable.map { "key:\($0.key)" }
    let custom = all.map { ["back": $0, "forward": "next", "middle": "pass"] } + all.map { ["back": "pass", "forward": "last-workspace", "middle": $0] }
    for (mode, values) in [("workspaces", nil), ("forwardOnly", nil), ("off", nil), (nil, nil)] + custom.map({ ("custom", $0 as [String: String]?) }) as [(String?, [String: String]?)] {
        let suite = "WorkspaceMenuMouseTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = values.map { try! JSONEncoder().encode($0) }
        if let mode { defaults.set(mode, forKey: AppModel.mouseSideButtonsKey) }
        if let data { defaults.set(data, forKey: AppModel.mouseButtonsKey) }
        let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
        check(model.mouseSideButtons.rawValue == mode ?? "workspaces", "Preset \(mode ?? "none")")
        if let values { check(stored(model.mouseBindings) == values, "The same actions: \(values)") }
        check(model.trackpadBindings == .off, "The trackpad stays off")
        check(defaults.string(forKey: AppModel.mouseSideButtonsKey) == mode && defaults.data(forKey: AppModel.mouseButtonsKey) == data
              && defaults.object(forKey: AppModel.trackpadModeKey) == nil && defaults.object(forKey: AppModel.trackpadGesturesKey) == nil, "Nothing is written")
    }

    // One broken value costs only that value, and what a newer version stored stays for it
    let mixed = #"{"back":"key:undo","forward":7,"middle":["x"],"button5":"fly","alt-back":"next","alt-back.left":"dance","wheel.up":"next"}"#
    guard var bindings = decode(mixed) else { return check(false, "One broken value took all settings along") }
    check(bindings[.back] == .shortcut("undo") && bindings[.forward] == .passThrough && bindings[slot("alt-back")] == .nextWorkspace, "The good ones stay")
    check(bindings.has(MouseTrigger(button: MouseButton(number: 5)!)), "A button with an unknown action keeps its row")
    check(stored(bindings) == ["back": "key:undo", "forward": "pass", "middle": "pass", "button5": "fly", "alt-back": "next", "alt-back.left": "dance",
                               "wheel.up": "next"], "Kept: \(stored(bindings))")
    bindings[slot("button5")] = .previousWorkspace
    bindings.remove(MouseTrigger(button: .back, modifiers: .option))
    check(stored(bindings) == ["back": "key:undo", "forward": "pass", "middle": "pass", "button5": "previous", "wheel.up": "next"], "Until the user changes it: \(stored(bindings))")
    for broken in ["", "[]", "7", "{", #"{"back":}"#] { check(decode(broken) == nil, "Not settings at all: \(broken)") }
}

/// The pointer goes back to where it was, also at the end, unless that place is gone.
@MainActor
private func testPointerHolder() {
    let holder = PointerHolder()
    var warps: [CGPoint] = []
    holder.warp = { warps.append($0) }
    holder.isOnDisplay = { $0.x < 1000 }
    let usual = holder.pause
    holder.release()
    check(warps.isEmpty, "Nothing held, nothing moved")
    holder.hold(at: CGPoint(x: 5, y: 6))
    holder.release()
    check(warps == [CGPoint(x: 5, y: 6)] && holder.pause == usual, "Back at once, and macOS listens to the mouse as before")
    holder.hold(at: CGPoint(x: 5, y: 6))
    holder.hold(at: CGPoint(x: 7, y: 8))
    holder.release()
    holder.release()
    check(warps.count == 2 && warps[1] == CGPoint(x: 7, y: 8) && holder.pause == usual, "Where move-mouse put it")
    holder.hold(at: CGPoint(x: 2000, y: 6))
    holder.release()
    check(warps.count == 2 && holder.pause == usual, "Its display is gone")
}

/// Buttons 3 to 32, as mice count them.
@MainActor
private func testEveryButton() {
    check([-1, 0, 1, 32, 99].allSatisfy { MouseButton(number: $0) == nil }, "Never left and right")
    for number in Int64(2)...31 {
        guard let button = MouseButton(number: number) else { return check(false, "Button \(number + 1)") }
        for modifiers in [MouseModifiers(), .option, [.control, .option, .shift]] {
            let trigger = MouseTrigger(button: button, modifiers: modifiers)
            check(MouseTrigger(rawValue: trigger.rawValue) == trigger && !trigger.title.isEmpty, trigger.rawValue)
            var bindings = MouseButtonBindings()
            bindings[MouseSlot(trigger)] = .nextWorkspace
            check(MouseSideButtons.action(buttonNumber: number, bindings: bindings, modifiers: CGEventFlags(rawValue: UInt64(modifiers.flags.rawValue)), enabled: true) == .nextWorkspace
                  && MouseSideButtons.action(buttonNumber: number == 31 ? 2 : number + 1, bindings: bindings, modifiers: [], enabled: true) == nil, "Only its own button: \(trigger.rawValue)")
        }
        check(CGMouseButton(rawValue: UInt32(number)) != nil, "macOS can be asked whether it is down")
    }
}

// MARK: A made-up mouse

@MainActor
private final class Mouse {
    final class Tap: MouseTap {
        let events: MouseTapEvents, handler: MouseTapHandler
        var isEnabled = true
        unowned let mouse: Mouse
        init(_ events: MouseTapEvents, _ handler: @escaping MouseTapHandler, _ mouse: Mouse) { (self.events, self.handler, self.mouse) = (events, handler, mouse) }
        func enable() { isEnabled = true }
        func stop() { isEnabled = false }
        func post(_ event: CGEvent) { mouse.app.append("\(mouse.name(event)) down") }
    }

    final class Pointer: PointerHolding {
        var point: CGPoint?
        var putBacks = 0
        func hold(at point: CGPoint) { self.point = point }
        func putBack() { putBacks += 1 }
        func release() { point = nil }
    }

    let controller = MouseButtonsController()
    let pointer = Pointer()
    private(set) var taps: [Tap] = []
    var down: Set<Int64> = []
    var flags: CGEventFlags = []
    var time: TimeInterval = 100
    var escape: (@MainActor () -> Void)?
    /// The config in use.
    var keys: Set<ConfigChord> = Set(["alt-h", "alt-j", "alt-k", "alt-l", "alt-1"].map { ConfigChord(mode: "main", keys: $0) })
    /// What was done, and what the app in front has seen.
    var done: [String] = [], app: [String] = []
    var bindings: MouseButtonBindings

    init(_ bindings: MouseButtonBindings) {
        self.bindings = bindings
        controller.makeTap = { [unowned self] events, handler in
            let tap = Tap(events, handler, self)
            taps.append(tap)
            return tap
        }
        controller.makePointer = { [unowned self] in pointer }
        controller.watchEscape = { [unowned self] _, pressed in
            escape = pressed
            return { self.escape = nil }
        }
        controller.isDown = { [unowned self] in down.contains($0) }
        controller.now = { [unowned self] in time }
        controller.canRun = { [unowned self] in keys.contains($0) }
        controller.onConfig = { [unowned self] in done.append($0.keys) }
        controller.onPress = { [unowned self] in done.append("press \($0.display)") }
        controller.onShortcut = { [unowned self] in done.append($0) }
        controller.onHold = { [unowned self] in done.append($0 == nil ? "hide" : "show") }
        controller.resolveTarget = { action, _ in .workspace(action == .next ? "next" : "previous") }
        controller.onSelect = { [unowned self] in if case .workspace(let name) = $0 { done.append(name) } }
        controller.confirmAccess = { true }
        sync()
    }

    func sync(_ canIntercept: Bool = true) { controller.sync(bindings: bindings, canIntercept: canIntercept, axTrusted: true) }
    var running: [MouseTapEvents] { taps.filter(\.isEnabled).map(\.events) }
    func name(_ event: CGEvent) -> String { ["left", "right", "middle", "back", "forward"][Int(event.getIntegerValueField(.mouseEventButtonNumber))] }

    private func send(_ type: CGEventType, _ number: Int64, _ x: Int64 = 0, _ y: Int64 = 0) -> Bool {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 50, y: 50), mouseButton: .center)!
        event.flags = flags
        event.setIntegerValueField(.mouseEventButtonNumber, value: number)
        event.setIntegerValueField(.mouseEventDeltaX, value: x)
        event.setIntegerValueField(.mouseEventDeltaY, value: y)
        guard let tap = taps.last(where: { $0.isEnabled && $0.events.types.contains(type) }) else { return true }
        return tap.handler(type, event) != nil
    }

    func press(_ number: Int64) {
        down.insert(number)
        let type: CGEventType = number == 0 ? .leftMouseDown : number == 1 ? .rightMouseDown : .otherMouseDown
        if send(type, number) { app.append(["left", "right", "middle", "back", "forward"][Int(number)] + " down") }
    }

    func release(_ number: Int64) {
        down.remove(number)
        let type: CGEventType = number == 0 ? .leftMouseUp : number == 1 ? .rightMouseUp : .otherMouseUp
        if send(type, number) { app.append(["left", "right", "middle", "back", "forward"][Int(number)] + " up") }
    }

    func move(_ number: Int64, _ x: Int64, _ y: Int64, times: Int = 6) {
        for _ in 0..<times where send(.otherMouseDragged, number, x, y) { app.append("moved") }
    }

    func settle() async { for _ in 1...5 { await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } } } }

    /// What happened since the last time.
    func result() async -> (done: [String], app: [String]) {
        await settle()
        defer { (done, app) = ([], []) }
        return (done, app)
    }
}

@MainActor
func testMouseGestures() async {
    let back: Int64 = 3, forward: Int64 = 4, middle: Int64 = 2
    var bindings = MouseButtonBindings(back: chord("alt-1"), forward: .nextWorkspace)
    bindings.setDirections(MouseTrigger(button: .back), [.left: chord("alt-h"), .down: chord("alt-j"), .up: chord("alt-k"), .right: .press(Shortcut(aerospace: "cmd-c")!)])
    bindings.setDirections(MouseTrigger(button: .middle), [.left: chord("alt-h"), .right: chord("alt-l")]) // Its click stays normal
    let mouse = Mouse(bindings), displays = NotificationCenter()
    mouse.controller.displays = displays
    func expect(_ done: [String], _ app: [String] = [], _ message: String, line: UInt = #line) async {
        let result = await mouse.result()
        check(result == (done, app), "\(message): \(result)", line: line)
        for name in ["left", "right", "middle", "back", "forward"] {
            // Never an app with a button down
            check(result.app.filter { $0 == name + " down" }.count <= result.app.filter { $0 == name + " up" }.count, "\(message): \(name) stays down", line: line)
        }
    }
    func idle(_ message: String, line: UInt = #line) {
        check(mouse.running == [.buttons] && mouse.pointer.point == nil && mouse.escape == nil, "\(message): \(mouse.running)", line: line)
    }

    // Movement is heard only while a button of ours is down.
    idle("Nothing held")
    mouse.press(back)
    check(mouse.running == [.buttons, .gesture] && mouse.pointer.point == CGPoint(x: 50, y: 50), "Held")
    mouse.release(back)
    idle("Released")
    await expect(["alt-1"], [], "A click does the click's action")
    mouse.press(forward)
    check(mouse.running == [.buttons, .drags], "Without directions left and right aren't heard")
    mouse.move(forward, 9, 0)
    mouse.release(forward)
    idle("Released")
    await expect(["next"], [], "A button without directions, as before")

    // Directions, at once and in steps.
    mouse.press(back)
    mouse.move(back, -5, 1)
    await expect(["alt-h"], [], "At once, not with the release")
    check(mouse.pointer.putBacks > 0 && mouse.pointer.point != nil, "The pointer stays")
    mouse.move(back, -8, 0, times: 20)
    mouse.release(back)
    await expect(["alt-h", "alt-h"], [], "In steps, and no click after it")
    mouse.press(back)
    mouse.move(back, 5, 0)
    mouse.release(back)
    await expect(["press ⌘C"], [], "A key press")

    // A normal click reaches the app whole, a movement that is neither does nothing.
    mouse.press(middle)
    await expect([], [], "Not yet known what it is")
    mouse.release(middle)
    await expect([], ["middle down", "middle up"], "A normal click")
    mouse.press(middle)
    mouse.move(middle, 0, 9)
    mouse.release(middle)
    await expect([], [], "A direction that does nothing")
    mouse.press(middle)
    mouse.move(middle, 9, 0, times: 2)
    mouse.release(middle)
    await expect([], [], "Half a direction")
    mouse.flags = .maskCommand
    mouse.press(back)
    mouse.release(back)
    mouse.flags = []
    await expect([], ["back down", "back up"], "⌘")

    // Escape or a second button ends it without doing anything.
    mouse.press(back)
    mouse.escape!()
    mouse.move(back, -9, 0)
    check(mouse.escape == nil && mouse.pointer.point == nil, "Escape is free again, and the pointer too")
    mouse.release(back)
    await expect([], [], "Escape")
    for second in [forward, middle, 0, 1] {
        mouse.press(back)
        mouse.press(second)
        mouse.move(back, -9, 0)
        mouse.release(back)
        mouse.release(second)
        idle("After the second button \(second)")
        await expect([], [], "Second button \(second)")
        mouse.press(back)
        mouse.press(second)
        mouse.release(second)
        mouse.release(back)
        idle("The other way round \(second)")
        await expect([], [], "Second button \(second), the other way round")
    }
    // Buttons without directions don't mind each other.
    mouse.press(forward)
    mouse.press(back)
    mouse.release(forward)
    mouse.move(back, 0, 9)
    mouse.release(back)
    await expect(["next", "alt-j"], [], "Two buttons")

    // Lock, sleep, pause, a new setting: over at once, and no app gets the release alone.
    // From another thread: the observer waits for the main queue, which this test is on.
    func post(_ name: Notification.Name) async {
        await Task.detached { NSWorkspace.shared.notificationCenter.post(name: name, object: nil) }.value
    }
    let ends: [(String, () async -> Void)] = [
        ("sleep", { await post(NSWorkspace.willSleepNotification) }),
        ("user switch", { await post(NSWorkspace.sessionDidResignActiveNotification) }),
        ("displays asleep", { await post(NSWorkspace.screensDidSleepNotification) }),
        ("display change", { await Task.detached { displays.post(name: NSApplication.didChangeScreenParametersNotification, object: nil) }.value }),
        ("pause", { mouse.sync(false) }),
        ("setting", { mouse.bindings[.forward] = .previousWorkspace; mouse.sync() }),
    ]
    for (name, end) in ends {
        mouse.press(back)
        await end()
        await mouse.settle()
        check(mouse.pointer.point == nil && mouse.escape == nil, name)
        mouse.move(back, -9, 0)
        mouse.release(back)
        await expect([], [], name)
        mouse.sync()
        idle(name)
    }
    // The same while the shortcuts show, and with a button that has no directions
    var plain = mouse.bindings
    plain[.middle] = .holdShortcuts
    plain.setDirections(MouseTrigger(button: .middle), nil)
    (plain, mouse.bindings) = (mouse.bindings, plain)
    mouse.sync()
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
        mouse.press(middle)
        await post(name)
        mouse.release(middle)
        await expect(["show", "hide"], [], "Hidden with \(name.rawValue)")
        idle(name.rawValue)
    }
    mouse.bindings = plain
    mouse.sync()
    // Something else changes, but not the buttons.
    mouse.press(back)
    mouse.sync()
    mouse.move(back, -5, 0)
    mouse.release(back)
    await expect(["alt-h"], [], "Any other change leaves it alone")

    // The release is lost behind the lock screen. The next press is whole again, whoever gets it.
    mouse.press(back)
    mouse.controller.interrupt()
    mouse.down = []
    mouse.sync(false)
    mouse.press(back)
    mouse.release(back)
    await expect([], ["back down", "back up"], "After a lost release")
    mouse.sync()
    mouse.press(back)
    mouse.down = []
    mouse.controller.check()
    check(mouse.escape != nil, "The release may be on its way")
    mouse.controller.check()
    idle("A lost release is noticed")
    // The left button right after a lost release belongs to the app.
    mouse.press(back)
    mouse.down = []
    mouse.press(0)
    mouse.release(0)
    await expect([], ["left down", "left up"], "Left after a lost release")
    mouse.controller.check()
    mouse.controller.check()
    idle("Nothing left")
    // A software button the hardware knows nothing about: only after a long time.
    mouse.controller.isDown = { _ in false }
    mouse.press(back)
    for _ in 1...5 { mouse.controller.check() }
    check(mouse.escape != nil, "Still held")
    mouse.time += 11
    mouse.controller.check()
    idle("Given up")
    mouse.controller.isDown = { mouse.down.contains($0) }
    await expect([], [], "Nothing done")

    // macOS switches the tap off in the middle; it comes back.
    mouse.press(back)
    let event = CGEvent(source: nil)!
    mouse.taps[0].isEnabled = false
    _ = mouse.taps[0].handler(.tapDisabledByTimeout, event)
    check(mouse.escape == nil && mouse.running == [], "Off")
    await mouse.settle()
    idle("Back again")
    mouse.release(back)
    mouse.press(back)
    mouse.release(back)
    let result = await mouse.result()
    check(result.done == ["alt-1"] && !result.app.contains("back down"), "It works again: \(result)")

    // The config is loaded again, also in the middle of a hold: what counts is what it says when it is done.
    mouse.press(back)
    mouse.keys.remove(ConfigChord(mode: "main", keys: "alt-h"))
    mouse.move(back, -9, 0)
    mouse.release(back)
    await expect([], [], "The direction's keys are gone")
    mouse.keys.remove(ConfigChord(mode: "main", keys: "alt-1"))
    mouse.press(back)
    mouse.release(back)
    await expect([], ["back down", "back up"], "The click's keys are gone, so the app gets it")
    mouse.bindings = MouseButtonBindings(back: chord("alt-1"), middle: chord("esc", "service"))
    mouse.sync()
    mouse.press(back)
    idle("Nothing to do, nothing to hear")
    mouse.release(back)
    await expect([], ["back down", "back up"], "Without directions too")
    mouse.keys = [ConfigChord(mode: "main", keys: "alt-1"), ConfigChord(mode: "service", keys: "esc")]
    mouse.press(back)
    mouse.release(back)
    mouse.press(middle)
    mouse.release(middle)
    await expect(["alt-1", "esc"], [], "Back in the config, and a key of another mode")
    mouse.bindings.setDirections(MouseTrigger(button: .middle), [.left: chord("alt-h")])
    mouse.sync()
    mouse.press(middle)
    check(mouse.running == [.buttons, .drags] && mouse.pointer.point == nil && mouse.escape == nil, "All directions gone: a button like any other")
    mouse.release(middle)
    await expect(["esc"], [], "With its click")

    // The shortcuts while held, together with directions.
    mouse.keys.insert(ConfigChord(mode: "main", keys: "alt-h"))
    mouse.bindings[.middle] = .holdShortcuts
    mouse.sync()
    mouse.press(middle)
    await expect(["show"], [], "Shown")
    mouse.move(middle, -9, 0)
    await expect(["hide", "alt-h"], [], "A direction")
    mouse.release(middle)
    await expect([], [], "Hidden already")
    mouse.press(middle)
    mouse.release(middle)
    await expect(["show", "hide"], [], "Only looked")

    // With a modifier, and one that is let go in the middle.
    mouse.bindings = .off
    mouse.bindings.setDirections(MouseTrigger(button: .back, modifiers: .option), [.left: chord("alt-h")])
    mouse.sync()
    mouse.flags = .maskAlternate
    mouse.press(back)
    mouse.flags = []
    mouse.move(back, -9, 0)
    mouse.release(back)
    await expect(["alt-h"], [], "⌥ and the button")
    mouse.press(back)
    mouse.release(back)
    await expect([], ["back down", "back up"], "Without ⌥")

    // `move-mouse` in the config.
    mouse.flags = .maskAlternate
    mouse.press(back)
    mouse.controller.pointerMoved(to: CGPoint(x: 900, y: 9))
    check(mouse.pointer.point == CGPoint(x: 900, y: 9), "The pointer stays where the config put it")
    mouse.release(back)
    mouse.flags = []
    _ = await mouse.result()

    // Nothing bound, nothing heard.
    mouse.bindings = .off
    mouse.sync()
    check(mouse.running.isEmpty && !mouse.controller.isRunning, "No tap")
}
