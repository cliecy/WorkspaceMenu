import AppKit
import Common
import DefiMacOS
import Synchronization

// WorkspaceMenu extension: when a row that moves takes its next step. One step for each refresh of its display, right after it, so
// the apps have almost the whole time until the next one. Steps timed with a sleep drift against the refreshes, and now and then one
// of them shows nothing new and the next one twice the way.

/// Tells of the refreshes of one display while it isn't paused. It begins paused.
@MainActor
protocol RowDisplayLink: AnyObject {
    var isPaused: Bool { get set }
    func stop()
}

/// `told` gets the time of the refresh, which can be a little ago if the main thread was busy. Tests bring their own.
@MainActor var makeRowDisplayLink: @MainActor (_ display: CGDirectDisplayID, _ told: @escaping @MainActor (ContinuousClock.Instant) -> Void) -> (any RowDisplayLink)? = { ScreenLink($0, $1) }

@MainActor
final class RowTicks {
    /// Without any word from the display for this long, a step comes all the same: it sleeps, or has gone.
    private static let silence: Duration = .milliseconds(100)
    /// After so many refreshes with nothing to do it rests until `run`.
    private static let idleTicks = 10

    private let frame: Duration
    /// A step, for the moment of the refresh. Whether there was something to do, or will be.
    private let step: @MainActor (ContinuousClock.Instant) -> Bool
    private var link: (any RowDisplayLink)?
    private var last: ContinuousClock.Instant
    private var idle = 0
    private var isRunning = false, isStopped = false
    private var lastWatch = 0

    init(_ display: CGDirectDisplayID, _ step: @escaping @MainActor (ContinuousClock.Instant) -> Bool) {
        self.step = step
        frame = .seconds(1) / max(picturesPerSecond(display), 30)
        last = EngineTime.current.now()
        link = makeRowDisplayLink(display) { [weak self] in self?.tick(at: $0) }
    }

    /// There is something to do from the next refresh on.
    func run() {
        idle = 0
        if isRunning || isStopped { return }
        isRunning = true
        let now = EngineTime.current.now()
        if link == nil { last += frame * Int((now - last) / frame) } else { last = now }
        link?.isPaused = false
        watch()
    }

    func stop() {
        rest()
        isStopped = true
        link?.stop()
        link = nil
    }

    private func rest() {
        isRunning = false
        lastWatch += 1
        link?.isPaused = true
    }

    private func tick(at time: ContinuousClock.Instant) {
        // A delayed display callback may predate a watchdog step or a new run.
        // Never rewind the release glide or send the same layout twice.
        guard isRunning, time > last else { return }
        last = time
        if step(time) { idle = 0 } else { idle += 1 }
        if idle >= Self.idleTicks { rest() }
    }

    private func watch() {
        lastWatch += 1
        let number = lastWatch, frame = frame, hasLink = link != nil
        Task.startUnstructured { @MainActor [weak self] in
            while let due = self.map({ $0.last + (hasLink ? Self.silence : frame) }) {
                await EngineTime.current.sleep(due)
                guard let self, lastWatch == number, !Task.isCancelled else { return }
                let now = EngineTime.current.now()
                if hasLink {
                    if now >= last + Self.silence { tick(at: now) }
                } else {
                    // Late is late: those that were missed don't follow in a row
                    tick(at: last + frame * max(1, Int((now - last) / frame)))
                }
            }
        }
    }
}

/// The refreshes are heard on a thread of their own, because the main one hears of every second only. Everything else stays there.
@MainActor
private final class ScreenLink: RowDisplayLink {
    private var ticks: ScreenTicks?
    var isPaused = true { didSet { if isPaused != oldValue { ticks?.pause(isPaused) } } }

    init?(_ display: CGDirectDisplayID, _ told: @escaping @MainActor (ContinuousClock.Instant) -> Void) {
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }) else { return nil }
        let hop = NewestTick { [weak self] time in
            guard let self, ticks != nil, !isPaused else { return }
            let ago = min(max(CACurrentMediaTime() - time, 0), 0.1)
            told(.now - .seconds(ago))
        }
        ticks = ScreenTicks(screen, rate: Double(max(screen.maximumFramesPerSecond, 30)), isPaused: true) { hop.heard($0) }
    }

    func stop() {
        ticks?.stop()
        ticks = nil
    }
}

/// Brings the ticks to the main thread. While that one is busy they don't queue up: it gets the newest, once.
final class NewestTick: Sendable {
    private let newest = Mutex<CFTimeInterval?>(nil)
    private let told: @MainActor (CFTimeInterval) -> Void
    init(_ told: @escaping @MainActor (CFTimeInterval) -> Void) { self.told = told }

    func heard(_ time: CFTimeInterval) {
        let isFirst = newest.withLock { let isFirst = $0 == nil; $0 = time; return isFirst }
        if !isFirst { return }
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                if let time = newest.withLock({ let time = $0; $0 = nil; return time }) { told(time) }
            }
        }
    }
}
