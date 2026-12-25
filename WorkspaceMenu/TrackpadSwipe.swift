import CoreGraphics
import Foundation

/// Finds swipes and taps in the fingers on the trackpad. Pure: fingers in, what they mean out. Lengths are in widths of the
/// trackpad, `y` grows upwards. Nothing is kept once the fingers are lifted.
struct TrackpadSwipe {
    struct Finger {
        let id: AnyHashable
        let x: CGFloat, y: CGFloat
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
    private static let gathering: TimeInterval = 0.06
    private static let tapTime: TimeInterval = 0.25
    /// A tap may shake this much.
    private static let shake: CGFloat = 0.015
    private static let clear: CGFloat = 0.02
    /// Without a clear direction by then it is something else.
    private static let unclear: CGFloat = 0.15
    private static let far: CGFloat = 0.08
    private static let fast: (distance: CGFloat, speed: CGFloat) = (0.04, 1)

    /// When the first finger, and the third, came.
    private var down: TimeInterval?
    private var third: TimeInterval?
    /// Where each finger came down, and those that count for a swipe.
    private var start: [AnyHashable: CGPoint] = [:]
    private var members: Set<AnyHashable> = []
    private var farthest: CGFloat = 0
    private var direction: MouseDirection?
    private var origin: CGFloat = 0
    private var hasCounted = false
    /// Nothing more until all fingers are lifted.
    private var isOver = false
    private var samples: [(time: TimeInterval, x: CGFloat)] = []

    /// All fingers that are on the trackpad now.
    mutating func update(_ fingers: [Finger], at time: TimeInterval) -> [Event] {
        guard !fingers.isEmpty else { return lifted(time) }
        // The lift got lost, and these are other fingers
        if !start.isEmpty, !fingers.contains(where: { start[$0.id] != nil }) {
            let isOpen = direction != nil && !isOver
            self = TrackpadSwipe()
            return (isOpen ? [.cancelled] : []) + update(fingers, at: time)
        }
        if down == nil { down = time }
        for finger in fingers {
            guard let from = start[finger.id] else {
                start[finger.id] = CGPoint(x: finger.x, y: finger.y)
                if start.count == 3 { third = time }
                if direction == nil, third.map({ time - $0 <= Self.gathering }) ?? true { members.insert(finger.id) }
                continue
            }
            farthest = max(farthest, hypot(finger.x - from.x, finger.y - from.y))
        }
        guard !isOver else { return [] }
        if fingers.count > 4 {
            isOver = true
            return direction == nil ? [] : [.cancelled]
        }
        let moves = fingers.compactMap { finger -> CGVector? in
            guard members.contains(finger.id), let from = start[finger.id] else { return nil }
            return CGVector(dx: finger.x - from.x, dy: finger.y - from.y)
        }
        guard moves.count == members.count, !moves.isEmpty else {
            // One is up: the end of a swipe, or the middle of a tap
            guard direction != nil else { return [] }
            isOver = true
            return [end(time)]
        }
        let x = moves.reduce(0) { $0 + $1.dx } / CGFloat(moves.count), y = moves.reduce(0) { $0 + $1.dy } / CGFloat(moves.count)

        var events: [Event] = []
        if direction == nil {
            guard (3...4).contains(members.count), let third, time - third > Self.gathering else { return [] }
            guard let found = Self.direction(x, y, moves) else {
                if hypot(x, y) > Self.unclear { isOver = true }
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
        if !hasCounted {
            let speed = time - (third ?? time)
            let isFast = along >= Self.fast.distance && speed > 0 && along / speed >= Self.fast.speed
            if along >= Self.far || isFast {
                hasCounted = true
                events.append(.counted(fingers: members.count, direction))
            }
        }
        return events
    }

    private mutating func lifted(_ time: TimeInterval) -> [Event] {
        defer { self = TrackpadSwipe() }
        guard !isOver, let down else { return [] }
        if direction != nil { return [end(time)] }
        guard time - down <= Self.tapTime, (3...4).contains(start.count), farthest <= Self.shake else { return [] }
        return [.tap(fingers: start.count)]
    }

    private func end(_ time: TimeInterval) -> Event { .ended((samples.last?.x ?? origin) - origin, velocity: velocity(time)) }

    /// Of the last tenth of a second. Fingers that rested before they were lifted have none.
    private func velocity(_ time: TimeInterval) -> CGFloat {
        guard let first = samples.first, let last = samples.last, time - last.time < 0.1, last.time > first.time else { return 0 }
        return (last.x - first.x) / CGFloat(last.time - first.time)
    }

    /// The larger way clearly ahead, and all fingers with it: a pinch or a resting thumb is no swipe.
    private static func direction(_ x: CGFloat, _ y: CGFloat, _ moves: [CGVector]) -> MouseDirection? {
        guard max(abs(x), abs(y)) >= clear, max(abs(x), abs(y)) >= min(abs(x), abs(y)) * 1.5 else { return nil }
        let direction: MouseDirection = abs(x) > abs(y) ? (x < 0 ? .left : .right) : (y < 0 ? .down : .up)
        let whole = along(x, y, direction)
        return moves.allSatisfy { along($0.dx, $0.dy, direction) >= whole * 0.25 } ? direction : nil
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
