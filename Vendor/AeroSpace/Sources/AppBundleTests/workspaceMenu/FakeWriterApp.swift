@testable import AppBundle
import AppKit
import Common

/// The time in a test, and one app's Accessibility thread on it. What the main thread, other programs and the app itself do
/// is an event: it happens at its time, also while a request blocks the thread.
final class FakeClock: WriterThread, @unchecked Sendable {
    private struct Entry {
        let at: ContinuousClock.Instant
        let order: Int
        let body: () -> Void
    }

    private(set) var now = ContinuousClock.now
    private var jobs: [() -> Void] = []
    private var timers: [Entry] = []
    private var events: [Entry] = []
    private var lastOrder = 0

    func run(_ body: @escaping @Sendable () -> Void) { jobs.append(body) }
    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) { timers.append(entry(now + delay, body)) }

    /// Not on the app's thread.
    func at(_ time: ContinuousClock.Instant, _ body: @escaping () -> Void) { events.append(entry(max(time, now), body)) }
    func after(_ delay: Duration, _ body: @escaping () -> Void) { at(now + delay, body) }

    /// The thread waits, everything else goes on.
    func block(until time: ContinuousClock.Instant) {
        while let next = events.indices.min(by: { isBefore(events[$0], events[$1]) }), events[next].at <= time {
            let event = events.remove(at: next)
            now = max(now, event.at)
            event.body()
        }
        now = max(now, time)
    }

    /// The program has crashed: nothing of it runs any more. What the app and others do goes on.
    func crash() { (jobs, timers) = ([], []) }

    /// Lets time pass. A job that has begun is finished, so it can become later.
    func pass(_ time: Duration) {
        let end = now + time
        while now < end {
            block(until: now)
            if let next = timers.indices.min(by: { isBefore(timers[$0], timers[$1]) }), timers[next].at <= now {
                timers.remove(at: next).body()
            } else if !jobs.isEmpty {
                jobs.removeFirst()()
            } else {
                block(until: min((timers + events).map(\.at).min() ?? end, end))
            }
        }
        block(until: now)
    }

    private func entry(_ at: ContinuousClock.Instant, _ body: @escaping () -> Void) -> Entry {
        lastOrder += 1
        return Entry(at: at, order: lastOrder, body: body)
    }
    private func isBefore(_ a: Entry, _ b: Entry) -> Bool { (a.at, a.order) < (b.at, b.order) }
}

/// An app as unkind as real ones, behind the same interface as the real one:
/// - It handles one request after the other. One that gets no answer in time is carried out later all the same.
/// - It answers before its window has moved on the screen (`lag`).
/// - `AXEnhancedUserInterface` counts at the moment it handles a position, and other programs switch it on whenever they like.
/// - After a window has come to another display, it still counts as being on the old one for a while (`staysOnOldDisplay`).
///   A size it gets then is cut at the right and lower edge of that one.
/// - After it has quit, every request gets an error at once.
final class FakeWriterApp: WriterApp, @unchecked Sendable {
    enum Fault: CaseIterable { case refused, refusedButDone, lost }

    struct Position {
        let at: ContinuousClock.Instant
        let window: UInt32
        let topLeft: CGPoint
        /// The window slides there for a quarter of a second.
        let slides: Bool
        /// The last thing the writer had heard or done about the flag said that it is on.
        let wasKnownToSlide: Bool
    }

    let clock: FakeClock

    // How it behaves. Requests are named "on?", "on", "off", "frame1?", "position1", "size1" and "raise1".
    var takes: (String) -> Duration = { _ in .microseconds(100) }
    /// From handling a request until the window server shows the result.
    var lag: () -> Duration = { .zero }
    var fault: (String) -> Fault? = { _ in nil }
    /// Runs when a request is sent, before the app gets it.
    var onRequest: (String) -> Void = { _ in }
    var smallestSize = CGSize.zero
    var displays = [CGRect(x: 0, y: 0, width: 1512, height: 982)]
    var staysOnOldDisplay = Duration.zero
    /// How long after coming to the front another program switches the flag on.
    var flagAfterActivation: () -> Duration? = { nil }

    // What it is like now
    private(set) var flag: Bool
    /// What it says itself.
    private(set) var frames: [UInt32: CGRect]
    /// What the window server draws.
    private(set) var screen: [UInt32: CGRect]
    private(set) var front: UInt32?
    private(set) var isDead = false
    private(set) var busyUntil: ContinuousClock.Instant
    private var oldDisplay: [UInt32: (frame: CGRect, until: ContinuousClock.Instant)] = [:]
    private var screenAt: [UInt32: ContinuousClock.Instant] = [:]

    // What happened
    private(set) var requests: [(name: String, at: ContinuousClock.Instant)] = []
    private(set) var handled: [(name: String, at: ContinuousClock.Instant)] = []
    private(set) var positions: [Position] = []
    private(set) var hasFlagEverBeenOn: Bool
    private var isKnownOn = false

    var slides: Int { positions.count { $0.slides } }

    init(_ clock: FakeClock, flag: Bool, windows: [UInt32: CGRect]) {
        self.clock = clock
        self.flag = flag
        hasFlagEverBeenOn = flag
        frames = windows
        screen = windows
        busyUntil = clock.now
    }

    // MARK: - What others do to it

    func switchFlagOn() {
        flag = true
        hasFlagEverBeenOn = true
    }
    /// As it really happens: the other program's request waits in the app's queue behind those that came before it.
    func askForFlagOn() {
        if isDead { return }
        busyUntil = max(clock.now, busyUntil) + takes("others")
        clock.at(busyUntil) { if !self.isDead { self.switchFlagOn() } }
    }
    func switchFlagOff() { flag = false }
    func activate() {
        if let delay = flagAfterActivation() { clock.after(delay) { self.switchFlagOn() } }
    }
    /// The user, macOS or the app itself.
    func move(_ window: UInt32, to frame: CGRect) {
        guard frames[window] != nil else { return }
        frames[window] = frame
        show(window)
    }
    func closeWindow(_ window: UInt32) {
        frames[window] = nil
        screen[window] = nil
    }
    func quit() { isDead = true }
    /// It does nothing for a while. Requests pile up.
    func hang(for time: Duration) { busyUntil = max(busyUntil, clock.now) + time }
    func forgetHistory() {
        requests = []
        handled = []
        positions = []
    }

    /// Where most of it is. A parked window is on the display in whose corner it is.
    private func display(of frame: CGRect) -> CGRect? {
        func area(_ display: CGRect) -> CGFloat {
            let part = display.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        return displays.max { area($0) < area($1) }.flatMap { area($0) > 0 ? $0 : nil }
    }

    private func show(_ window: UInt32, slides: Bool = false) {
        let at = max(clock.now + lag() + (slides ? .milliseconds(250) : .zero), screenAt[window] ?? clock.now)
        screenAt[window] = at
        let frame = frames[window]
        clock.at(at) { if self.screen[window] != nil { self.screen[window] = frame } }
    }

    // MARK: - WriterApp

    func readFlag(limit: Duration) -> AppReply<Bool> {
        let reply = handle("on?", nil, limit) { self.flag }
        if case .answer(let value) = reply { isKnownOn = value }
        return reply
    }
    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> {
        isKnownOn = value
        return handle(value ? "on" : "off", nil, limit) { self.flag = value }
    }
    func readFrame(_ window: UInt32, limit: Duration) -> AppReply<CGRect> {
        handle("frame\(window)?", window, limit) { self.frames[window]! }
    }
    func setTopLeft(_ window: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        let isKnownOn = isKnownOn
        return handle("position\(window)", window, limit) {
            let old = self.frames[window]!.origin
            let slides = self.flag && max(abs(old.x - topLeft.x), abs(old.y - topLeft.y)) >= 5
            self.positions.append(Position(at: self.clock.now, window: window, topLeft: topLeft.asCGPoint, slides: slides, wasKnownToSlide: isKnownOn))
            let from = self.display(of: self.frames[window]!)
            self.frames[window]!.origin = topLeft.asCGPoint
            if let from, from != self.display(of: self.frames[window]!) { self.oldDisplay[window] = (from, self.clock.now + self.staysOnOldDisplay) }
            self.show(window, slides: slides)
        }
    }
    func setSize(_ window: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> {
        handle("size\(window)", window, limit) {
            var size = size
            if let old = self.oldDisplay[window], self.clock.now < old.until {
                let origin = self.frames[window]!.origin
                if origin.x < old.frame.maxX { size.width = min(size.width, old.frame.maxX - origin.x) }
                if origin.y < old.frame.maxY { size.height = min(size.height, old.frame.maxY - origin.y) }
            }
            self.frames[window]!.size = CGSize(width: max(size.width, self.smallestSize.width), height: max(size.height, self.smallestSize.height))
            self.show(window)
        }
    }
    func raise(_ window: UInt32, limit: Duration) -> AppReply<Void> {
        handle("raise\(window)", window, limit) { self.front = window }
    }

    /// Runs `body` when the app gets to it, which can be after the caller has given up.
    private func handle<T: Sendable>(_ name: String, _ window: UInt32?, _ limit: Duration, _ body: @escaping () -> T) -> AppReply<T> {
        onRequest(name)
        requests.append((name, clock.now))
        if isDead { return .refused }
        let fault = fault(name)
        let doneAt = max(clock.now, busyUntil) + takes(name)
        busyUntil = doneAt
        var reply: AppReply<T>?
        clock.at(doneAt) {
            if self.isDead { return }
            self.handled.append((name, self.clock.now))
            if let window, self.frames[window] == nil { return reply = .gone }
            switch fault {
                case nil: reply = .answer(body())
                case .refused: reply = .refused
                case .refusedButDone: _ = body(); reply = .refused
                case .lost: break
            }
        }
        let givesUpAt = clock.now + limit
        clock.block(until: min(doneAt, givesUpAt))
        if let reply { return reply }
        if isDead { return .refused }
        clock.block(until: givesUpAt)
        return .silent
    }
}

/// Repeatable chance.
struct FakeChance {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    /// 0 ..< limit
    mutating func next(_ limit: Int) -> Int {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(limit))
    }
    mutating func chance(_ percent: Int) -> Bool { next(100) < percent }
}
