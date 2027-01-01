import CoreGraphics
import Foundation
import Synchronization

/// Watches the overlays themselves, from a thread of its own: says when a cover is gone, and takes away one that
/// stays too long, even while the main thread or Defi's queue hangs.
final class MotionWatchdog: Sendable {
    /// Defi's own waits add up to about 4 s after the pictures stop.
    static let limit: Duration = .milliseconds(4500)
    /// The main thread moves what the fingers hold. When it hangs for so long, the pictures stand still and hide everything.
    static let hold: Duration = .milliseconds(500)

    enum Event: Equatable, Sendable {
        case lifted(CGDirectDisplayID)
        /// The cover was still up at the limit. It is gone now, too.
        case expired(CGDirectDisplayID)
        /// Nothing travels any more.
        case still
    }

    private struct Watch {
        var since: ContinuousClock.Instant
        var limit = MotionWatchdog.limit
        /// Defi is still putting the cover up, so a missing cover means nothing yet.
        var starting = true
        /// This display was covered, now or by the motion before.
        var covered: Bool
    }

    private struct State {
        var watches: [CGDirectDisplayID: Watch] = [:]
        var moving = false
    }

    private let state = Mutex(State())
    private let isCovering: @Sendable (CGDirectDisplayID) -> Bool
    private let isMoving: @Sendable () -> Bool
    private let hide: @Sendable (CGDirectDisplayID) -> Void
    private let now: @Sendable () -> ContinuousClock.Instant
    private let report: @Sendable (Event) -> Void
    /// Wakes the thread; nil in tests that call `check` themselves.
    private let wake: DispatchSemaphore?

    init(
        isCovering: @escaping @Sendable (CGDirectDisplayID) -> Bool, isMoving: @escaping @Sendable () -> Bool,
        hide: @escaping @Sendable (CGDirectDisplayID) -> Void, now: @escaping @Sendable () -> ContinuousClock.Instant,
        ownThread: Bool = true, report: @escaping @Sendable (Event) -> Void
    ) {
        self.isCovering = isCovering
        self.isMoving = isMoving
        self.hide = hide
        self.now = now
        self.report = report
        wake = ownThread ? DispatchSemaphore(value: 0) : nil
        guard let wake else { return }
        let thread = Thread { [weak self] in
            while true {
                wake.wait()
                while let self, self.check() { Thread.sleep(forTimeInterval: 0.016) }
                if self == nil { return }
            }
        }
        thread.name = "WorkspaceMenu motion watchdog"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    deinit { wake?.signal() }

    /// Right before a cover goes up, or a running motion bends. The limit counts from here.
    func starting(_ display: CGDirectDisplayID) {
        state.withLock { state in
            let covered = state.watches[display]?.covered ?? false
            state.watches[display] = Watch(since: now(), covered: covered)
        }
        wake?.signal()
    }

    /// False if the start took so long that the limit passed meanwhile: the cover must go again.
    func started(_ display: CGDirectDisplayID) -> Bool {
        state.withLock { state in
            guard state.watches[display] != nil else { return false }
            state.watches[display]?.starting = false
            state.watches[display]?.covered = true
            state.moving = true
            return true
        }
    }

    /// The fingers have what is up now. From here on somebody has to call `beat` all the time, until the next `starting`.
    func holds(_ display: CGDirectDisplayID) {
        state.withLock { state in
            state.watches[display]?.since = now()
            state.watches[display]?.limit = Self.hold
        }
    }

    /// The main thread is alive.
    func beat(_ display: CGDirectDisplayID) {
        state.withLock { state in
            if state.watches[display]?.limit == Self.hold { state.watches[display]!.since = now() }
        }
    }

    /// Defi refused. A cover of the motion before is being taken away and still gets its event.
    func refused(_ display: CGDirectDisplayID) {
        state.withLock { state in
            if state.watches[display]?.covered == true {
                state.watches[display]?.starting = false
            } else {
                state.watches[display] = nil
            }
        }
    }

    /// One look at the overlays. False when there is nothing left to watch.
    @discardableResult func check() -> Bool {
        var events: [Event] = []
        let more = state.withLock { state in
            let now = now()
            for (display, watch) in state.watches {
                if now >= watch.since + watch.limit {
                    // Under the lock, so that it cannot hide a cover whose start comes right after.
                    if isCovering(display) || watch.covered {
                        hide(display)
                        events.append(.expired(display))
                    }
                    state.watches[display] = nil
                } else if !watch.starting, !isCovering(display) {
                    events.append(.lifted(display))
                    state.watches[display] = nil
                }
            }
            if state.moving, !isMoving() || state.watches.isEmpty {
                state.moving = false
                events.append(.still)
            }
            return !state.watches.isEmpty
        }
        // Still comes before lifted, as on screen.
        for event in events where event == .still { report(event) }
        for event in events where event != .still { report(event) }
        return more
    }
}
