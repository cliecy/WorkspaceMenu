import CoreGraphics
import Foundation

/// Finds the direction in the movement of a held button. Pure: movement in, at most one direction out.
struct MouseStroke {
    /// How far a direction takes, and each step after it.
    static let first: CGFloat = 24
    /// A press this short is a click unless the hand goes far: many click while the mouse still moves.
    static let quick: (time: TimeInterval, distance: CGFloat) = (0.12, 60)
    /// A press that ends within this time without a direction is a click.
    static let click: TimeInterval = 0.2
    /// Shorter to and fro doesn't count as a way.
    static let jitter: CGFloat = 4

    private let began: TimeInterval
    private(set) var direction: MouseDirection?
    /// Since the button went down.
    private var x: CGFloat = 0, y: CGFloat = 0
    /// The way so far, corner by corner. In a zigzag it is much longer than the distance.
    private var way: CGFloat = 0
    private var corner = CGPoint.zero
    private var farthest: CGFloat = 0
    /// Where the last step was.
    private var last = CGPoint.zero
    private var steps = StrokeSteps(distance: Self.first)

    init(at time: TimeInterval) { began = time }

    /// Nothing but a click, if the button goes up now.
    func isClick(at time: TimeInterval) -> Bool { direction == nil && (farthest < Self.first || time - began < Self.click) }

    /// `dy` grows downwards, as in CGEvent. Returns the direction when it is to be done.
    mutating func move(_ dx: CGFloat, _ dy: CGFloat, at time: TimeInterval) -> MouseDirection? {
        x += dx
        y += dy
        if let direction {
            // Only the same way again: on the way back the hand just returns.
            let (along, across) = Self.measure(x - last.x, y - last.y, direction)
            guard along >= abs(across), steps.next(Self.measure(x, y, direction).along, at: time) else { return nil }
            last = CGPoint(x: x, y: y)
            return direction
        }
        let distance = hypot(x, y), leg = hypot(x - corner.x, y - corner.y)
        farthest = max(farthest, distance)
        if leg >= Self.jitter {
            way += leg
            corner = CGPoint(x: x, y: y)
        }
        let direction: MouseDirection = abs(x) > abs(y) ? (x < 0 ? .left : .right) : (y < 0 ? .up : .down)
        let (along, across) = Self.measure(x, y, direction)
        guard along >= (time - began < Self.quick.time ? Self.quick.distance : Self.first), abs(across) <= along * 0.6, distance >= way * 0.6
        else { return nil }
        self.direction = direction
        last = CGPoint(x: x, y: y)
        steps.begin(along, at: time)
        return direction
    }

    private static func measure(_ x: CGFloat, _ y: CGFloat, _ direction: MouseDirection) -> (along: CGFloat, across: CGFloat) {
        switch direction {
        case .left: return (-x, y)
        case .right: return (x, y)
        case .up: return (-y, x)
        case .down: return (y, x)
        }
    }
}

/// The movement of the hand while the pointer is put back all the time. macOS 27 counts the jump back as movement, once, in
/// the first event after it; earlier versions may not. So where an event shows that the pointer has just come back, the
/// reading that goes on like the movement before it is the right one.
struct PointerMovement {
    /// Where the pointer is put back to.
    var rest: CGPoint
    private var last: CGPoint
    private var lastMove = CGVector.zero

    init(rest: CGPoint) {
        self.rest = rest
        last = rest
    }

    mutating func move(_ delta: CGVector, at location: CGPoint) -> CGVector {
        let jump = CGVector(dx: rest.x - last.x, dy: rest.y - last.y)
        let away = hypot(jump.dx, jump.dy), left = hypot(location.x - rest.x, location.y - rest.y)
        var move = delta
        if away > 2, left < away / 2 {
            let without = CGVector(dx: delta.dx - jump.dx, dy: delta.dy - jump.dy)
            func change(_ to: CGVector) -> CGFloat { hypot(to.dx - lastMove.dx, to.dy - lastMove.dy) }
            if change(without) < change(delta) { move = without }
        }
        last = location
        lastMove = move
        return move
    }
}
