import CoreGraphics
import Foundation

/// Finds swipes and taps in the fingers on one trackpad. Pure: fingers in, what they mean out. Lengths are in widths of the
/// trackpad, `y` grows upwards. Nothing is kept once the fingers are lifted.
///
/// When in doubt it is no swipe: everything here also goes to the app and to macOS, which scroll, click and pinch with it.
struct TrackpadSwipe {
    struct Finger {
        let id: AnyHashable
        let x: CGFloat, y: CGFloat
        /// It has just come down, also if another one had this id before.
        var isNew = false
    }

    enum Event: Equatable {
        /// The direction is clear. It doesn't change any more.
        case began(fingers: Int, MouseDirection)
        /// Sideways since then, and how fast per second.
        case moved(CGFloat, velocity: CGFloat)
        /// Far enough, or fast enough, to be done. Once.
        case counted(fingers: Int, MouseDirection)
        case ended(CGFloat, velocity: CGFloat)
        case cancelled
        case tap(fingers: Int)
    }

    /// A fourth finger may be this much later than the third.
    static let gathering: TimeInterval = 0.06
    static let tapTime: TimeInterval = 0.25
    /// A tap may shake this much.
    static let shake: CGFloat = 0.015
    /// So far the fingers go before there is a direction.
    static let clear: CGFloat = 0.02
    /// Without a clear direction by then it is something else.
    static let unclear: CGFloat = 0.15
    static let far: CGFloat = 0.08
    /// So far is enough at this speed, in widths per second.
    static let fast: (distance: CGFloat, speed: CGFloat) = (0.04, 1)
    /// A finger that has moved, this long before the third one comes, scrolls.
    static let scrolling: TimeInterval = 0.1
    /// A finger that lies still this long before another one comes is a thumb or a palm that rests.
    static let resting: TimeInterval = 0.5

    private struct Touch {
        /// Where and when it came down.
        let start: CGPoint
        let since: TimeInterval
        /// Where it was when the third finger came.
        var base: CGPoint
        var now: CGPoint
        var farthest: CGFloat = 0
        var rests = false
    }

    private var touches: [AnyHashable: Touch] = [:]

    /// The fingers that swipe, from the third one on.
    private var members: Set<AnyHashable> = []
    private var third: TimeInterval?
    private var direction: MouseDirection?
    private var origin: CGFloat = 0
    private var hasCounted = false
    private var samples: [(time: TimeInterval, x: CGFloat)] = []
    /// Fingers that are done, or did something else. As long as one of them is down, nothing begins.
    private var spent: Set<AnyHashable> = []

    /// The fingers of what may be a tap.
    private struct Tap {
        var down: Set<AnyHashable> = []
        var since: TimeInterval = 0
        var count = 0
        var isNone = false
    }
    private var tap = Tap()

    /// A swipe is under way: the direction is clear and the fingers are still down.
    var isSwiping: Bool { direction != nil }
    var isEmpty: Bool { touches.isEmpty }

    /// Nothing more until these fingers are lifted.
    mutating func giveUp() {
        spent = Set(touches.filter { !$0.value.rests }.keys)
        tap.isNone = true
        forget()
    }

    private mutating func forget() {
        members = []
        third = nil
        direction = nil
        origin = 0
        hasCounted = false
        samples = []
    }

    /// All fingers that are on this trackpad now.
    mutating func update(_ fingers: [Finger], at time: TimeInterval) -> [Event] {
        var events: [Event] = []
        if fingers.contains(where: { $0.isNew && touches[$0.id] != nil }) {
            // A lift got lost, and nobody knows what happened meanwhile
            if isSwiping { events.append(.cancelled) }
            self = TrackpadSwipe()
        }
        let down = Set(fingers.map(\.id))
        let lifted = touches.keys.filter { !down.contains($0) }
        if !lifted.isEmpty { events += lift(lifted, at: time) }
        for finger in fingers { move(finger) }
        for finger in fingers where touches[finger.id] == nil { add(finger, at: time) }
        return events + swipe(at: time)
    }

    // MARK: Fingers come and go

    private mutating func move(_ finger: Finger) {
        guard var touch = touches[finger.id] else { return }
        touch.now = CGPoint(x: finger.x, y: finger.y)
        touch.farthest = max(touch.farthest, hypot(touch.now.x - touch.start.x, touch.now.y - touch.start.y))
        if tap.down.contains(finger.id), touch.farthest > Self.shake { tap.isNone = true }
        touches[finger.id] = touch
    }

    private mutating func add(_ finger: Finger, at time: TimeInterval) {
        // Those that have been down for too long belong to no tap. If they all have, a new one can begin beside them.
        for id in tap.down where time - (touches[id]?.since ?? time) > Self.tapTime {
            tap.down.remove(id)
            tap.isNone = true
        }
        if tap.down.isEmpty { tap = Tap(since: time) }
        tap.down.insert(finger.id)
        tap.count += 1

        for (id, touch) in touches where touch.farthest <= Self.shake && time - touch.since >= Self.resting && !members.contains(id) {
            touches[id]?.rests = true
        }
        let place = CGPoint(x: finger.x, y: finger.y)
        touches[finger.id] = Touch(start: place, since: time, base: place, now: place)
        if !spent.isEmpty { spent.insert(finger.id) }
        guard spent.isEmpty, direction == nil else { return }
        if let third {
            // Later ones don't count, but they do no harm either
            if time - third <= Self.gathering { members.insert(finger.id) }
            return
        }
        let active = touches.filter { !$0.value.rests }
        guard active.count >= 3 else { return }
        if active.contains(where: { $0.value.farthest > Self.clear && time - $0.value.since > Self.scrolling }) { return giveUp() }
        third = time
        members = Set(active.keys)
        for id in members { if let now = touches[id]?.now { touches[id]?.base = now } }
    }

    private mutating func lift(_ ids: [AnyHashable], at time: TimeInterval) -> [Event] {
        var events: [Event] = []
        let wasSwiping = isSwiping
        if ids.contains(where: members.contains) {
            if isSwiping { events.append(.ended((samples.last?.x ?? origin) - origin, velocity: velocity(time))) }
            // Those that rest may stay
            spent = members
            forget()
        }
        for id in ids {
            touches[id] = nil
            spent.remove(id)
            if wasSwiping { tap.isNone = true }
            guard tap.down.remove(id) != nil, tap.down.isEmpty else { continue }
            if !tap.isNone, (3...4).contains(tap.count), time - tap.since <= Self.tapTime { events.append(.tap(fingers: tap.count)) }
            tap = Tap()
        }
        return events
    }

    // MARK: The swipe

    private mutating func swipe(at time: TimeInterval) -> [Event] {
        guard let third, !members.isEmpty else { return [] }
        let moves = members.compactMap { touches[$0].map { CGVector(dx: $0.now.x - $0.base.x, dy: $0.now.y - $0.base.y) } }
        guard moves.count == members.count else { return [] }
        let count = CGFloat(moves.count)
        let x = moves.reduce(0) { $0 + $1.dx } / count, y = moves.reduce(0) { $0 + $1.dy } / count

        var events: [Event] = []
        if direction == nil {
            guard time - third > Self.gathering else { return [] }
            guard members.count <= 4 else {
                giveUp()
                return []
            }
            guard let found = Self.direction(x, y, moves) else {
                if moves.contains(where: { hypot($0.dx, $0.dy) > Self.unclear }) { giveUp() }
                return []
            }
            direction = found
            origin = x
            events.append(.began(fingers: members.count, found))
        }
        guard let direction else { return events }
        samples.append((time, x))
        samples.removeAll { time - $0.time > 0.1 }
        events.append(.moved(x - origin, velocity: velocity(time)))
        let along = Self.along(x, y, direction)
        if !hasCounted, along >= Self.far || along >= Self.fast.distance && along >= Self.fast.speed * CGFloat(time - third) {
            hasCounted = true
            events.append(.counted(fingers: members.count, direction))
        }
        return events
    }

    /// Of the last tenth of a second. Fingers that rested before they were lifted have none.
    private func velocity(_ time: TimeInterval) -> CGFloat {
        guard let first = samples.first, let last = samples.last, time - last.time < 0.1, last.time > first.time else { return 0 }
        return (last.x - first.x) / CGFloat(last.time - first.time)
    }

    /// The larger way clearly ahead, and every finger goes along: in a pinch they don't.
    private static func direction(_ x: CGFloat, _ y: CGFloat, _ moves: [CGVector]) -> MouseDirection? {
        guard max(abs(x), abs(y)) >= clear, max(abs(x), abs(y)) >= min(abs(x), abs(y)) * 1.5 else { return nil }
        let direction: MouseDirection = abs(x) > abs(y) ? (x < 0 ? .left : .right) : (y < 0 ? .down : .up)
        let whole = along(x, y, direction)
        return moves.allSatisfy { along($0.dx, $0.dy, direction) >= whole * 0.4 } ? direction : nil
    }

    private static func along(_ x: CGFloat, _ y: CGFloat, _ direction: MouseDirection) -> CGFloat {
        switch direction {
        case .left: return -x
        case .right: return x
        case .up: return y
        case .down: return -y
        }
    }
}
