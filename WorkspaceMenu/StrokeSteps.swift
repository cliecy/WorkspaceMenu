import CoreGraphics
import Foundation

/// When a stroke of the mouse or a swipe does its action again while it goes on: after the same distance as the first time, and
/// not at once, because a flick is one step however far it goes. Part of the way has to come after the pause, or a hand that rests
/// at the end of a flick would do it again. Only some actions are done again; see `ShortcutCatalogue.repeats`.
struct StrokeSteps {
    let distance: CGFloat
    static let pause: TimeInterval = 0.15
    /// After the first step. A flick is over by then.
    static let flick: TimeInterval = 0.25

    private var last: (way: CGFloat, time: TimeInterval) = (0, 0)
    private var isFirst = true

    init(distance: CGFloat) { self.distance = distance }

    /// The first step. `way`: so far along the direction.
    mutating func begin(_ way: CGFloat, at time: TimeInterval) {
        last = (way, time)
        isFirst = true
    }

    /// Whether it is time for another one.
    mutating func next(_ way: CGFloat, at time: TimeInterval) -> Bool {
        guard time - last.time >= (isFirst ? Self.flick : Self.pause) else {
            last.way = max(last.way, way - distance / 2)
            return false
        }
        guard way - last.way >= distance else { return false }
        last = (way, time)
        isFirst = false
        return true
    }
}
