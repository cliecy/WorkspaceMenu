import AppKit
import QuartzCore
import Synchronization

// The refreshes of a display, heard on a thread of their own. On the main run loop of an app macOS 27 tells of every second one
// only, 5 to 7 ms late, whatever rate was asked for and also while that thread has nothing to do.

/// What tells of the refreshes. Tests bring a timer.
protocol TickSource: AnyObject {
    /// On the thread that hears them, like the two others.
    func add(to loop: RunLoop)
    func pause(_ isPaused: Bool)
    func end()
}

/// Runs from `init` to `stop`, and sleeps while the source says nothing.
final class TickThread: @unchecked Sendable {
    private let lock = NSLock()
    private let source: any TickSource
    /// Nil before the thread runs and after it has ended.
    private var loop: CFRunLoop?
    private var waiting: [() -> Void] = []
    private var hasStopped = false
    private(set) var thread: Thread!

    init(_ source: any TickSource, name: String) {
        self.source = source
        thread = Thread { [self] in run() }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    var isStopped: Bool { lock.withLock { hasStopped } }

    /// One more tick may come after this, so whoever hears it looks whether it still counts.
    func stop() {
        let isFirst = lock.withLock { let was = hasStopped; hasStopped = true; return !was }
        if isFirst { perform { CFRunLoopStop(CFRunLoopGetCurrent()) } }
    }

    func pause(_ isPaused: Bool) { perform { [source] in source.pause(isPaused) } }

    private func perform(_ block: @escaping () -> Void) {
        lock.withLock {
            guard let loop else { return waiting.append(block) }
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, block)
            CFRunLoopWakeUp(loop)
        }
    }

    private func run() {
        // Without anything to wait for the loop would come back at once, again and again
        RunLoop.current.add(Port(), forMode: .default)
        source.add(to: .current)
        let early = lock.withLock { () -> [() -> Void] in
            loop = CFRunLoopGetCurrent()
            defer { waiting = [] }
            return waiting
        }
        for block in early { block() }
        while !isStopped { CFRunLoopRunInMode(.defaultMode, 1e9, false) }
        source.end()
        lock.withLock { loop = nil }
    }
}

/// Tells of each refresh of a screen, on a thread of its own, with the time of that refresh.
public final class ScreenTicks: Sendable {
    private let thread: TickThread

    /// `rate`: refreshes per second.
    @MainActor public init(_ screen: NSScreen, rate: Double, isPaused: Bool = false, heard: @escaping @Sendable (CFTimeInterval) -> Void) {
        let link = Link(heard)
        let made = screen.displayLink(target: link, selector: #selector(Link.refreshed))
        // A display that can go slower to save power doesn't while a row moves
        made.preferredFrameRateRange = CAFrameRateRange(minimum: Float(rate), maximum: Float(rate), preferred: Float(rate))
        made.isPaused = isPaused
        link.link = made
        thread = TickThread(link, name: "WorkspaceMenu refreshes")
    }
    deinit { thread.stop() }

    public func pause(_ isPaused: Bool) { thread.pause(isPaused) }
    public func stop() { thread.stop() }

    private final class Link: NSObject, TickSource {
        var link: CADisplayLink?
        private let heard: @Sendable (CFTimeInterval) -> Void
        init(_ heard: @escaping @Sendable (CFTimeInterval) -> Void) { self.heard = heard }

        func add(to loop: RunLoop) { link?.add(to: loop, forMode: .default) }
        func pause(_ isPaused: Bool) { link?.isPaused = isPaused }
        func end() {
            link?.invalidate() // It holds on to this object until then
            link = nil
        }
        @objc func refreshed(_ link: CADisplayLink) { heard(link.timestamp) }
    }
}

/// The refreshes of one pan, and when the thread heard of each. For one line in the log at its end.
final class PanTickLog: Sendable {
    private let ticks = Mutex<[(at: CFTimeInterval, heard: CFTimeInterval)]>([])
    func add(_ time: CFTimeInterval) { ticks.withLock { $0.append((time, CACurrentMediaTime())) } }

    /// Nil: fewer than two.
    var line: String? {
        let ticks = ticks.withLock { $0 }
        let gaps = zip(ticks, ticks.dropFirst()).map { ($1.at - $0.at) * 1_000 }.sorted(), late = ticks.map { ($0.heard - $0.at) * 1_000 }.max() ?? 0
        guard let longest = gaps.last else { return nil }
        return "pan ticks=\(ticks.count) median=\(gaps[gaps.count / 2]) longest=\(longest) late=\(late)"
    }
}
