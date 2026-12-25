import CoreGraphics
import Foundation

/// Finds swipes and taps in the fingers on one trackpad. Pure: fingers in, what they mean out. Lengths are in widths of the
/// trackpad, `y` grows upwards. Nothing is kept once the fingers are lifted.
///
/// Everything here also goes to the app and to macOS. So what two fingers do is never a gesture, whoever joins them.
struct TrackpadSwipe {
    struct Finger {
        let id: AnyHashable
        let x: CGFloat, y: CGFloat
        /// It has just come down, also if another one had this id before.
        var isNew = false
    }

    enum Event: Equatable {
        /// Three or more fingers are down.
        case gathered
        /// The direction is clear. It doesn't change any more.
        case began(fingers: Int, MouseDirection)
        /// Sideways since then, and how fast per second.
        case moved(CGFloat, velocity: CGFloat)
        /// Far enough, or fast enough, to be done. Once.
        case counted(fingers: Int, MouseDirection)
        /// A further step the same way.
        case again(fingers: Int, MouseDirection)
        case ended(CGFloat, velocity: CGFloat)
        case cancelled
        case tap(fingers: Int)
    }

    /// Another finger may be this much later than the one before.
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
    /// Two fingers that have gone together for this long before the third one comes, scroll.
    static let scrolling: TimeInterval = 0.1
    /// A finger that lies still this long before another one comes may be a thumb or a palm that rests.
    static let resting: TimeInterval = 0.5
    /// A finger may lose contact for this long. Fewer than three for longer have ended a swipe.
    static let contact: TimeInterval = 0.1

    private struct Touch {
        /// Where and when it came down.
        let start: CGPoint
        let since: TimeInterval
        /// Where it was when a finger came or went last.
        var base: CGPoint
        var now: CGPoint
        var farthest: CGFloat = 0
        /// Where it lies still, and since when.
        var lies: (at: CGPoint, since: TimeInterval)
        /// It lay still when another one came. It is part of a swipe only if it goes along.
        var rests = false

        var move: CGVector { CGVector(dx: now.x - base.x, dy: now.y - base.y) }
        var way: CGFloat { hypot(now.x - base.x, now.y - base.y) }
    }

    private enum Block {
        /// Two fingers scroll. Over when fewer are down.
        case scroll
        /// A swipe is done, or it was something else. Over when fewer than three have been down for a moment.
        case done
    }

    private var touches: [AnyHashable: Touch] = [:]
    /// When a finger came or went last, and when all were heard last.
    private var changed: TimeInterval = 0
    private var heard: TimeInterval = 0
    private var hasGathered = false
    private var block: Block?
    private var thinSince: TimeInterval?

    /// The fingers that swipe.
    private var members: Set<AnyHashable> = []
    private var count = 0
    private var direction: MouseDirection?
    /// What the swipe had done when its fingers changed last.
    private var carried = CGVector.zero
    private var origin: CGFloat = 0
    /// Where the swipe was told to be last. It ends there: what two fingers do after the others have gone is no part of it.
    private var place: CGFloat = 0
    private var hasCounted = false
    private var steps = StrokeSteps(distance: Self.far)
    private var samples: [(time: TimeInterval, x: CGFloat)] = []
    /// Fewer than three of its fingers are down, since when, and how fast they were.
    private var loss: (time: TimeInterval, velocity: CGFloat)?

    /// The fingers of what may be a tap.
    private struct Tap {
        var down: Set<AnyHashable> = []
        var since: TimeInterval = 0
        /// The most at once.
        var count = 0
        var isNone = false
    }
    private var tap = Tap()

    /// A swipe is under way: the direction is clear and the fingers are still down.
    var isSwiping: Bool { direction != nil }
    var isEmpty: Bool { touches.isEmpty }

    /// Nothing more until these fingers are lifted.
    mutating func giveUp() {
        stop(.done)
        tap.isNone = true
    }

    private mutating func stop(_ block: Block) {
        self.block = block
        thinSince = nil
        members = []
        direction = nil
        carried = .zero
        origin = 0
        place = 0
        hasCounted = false
        loss = nil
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
        for finger in fingers { move(finger, at: time) }
        for finger in fingers where touches[finger.id] == nil { events += land(finger, at: time) }
        unblock(at: time)
        heard = time
        events += swipe(at: time)
        if touches.isEmpty { self = TrackpadSwipe() }
        return events
    }

    /// Time goes by and nothing is heard: two fingers of a swipe may still lie there.
    mutating func tick(at time: TimeInterval) -> [Event] { hasLostTooLong(time) ? [end(at: time)] : [] }

    // MARK: Fingers come and go

    private mutating func move(_ finger: Finger, at time: TimeInterval) {
        guard var touch = touches[finger.id] else { return }
        touch.now = CGPoint(x: finger.x, y: finger.y)
        touch.farthest = max(touch.farthest, hypot(touch.now.x - touch.start.x, touch.now.y - touch.start.y))
        if hypot(touch.now.x - touch.lies.at.x, touch.now.y - touch.lies.at.y) > Self.shake { touch.lies = (touch.now, time) }
        if tap.down.contains(finger.id), touch.farthest > Self.shake { tap.isNone = true }
        touches[finger.id] = touch
    }

    private mutating func land(_ finger: Finger, at time: TimeInterval) -> [Event] {
        // Those that have been down for too long belong to no tap. If they all have, a new one can begin beside them.
        for id in tap.down where time - (touches[id]?.since ?? time) > Self.tapTime {
            tap.down.remove(id)
            tap.isNone = true
        }
        if tap.down.isEmpty { tap = Tap(since: time) }
        tap.down.insert(finger.id)
        tap.count = max(tap.count, tap.down.count)

        let place = CGPoint(x: finger.x, y: finger.y)
        if direction == nil {
            if block == nil, time - changed > Self.scrolling, touches.values.filter({ $0.way > Self.clear }).count > 1 { block = .scroll }
            for (id, touch) in touches { touches[id]!.rests = time - touch.lies.since >= Self.resting }
        }
        touches[finger.id] = Touch(start: place, since: time, base: place, now: place, lies: (place, time))
        if direction != nil {
            // In place of the one that has lost contact
            if loss != nil {
                members.insert(finger.id)
                rebase(at: time)
                if members.count > 2 { loss = nil }
            }
            return []
        }
        rebase(at: time)
        guard touches.count > 2, !hasGathered else { return [] }
        hasGathered = true
        return [.gathered]
    }

    private mutating func lift(_ ids: [AnyHashable], at time: TimeInterval) -> [Event] {
        var events: [Event] = []
        // A flick can be over before its fingers have gathered
        let isPrompt = time - heard < Self.contact
        if direction == nil, block == nil, isPrompt { events += begin(at: heard, isLast: true) }
        if direction != nil { tap.isNone = true }
        let lost = members.intersection(ids), speed = isPrompt ? velocity(heard) : 0
        if !lost.isEmpty { carried = total }
        for id in ids {
            touches[id] = nil
            guard tap.down.remove(id) != nil, tap.down.isEmpty else { continue }
            if !tap.isNone, (3...4).contains(tap.count), time - tap.since <= Self.tapTime { events.append(.tap(fingers: tap.count)) }
            tap = Tap()
        }
        if touches.count < 3 { hasGathered = false }
        guard direction != nil else {
            rebase(at: time)
            return events
        }
        guard !lost.isEmpty else { return events }
        members.subtract(lost)
        for id in members { touches[id]!.base = touches[id]!.now }
        if members.count < 3, loss == nil { loss = (time, speed) }
        if members.count < 2 { events.append(end(at: time)) }
        return events
    }

    /// Counts from where the fingers are now.
    private mutating func rebase(at time: TimeInterval) {
        if direction != nil { carried = total }
        for id in touches.keys { touches[id]!.base = touches[id]!.now }
        guard direction == nil else { return }
        changed = time
        samples = [(time, 0)]
    }

    private mutating func unblock(at time: TimeInterval) {
        guard let block else { return }
        let down = touches.values.filter { !$0.rests }.count
        thinSince = down < 3 ? thinSince ?? time : nil
        guard down < 2 || block == .done && thinSince.map({ time - $0 >= Self.contact }) == true else { return }
        self.block = nil
        thinSince = nil
        rebase(at: time)
    }

    // MARK: The swipe

    /// The way of its fingers, on the average.
    private var total: CGVector {
        let moves = members.compactMap { touches[$0]?.move }
        guard !moves.isEmpty else { return carried }
        return CGVector(dx: carried.dx + moves.reduce(0) { $0 + $1.dx } / CGFloat(moves.count), dy: carried.dy + moves.reduce(0) { $0 + $1.dy } / CGFloat(moves.count))
    }

    private func hasLostTooLong(_ time: TimeInterval) -> Bool { direction != nil && loss.map { time - $0.time > Self.contact } ?? false }

    private mutating func swipe(at time: TimeInterval) -> [Event] {
        if direction == nil { return block == nil && time - changed > Self.gathering ? begin(at: time, isLast: false) : [] }
        return hasLostTooLong(time) ? [end(at: time)] : go(at: time)
    }

    /// `isLast`: a finger leaves now, so only a fast one is a swipe. The others lift, tap or change their number.
    private mutating func begin(at time: TimeInterval, isLast: Bool) -> [Event] {
        guard touches.count > 2 else { return [] }
        let longest = touches.values.map(\.way).max() ?? 0
        let group = touches.filter { !$0.value.rests || $0.value.way >= max(longest * 0.4, Self.shake) }
        guard group.count > 2 else { return [] }
        guard group.count < 5 else {
            giveUp()
            return []
        }
        let moves = group.values.map(\.move), x = moves.reduce(0) { $0 + $1.dx } / CGFloat(moves.count), y = moves.reduce(0) { $0 + $1.dy } / CGFloat(moves.count)
        guard let found = Self.direction(x, y, moves) else {
            if longest > Self.unclear { giveUp() }
            return []
        }
        if isLast, !isFast(Self.along(x, y, found), at: time) { return [] }
        direction = found
        members = Set(group.keys)
        count = members.count
        // The row sets off where the direction became clear, and is under the fingers at once if they are far ahead
        origin = found == .left ? -Self.clear : found == .right ? Self.clear : 0
        if samples.last?.time != time { samples.append((time, x)) }
        return [.began(fingers: count, found)] + go(at: time)
    }

    private func isFast(_ way: CGFloat, at time: TimeInterval) -> Bool {
        way >= Self.fast.distance && way >= Self.fast.speed * CGFloat(time - changed)
    }

    private mutating func go(at time: TimeInterval) -> [Event] {
        guard let direction else { return [] }
        let total = total, way = Self.along(total.dx, total.dy, direction)
        if samples.last?.time != time { samples.append((time, total.dx)) }
        samples.removeAll { time - $0.time > 0.1 }
        place = total.dx - origin
        var events: [Event] = [.moved(place, velocity: velocity(time))]
        if !hasCounted {
            guard way >= Self.far || isFast(way, at: time) else { return events }
            hasCounted = true
            steps.begin(way, at: time)
            events.append(.counted(fingers: count, direction))
        } else if steps.next(way, at: time) {
            events.append(.again(fingers: count, direction))
        }
        return events
    }

    private mutating func end(at time: TimeInterval) -> Event {
        let event = Event.ended(place, velocity: loss?.velocity ?? velocity(time))
        stop(.done)
        return event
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
