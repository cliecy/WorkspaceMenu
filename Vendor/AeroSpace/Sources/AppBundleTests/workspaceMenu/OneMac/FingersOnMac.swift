import AppKit
import Common
@testable import AppBundle

/// The host's part of a row that follows the fingers: `TrackpadGesturesController` with the engine's `workspaceMenuStripPan`.
/// Everything here happens on the main thread, in the order in which the trackpad says it.
@MainActor final class FingersOnMac {
    enum Touch { case began, moved, lifted, cancelled }

    private enum Row {
        case none
        /// It is there, but still busy. It is asked again as the fingers move on.
        case awaited(CGPoint)
        /// `start`: where the fingers were when it was taken.
        case held(CGPoint, start: CGFloat)
        case lost
    }

    /// Hears what became of it: whether the row has it now.
    var hasHeard: ((Touch, _ isOnRow: Bool) -> Void)?
    private let mac: FakeMac
    private var row = Row.none, x: CGFloat = 0, heardAt: Micro = 0
    private var isHeld: Bool { if case .held = row { true } else { false } }
    /// In seconds since the Mac started, as the trackpad says it.
    private var time: TimeInterval { TimeInterval(mac.clock.now) / 1_000_000 }

    init(_ mac: FakeMac) { self.mac = mac }

    /// `x`: points since it began. `speed`: points per second, of the last tenth of a second.
    func hear(_ touch: Touch, x: CGFloat, speed: CGFloat, at pointer: CGPoint) {
        self.x = x
        heardAt = mac.clock.now
        switch touch {
            case .began:
                letsGo(.cancelled)
                row = .none
                workspaceMenuFingersDown(at: pointer)
                asks(at: pointer)
            case .moved:
                switch row {
                    case .none, .lost: break
                    case .awaited(let place): asks(at: place)
                    case .held(let place, let start): if workspaceMenuStripPan(.changed, translation: x - start, velocity: speed, at: place, time: time) != .taken { row = .lost }
                }
            case .lifted, .cancelled:
                // Not as an argument of `hasHeard`: it would happen only if somebody listens
                let wasOnRow = touch == .lifted ? letsGo(.ended, speed: speed) : letsGo(.cancelled)
                hasHeard?(touch, wasOnRow)
                return
        }
        hasHeard?(touch, isHeld)
    }

    /// A lift can get lost. After eight seconds without a word the row stays where the fingers had it.
    private func watches() {
        mac.clock.after(max(0, heardAt + 8000.ms - mac.clock.now)) { [self] in
            MainActor.assumeIsolated {
                if !isHeld { return }
                if mac.clock.now - heardAt < 8000.ms { return watches() }
                mac.main.post("fingers") { [self] in if isHeld { letsGo(.ended) } }
            }
        }
    }

    private func asks(at place: CGPoint) {
        switch workspaceMenuStripPan(.began, translation: 0, velocity: 0, at: place, time: time) {
            case .taken:
                row = .held(place, start: x)
                watches()
            case .busy: row = .awaited(place)
            case .noRow: if case .awaited = row { row = .lost }
        }
    }

    @discardableResult private func letsGo(_ end: StripPanPhase, speed: CGFloat = 0) -> Bool {
        defer { row = .lost }
        guard case .held(let place, let start) = row else { return false }
        let isEnd = if case .ended = end { true } else { false }
        return workspaceMenuStripPan(end, translation: isEnd ? x - start : 0, velocity: speed, at: place, time: time) == .taken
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
