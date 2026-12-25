import AppKit
import Common
@testable import AppBundle

/// The host's part of a row that follows the fingers: `TrackpadGesturesController.handle` with the engine's `workspaceMenuStripPan`.
/// Everything here happens on the main thread, in the order in which the trackpad says it.
@MainActor final class FingersOnMac {
    enum Touch { case began, moved, lifted, cancelled }

    /// Hears what became of it: whether the row has it now.
    var hasHeard: ((Touch, _ isOnRow: Bool) -> Void)?
    /// Where the pointer was when it began, as long as the row goes with it.
    private var row: CGPoint?

    /// `x`: points since it began. `speed`: points per second, of the last tenth of a second.
    func hear(_ touch: Touch, x: CGFloat, speed: CGFloat, at pointer: CGPoint) {
        switch touch {
            case .began:
                if let row { _ = workspaceMenuStripPan(.cancelled, translation: 0, velocity: 0, at: row) }
                row = workspaceMenuStripPan(.began, translation: 0, velocity: 0, at: pointer) == .taken ? pointer : nil
            case .moved: if let place = row, workspaceMenuStripPan(.changed, translation: x, velocity: speed, at: place) != .taken { row = nil }
            case .lifted, .cancelled:
                guard let place = row else { break }
                row = nil
                let isOver = workspaceMenuStripPan(touch == .lifted ? .ended : .cancelled, translation: touch == .lifted ? x : 0, velocity: touch == .lifted ? speed : 0, at: place) == .taken
                return hasHeard?(touch, isOver) ?? ()
        }
        hasHeard?(touch, row != nil)
    }
}

/// Fingers that go sideways: where they were, and how fast that is, as `TrackpadSwipe` reckons it.
struct FingerPath {
    private(set) var x: CGFloat = 0
    private var samples: [(time: Micro, x: CGFloat)] = []

    mutating func goes(to x: CGFloat, at time: Micro) {
        self.x = x
        samples.append((time, x))
        samples.removeAll { time - $0.time > 100.ms }
    }

    /// Fingers that rested before they were lifted have none.
    func speed(at time: Micro) -> CGFloat {
        guard let first = samples.first, let last = samples.last, time - last.time < 100.ms, last.time > first.time else { return 0 }
        return (last.x - first.x) * 1_000_000 / CGFloat(last.time - first.time)
    }
}
