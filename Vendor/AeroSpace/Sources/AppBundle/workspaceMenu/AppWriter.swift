import AppKit
import Common
import Synchronization

/// WorkspaceMenu: a frame to ask an app for, in global coordinates from the top left. Nil leaves that part alone.
struct WantedFrame: Equatable, Sendable {
    var topLeft: Point?
    var size: CGSize?
}

/// WorkspaceMenu: what a write ends in. Every write ends in exactly one of these.
enum WriteEnd: Equatable, Sendable {
    /// What the app says, never that the window is on screen there (`SeenWindows` knows that). `frame` is where the app
    /// says the window is now, nil if it didn't say. `refusedSize` is set when the window is at the right place with
    /// another size, as apps with a smallest size do.
    case taken(frame: CGRect?, refusedSize: CGSize?)
    /// The app didn't answer in time, or refused. It may still carry the write out later.
    case failed
    /// The window or its app no longer exists.
    case gone
    /// A newer frame was asked for, or `withdraw` took this one back.
    case replaced
}

struct WriteNews: Equatable, Sendable {
    enum What: Equatable, Sendable {
        /// The app has confirmed the position and the size is still to come. Not an end. A write without a size to
        /// change ends right away instead.
        case placed
        case ended(WriteEnd)
    }

    let window: UInt32
    /// What `AppWriter.ask` returned.
    let write: Int
    let what: What
}

/// WorkspaceMenu: one app's windows. Every call is one request that the app has to answer. Called on the app's thread.
protocol WriterApp: Sendable {
    /// `AXEnhancedUserInterface`
    func readFlag() -> AppReply<Bool>
    func setFlag(_ value: Bool) -> AppReply<Void>
    func readFrame(_ window: UInt32) -> AppReply<CGRect>
    func setTopLeft(_ window: UInt32, _ topLeft: Point) -> AppReply<Void>
    func setSize(_ window: UInt32, _ size: CGSize) -> AppReply<Void>
}

enum AppReply<Value: Sendable>: Sendable {
    case answer(Value)
    /// An error. Some apps answer with one and do it all the same.
    case refused
    /// No answer in time. The request stays in the app's queue and is carried out later, in order.
    case silent
    case gone
}

/// WorkspaceMenu: the thread that talks to one app.
protocol WriterThread: Sendable {
    /// Runs `body` on the thread after everything asked for earlier. May be called on any thread.
    func run(_ body: @escaping @Sendable () -> Void)
    /// Only called on the thread itself.
    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void)
    var now: ContinuousClock.Instant { get }
}

/// WorkspaceMenu: asks one app for the frames of its windows, on that app's own thread. Nothing here waits for another
/// app. All functions return at once. Call them from one thread, in the app the main one.
///
/// While `AXEnhancedUserInterface` is on, AppKit answers a change of position with a slide of a quarter of a second.
/// Assistive programs switch it on whenever they like, mostly when an app comes to the front. So it is read before every
/// single write, and switched off if it is on. It is given back once the app has had no write for a while. Only another
/// program that switches it on between that last read and the write can still cause a slide.
///
/// The positions of all windows go before their sizes: a position is quick, and a new size can take an app long.
final class AppWriter: Sendable {
    /// How long after the last write the flag is given back.
    static let holdsFlag: Duration = .milliseconds(250)
    /// An app that takes longer to answer has other requests waiting, maybe one that switches the flag on.
    static let slowAnswer: Duration = .milliseconds(2)
    static let extraChecks = 4
    /// An app that didn't answer isn't asked questions for this long. Each one would take a second.
    static let trustsSilence: Duration = .seconds(1)
    /// After working this long without a break, the thread's other jobs get a turn.
    static let longestTurn: Duration = .milliseconds(100)
    static let refusedGiveBacks = 6
    /// A window whose turn never came before its next frames were asked for keeps its place after this many of them.
    static let patience = 2

    private struct Write {
        let id: Int
        let window: UInt32
        let wanted: WantedFrame
        let isAssisted: Bool
        /// The one it replaced was still waiting for its size. Then this size follows at once, or a window that is asked
        /// for a new frame all the time would never get any.
        let isSizeOverdue: Bool
        /// The place in the queue: usually its own `id`.
        let turn: Int
        /// How many frames for this window were replaced without a single request since it last had its turn.
        let passedOver: Int
        var hasStarted = false
        /// The position is done.
        var needsOnlySize = false
        /// Where the window was before the first request, as far as the app said.
        var before: CGRect?
    }

    /// How an app answered a frame, to not ask for the same again.
    private struct Settled {
        let wanted: WantedFrame
        let took: CGRect
    }

    private struct State {
        var lastWrite = 0
        var writes: [UInt32: Write] = [:]
        var settled: [UInt32: Settled] = [:]
        /// The last frame whose size the window refused. Kept while the window is parked and comes back.
        var refused: [UInt32: Settled] = [:]
        /// What was sent to a window and hasn't been seen in its answers yet. Some apps carry a request out after
        /// answering it. Until then they name the old frame, and that must not pass for "already there".
        var underWay: [UInt32: WantedFrame] = [:]
        var isWorking = false
        var isClosed = false

        /// The flag was on and we switched it off, or are about to. Set before "off" is sent: some apps answer with an
        /// error, or too late, and switch it off all the same.
        var owesFlag = false
        /// The last answer that wasn't our own doing.
        var wasOn = false
        var giveBackAt: ContinuousClock.Instant?
        /// The earliest timer that hasn't run yet.
        var timerAt: ContinuousClock.Instant?
        var failedGiveBacks = 0
        var refusedGiveBacks = 0
        var silentUntil: ContinuousClock.Instant?

        func isOpen(_ write: Write) -> Bool { writes[write.window]?.id == write.id }

        mutating func next() -> Write? {
            let next = writes.values.min { ($0.needsOnlySize ? 1 : 0, $0.turn) < ($1.needsOnlySize ? 1 : 0, $1.turn) }
            if let next { writes[next.window]?.hasStarted = true } else { isWorking = false }
            return next
        }
    }

    private let app: any WriterApp
    private let thread: any WriterThread
    private let isAssisted: @Sendable () -> Bool
    private let news: @Sendable (WriteNews) -> Void
    private let state = Mutex(State())

    /// The flag is off because of this writer and not given back yet.
    var owesFlag: Bool { state.withLock { $0.owesFlag } }

    /// `news` is called on the app's thread, or inside `ask`, `withdraw` and `close` on the caller's. So it should only
    /// pass the news on. `isAssisted` says whether VoiceOver or Switch Control runs, which need the flag.
    init(
        app: any WriterApp,
        thread: any WriterThread,
        isAssisted: @escaping @Sendable () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled },
        news: @escaping @Sendable (WriteNews) -> Void,
    ) {
        self.app = app
        self.thread = thread
        self.isAssisted = isAssisted
        self.news = news
    }

    /// Returns the number of the write. If the window is already being asked for this frame, that is the number of the
    /// write under way, which still ends once. A frame that the app has answered before isn't sent again while the
    /// window is where the app put it: the same answer comes back. The windows asked for first come first.
    @discardableResult
    func ask(_ window: UInt32, _ wanted: WantedFrame) -> Int {
        let isAssisted = isAssisted()
        let (id, replaced, isClosed, startsWork) = state.withLock { state in
            let old = state.writes[window]
            if let old, old.wanted == wanted { return (old.id, nil as Int?, false, false) }
            state.lastWrite += 1
            if state.isClosed { return (state.lastWrite, nil, true, false) }
            let passedOver = old.map { $0.hasStarted ? 0 : $0.passedOver + 1 } ?? 0
            state.writes[window] = Write(
                id: state.lastWrite, window: window, wanted: wanted, isAssisted: isAssisted,
                isSizeOverdue: old.map { $0.needsOnlySize || $0.isSizeOverdue } ?? false,
                turn: passedOver >= Self.patience ? old?.turn ?? state.lastWrite : state.lastWrite, passedOver: passedOver,
            )
            defer { state.isWorking = true }
            return (state.lastWrite, old?.id, false, !state.isWorking)
        }
        if let replaced { news(WriteNews(window: window, write: replaced, what: .ended(.replaced))) }
        if isClosed { news(WriteNews(window: window, write: id, what: .ended(.gone))) }
        if startsWork { thread.run { self.work() } }
        return id
    }

    /// Sends nothing more for this window. What the app is handling right now can't be stopped.
    func withdraw(_ window: UInt32) {
        guard let old = state.withLock({ $0.writes.removeValue(forKey: window) }) else { return }
        news(WriteNews(window: window, write: old.id, what: .ended(.replaced)))
    }

    /// The next frame is sent even if the app has answered it before. For a window that closed (its number is kept
    /// otherwise), and without a window for all of them, after a wake, a display change or a change of layout.
    func forget(_ window: UInt32? = nil) {
        state.withLock { state in
            if let window {
                state.settled[window] = nil
                state.refused[window] = nil
                state.underWay[window] = nil
            } else {
                state.settled = [:]
                state.refused = [:]
            }
        }
    }

    /// For pause and quit: does everything asked for so far, gives the flag back without the usual delay and then calls
    /// `done` on the app's thread. An app that doesn't answer takes a second per request, so quitting needs a limit.
    func finish(_ done: @escaping @Sendable () -> Void = {}) {
        if state.withLock({ $0.isClosed }) { return done() }
        thread.run {
            self.work(mayPause: false)
            self.giveBack()
            done()
        }
    }

    /// The app has quit or isn't managed any more. Call it before the thread is told to stop. It gives the flag back.
    func close() {
        let open = state.withLock { state in
            defer {
                state.writes = [:]
                state.settled = [:]
                state.refused = [:]
                state.isClosed = true
            }
            return state.isClosed ? nil : state.writes.values.sorted { $0.id < $1.id }
        }
        guard let open else { return }
        for write in open { news(WriteNews(window: write.window, write: write.id, what: .ended(.gone))) }
        thread.run {
            // No timer will run any more. An unanswered request stays in the app's queue, a refused one is sent again.
            for _ in 0 ..< 3 where self.owesFlag { self.giveBack() }
        }
    }

    // MARK: - On the app's thread

    private func work(mayPause: Bool = true) {
        let start = thread.now
        while let write = state.withLock({ $0.next() }) {
            if mayPause && thread.now - start > Self.longestTurn { return thread.run { self.work() } }
            if write.needsOnlySize { resize(write) } else { place(write) }
        }
        setTimer()
    }

    private func place(_ write: Write) {
        let before: CGRect?
        switch ask({ app.readFrame(write.window) }) {
            case .answer(let frame): before = frame
            case .refused, .silent: before = nil
            case .gone: return end(write, .gone)
        }
        var write = write
        write.before = before
        let (settled, refused, underWay) = state.withLock { ($0.settled[write.window], $0.refused[write.window], $0.underWay[write.window]) }
        let isOriginSure = underWay?.topLeft == nil || underWay?.topLeft == write.wanted.topLeft
        let isSizeSure = underWay?.size == nil || underWay?.size == write.wanted.size || write.wanted.size == nil
        if let before, let settled, settled.wanted == write.wanted, before.isAbout(settled.took), isOriginSure, isSizeSure {
            return end(write, write.wanted.taken(before))
        }
        var topLeft = write.wanted.topLeft, size = write.wanted.size
        if let before {
            if let wanted = topLeft, isOriginSure, before.origin.isAbout(wanted.asCGPoint) { topLeft = nil }
            let hasRefused = refused.map { $0.wanted == write.wanted && before.size.isAbout($0.took.size) } ?? false
            if let wanted = size, isSizeSure, hasRefused || before.size.isAbout(wanted) { size = nil }
        }

        var isRefused = false
        if let topLeft {
            switch sendTopLeft(write, topLeft) {
                case nil: return
                case .answer: break
                case .refused: isRefused = true
                case .silent: return end(write, .failed)
                case .gone: return end(write, .gone)
            }
        }
        guard size != nil else { return topLeft == nil ? end(write, write.wanted.taken(before)) : conclude(write, isRefused) }
        write.needsOnlySize = true
        write.hasStarted = true
        let isOpen = state.withLock { [write] state in
            guard state.isOpen(write) else { return false }
            state.writes[write.window] = write
            return true
        }
        guard isOpen else { return }
        if !isRefused && write.wanted.topLeft != nil { news(WriteNews(window: write.window, write: write.id, what: .placed)) }
        if topLeft == nil || write.isSizeOverdue || write.passedOver >= Self.patience { resize(write) }
    }

    private func resize(_ write: Write) {
        guard let size = write.wanted.size else { return }
        var isRefused = false
        for isSecond in [false, true] {
            switch sendSize(write, size) {
                case nil: return
                case .answer: break
                case .refused: isRefused = true
                case .silent: return end(write, .failed)
                case .gone: return end(write, .gone)
            }
            // With its old size the window may not have fitted at the new place, and the new size not at the wrong place
            let reply = ask { app.readFrame(write.window) }
            guard !isSecond, let topLeft = write.wanted.topLeft,
                  case .answer(let now) = reply, !now.origin.isAbout(topLeft.asCGPoint) else { return conclude(write, isRefused, reply) }
            switch sendTopLeft(write, topLeft) {
                case nil: return
                case .answer: break
                case .refused: isRefused = true
                case .silent: return end(write, .failed)
                case .gone: return end(write, .gone)
            }
            if now.size.isAbout(size) { break }
        }
        conclude(write, isRefused)
    }

    /// The app has answered. `reply` is what it says about the frame since then.
    private func conclude(_ write: Write, _ isRefused: Bool, _ reply: AppReply<CGRect>? = nil) {
        let now: CGRect
        switch reply ?? ask({ app.readFrame(write.window) }) {
            case .answer(let frame):
                now = frame
                state.withLock { state in
                    if let sent = state.underWay[write.window]?.topLeft, frame.origin.isAbout(sent.asCGPoint) { state.underWay[write.window]?.topLeft = nil }
                    if let sent = state.underWay[write.window]?.size, frame.size.isAbout(sent) { state.underWay[write.window]?.size = nil }
                }
            case .refused, .silent: return end(write, isRefused ? .failed : .taken(frame: nil, refusedSize: nil))
            case .gone: return end(write, .gone)
        }
        let isInPlace = write.wanted.topLeft.map { now.origin.isAbout($0.asCGPoint) } ?? true
        if isRefused && !isInPlace { return end(write, .failed) }
        // A window that didn't move at all may belong to an app that forgot the request. It must get the next one.
        let hasMoved = write.before.map { !now.origin.isAbout($0.origin) } ?? false
        end(write, write.wanted.taken(now), settled: isInPlace || hasMoved ? now : nil)
    }

    private func end(_ write: Write, _ end: WriteEnd, settled: CGRect? = nil) {
        let isOpen = state.withLock { state in
            guard state.isOpen(write) else { return false }
            state.writes[write.window] = nil
            if let settled { state.settled[write.window] = Settled(wanted: write.wanted, took: settled) }
            switch end {
                case .taken(let frame?, _?): state.refused[write.window] = Settled(wanted: write.wanted, took: frame)
                case .taken(_?, nil) where write.wanted.size != nil: state.refused[write.window] = nil
                case .gone:
                    state.settled[write.window] = nil
                    state.refused[write.window] = nil
                    state.underWay[write.window] = nil
                default: break
            }
            return true
        }
        if isOpen { news(WriteNews(window: write.window, write: write.id, what: .ended(end))) }
    }

    private func sendTopLeft(_ write: Write, _ topLeft: Point) -> AppReply<Void>? {
        send(write) {
            state.withLock { $0.underWay[write.window, default: WantedFrame()].topLeft = topLeft }
            return app.setTopLeft(write.window, topLeft)
        }
    }

    private func sendSize(_ write: Write, _ size: CGSize) -> AppReply<Void>? {
        send(write) {
            state.withLock { $0.underWay[write.window, default: WantedFrame()].size = size }
            return app.setSize(write.window, size)
        }
    }

    /// Sends a position or a size once the flag is off. Nil if the write isn't wanted any more.
    private func send(_ write: Write, _ body: () -> AppReply<Void>) -> AppReply<Void>? {
        if !write.isAssisted && !switchFlagOff(for: write) { return nil }
        guard state.withLock({ $0.isOpen(write) }) else { return nil }
        let reply = ask(body)
        let now = thread.now
        if !write.isAssisted { state.withLock { $0.giveBackAt = now + Self.holdsFlag } }
        return reply
    }

    /// False if the write isn't wanted any more.
    private func switchFlagOff(for write: Write) -> Bool {
        for _ in 0 ... Self.extraChecks {
            let start = thread.now
            let isSilent = state.withLock { state in state.silentUntil.map { start < $0 } ?? false }
            let answer = isSilent ? .silent : ask { app.readFlag() }
            let isSlow = thread.now - start > Self.slowAnswer
            let mustSwitch = state.withLock { state -> Bool? in
                // Heard is heard, also when the write was replaced while the app answered
                if case .answer(let isOn) = answer, isOn || !state.owesFlag { state.wasOn = isOn }
                guard state.isOpen(write) else { return nil }
                switch answer {
                    case .answer(true):
                        state.owesFlag = true
                        return true
                    case .answer(false): return false
                    case .refused, .silent, .gone: // Unknown. The last answer says whether it has to go on again.
                        if state.wasOn { state.owesFlag = true }
                        return true
                }
            }
            guard let mustSwitch else { return false }
            if mustSwitch {
                state.withLock { $0.giveBackAt = start + Self.holdsFlag }
                guard case .answer(true) = answer else {
                    _ = ask { app.setFlag(false) }
                    return true
                }
                if case .silent = ask({ app.setFlag(false) }) { return true }
            } else if !isSlow {
                return true
            }
        }
        return true
    }

    /// One request, remembering whether the app answers at all.
    private func ask<T>(_ body: () -> AppReply<T>) -> AppReply<T> {
        let reply = body()
        let now = thread.now
        state.withLock { state in
            if case .silent = reply { state.silentUntil = now + Self.trustsSilence } else { state.silentUntil = nil }
        }
        return reply
    }

    // MARK: - Giving the flag back

    private func giveBack() {
        guard state.withLock({ $0.owesFlag }) else { return }
        let hasFailed = switch ask({ app.setFlag(true) }) {
            case .answer, .gone: false
            case .silent: !state.withLock { $0.isClosed }
            // Electron takes the value and answers with an error. So look, but not forever.
            case .refused:
                if case .answer(true) = ask({ app.readFlag() }) { false } else {
                    state.withLock { state in
                        state.refusedGiveBacks += 1
                        return state.refusedGiveBacks < Self.refusedGiveBacks
                    }
                }
        }
        if hasFailed {
            let now = thread.now
            state.withLock { state in
                state.failedGiveBacks += 1
                state.giveBackAt = now + .seconds(min(1 << min(state.failedGiveBacks - 1, 5), 30))
            }
            setTimer()
        } else {
            state.withLock { state in
                state.owesFlag = false
                state.failedGiveBacks = 0
                state.refusedGiveBacks = 0
            }
        }
    }

    private func setTimer() {
        let now = thread.now
        let delay = state.withLock { state -> Duration? in
            guard state.owesFlag, !state.isClosed, let giveBackAt = state.giveBackAt else { return nil }
            if let timerAt = state.timerAt, timerAt <= giveBackAt { return nil }
            state.timerAt = giveBackAt
            return max(giveBackAt - now, .zero)
        }
        guard let delay else { return }
        thread.run(after: delay) {
            let now = self.thread.now
            let (isDue, isWorking) = self.state.withLock { state in
                if state.timerAt.map({ $0 <= now }) == true { state.timerAt = nil }
                return (state.giveBackAt.map { $0 <= now } ?? true, state.isWorking)
            }
            if isWorking { return } // More writes are about to go out. The timer is set after them.
            if isDue { self.giveBack() } else { self.setTimer() } // There was another write in the meantime
        }
    }
}

extension WantedFrame {
    fileprivate func taken(_ now: CGRect?) -> WriteEnd {
        let isInPlace = topLeft.flatMap { wanted in now.map { $0.origin.isAbout(wanted.asCGPoint) } } ?? true
        let refused = size.flatMap { wanted in now.flatMap { $0.size.isAbout(wanted) ? nil : $0.size } }
        return .taken(frame: now, refusedSize: isInPlace ? refused : nil)
    }
}

extension CGSize {
    fileprivate func isAbout(_ other: CGSize) -> Bool { abs(width - other.width) < 1 && abs(height - other.height) < 1 }
}

extension CGRect {
    fileprivate func isAbout(_ other: CGRect) -> Bool { origin.isAbout(other.origin) && size.isAbout(other.size) }
}

extension CGPoint {
    fileprivate func isAbout(_ other: CGPoint) -> Bool { abs(x - other.x) < 1 && abs(y - other.y) < 1 }
}

// MARK: - The real app and its thread

/// WorkspaceMenu: an app over Accessibility. The closures are called on its thread, where its elements live.
struct AxWriterApp: WriterApp {
    let app: @Sendable () -> AXUIElement
    /// Nil when the window is not known (any more).
    let window: @Sendable (UInt32) -> AXUIElement?

    func readFlag() -> AppReply<Bool> {
        var raw: AnyObject?
        return switch unsafe AXUIElementCopyAttributeValue(app(), Ax.enhancedUserInterfaceAttr.key as CFString, &raw) {
            case .success: .answer(raw as? Bool ?? false)
            case .attributeUnsupported, .noValue, .notImplemented: .answer(false) // An app without the flag
            case let error: AppReply(failure: error)
        }
    }
    func setFlag(_ value: Bool) -> AppReply<Void> { AppReply(app().setAndGetError(Ax.enhancedUserInterfaceAttr, value)) }

    func readFrame(_ id: UInt32) -> AppReply<CGRect> {
        guard let window = window(id) else { return .gone }
        switch window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr) {
            case (.succ(let topLeft), .succ(let size)): return .answer(CGRect(origin: topLeft.asCGPoint, size: size))
            case (.timeout, _), (_, .timeout): return .silent
            default: break
        }
        var raw: AnyObject? // Only to learn whether the window still exists
        return AppReply(failure: unsafe AXUIElementCopyAttributeValue(window, Ax.topLeftCornerAttr.key as CFString, &raw))
    }
    func setTopLeft(_ id: UInt32, _ topLeft: Point) -> AppReply<Void> {
        window(id).map { AppReply($0.setAndGetError(Ax.topLeftCornerAttr, topLeft)) } ?? .gone
    }
    func setSize(_ id: UInt32, _ size: CGSize) -> AppReply<Void> {
        window(id).map { AppReply($0.setAndGetError(Ax.sizeAttr, size)) } ?? .gone
    }
}

extension AppReply {
    fileprivate init(failure: AXError) {
        self = switch failure {
            case .cannotComplete: .silent
            case .invalidUIElement: .gone
            default: .refused
        }
    }
}

extension AppReply<Void> {
    fileprivate init(_ error: AXError) { self = error == .success ? .answer(()) : AppReply(failure: error) }
}

/// WorkspaceMenu: a thread that runs its run loop, as each `MacApp` has one. Nothing may be run after the loop has stopped.
struct RunLoopWriterThread: WriterThread, @unchecked Sendable {
    let thread: Thread

    func run(_ body: @escaping @Sendable () -> Void) {
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in body() }
    }
    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) {
        let timer = Timer(timeInterval: delay / .seconds(1), repeats: false) { _ in body() }
        RunLoop.current.add(timer, forMode: .common)
    }
    var now: ContinuousClock.Instant { .now }
}
