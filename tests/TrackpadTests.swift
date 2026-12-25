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
    // In small steps with their types: the pinned compiler gives up on all of it as one expression
    (0..<count).map { (finger: Int) -> Track in
        let late = Double(finger), begin: Double = from + rest, end: Double = begin + time
        let at = CGPoint(x: 0.35 + 0.1 * CGFloat(finger), y: finger % 2 == 0 ? 0.4 : 0.43)
        return Track(at: at, by: by, from: from + stagger * late, start: begin, end: end, to: end + 0.01 * late, id: finger + 1)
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
    return result.filter { $0 != .gathered }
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
    testReviewedSwipes()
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
    check(what(tracks) == ["3left"], "With the three that are left")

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
    check(first <= 0 && first > -0.06 && abs(whole + 0.48) < 0.01 && abs(speed + 1) < 0.15, "\(first) \(whole) \(speed)")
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

/// What the review of 26 December found. Each did the wrong thing before.
private func testReviewedSwipes() {
    let left = CGVector(dx: -0.3, dy: 0)
    // 1: the pointer finger is down already, has moved or lain there, and two more come beside it
    for way in [CGVector.zero, CGVector(dx: 0.2, dy: 0), CGVector(dx: 0, dy: 0.35), CGVector(dx: -0.5, dy: 0), CGVector(dx: 0.05, dy: 0.05)] {
        for wait in [0.05, 0.2, 0.7] {
            let begins = 0.45 + wait
            let index = path([(0, 0.6, 0.4), (0.05, 0.6, 0.4), (0.4, 0.6 + way.dx, 0.4 + way.dy), (begins + 0.05, 0.6 + way.dx, 0.4 + way.dy),
                                     (begins + 0.35, 0.3 + way.dx, 0.4 + way.dy)], with: hand(2, by: left, time: 0.3, from: begins, rest: 0.05), upTo: begins + 0.36)
            check(index.compactMap(short) == ["3left"], "The index finger went \(way), then lay \(wait) s: \(index.compactMap(short))")
        }
    }
    // 2: a third finger brushes the trackpad during a scroll, however short that is
    for (_, way) in ways {
        for speed in [0.4, 0.8, 1.5] {
            for (went, touch) in [(0.08, 0.07), (0.1, 0.08), (0.12, 0.1), (0.15, 0.09), (0.3, 0.15)] {
                let at = went / speed
                guard at > 0.11 else { continue }
                var scroll = hand(2, by: way * CGFloat(speed), time: 1, stagger: 0, rest: 0)
                scroll.append(Track(at: CGPoint(x: 0.7, y: 0.4), by: way * CGFloat(speed * touch), from: at, start: at, end: at + touch, to: at + touch, id: 3))
                check(events(scroll).isEmpty, "Brushed after \(went) at \(speed) for \(touch) s")
            }
        }
    }
    // But not for ever: the scroll is over when fewer than two fingers are down
    let scrolled = [Track(at: CGPoint(x: 0.5, y: 0.4), by: CGVector(dx: 0, dy: 0.2), start: 0, end: 0.4, to: 2, id: 1),
                    Track(at: CGPoint(x: 0.6, y: 0.4), by: CGVector(dx: 0, dy: 0.2), start: 0, end: 0.4, to: 0.5, id: 2),
                    Track(at: CGPoint(x: 0.7, y: 0.4), from: 0.3, to: 0.4, id: 3)]
    check(what(scrolled + hand(3, by: left, time: 0.3, from: 1.1).map { var track = $0; track.id += 10; return track }).last?.hasSuffix("left") == true, "After the scroll")

    // 4: one finger stays down and the others come and go
    let stays = Track(at: CGPoint(x: 0.5, y: 0.4), by: left, from: 0, start: 1.05, end: 1.35, to: 1.36, id: 1)
    let twice = [0.2, 0.5].map { Track(at: CGPoint(x: 0.6, y: 0.4), from: $0, to: $0 + 0.1, id: Int($0 * 10)) }
    check(what([stays] + twice + hand(2, by: left, time: 0.3, from: 1, rest: 0.05).map { var track = $0; track.id += 10; return track }) == ["3left"], "The others came twice before")
    var first = hand(3, by: left, time: 0.3)
    first[0].to = 0.7
    let next = hand(2, by: left, time: 0.3, from: 0.7).map { track -> Track in var track = track; track.id += 10; return track }
    let ongoing = path([(0, 0.8, 0.4), (0.03, 0.8, 0.4), (0.33, 0.5, 0.4), (0.73, 0.5, 0.4), (1.03, 0.2, 0.4)],
                         with: Array(first.dropFirst()) + next, upTo: 1.04).compactMap(short)
    check(ongoing == ["3left", "3left"], "One stays down between two swipes: \(ongoing)")
    let row = (0..<3).map { Track(at: CGPoint(x: 0.3 + 0.1 * CGFloat($0), y: 0.4), from: 0.06 * Double($0), to: 0.06 * Double($0) + 0.09, id: $0) }
    check(what(row).isEmpty, "Three touches in a row, never three at once, are no tap")

    // 6: one of three loses contact, or leaves early
    for lost in [0.016, 0.05, 0.08] {
        for at in [0.08, 0.15, 0.3] {
            var long = hand(3, by: CGVector(dx: -0.4, dy: 0), time: 0.6)
            var again = long[2]
            long[2].to = at
            (again.from, again.id) = (at + lost, 9)
            let found = events(long + [again], rate: 125)
            check(found.compactMap(short) == ["3left"], "Away for \(lost) s at \(at): \(found.compactMap(short))")
            guard case .ended(let whole, _)? = found.last else { return check(false, "No end") }
            check(whole < (at < 0.1 ? -0.25 : -0.34), "The row goes on: \(whole)")
        }
    }
    var early = hand(3, by: left, time: 0.3)
    early[2].to = 0.1
    check(what(early) == ["3left"], "One left early, and the others went on")
    var two = hand(3, by: CGVector(dx: -0.5, dy: 0), time: 1)
    two[2].to = 0.4
    guard case .ended(let end, let speed)? = events(two).last else { return check(false, "No end") }
    check(abs(end + 0.22) < 0.05 && abs(speed + 0.5) < 0.1, "Two that go on alone for longer have let go of the row: \(end) \(speed)")

    // 8: a flick
    for (together, speed) in [(0.045, 1.5), (0.06, 1.5), (0.06, 1.1), (0.08, 2), (0.09, 1.5)] {
        for stagger in [0.0, 0.01, 0.02] {
            let up = 2 * stagger + together
            let flick = (0..<3).map { Track(at: CGPoint(x: 0.4 + 0.1 * CGFloat($0), y: 0.4), by: CGVector(dx: -speed * (up + 2 * stagger), dy: 0), from: stagger * Double($0),
                                            start: 0, end: up + 2 * stagger, to: up + stagger * Double($0), id: $0) }
            let found = events(flick, rate: 125)
            check(found.compactMap(short) == ["3left"], "A flick of \(together) s at \(speed), \(stagger): \(found)")
            guard case .ended(let way, let end)? = found.last else { return check(false, "No end") }
            check(way < -0.01 && end < -speed * 0.6, "It throws the row: \(way) \(end)")
        }
    }

    // 9: fingers count when they move
    var late = hand(4, by: left, time: 0.3, rest: 0.4)
    for wait in [0.03, 0.07, 0.2, 0.3] {
        late[3].from = 0.024 + wait
        check(what(late) == ["4left"], "The fourth \(wait) s later, before they move")
    }
    late[3].to = 0.2
    late[3].from = 0.03
    check(what(late) == ["3left"], "Four, one lifted, and three swipe")

    // The rule for steps, for a swipe and for a stroke of the mouse
    var steps = StrokeSteps(distance: 10)
    steps.begin(10, at: 0)
    check(!steps.next(300, at: 0.24) && !steps.next(300, at: 0.26) && !steps.next(302, at: 5), "A flick is one step, however far, also if the hand rests after it")
    check(steps.next(305, at: 5.1) && !steps.next(400, at: 5.2) && steps.next(405, at: 5.26), "Going on, then one each 150 ms at most")
    check(!steps.next(414, at: 6) && !steps.next(200, at: 7) && steps.next(415, at: 8), "And only for the same way again")
    func repeats(_ tracks: [Track]) -> Int { events(tracks).filter { if case .again = $0 { return true } else { return false } }.count }
    check(repeats(hand(3, by: CGVector(dx: -0.7, dy: 0), time: 0.2)) == 0, "Far and fast is one step")
    check((3...7).contains(repeats(hand(3, by: CGVector(dx: -0.7, dy: 0), time: 1.4))), "Going on: \(repeats(hand(3, by: CGVector(dx: -0.7, dy: 0), time: 1.4)))")
}

private func short(_ event: TrackpadSwipe.Event) -> String? {
    switch event {
    case .counted(let fingers, let direction): return "\(fingers)\(direction.rawValue)"
    case .tap(let fingers): return "\(fingers)tap"
    default: return nil
    }
}

/// One finger along corners, with others beside it.
private func path(_ corners: [(time: Double, x: CGFloat, y: CGFloat)], with others: [Track], upTo last: Double) -> [TrackpadSwipe.Event] {
    var swipe = TrackpadSwipe(), found: [TrackpadSwipe.Event] = [], before: Set<Int> = []
    for time in stride(from: 0.0, through: max(last, others.map(\.to).max()!) + 0.02, by: 0.01) {
        var fingers = others.filter { $0.isDown(time) }.map { TrackpadSwipe.Finger(id: $0.id, x: $0.place(time).x, y: $0.place(time).y, isNew: !before.contains($0.id)) }
        if time < last {
            let next = corners.firstIndex { $0.time > time } ?? corners.count, a = corners[next - 1], b = corners[min(next, corners.count - 1)]
            let part = b.time > a.time ? CGFloat((time - a.time) / (b.time - a.time)) : 0
            fingers.append(.init(id: -1, x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part, isNew: !before.contains(-1)))
        }
        before = Set(fingers.map { $0.id as! Int })
        found += swipe.update(fingers, at: 50 + time)
    }
    return found
}

// MARK: Fingers by chance

private struct Dice { // xorshift
    var x: UInt64
    mutating func next() -> UInt64 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x }
    mutating func number(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
    mutating func part() -> CGFloat { CGFloat(next() % 1_000_001) / 1_000_000 }
    mutating func pick<T>(_ all: [T]) -> T { all[number(0...(all.count - 1))] }
}

private struct Hand { var id: Int; var at: CGPoint; var speed: CGVector; var isNew: Bool }

/// Up to seven fingers come, go, stop, turn round, lose events and use old numbers again. Every swipe begins and ends once, keeps its
/// fingers and its direction, and leaves nothing behind.
func testTrackpadChance() {
    var faults: [String: (Int, UInt64)] = [:]
    func fault(_ what: String, _ seed: UInt64) { faults[what] = ((faults[what]?.0 ?? 0) + 1, faults[what]?.1 ?? seed) }
    for seed in 1...UInt64(6_000) {
        var dice = Dice(x: seed &* 0x9E37_79B9_7F4A_7C15 | 1), swipe = TrackpadSwipe(), hands: [Hand] = [], time = 100.0, nextID = 1
        var isOpen = false, counted = 0, direction: MouseDirection?, last: CGFloat = 0
        func hear(_ events: [TrackpadSwipe.Event]) {
            for event in events {
                switch event {
                case .began(let fingers, let way):
                    if isOpen { fault("began twice", seed) }
                    if !(3...4).contains(fingers) { fault("began with \(fingers)", seed) }
                    (isOpen, counted, direction, last) = (true, 0, way, 0)
                case .moved(let distance, let velocity):
                    if !isOpen { fault("moved without a beginning", seed) }
                    if !distance.isFinite || !velocity.isFinite { fault("moved by no number", seed) }
                    if abs(velocity) > 200 { fault("speed \(Int(abs(velocity)) / 100 * 100)+ widths a second", seed) }
                    last = distance
                case .counted(let fingers, let way):
                    counted += 1
                    if !isOpen { fault("counted without a beginning", seed) }
                    if counted > 1 { fault("counted twice", seed) }
                    if way != direction { fault("counted the other way", seed) }
                    if !(3...4).contains(fingers) { fault("counted with \(fingers)", seed) }
                case .gathered:
                    if isOpen { fault("gathered in a swipe", seed) }
                case .again:
                    if !isOpen || counted == 0 { fault("again without a first step", seed) }
                case .ended(let distance, let velocity):
                    if !isOpen { fault("ended without a beginning", seed) }
                    if !distance.isFinite || !velocity.isFinite { fault("ended by no number", seed) }
                    if abs(distance - last) > 1e-9 { fault("ends elsewhere than it was", seed) }
                    isOpen = false
                case .cancelled:
                    if !isOpen { fault("cancelled without a beginning", seed) }
                    isOpen = false
                case .tap(let fingers):
                    if isOpen { fault("tap in a swipe", seed) }
                    if !(3...4).contains(fingers) { fault("tap with \(fingers)", seed) }
                }
            }
        }
        for _ in 0..<dice.number(20...160) {
            time += Double(dice.pick([4, 8, 8, 8, 10, 16, 40, 200, 700])) / 1000
            for index in hands.indices { hands[index].isNew = false }
            // Fingers come and go
            switch dice.number(0...19) {
            case 0, 1: // Several at once, with one speed
                let speed = CGVector(dx: (dice.part() - 0.5) * 4, dy: (dice.part() - 0.5) * 4)
                for _ in 0..<dice.number(1...4) where hands.count < 7 {
                    let id = dice.number(0...4) == 0 && nextID > 3 ? dice.number(1...(nextID - 1)) : nextID // Sometimes an old number again
                    if hands.contains(where: { $0.id == id }) { continue }
                    hands.append(Hand(id: id, at: CGPoint(x: dice.part(), y: dice.part() * 0.65), speed: speed, isNew: true))
                    nextID = max(nextID, id + 1)
                }
            case 2: if !hands.isEmpty { hands.remove(at: dice.number(0...(hands.count - 1))) }
            case 3: if dice.number(0...2) == 0 { hands = [] }
            case 4: if !hands.isEmpty { hands[dice.number(0...(hands.count - 1))].speed = CGVector(dx: (dice.part() - 0.5) * 4, dy: (dice.part() - 0.5) * 4) }
            case 5: let speed = CGVector(dx: (dice.part() - 0.5) * 4, dy: (dice.part() - 0.5) * 4); for index in hands.indices { hands[index].speed = speed }
            case 6: for index in hands.indices { hands[index].speed = .zero }
            default: break
            }
            for index in hands.indices {
                hands[index].at.x = min(1, max(0, hands[index].at.x + hands[index].speed.dx * 0.01 + (dice.part() - 0.5) * 0.002))
                hands[index].at.y = min(0.65, max(0, hands[index].at.y + hands[index].speed.dy * 0.01 + (dice.part() - 0.5) * 0.002))
            }
            if dice.number(0...39) == 0 { continue } // The event gets lost
            if dice.number(0...79) == 0 { swipe.giveUp(); if swipe.isSwiping { fault("still swiping after it was given up", seed) }; isOpen = false; continue }
            hear(swipe.update(hands.map { .init(id: $0.id, x: $0.at.x, y: $0.at.y, isNew: $0.isNew) }, at: time))
            if swipe.isSwiping != isOpen { fault("open: \(isOpen), it says \(swipe.isSwiping)", seed); isOpen = swipe.isSwiping }
            if swipe.isEmpty != hands.isEmpty { fault("empty: \(swipe.isEmpty), fingers: \(!hands.isEmpty)", seed) }
        }
        // Every finger goes, and then three come: that must always work
        hear(swipe.update([], at: time + 0.01))
        if isOpen || swipe.isSwiping || !swipe.isEmpty { fault("something is left after the lift", seed) }
        var found: [String] = []
        for step in 0...30 {
            let x = CGFloat(step) * 0.012
            for event in swipe.update((1...3).map { .init(id: 1000 + $0, x: 0.1 + 0.1 * CGFloat($0) + x, y: 0.3, isNew: step == 0) }, at: time + 1 + Double(step) * 0.01) {
                if case .counted(let fingers, let way) = event { found.append("\(fingers)\(way.rawValue)") }
            }
        }
        if found != ["3right"] { fault("the next swipe is \(found)", seed) }
    }
    check(faults.isEmpty, faults.map { "\($0.key): \($0.value.0) runs, first \($0.value.1)" }.sorted().joined(separator: "\n"))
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
    var hasRow = false, rowIsTaken = false, isBusy = false, isBlocked = false, isShowing = false, isDragging = false, isAllowed = true
    /// How often the shortcuts were told to stay away.
    var gathered = 0
    var velocities: [CGFloat] = []
    var done: [String] = [], row: [String] = [], recorded: [String] = []
    var translations: [CGFloat] = []
    var notes: [String] = []
    var bindings = TrackpadBindings.workspaces

    init() {
        controller.displays = displays
        controller.makeTap = { [unowned self] heard, lost in
            guard isAllowed else { return nil }
            let tap = Tap(heard, lost)
            taps.append(tap)
            return tap
        }
        controller.flags = { [unowned self] in flags }
        controller.pointer = { CGPoint(x: 700, y: 300) }
        controller.displayWidth = { _ in 1000 }
        controller.now = { [unowned self] in time }
        controller.run = { [unowned self] action, _ in done.append(action.rawValue) }
        controller.repeats = { ShortcutCatalogue(bindings: ["alt-h": ["focus left"], "alt-f": ["fullscreen"]], unified: true).repeats($0) }
        controller.onFingers = { [unowned self] in gathered += 1 }
        controller.isDragging = { [unowned self] in isDragging }
        controller.pan = { [unowned self] phase, translation, velocity, _ in
            velocities.append(velocity)
            row.append("\(phase)")
            translations.append(translation)
            if isBusy { return .busy }
            return hasRow ? rowIsTaken && phase == .changed ? .busy : .taken : .noRow
        }
        controller.note = { [unowned self] in notes.append($0) }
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
        defer { (done, row, translations, velocities) = ([], [], [], []) }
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

/// The file that the lab plays goes the same way as real fingers.
@MainActor
private func testPlayedGestures(_ pad: Pad) async {
    check(PlayedGestures.words("# a hand\n0 0\n8.5 0.1\n") == [.init(at: 0, x: 0), .init(at: 0.0085, x: 0.1)], "Lines")
    check(PlayedGestures.words("0 0\n8 up\n9 0") == [.init(at: 0, x: 0), .init(at: 0.008, x: nil), .init(at: 0.009, x: 0)], "Two gestures")
    for broken in ["", "# nothing", "0 0\n8", "0 down", "8 0\n4 1", "0 nan", "-1 0", "a b"] { check(PlayedGestures.words(broken) == nil, "Broken: \(broken)") }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("played-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    try? "0 0\n10 -0.3\n".write(to: file, atomically: true, encoding: .utf8)
    let played = PlayedGestures(file) { pad.taps.last!.heard($0, $1, $2) }
    defer { played.stop() }
    played.look()
    try? await Task.sleep(for: .milliseconds(150))
    check(pad.result().isEmpty, "What was there before is not played")
    pad.hasRow = true
    let track = (0 ... 20).map { "\($0 * 10) \(-0.015 * Double($0))" }.joined(separator: "\n")
    try? track.write(to: file, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: file.path)
    played.look()
    try? await Task.sleep(for: .milliseconds(600))
    check(pad.translations.contains { $0 < -300 }, "It has gone all the way: \(pad.translations)")
    let result = pad.result()
    check(result == ["began", "changed", "ended"], "Played: \(result)")
    let two = track + "\n210 up\n" + (0 ... 20).map { "\(260 + $0 * 10) \(-0.015 * Double($0))" }.joined(separator: "\n")
    played.play(PlayedGestures.words(two)!)
    try? await Task.sleep(for: .milliseconds(900))
    let both = pad.result()
    check(both == ["began", "changed", "ended", "began", "changed", "ended"], "Two in a row: \(both)")
    pad.hasRow = false
}

@MainActor
private func testCommandOrder() async {
    let queue = CommandQueue()
    var order: [String] = []
    queue.inside { order.append("alone") }
    check(order == ["alone"], "Nothing waits, so at once")
    queue.outside(onlyReads: true, { usleep(30_000) }) { order.append("read") }
    queue.inside { order.append("beside a read") }
    check(order.count == 2, "One that only reads holds nobody up")
    queue.outside({ usleep(30_000) }) { order.append("move") }
    queue.inside { order.append("switch") }
    queue.outside({}) { order.append("move again") }
    queue.inside { order.append("switch again") }
    check(order.count == 2, "The switch waits for the move before it")
    for _ in 0 ..< 200 where order.count < 7 { try? await Task.sleep(for: .milliseconds(10)) }
    check(order == ["alone", "beside a read", "read", "move", "switch", "move again", "switch again"], "In order: \(order)")
    queue.inside { order.append("later") }
    check(order.last == "later", "Everything is done")
}

@MainActor
func testTrackpadGestures() async {
    testTouches()
    await testCommandOrder()
    let left = hand(3, by: CGVector(dx: -0.3, dy: 0), time: 0.3), right = hand(3, by: CGVector(dx: 0.3, dy: 0), time: 0.3)
    let up4 = hand(4, by: CGVector(dx: 0, dy: 0.3), time: 0.3)
    let tap = (0..<3).map { Track(at: CGPoint(x: 0.3 + 0.1 * CGFloat($0), y: 0.4), to: 0.1, id: $0) }
    let pad = Pad()
    func expect(_ wanted: [String], _ message: String, line: UInt = #line) {
        let result = pad.result()
        check(result == wanted, "\(message): \(result)", line: line)
    }

    await testPlayedGestures(pad)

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
    check(pad.notes == ["not begun: the panel is open, or the screen is locked"], "The log says why, and once for each swipe sideways: \(pad.notes)")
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
                let isFine = early || !hasRow ? result.allSatisfy { $0 == "began" } : result == ["began", "changed", name == "the tap was switched off" ? "ended" : "cancelled"]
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
    check(pad.velocities.last == 0 && abs(pad.translations.last! - pad.translations.dropLast().last!) < 1, "It stays where the fingers had it")
    expect(["began", "changed", "ended"], "Given up")
    pad.time += 1

    // macOS switched the tap off with the row in the hand: it ends where it was, and fingers that are still down do nothing more
    let long = frames(hand(3, by: CGVector(dx: -0.6, dy: 0), time: 0.6))
    for frame in long where frame.time < 0.3 { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
    let reached = pad.translations.last!
    pad.taps.last!.lost()
    check(reached < -200 && pad.translations.last == reached && pad.velocities.last == 0, "Not back to where it began: \(pad.translations.last!)")
    for frame in long where frame.time > 0.35 { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
    expect(["began", "changed", "ended"], "And no second swipe out of the rest")
    pad.time += 2

    // One finger is lifted, the others lie still and say nothing more: time ends it
    for frame in long where frame.time < 0.3 { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
    let two2 = Array(long.last { $0.time < 0.3 }!.fingers.dropLast())
    pad.taps.last!.heard(two2, 1, pad.time + 0.3)
    pad.controller.check()
    check(pad.row.last == "changed", "It may come back at once")
    pad.time += 0.2
    pad.controller.check()
    check(pad.velocities.last! < -500, "It goes on as fast as the fingers were: \(pad.velocities.last!)")
    expect(["began", "changed", "ended"], "Two that lie still hold no row")
    pad.taps.last!.heard([], 1, pad.time + 0.4)
    pad.time += 1

    // The row is there but busy, after a switch for example. It comes to the fingers as soon as it can, and no workspace changes.
    pad.isBusy = true
    pad.play(hand(3, by: CGVector(dx: -0.6, dy: 0), time: 0.6)) { pad.isBusy = false }
    check(pad.translations.first { $0 != 0 }! > -60 && pad.translations.last! < -300 && pad.translations.last! > -700, "From where it was taken: \(pad.translations.last!)")
    expect(["began", "changed", "ended"], "A row that was busy")
    pad.isBusy = true
    pad.play(left)
    expect(["began"], "Busy all the time")
    pad.play(left) { (pad.isBusy, pad.hasRow) = (false, false) }
    expect(["began"], "And then gone")
    pad.hasRow = true

    // With the left button down something is in the hand, perhaps with these fingers (three finger drag)
    for (name, bindings) in [("row", TrackpadBindings.workspaces), ("workspaces", { var all = TrackpadBindings.workspaces; all[.left] = .nextWorkspace; return all }())] {
        pad.bindings = bindings
        pad.sync()
        pad.isDragging = true
        pad.play(left)
        pad.play(tap)
        expect([], "Dragging, \(name)")
        check(pad.notes.last == "not begun: the left button is down", "\(pad.notes)")
        pad.isDragging = false
        pad.play(left, at: 0.12) { pad.isDragging = true }
        check(pad.result().allSatisfy { $0 != "next" && $0 != "ended" }, "The button goes down a moment later, \(name)")
        pad.play(left, at: 0.5) { pad.isDragging = false }
        expect([], "What began as a drag stays one, \(name)")
    }
    pad.isDragging = false

    // Going on does it again, but only what makes sense several times
    let far = hand(3, by: CGVector(dx: -0.7, dy: 0), time: 1.4)
    for (action, isAgain) in [(MouseButtonAction.nextWorkspace, true), (.config(ConfigChord(mode: "main", keys: "alt-h")), true), (.command("narrower"), true),
                              (.config(ConfigChord(mode: "main", keys: "alt-f")), false), (.press(Shortcut(aerospace: "cmd-w")!), false), (.shortcut("panel"), false), (.lastWorkspace, false)] {
        pad.bindings[.left] = action
        pad.sync()
        pad.play(far)
        let steps = pad.result()
        check(Set(steps) == [action.rawValue] && (isAgain ? (3...8).contains(steps.count) : steps.count == 1), "\(action.rawValue): \(steps.count)")
        pad.play(hand(3, by: CGVector(dx: -0.7, dy: 0), time: 0.2))
        expect([action.rawValue], "A flick is one step")
    }
    pad.bindings = .workspaces
    pad.sync()
    pad.hasRow = false
    pad.play(far)
    check((3...8).contains(pad.done.count) && Set(pad.done) == ["next"], "Without a row through the workspaces")
    pad.play(far) { pad.isBlocked = true }
    check(pad.done.count < 14, "Not over the panel")
    pad.isBlocked = false
    _ = pad.result()
    pad.hasRow = true

    // The shortcuts stay away as soon as the fingers of a gesture with that modifier are down, not only when it is clear
    pad.gathered = 0
    pad.play(left)
    check(pad.gathered == 0, "Nothing held, no need to")
    pad.flags = .maskAlternate
    for frame in frames(left) where frame.time < 0.04 { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
    check(pad.gathered == 1 && pad.row.last == "ended", "Before it moves")
    pad.taps.last!.heard([], 1, pad.time + 0.05)
    pad.time += 1
    pad.play(tap)
    check(pad.gathered == 2, "A tap too")
    pad.play(hand(2, by: CGVector(dx: 0, dy: 0.3), time: 0.3))
    check(pad.gathered == 2, "Not for scrolling")
    pad.isShowing = true
    pad.play(left)
    check(pad.gathered == 2, "Once they show, a gesture without that modifier leaves them")
    pad.isShowing = false
    pad.sync(isRecording: true)
    pad.play(left)
    check(pad.gathered == 2 && pad.recorded.last == "alt-3.left", "Settings waits")
    pad.recorded = []
    (pad.flags, pad.isBlocked) = ([.maskAlternate, .maskCommand], false)
    pad.sync()
    pad.play(left)
    check(pad.gathered == 2, "⌘ is for macOS")
    pad.flags = []
    _ = pad.result()

    // macOS doesn't let us listen, and later does
    var states = 0
    pad.controller.onStateChange = { states += 1 }
    pad.sync(trusted: false)
    pad.isAllowed = false
    pad.sync()
    check(!pad.controller.isRunning && pad.controller.isRefused && states == 2, "Refused: \(states)")
    pad.sync()
    check(states == 2, "Told once")
    pad.sync(trusted: false)
    check(!pad.controller.isRefused, "Without the first permission that one is told")
    pad.isAllowed = true
    pad.sync()
    check(pad.controller.isRunning && !pad.controller.isRefused, "Allowed")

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

    // One goes away in the middle of a swipe, its battery empty. A finger lies on the other all the while, which is no news of the first.
    for frame in frames(right).prefix(12) { pad.taps.last!.heard(frame.fingers, 1, pad.time + frame.time) }
    expect(["previous", "began"], "It has begun")
    let resting = frames(hand(1, by: .zero, time: 0.1))[1].fingers
    for _ in 0..<22 {
        pad.time += 0.5
        pad.taps.last!.heard(resting, 2, pad.time)
        pad.controller.check()
    }
    pad.taps.last!.heard([], 2, pad.time)
    pad.time += 1
    pad.play(right, on: 2)
    expect(["previous", "began"], "The other one works again")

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
    let suite = testSuite("WorkspaceMenuTrackpadTests"), defaults = UserDefaults(suiteName: suite)!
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
    // What macOS does with the same fingers
    func used(_ gestures: [String], _ on: [String: Bool]) -> [String: TrackpadSettings.Use] {
        let result = TrackpadSettings.used(gestures.map { TrackpadGesture(rawValue: $0)! }) { on[$0] ?? $1 }
        return Dictionary(uniqueKeysWithValues: result.map { ($0.key.rawValue, $0.value) })
    }
    check(used(["3.left", "4.up", "3.tap", "4.tap"], [:]) == ["3.left": .shared, "4.up": .shared], "As a Mac comes")
    check(used(["3.left", "3.up", "4.left", "3.tap"], ["TrackpadThreeFingerDrag": true, "TrackpadThreeFingerTapGesture": true])
          == ["3.left": .drag, "3.up": .drag, "4.left": .shared, "3.tap": .shared], "Three finger drag")
    check(used(["3.left", "alt-3.right", "4.down"], ["TrackpadThreeFingerHorizSwipeGesture": false, "TrackpadFourFingerVertSwipeGesture": false]).isEmpty, "Switched off")

    // Health and the guide tell of it (wishes-10)
    AppLanguage.current = .english // A model reads the setting
    var context = HealthContext(integrated: true, accessibility: true, engine: .running, config: .missing, configChangedOutside: false)
    check(HealthModel.trackpadCheck(context).status == .idle, "Off is fine")
    context.trackpad = "3.left=next"
    check(HealthModel.trackpadCheck(context).status == .idle, "No gesture does anything")
    context.trackpadSummary = "Three fingers ←: Next workspace"
    check(HealthModel.trackpadCheck(context).status == .info, "Starting")
    context.trackpadActive = true
    check(HealthModel.trackpadCheck(context).status == .ok && HealthModel.trackpadCheck(context).detail == context.trackpadSummary, "On")
    (context.trackpadActive, context.trackpadRefused) = (false, true)
    let refused = HealthModel.trackpadCheck(context)
    check(refused.status == .warn && refused.fix == .openInputMonitoring && refused.detail.contains("Input Monitoring"), "Refused")
    context.accessibility = false
    check(HealthModel.trackpadCheck(context).fix == .openAccessibility, "The first permission first")
    (context.accessibility, context.trackpadRefused, context.engine) = (true, false, .paused)
    check(HealthModel.trackpadCheck(context).status == .idle, "Paused")
    func cheatsheet(_ bindings: TrackpadBindings) -> [String]? {
        GuidePage.cheatsheetSections(appShortcuts: [:], configBindings: [:], trackpad: bindings, unified: true).flatMap(\.items).first { $0.id == "ws-trackpad" }?.keys
    }
    check(cheatsheet(.off) == nil && cheatsheet(.workspaces)?.count == 2, "The cheatsheet: \(cheatsheet(.workspaces) ?? [])")

    print("PASS: trackpad gestures (swipes, taps, thumbs, scrolling, pinches, two trackpads, interruptions, settings)")
}
