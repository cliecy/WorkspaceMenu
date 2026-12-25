import CoreGraphics

/// Finds the direction in the movement of a held button. Pure: movement in, at most one direction out.
struct MouseStroke {
    /// How far the first direction takes, and each step after it.
    static let first: CGFloat = 24
    static let step: CGFloat = 80
    /// A click may shake this much.
    static let shake: CGFloat = 12
    /// Shorter to and fro doesn't count as a way.
    private static let jitter: CGFloat = 4

    private(set) var direction: MouseDirection?
    /// Since the button went down, or since the last step.
    private var x: CGFloat = 0, y: CGFloat = 0
    /// The way so far, corner by corner. In a zigzag it is much longer than the distance.
    private var way: CGFloat = 0
    private var corner = CGPoint.zero
    private var farthest: CGFloat = 0

    /// Nothing but a click, if the button goes up now.
    var isClick: Bool { direction == nil && farthest < Self.shake }

    /// `dy` grows downwards, as in CGEvent. Returns the direction when it is to be done.
    mutating func move(_ dx: CGFloat, _ dy: CGFloat) -> MouseDirection? {
        x += dx
        y += dy
        if let direction {
            // Only going on the same way repeats it: on the way back the hand just returns.
            let (along, across) = Self.measure(x, y, direction)
            guard along >= Self.step, along >= abs(across) else { return nil }
            (x, y) = (0, 0)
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
        guard along >= Self.first, abs(across) <= along * 0.6, distance >= way * 0.6 else { return nil }
        self.direction = direction
        (x, y) = (0, 0)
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
