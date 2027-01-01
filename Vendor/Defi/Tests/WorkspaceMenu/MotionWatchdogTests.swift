import AppKit
import CoreGraphics
import Synchronization
import Testing

@testable import DefiMacOS

/// A clock that stands still until told otherwise.
final class FakeClock: Sendable {
    private struct State {
        var now = ContinuousClock.now
        var waiting: [(ContinuousClock.Instant, @Sendable () -> Void)] = []
    }
    private let state = Mutex(State())
    var now: ContinuousClock.Instant { state.withLock { $0.now } }
    var motion: MotionClock {
        MotionClock(now: { self.now }, at: { instant, work in self.state.withLock { $0.waiting.append((instant, work)) } })
    }
    func advance(_ duration: Duration) {
        let due = state.withLock { state in
            state.now += duration
            let now = state.now
            defer { state.waiting.removeAll { $0.0 <= now } }
            return state.waiting.filter { $0.0 <= now }
        }
        for (_, work) in due { work() }
    }
}

final class Box<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    var value: Value {
        get { mutex.withLock { $0 } }
        set { mutex.withLock { $0 = newValue } }
    }
    func change(_ body: @Sendable (inout Value) -> Void) { mutex.withLock { body(&$0) } }
}

struct MotionWatchdogTests {
    private let clock = FakeClock()
    private let covering = Box<Set<CGDirectDisplayID>>([])
    private let moving = Box(false)
    private let events = Box<[MotionWatchdog.Event]>([])

    private func watchdog(ownThread: Bool = false) -> MotionWatchdog {
        let covering = covering, moving = moving, events = events, clock = clock
        return MotionWatchdog(
            isCovering: { covering.value.contains($0) }, isMoving: { moving.value },
            hide: { display in covering.change { $0.remove(display) } },
            now: { clock.now }, ownThread: ownThread, report: { event in events.change { $0.append(event) } }
        )
    }

    private func cover(_ watchdog: MotionWatchdog, _ display: CGDirectDisplayID = 1) {
        watchdog.starting(display)
        covering.change { $0.insert(display) }
        moving.value = true
        #expect(watchdog.started(display))
    }

    @Test func tellsStillAndThenLiftedOnce() {
        let watchdog = watchdog()
        cover(watchdog)
        #expect(watchdog.check())
        #expect(events.value.isEmpty)
        moving.value = false
        #expect(watchdog.check())
        covering.value = []
        #expect(!watchdog.check())
        #expect(!watchdog.check())
        #expect(events.value == [.still, .lifted(1)])
    }

    @Test func takesAwayACoverAtTheLimit() {
        let watchdog = watchdog()
        cover(watchdog)
        clock.advance(.milliseconds(4499))
        #expect(watchdog.check())
        clock.advance(.milliseconds(1))
        #expect(!watchdog.check())
        #expect(covering.value.isEmpty)
        #expect(events.value == [.still, .expired(1)])
    }

    @Test func countsFromTheLastStart() {
        let watchdog = watchdog()
        cover(watchdog)
        clock.advance(.seconds(3))
        cover(watchdog)
        clock.advance(.seconds(3))
        #expect(watchdog.check())
        #expect(covering.value == [1])
        clock.advance(.milliseconds(1500))
        #expect(!watchdog.check())
        #expect(covering.value.isEmpty)
    }

    @Test func watchesEachDisplayByItself() {
        let watchdog = watchdog()
        cover(watchdog, 1)
        clock.advance(.seconds(2))
        cover(watchdog, 2)
        clock.advance(.milliseconds(2500))
        #expect(watchdog.check())
        #expect(covering.value == [2])
        #expect(events.value == [.expired(1)])
    }

    @Test func aStartThatIsNotCoveredYetIsNotLifted() {
        let watchdog = watchdog()
        watchdog.starting(1)
        #expect(watchdog.check())
        #expect(events.value.isEmpty)
        // Refused by Defi: nobody hears of it.
        watchdog.refused(1)
        #expect(!watchdog.check())
        #expect(events.value.isEmpty)
    }

    @Test func aRefusedStartOverARunningMotionStillLifts() {
        let watchdog = watchdog()
        cover(watchdog)
        watchdog.starting(1)
        covering.value = []
        #expect(watchdog.check())
        watchdog.refused(1)
        moving.value = false
        #expect(!watchdog.check())
        #expect(events.value == [.still, .lifted(1)])
    }

    @Test func aStartThatHangsPastTheLimitIsTakenBack() {
        let watchdog = watchdog()
        watchdog.starting(1)
        clock.advance(.seconds(5))
        #expect(!watchdog.check())
        #expect(!watchdog.started(1))
        #expect(events.value.isEmpty)
    }

    /// The real thread, and nothing but it: the main thread is stuck the whole time.
    @Test @MainActor func worksWhileTheMainThreadHangs() {
        let watchdog = watchdog(ownThread: true)
        cover(watchdog)
        clock.advance(.seconds(5))
        for _ in 0..<200 where !covering.value.isEmpty { usleep(10_000) }
        #expect(covering.value.isEmpty)
        withExtendedLifetime(watchdog) {}
    }

    /// The overlay as Defi builds it, never ordered in, so nothing is on screen.
    @Test @MainActor func hidesTheOverlaysLayerFromAnotherThread() async throws {
        let panel = RibbonProxyRenderer.overlayPanel(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        struct Root: @unchecked Sendable { let layer: CALayer }
        let root = Root(layer: try #require(panel.contentView?.layer))
        // AppKit shows the layer of a new panel by itself: no pictures, so no cover.
        root.layer.isHidden = false
        #expect(!DefiStage.isUp(root.layer))
        root.layer.addSublayer(CALayer())
        #expect(DefiStage.isUp(root.layer))
        // The main thread waits, and may not be needed.
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { DefiStage.hide(root.layer); done.signal() }
        let finished = waitBlocking(done)
        #expect(finished)
        #expect(!DefiStage.isUp(root.layer))
        #expect(!panel.isVisible)
    }

    @Test func findsTheOverlayOfADisplayByItsPlace() {
        // A second display below and to the right of a primary that is 1000 high; AppKit counts from the bottom.
        let area = CGRect(x: 1600, y: 1040, width: 900, height: 700).motion
        #expect(DefiStage.covers(CGRect(x: 1600, y: -740, width: 900, height: 700), area, primaryHeight: 1000))
        #expect(!DefiStage.covers(CGRect(x: 1600, y: 1040, width: 900, height: 700), area, primaryHeight: 1000))
    }
}

/// `DispatchSemaphore.wait` may not be called from async code; here the blocking is the point.
private func waitBlocking(_ done: DispatchSemaphore) -> Bool { done.wait(timeout: .now() + 2) == .success }
