import AppKit

// Trackpad gestures with made-up fingers: how they are recognized, what runs, and what comes in the middle of a swipe. No tap,
// no trackpad and no key of this Mac is touched.

private func check(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/TrackpadTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

/// One finger's way: it comes down at `from` (seconds), lies there until `start`, goes `by` (in widths) until `end`, and is
/// lifted at `to`.
private struct Track {
    var at = CGPoint(x: 0.5, y: 0.35)
    var by = CGVector.zero
    var from = 0.0, start = 0.0, end = 0.2, to = 0.25
    var id = 0

    func isDown(_ time: Double) -> Bool { time >= from && time < to }
    func place(_ time: Double) -> CGPoint {
        let part = end > start ? CGFloat(min(1, max(0, (time - start) / (end - start)))) : time >= start ? 1 : 0
        return CGPoint(x: at.x + by.dx * part, y: at.y + by.dy * part)
    }
}

/// So many fingers side by side that move together, each landing a little later and trembling a little.
private func hand(_ count: Int, by: CGVector, time: Double, from: Double = 0, stagger: Double = 0.012, rest: Double = 0.03) -> [Track] {
    (0..<count).map {
        Track(at: CGPoint(x: 0.35 + 0.1 * CGFloat($0), y: 0.4 + ($0 % 2 == 0 ? 0 : 0.03)), by: by, from: from + stagger * Double($0),
              start: from + rest, end: from + rest + time, to: from + rest + time + 0.01 * Double($0), id: $0 + 1)
    }
}

private func frames(_ tracks: [Track], tremble: CGFloat = 0.001, rate: Double = 100) -> [(time: Double, fingers: [TrackpadSwipe.Finger])] {
    let last = tracks.map(\.to).max()! + 0.02
    var random: UInt32 = 11
    func noise() -> CGFloat {
        random = random &* 1_103_515_245 &+ 12345
        return (CGFloat((random >> 16) % 201) / 100 - 1) * tremble
    }
    var before: Set<Int> = []
    return stride(from: 0, through: last, by: 1 / rate).map { time in
        let down = tracks.filter { $0.isDown(time) }
        defer { before = Set(down.map(\.id)) }
        return (time, down.map { track in
            let place = track.place(time)
            return .init(id: track.id, x: place.x + noise(), y: place.y + noise(), isNew: !before.contains(track.id))
        })
    }
}

private func events(_ tracks: [Track], tremble: CGFloat = 0.001, rate: Double = 100) -> [TrackpadSwipe.Event] {
    var swipe = TrackpadSwipe()
    let result = frames(tracks, tremble: tremble, rate: rate).flatMap { swipe.update($0.fingers, at: 1000 + $0.time) }
    check(swipe.isEmpty && !swipe.isSwiping, "Nothing is kept after the lift")
    return result
}

/// What it was, in short: "3left", "4tap".
private func what(_ tracks: [Track], tremble: CGFloat = 0.001, rate: Double = 100) -> [String] {
    events(tracks, tremble: tremble, rate: rate).compactMap {
        switch $0 {
        case .counted(let fingers, let direction): return "\(fingers)\(direction.rawValue)"
        case .tap(let fingers): return "\(fingers)tap"
        default: return nil
        }
    }
}

private func isBegun(_ tracks: [Track]) -> Bool {
    events(tracks).contains { if case .began = $0 { return true } else { return false } }
}

private let ways: [(MouseDirection, CGVector)] =
    [(.left, CGVector(dx: -1, dy: 0)), (.right, CGVector(dx: 1, dy: 0)), (.up, CGVector(dx: 0, dy: 1)), (.down, CGVector(dx: 0, dy: -1))]

private extension CGVector {
    static func * (_ a: CGVector, _ b: CGFloat) -> CGVector { CGVector(dx: a.dx * b, dy: a.dy * b) }
    func turned(_ degrees: CGFloat) -> CGVector {
        let angle = degrees * .pi / 180
        return CGVector(dx: dx * cos(angle) - dy * sin(angle), dy: dx * sin(angle) + dy * cos(angle))
    }
}

func testTrackpadSwipes() {
    for fingers in 3...4 {
        for (direction, way) in ways {
            let name = "\(fingers)\(direction.rawValue)"
            for (time, distance) in [(0.08, 0.12), (0.15, 0.25), (0.4, 0.3), (1.5, 0.3)] {
                for rate in [60.0, 100, 125] {
                    check(what(hand(fingers, by: way * distance, time: time), rate: rate) == [name], "\(name), \(distance) in \(time) s at \(rate)")
                }
            }
            for degrees in [-28, -15, 15, 28] {
                check(what(hand(fingers, by: (way * 0.3).turned(CGFloat(degrees)), time: 0.3)) == [name], "\(name) aslant by \(degrees)°")
            }
            check(what(hand(fingers, by: (way * 0.4).turned(45), time: 0.3)).isEmpty, "A diagonal is no swipe")
            check(what(hand(fingers, by: way * 0.03, time: 0.3)).isEmpty, "Too short")
            check(what(hand(fingers, by: way * 0.3, time: 0.3), tremble: 0.004) == [name], "\(name) with a shaky hand")
            check(what(hand(fingers, by: way * 0.8, time: 1)) == [name], "\(name) once, however far")
        }
    }
    // Decided once: a hook at the end changes nothing, and going back takes nothing back.
    var hook = TrackpadSwipe(), counted: [String] = []
    for step in 0..<60 {
        let x = min(CGFloat(step) * 0.01, 0.2), y = max(0, CGFloat(step) - 20) * 0.01
        let fingers = (1...3).map { id -> TrackpadSwipe.Finger in
            let left: CGFloat = 0.2 * CGFloat(id)
            return TrackpadSwipe.Finger(id: id, x: left + x, y: 0.2 + y, isNew: step == 0)
        }
        for event in hook.update(fingers, at: Double(step) / 100) {
            if case .counted(_, let direction) = event { counted.append(direction.rawValue) }
        }
    }
    check(counted == ["right"], "A hook: \(counted)")

    // A finger that comes late or leaves early
    var tracks = hand(4, by: CGVector(dx: -0.3, dy: 0), time: 0.3)
    tracks[3].from = 0.07
    check(what(tracks) == ["4left"], "The fourth within 60 ms of the third")
    tracks[3].from = 0.15
    check(what(tracks) == ["3left"], "A late fourth doesn't change it")
    tracks = hand(3, by: CGVector(dx: -0.3, dy: 0), time: 0.3)
    tracks[2].to = 0.25
    check(what(tracks) == ["3left"], "One leaves after it counted")
    tracks[2].to = 0.06
    check(what(tracks).isEmpty && !isBegun(tracks), "One leaves before there was a direction")
    tracks = hand(4, by: CGVector(dx: -0.3, dy: 0), time: 0.3)
    tracks[3].to = 0.05
    check(what(tracks).isEmpty, "Neither with four nor with the three that are left")

    // Thumbs and palms that rest
    let thumb = Track(at: CGPoint(x: 0.4, y: 0.05), from: 0, to: 3, id: 9)
    for fingers in 3...4 {
        check(what([thumb] + hand(fingers, by: CGVector(dx: 0.3, dy: 0), time: 0.3, from: 1)) == ["\(fingers)right"], "\(fingers) fingers and a resting thumb")
        let again = hand(fingers, by: CGVector(dx: 0.3, dy: 0), time: 0.3, from: 0.8) + hand(fingers, by: CGVector(dx: -0.3, dy: 0), time: 0.3, from: 1.8)
        check(what([thumb] + again) == ["\(fingers)right", "\(fingers)left"], "Twice while the thumb rests")
    }
    check(what([thumb, Track(at: CGPoint(x: 0.9, y: 0.1), from: 0.1, to: 3, id: 8)] + hand(3, by: CGVector(dx: 0, dy: 0.3), time: 0.3, from: 1)) == ["3up"],
          "Thumb and palm")

    // Two fingers never do anything, with or without company
    for (_, way) in ways {
        for time in [0.1, 0.5, 2] {
            let scroll = hand(2, by: way * 0.6, time: time)
            check(events(scroll).isEmpty, "Scrolling")
            check(events([thumb] + hand(2, by: way * 0.6, time: time, from: 0.8)).isEmpty, "Scrolling with a resting thumb")
            var together = scroll
            together.append(Track(at: CGPoint(x: 0.4, y: 0.05), to: scroll[0].to, id: 9))
            check(events(together).isEmpty, "Scrolling with a thumb that comes down with them")
            for joins in [0.12, 0.2, 0.3, 0.45] where joins < time {
                var third = scroll
                third.append(Track(at: CGPoint(x: 0.7, y: 0.4), by: way * 0.4, from: joins, start: joins, end: time + 0.03, to: time + 0.04, id: 3))
                check(events(third).isEmpty, "A third finger that joins a scroll at \(joins) of \(time)")
                third[2].by = .zero
                check(events(third).isEmpty, "A third finger that touches during a scroll")
            }
        }
    }
    check(events(hand(1, by: CGVector(dx: 0.5, dy: 0), time: 0.3)).isEmpty, "One finger")
    check(events(hand(5, by: CGVector(dx: 0.3, dy: 0), time: 0.3)).isEmpty, "Five fingers")

    // Scrolls of every kind: directions, speeds, stops and turns
    var random: UInt32 = 5
    func next(_ range: ClosedRange<CGFloat>) -> CGFloat {
        random = random &* 1_103_515_245 &+ 12345
        return range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat((random >> 16) % 1000) / 999
    }
    for _ in 0..<2000 {
        var tracks = hand(2, by: CGVector(dx: next(-0.7...0.7), dy: next(-0.6...0.6)), time: Double(next(0.05...1.5)), from: 0.7, stagger: Double(next(0...0.05)))
        if next(0...1) > 0.5 { tracks.append(Track(at: CGPoint(x: next(0...1), y: next(0...0.2)), from: Double(next(0...0.75)), to: 3, id: 9)) }
        check(events(tracks, tremble: next(0...0.003)).isEmpty, "Some scroll")
    }

    // Pinches and turns, with two to five fingers
    for fingers in 2...5 {
        for sign in [CGFloat(1), -1] {
            let pinch = (0..<fingers).map { number -> Track in
                let angle = CGFloat(number) * 2 * .pi / CGFloat(fingers) + 0.3
                let out = CGVector(dx: cos(angle), dy: sin(angle))
                return Track(at: CGPoint(x: 0.5 + out.dx * 0.25, y: 0.35 + out.dy * 0.25), by: out * (0.18 * sign), from: 0.01 * Double(number),
                             start: 0.04, end: 0.4, to: 0.45, id: number)
            }
            check(what(pinch).isEmpty, "A pinch with \(fingers)")
            let turn = pinch.map { track -> Track in
                var track = track
                track.by = CGVector(dx: -track.by.dy, dy: track.by.dx)
                return track
            }
            check(what(turn).isEmpty, "A turn with \(fingers)")
        }
    }
    // Three fingers towards a thumb that hardly moves: Launchpad, not a swipe
    let anchored = hand(3, by: CGVector(dx: 0, dy: -0.25), time: 0.3) + [Track(at: CGPoint(x: 0.4, y: 0.05), by: CGVector(dx: 0, dy: 0.02), start: 0.03, end: 0.33, to: 0.35, id: 9)]
    check(what(anchored).isEmpty, "A pinch with a still thumb")

    // Taps
    for fingers in 3...4 {
        let tap = (0..<fingers).map { Track(at: CGPoint(x: 0.3 + 0.1 * CGFloat($0), y: 0.4), from: 0.02 * Double($0), to: 0.12 + 0.02 * Double($0), id: $0) }
        check(what(tap, tremble: 0.003) == ["\(fingers)tap"], "A tap with \(fingers)")
        check(what([thumb] + tap.map { var track = $0; track.from += 1; track.to += 1; return track }) == ["\(fingers)tap"], "Beside a resting thumb")
        check(what(tap.map { var track = $0; track.to += 0.2; return track }).isEmpty, "Too long for a tap")
        check(what(tap.map { var track = $0; track.by = CGVector(dx: 0.03, dy: 0); track.end = 0.1; return track }).isEmpty, "Moved too far for a tap")
        check(what(tap + tap.map { var track = $0; track.from += 0.4; track.to += 0.4; return track }) == ["\(fingers)tap", "\(fingers)tap"], "Two taps")
    }
    for fingers in [1, 2, 5] {
        check(what((0..<fingers).map { Track(at: CGPoint(x: 0.1 + 0.1 * CGFloat($0), y: 0.4), to: 0.1, id: $0) }).isEmpty, "\(fingers) fingers don't tap")
    }

    // The row under the fingers: from zero, as far as the hand, and as fast
    let far = events(hand(3, by: CGVector(dx: -0.5, dy: 0), time: 0.5), tremble: 0)
    guard case .began(3, .left)? = far.first, case .moved(let first, _)? = far.dropFirst().first, case .ended(let whole, let speed)? = far.last
    else { return check(false, "\(far)") }
    check(first == 0 && abs(whole + 0.44) < 0.04 && abs(speed + 1) < 0.15, "\(first) \(whole) \(speed)")
    var stopped = hand(3, by: CGVector(dx: -0.5, dy: 0), time: 0.3)
    for index in stopped.indices { stopped[index].to = 0.8 }
    guard case .ended(_, let still)? = events(stopped, tremble: 0).last else { return check(false, "No end") }
    check(still == 0, "Fingers that rested don't throw the row: \(still)")

    // A lift that got lost, with new fingers that have new or the same numbers
    for id in [0, 10] {
        var swipe = TrackpadSwipe(), found: [TrackpadSwipe.Event] = []
        let tracks = hand(3, by: CGVector(dx: -0.3, dy: 0), time: 0.3)
        for frame in frames(tracks) where frame.time < 0.2 { found += swipe.update(frame.fingers, at: frame.time) }
        check(swipe.isSwiping, "Under way")
        found = []
        for frame in frames(tracks.map { var track = $0; track.id += id; track.by.dx = 0.3; return track }) {
            found += swipe.update(frame.fingers, at: frame.time + 60)
        }
        check(found.first == .cancelled || { if case .ended(_, 0)? = found.first { return true } else { return false } }(), "The old one ends: \(found.prefix(2))")
        check(found.contains(.counted(fingers: 3, .right)), "And the new one counts, \(id)")
    }
}

// MARK: What they do

@MainActor
private final class Pad {
    final class Tap: GestureListening {
        let heard: GestureHandler, lost: @MainActor () -> Void
        var isOn = true
        init(_ heard: @escaping GestureHandler, _ lost: @escaping @MainActor () -> Void) { (self.heard, self.lost) = (heard, lost) }
        func stop() { isOn = false }
    }

    let controller = TrackpadGesturesController(), displays = NotificationCenter()
    var taps: [Tap] = []
    var flags: CGEventFlags = []
    var time: TimeInterval = 5000
    var hasRow = false, rowIsTaken = false, isBlocked = false, isShowing = false
    var done: [String] = [], row: [String] = [], recorded: [String] = []
    var translations: [CGFloat] = []
    var bindings = TrackpadBindings.workspaces

    init() {
        controller.displays = displays
        controller.makeTap = { [unowned self] heard, lost in
            let tap = Tap(heard, lost)
            taps.append(tap)
            return tap
        }
        controller.flags = { [unowned self] in flags }
        controller.pointer = { CGPoint(x: 700, y: 300) }
        controller.displayWidth = { _ in 1000 }
        controller.now = { [unowned self] in time }
        controller.run = { [unowned self] action, _ in done.append(action.rawValue) }
        controller.pan = { [unowned self] phase, translation, _, _ in
            row.append("\(phase)")
            translations.append(translation)
            return hasRow && !(rowIsTaken && phase == .changed)
        }
        controller.isBlocked = { [unowned self] in isBlocked }
        controller.isShowingShortcuts = { [unowned self] in isShowing }
        controller.onRecord = { [unowned self] in recorded.append($0.rawValue) }
        sync()
    }

    func sync(canRun: Bool = true, trusted: Bool = true, isRecording: Bool = false) {
        controller.sync(bindings: bindings, canRun: canRun, axTrusted: trusted, isRecording: isRecording)
    }

    /// Plays it; `middle` happens after so much of the time.
    func play(_ tracks: [Track], on pad: Int = 1, at part: Double = 0.5, _ middle: () -> Void = {}) {
        let all = frames(tracks)
        var isDone = false
        for frame in all {
            if !isDone, frame.time >= all.last!.time * part {
                middle()
                isDone = true
            }
            if let tap = taps.last, tap.isOn { tap.heard(frame.fingers, pad, time + frame.time) }
        }
        time += all.last!.time + 0.5
    }

    func result() -> [String] {
        defer { (done, row, translations) = ([], [], []) }
        // Many steps are one
        let steps = row.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        return done + steps
    }
}

/// A touch as AppKit hands it out. One on a screen must not be asked for its place: AppKit throws then.
private final class Touch: NSTouch, @unchecked Sendable {
    var on = NSTouch.TouchType.indirect, at = CGPoint(x: 0.5, y: 0.5), state = NSTouch.Phase.moved, rests = false
    let name: NSString, pad: NSString
    init(_ name: String, pad: String = "a") { (self.name, self.pad) = (name as NSString, pad as NSString); super.init() }
    override var type: NSTouch.TouchType { on }
    override var phase: NSTouch.Phase { state }
    override var isResting: Bool { rests }
    override var identity: any NSCopying & NSObjectProtocol { name }
    override var device: Any? { place(pad) }
    override var normalizedPosition: NSPoint { place(at) }
    override var deviceSize: NSSize { place(NSSize(width: 160, height: 100)) }
    private func place<T>(_ value: T) -> T {
        check(on == .indirect, "Asked a touch on a screen for its place")
        return value
    }
}

@MainActor
private func testTouches() {
    let screen = Touch("screen"), first = Touch("1"), lifted = Touch("2"), resting = Touch("3"), new = Touch("4", pad: "b")
    screen.on = .direct
    lifted.state = .ended
    resting.rests = true
    new.state = .began
    check(GestureTap.fingers([]).isEmpty && GestureTap.fingers([screen]).isEmpty, "Touches on a screen say nothing, and end nothing")
    let found = GestureTap.fingers([screen, first, lifted, resting, new])
    check(found.count == 2 && found["a" as NSString]?.map(\.id) == ["1" as NSString] && found["b" as NSString]?.map(\.isNew) == [true], "Each trackpad its own: \(found)")
    check(found["a" as NSString]?.first?.y == 0.5 * 100 / 160, "In widths of the trackpad")
    check(GestureTap.fingers([lifted]).map(\.value.count) == [0], "The last finger that lifts does say something")
}

@MainActor
func testTrackpadGestures() async {
    testTouches()
    let left = hand(3, by: CGVector(dx: -0.3, dy: 0), time: 0.3), right = hand(3, by: CGVector(dx: 0.3, dy: 0), time: 0.3)
    let up4 = hand(4, by: CGVector(dx: 0, dy: 0.3), time: 0.3)
    let tap = (0..<3).map { Track(at: CGPoint(x: 0.3 + 0.1 * CGFloat($0), y: 0.4), to: 0.1, id: $0) }
    let pad = Pad()
    func expect(_ wanted: [String], _ message: String, line: UInt = #line) {
        let result = pad.result()
        check(result == wanted, "\(message): \(result)", line: line)
    }

    // The preset: content follows the fingers
    pad.play(left)
    expect(["next", "began"], "To the left comes the next")
    pad.play(right)
    expect(["previous", "began"], "To the right the one before")
    pad.play(up4)
    pad.play(tap)
    expect([], "Everything else is left as it is")
    pad.hasRow = true
    pad.play(left)
    check(pad.translations.first == 0 && pad.translations.contains { $0 < -330 } && pad.translations.allSatisfy { $0 <= 5 }, "1.5 displays for the whole trackpad: \(pad.translations)")
    expect(["began", "changed", "ended"], "A row that scrolls follows, and no workspace changes")
    pad.rowIsTaken = true
    pad.play(left)
    expect(["began", "changed"], "A row that something else took is left alone, and nothing else happens")
    pad.rowIsTaken = false

    // Scrolling alone, workspaces alone, other actions, more modifiers
    pad.bindings[.left] = .scrollRow
    pad.bindings[.right] = .previousWorkspace
    pad.bindings[TrackpadGesture(rawValue: "4.up")!] = .shortcut("panel")
    pad.bindings[TrackpadGesture(rawValue: "alt-4.up")!] = .config(ConfigChord(mode: "main", keys: "alt-h"))
    pad.bindings[TrackpadGesture(rawValue: "3.tap")!] = .press(Shortcut(aerospace: "cmd-c")!)
    pad.sync()
    pad.play(right)
    expect(["previous"], "Only the workspace")
    pad.hasRow = false
    pad.play(left)
    expect(["began"], "Only the row, and there is none")
    pad.play(up4)
    pad.play(tap)
    expect(["key:panel", "press:cmd-#8"], "Any action")
    pad.flags = .maskAlternate
    pad.play(up4)
    pad.play(tap)
    expect(["config:main:alt-h", "press:cmd-#8"], "⌥: its own row, or that of the plain gesture")
    pad.flags = [.maskAlternate, .maskCommand]
    pad.play(up4)
    expect([], "⌘ leaves it to macOS")
    // What is held when it counts
    pad.flags = []
    pad.play(up4, at: 0.05) { pad.flags = .maskAlternate }
    expect(["config:main:alt-h"], "Pressed after the fingers came down")
    pad.play(up4, at: 0.9) { pad.flags = [] }
    expect(["config:main:alt-h"], "Let go after it was done")
    pad.play(up4, at: 0.05) { pad.flags = .maskCommand }
    expect([], "⌘ in time")
    pad.flags = []

    // The panel, the lock screen, the shortcuts on the screen
    pad.isBlocked = true
    pad.play(up4)
    pad.play(right)
    pad.play(tap)
    expect([], "Blocked")
    pad.isBlocked = false
    pad.isShowing = true
    pad.play(up4)
    expect([], "Nothing over the shortcuts")
    pad.flags = .maskAlternate
    pad.play(up4)
    expect(["config:main:alt-h"], "But with the modifier that shows them")
    (pad.flags, pad.isShowing) = ([], false)

    // Something comes in the middle of a swipe: the rest of it does nothing, and the next one works.
    pad.bindings = .workspaces
    pad.sync()
    func post(_ center: NotificationCenter, _ name: Notification.Name) async {
        await Task.detached { center.post(name: name, object: nil) }.value
    }
    let ends: [(String, () async -> Void)] = [
        ("sleep", { await post(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) }),
        ("the display sleeps", { await post(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification) }),
        ("another user", { await post(NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidResignActiveNotification) }),
        ("a display changes", { await post(pad.displays, NSApplication.didChangeScreenParametersNotification) }),
        ("the tap was switched off", { pad.taps.last!.lost() }),
        ("a pause", { pad.sync(canRun: false); pad.sync() }),
        ("another setting", { pad.bindings[.right] = .nextWorkspace; pad.sync(); pad.bindings = .workspaces; pad.sync() }),
    ]
    for hasRow in [true, false] {
        for early in [true, false] {
            for (name, end) in ends {
                pad.hasRow = hasRow
                let all = frames(left), cut = early ? 0.05 : hasRow ? 0.25 : 0.07
                for frame in all where frame.time < cut { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
                await end()
                for frame in all where frame.time >= cut { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
                pad.time += 1
                let result = pad.result()
                let isFine = early || !hasRow ? result.allSatisfy { $0 == "began" } : result == ["began", "changed", "cancelled"]
                check(isFine, "\(name), row \(hasRow), early \(early): \(result)")
                pad.play(left)
                expect(hasRow ? ["began", "changed", "ended"] : ["next", "began"], "The next one after \(name)")
            }
        }
    }

    // The lift got lost: the row doesn't hang between two places.
    pad.hasRow = true
    for frame in frames(left) where frame.time < 0.2 { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
    pad.time += 5
    pad.controller.check()
    check(pad.row.last == "changed", "Fingers may rest")
    pad.time += 6
    pad.controller.check()
    expect(["began", "changed", "cancelled"], "Given up")

    // Two trackpads: one has the row, the other does nothing meanwhile, and each works by itself.
    let first = frames(hand(3, by: CGVector(dx: -0.3, dy: 0), time: 0.6)), second = frames(right)
    for index in first.indices {
        pad.taps.last!.heard(first[index].fingers, 1, pad.time + first[index].time)
        if index >= 25, index - 25 < second.count { pad.taps.last!.heard(second[index - 25].fingers, 2, pad.time + first[index].time) }
    }
    pad.time += 2
    check(pad.translations.allSatisfy { $0 <= 5 }, "One hand moves the row")
    expect(["began", "changed", "ended"], "Two trackpads")
    pad.hasRow = false
    pad.play(right, on: 2)
    expect(["previous", "began"], "The other one alone")
    // Two fingers on one and one on the other are no three
    let two = frames(hand(2, by: CGVector(dx: -0.3, dy: 0), time: 0.3)), one = frames(hand(1, by: CGVector(dx: -0.3, dy: 0), time: 0.3))
    for (a, b) in zip(two, one) {
        pad.taps.last!.heard(a.fingers, 1, pad.time + a.time)
        pad.taps.last!.heard(b.fingers, 2, pad.time + a.time)
    }
    expect([], "Fingers of two trackpads don't add up")
    pad.time += 1

    // The tap is there only while it has something to do.
    let count = pad.taps.count
    pad.sync()
    check(pad.taps.count == count && pad.controller.isRunning, "One tap")
    for (name, change) in [("off", { pad.bindings = .off; pad.sync() }), ("paused", { pad.sync(canRun: false) }), ("not allowed", { pad.sync(trusted: false) })] {
        pad.bindings = .workspaces
        pad.sync()
        change()
        check(!pad.controller.isRunning && pad.taps.allSatisfy { !$0.isOn }, name)
    }

    // Settings waits for a gesture, also while everything is off
    pad.bindings = .off
    pad.sync(canRun: false, isRecording: true)
    pad.flags = [.maskAlternate, .maskShift]
    pad.play(up4)
    pad.flags = []
    pad.play(tap)
    pad.flags = .maskCommand
    pad.play(left)
    check(pad.recorded == ["alt-shift-4.up", "3.tap"] && pad.result().isEmpty, "\(pad.recorded)")
    pad.controller.stop()
}

// MARK: What is stored

@MainActor
func testTrackpadSettings() {
    let language = AppLanguage.current
    AppLanguage.current = .english
    defer { AppLanguage.current = language }
    check(TrackpadGesture(rawValue: "alt-4.up")!.spoken == "⌥ Four fingers, up" && TrackpadGesture(rawValue: "3.tap")!.spoken == "Three fingers, tap", "In words")
    func decode(_ json: String) -> TrackpadBindings? { try? JSONDecoder().decode(TrackpadBindings.self, from: Data(json.utf8)) }
    func stored(_ bindings: TrackpadBindings) -> [String: String] {
        try! JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(bindings))
    }
    // What this version doesn't know stays, unused
    let json = #"{"3.left":"next","5.left":"next","3.circle":"key:panel","alt-4.tap":"brew-coffee","hyper-3.up":"next","4.down":"press:cmd-#8","":"x"}"#
    var bindings = decode(json)!
    check(bindings.gestures.map(\.rawValue) == ["3.left", "3.right", "4.down", "alt-4.tap"], "\(bindings.gestures.map(\.rawValue))")
    check(bindings[TrackpadGesture(rawValue: "alt-4.tap")!] == .passThrough, "An action nobody knows does nothing")
    bindings[.right] = .previousWorkspace
    check(stored(bindings) == (try! JSONDecoder().decode([String: String].self, from: Data(json.utf8))).merging(["3.right": "previous"]) { $1 }, "Nothing is lost")
    for text in ["", "3", "3.", ".left", "3.left.up", "2.left", "5.tap", "-3.left", "cmd-3.left", "3.LEFT", "alt-.left"] {
        check(TrackpadGesture(rawValue: text) == nil, "No gesture: \(text)")
    }
    for gesture in ["3.left", "4.tap", "ctrl-alt-shift-4.up"] { check(TrackpadGesture(rawValue: gesture)?.rawValue == gesture, gesture) }

    check(TrackpadBindings.workspaces.mode == .workspaces && TrackpadBindings.off.mode == .off && bindings.mode == .custom, "Presets")
    check(decode(#"{"3.left":"follow-row","3.right":"follow-row"}"#) == .workspaces && decode(#"{"3.left":"pass"}"#) == .off, "Recognized again")
    let tap = TrackpadGesture(rawValue: "ctrl-3.tap")!
    bindings = .workspaces
    bindings.add(tap)
    check(bindings.mode == .custom && bindings.has(tap) && bindings.gestures.last == tap && tap.title == "⌃ Three fingers, tap", tap.title)
    bindings.remove(tap)
    check(bindings == .workspaces, "Removed")
    bindings[.left] = .shortcut("undo")
    check(!bindings.usable(integrated: false).has(tap) && bindings.usable(integrated: false)[.left] == .passThrough, "With a separate AeroSpace")

    // The list: scrolling only for swipes to the side, showing while held for none
    let list = ShortcutCatalogue(bindings: ["alt-h": ["focus left"]], unified: true)
    func offered(_ gesture: String) -> [MouseButtonAction] {
        list.choices(for: .trackpad(TrackpadGesture(rawValue: gesture)!), current: .passThrough).flatMap(\.choices).map(\.id)
    }
    check(offered("3.left").starts(with: [.passThrough, .followRow, .scrollRow, .previousWorkspace, .nextWorkspace]), "\(offered("3.left"))")
    for gesture in ["3.up", "4.down", "3.tap"] { check(!offered(gesture).contains(.followRow) && !offered(gesture).contains(.scrollRow), gesture) }
    check(!offered("3.left").contains(.holdShortcuts) && offered("4.tap").contains(.config(ConfigChord(mode: "main", keys: "alt-h"))), "Config keys")
    check(!list.choices(for: MouseSlot(MouseTrigger(button: .back)), current: .passThrough).flatMap(\.choices).contains { $0.id == .followRow }, "Not for a mouse")
    let sheet = ShortcutSheet(list, mouse: .workspaces, trackpad: .workspaces, held: .option)
    check(sheet.groups.map(\.kind).suffix(2) == [.mouse, .trackpad] && sheet.groups.last!.rows.map { $0.keys.joined() } == ["Three fingers ←", "Three fingers →"], "In the panel")

    // Off for everybody who updates; what is chosen stays, with Undo
    let suite = "WorkspaceMenuTrackpadTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    func model() -> AppModel {
        let feedback = FeedbackCenter()
        feedback.surface = { .panel }
        return AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    }
    let first = model()
    check(first.trackpadMode == .off && !first.activeTrackpad.hasActions && defaults.object(forKey: AppModel.trackpadModeKey) == nil, "Off")
    first.setTrackpadMode(.workspaces)
    first.addGesture(tap)
    check(first.trackpadMode == .custom && first.trackpadBindings[.left] == .followRow, "Starts from the preset")
    first.setGesture(tap, .config(ConfigChord(mode: "main", keys: "alt-h")))
    let second = model()
    check(second.trackpadBindings == first.trackpadBindings, "It persists")
    second.removeGesture(tap)
    check(second.trackpadMode == .workspaces && second.feedback.performUndo() && second.trackpadBindings == first.trackpadBindings, "Undo")
    for broken in [Data(), Data("nonsense".utf8), Data("[1]".utf8), Data(#"{"3.left":3}"#.utf8)] {
        defaults.set(broken, forKey: AppModel.trackpadGesturesKey)
        defaults.set("sideways", forKey: AppModel.trackpadModeKey)
        check(model().trackpadMode == .off, "Broken values are off")
    }
    print("PASS: trackpad gestures (swipes, taps, thumbs, scrolling, pinches, two trackpads, interruptions, settings)")
}
