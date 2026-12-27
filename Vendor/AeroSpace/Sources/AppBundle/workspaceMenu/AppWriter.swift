import AppKit
import Common
import Synchronization

/// WorkspaceMenu: a frame to ask an app for, in global coordinates from the top left. Nil leaves that part alone: the
/// writer sends what it is given and doesn't look first whether the window needs it.
struct WantedFrame: Equatable, Sendable {
    var topLeft: Point?
    var size: CGSize?
}

/// WorkspaceMenu: what a request ends in. Every number that `AppWriter.ask` or `raise` returns ends exactly once.
enum WriteEnd: Equatable, Sendable {
    /// The app has answered. Never that the window is on screen there: `WindowSight` knows that. After a size, `frame`
    /// is what the app said right afterwards. If that is another size than the wanted one, it was asked for twice: it is a
    /// size of its own, or the old one if the app is late.
    case taken(frame: CGRect?)
    /// The app didn't answer in time (`isSilent`), or answered with an error. It may still do it later.
    case failed
    /// The window or its app no longer exists, or the writer is closed.
    case gone
    /// A newer request for the same window took its place. That one has its own end.
    case replaced
    /// `withdraw` took it back. There is no newer one.
    case withdrawn
}

struct WriteNews: Equatable, Sendable {
    enum What: Equatable, Sendable {
        /// The app has confirmed the position. Comes at most once per number, always before its end, and also when no
        /// size follows.
        case placed
        /// `before` is the app's own frame from right before the position, for requests that wanted to know it.
        case ended(WriteEnd, before: CGRect? = nil)
    }

    let window: UInt32
    let number: Int
    let what: What
}

/// WorkspaceMenu: one app's windows. Every call is one question that the app has to answer, or `silent` after `limit`.
/// Called on the app's thread.
protocol WriterApp: Sendable {
    /// `AXEnhancedUserInterface`
    func readFlag(limit: Duration) -> AppReply<Bool>
    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void>
    func readFrame(_ window: UInt32, limit: Duration) -> AppReply<CGRect>
    func setTopLeft(_ window: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void>
    func setSize(_ window: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void>
    /// Makes it the app's main window and the first of its windows. Doesn't bring the app to the front.
    func raise(_ window: UInt32, limit: Duration) -> AppReply<Void>
}

enum AppReply<Value: Sendable>: Sendable {
    case answer(Value)
    /// An error. Some apps answer with one and do it all the same. An app that has quit gives errors at once.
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

/// WorkspaceMenu: asks one app for the frames of its windows, on that app's own thread. Nothing here waits for another app.
///
/// Whoever asks decides whether a window needs a frame and remembers which sizes an app refuses. The writer knows the
/// open requests and whether it owes the app its flag. The last acknowledged position is only a hint for scheduling
/// another input report. It is never evidence of where the window is now.
///
/// **Who calls what.** `ask`, `raise`, `withdraw`, `afterWrites`, `finish` and `close` are called by the owner of the
/// switch, on one thread (the main one), and return at once. What becomes of a request comes back through `news`.
///
/// **Order in one app:** positions of all windows, the focused one first; then the raise; then sizes. A newer frame takes
/// the place of the old one in the queue, and the newest is what gets sent. What nobody sees (`Waiting`) comes after all of it. While new frames keep coming, a raise or a
/// size waits for `patience` at most, but always for the positions that were there before it.
///
/// **A size that wasn't taken** is sent once more, right away if nothing else waits. A window that has just moved to another
/// display still counts as being on the old one for some milliseconds, and its new size is cut at the edge of that. The
/// frame is read after every size, and never after a position alone.
///
/// **The flag.** While `AXEnhancedUserInterface` is on, AppKit answers a change of position with a slide of a quarter of
/// a second, and nothing ends that slide: a position sent meanwhile is overridden by it. Assistive programs switch the flag
/// on whenever they like, mostly after an app came to the front, and some also in the app that leaves it. That is when we
/// move their windows.
/// An app handles requests in the order they came. So what counts is what can get in between our "off" and our position,
/// and that is everything sent while we wait for an answer. An app that comes to the front can take 100 ms for one.
/// Therefore an app that had its flag on isn't waited for: "off" goes out, and `offAnswer` later at most the position
/// is in the queue behind it. Only an app whose flag was off, or not heard of, has to answer first: it is only ever switched
/// off after the app has said that it was on. That debt is noted first and always given back. What is left is another
/// program whose "on" is sent in that one millisecond, or right behind the first question to an app that never had it.
final class AppWriter: Sendable {
    /// How long after the last write the flag is given back.
    static let holdsFlag: Duration = .milliseconds(250)
    /// An answer is slow if it took longer than this and more than twice as long as the quickest of the app's last answers.
    /// Then other requests were waiting in the app, maybe one that switches the flag on. An app that is always slow isn't
    /// asked again. The last answer alone doesn't tell: an app that comes to the front is slow several times in a row.
    static let slowAnswer: Duration = .milliseconds(2)
    static let lastAnswers = 3
    /// The question before "off" waits only this long if the app had its flag on. An unanswered request stays in the queue.
    static let quickAnswer: Duration = .milliseconds(5)
    /// "Off" waits even less, because an "on" that comes meanwhile is carried out before the position. With 5 ms three windows
    /// of apps that left the front slid in the lab recordings x17 to x21. The answer is of no use, and Accessibility counts in whole
    /// milliseconds.
    static let offAnswer: Duration = .milliseconds(1)
    static let extraChecks = 4
    static let patience: Duration = .milliseconds(100)
    /// For this long after the app has said that its flag is on, it isn't asked again before it is switched off.
    static let expectsFlag: Duration = .seconds(10)
    /// After working this long without a break, the thread's other jobs get a turn, but never before a raise or before
    /// the first position of a window: the keys and the switch would wait for all of a refresh's questions.
    static let longestTurn: Duration = .milliseconds(100)
    /// What an Accessibility request waits for its answer in this process (`initAppBundle`).
    static let answerLimit: Duration = .seconds(1)
    /// For this long after an unanswered request, the app is asked no questions, and requests wait only for `shortLimit`.
    /// So "off" and the position reach the app's queue right after each other, and its other windows follow soon.
    static let trustsSilence: Duration = .seconds(1)
    static let shortLimit: Duration = .milliseconds(100)
    static let refusedGiveBacks = 6

    /// What of a frame nobody waits for, because the window is hidden. It is sent when the app has nothing else to do, and gives way
    /// to anything else after each request.
    enum Waiting { case nothing, size, all }

    private struct Write {
        var number: Int
        var canWait: Waiting
        var wanted: WantedFrame
        var isFocused: Bool
        var wantsBefore: Bool
        /// Still to be sent.
        var needsTopLeft: Bool
        var needsSize: Bool
        /// The place in the queue. A window goes to the back only when something was sent for it.
        var turn: Int
        /// Since when the size waits behind other windows' positions. Sizes that were replaced meanwhile count too.
        var sizeSince: ContinuousClock.Instant?
        var hasReadBefore = false
        var before: CGRect?
        /// The app took another size, and it is asked for the second and last time.
        var hasRepeatedSize = false
        /// One of its requests has failed, and another is still to be sent.
        var hasFailed = false
        /// Everything is sent, and the app is still to be asked what became of it.
        var needsCheck = false
        /// Where the app has left it although it was asked twice for its place. That is the app's choice, and it isn't asked again.
        var insistsOn: CGPoint?

        var urgentPlace: Bool { needsTopLeft && canWait != .all }
        var urgentSize: Bool { needsSize && canWait == .nothing }
    }

    private struct Raise {
        let number: Int
        let window: UInt32
        let since: ContinuousClock.Instant
        let turn: Int
    }

    private enum Errand {
        case place(UInt32), raise(Raise), resize(UInt32), check(UInt32)
    }

    /// What the app itself said about its flag, apart from our own "off". An app that was never asked is not one whose
    /// flag was off.
    private enum Heard { case nothing, off, on }

    private struct State {
        var lastNumber = 0
        var lastTurn = 0
        var writes: [UInt32: Write] = [:]
        var raise: Raise?
        /// The window whose position was sent last. It lets the others go first, or it alone would get all of them.
        var lastPlaced: UInt32?
        /// A scheduling hint only. Even an acknowledged position can have changed externally.
        var lastPosition: Point?
        /// A pure move can also reappear while the app is still processing it.
        /// Only lets one newer input replace its unsent successor.
        var inFlight: Point?
        /// To run when the write with that number has ended.
        var waiting: [Int: [@Sendable () -> Void]] = [:]
        var isWorking = false
        var isClosed = false
        var finishBy: ContinuousClock.Instant?

        var heard = Heard.nothing
        /// The flag was on and we switched it off, or are about to. Set before "off" is sent: some apps answer with an
        /// error, or too late, and switch it off all the same.
        var owesFlag = false
        var giveBackAt: ContinuousClock.Instant?
        /// The app has said that it is on. Until then it is taken to be on whenever it isn't off because of us.
        var isOnUntil: ContinuousClock.Instant?
        /// The earliest timer that hasn't run yet.
        var timerAt: ContinuousClock.Instant?
        var failedGiveBacks = 0
        var refusedGiveBacks = 0
        var silentUntil: ContinuousClock.Instant?
        /// How long the app took for its last answers.
        var answers: [Duration] = []
        /// A cheap flag read can hide a consistently expensive position write.
        var moves: [Duration] = []

        /// News in the order they happened. Whoever adds some passes on all that is there.
        var news: [WriteNews] = []
        var isPassingOn = false

        mutating func nextTurn() -> Int {
            lastTurn += 1
            return lastTurn
        }

        func isSilent(_ now: ContinuousClock.Instant) -> Bool { silentUntil.map { now < $0 } ?? false }

        /// True if a job for the thread is needed.
        mutating func startWork() -> Bool {
            defer { isWorking = true }
            return !isWorking
        }

        /// Nothing waits that someone sees or types into. A window that was placed in this turn is in a stream, as when it
        /// is dragged, and could go on for ever.
        func mayPause(_ placed: Set<UInt32>) -> Bool {
            raise == nil && !writes.contains { $0.value.urgentPlace && !placed.contains($0.key) }
        }

        var hasUrgent: Bool { raise != nil || writes.contains { $0.value.urgentPlace || $0.value.urgentSize } }

        /// What someone waits for: a place that isn't in `placed`, or the raise.
        func nextInView(_ now: ContinuousClock.Instant, _ placed: Set<UInt32>) -> Errand? {
            guard raise != nil || writes.contains(where: { $0.value.urgentPlace && !placed.contains($0.key) }) else { return nil }
            return switch next(now) {
                case .place(let window) where placed.contains(window): nil
                case .resize, .check: nil
                case let errand: errand
            }
        }

        func next(_ now: ContinuousClock.Instant) -> Errand? {
            if isClosed || finishBy != nil { return nil }
            func first(_ writes: [UInt32: Write]) -> UInt32? {
                writes.min { ($0.value.isFocused ? 0 : 1, $0.value.turn) < ($1.value.isFocused ? 0 : 1, $1.value.turn) }?.key
            }
            let places = writes.filter { $0.value.urgentPlace }
            /// It has waited long enough, and every position that was there before it has gone out.
            func isOverdue(_ since: ContinuousClock.Instant, _ turn: Int) -> Bool {
                now - since >= AppWriter.patience && !places.values.contains { $0.turn < turn }
            }
            if let raise, isOverdue(raise.since, raise.turn) { return .raise(raise) }
            let sizes = writes.filter { $0.value.urgentSize }
            let overdue = sizes.filter { _, write in write.sizeSince.map { isOverdue($0, write.turn) } ?? false }
            if let (window, _) = overdue.min(by: { $0.value.turn < $1.value.turn }) { return .resize(window) }
            if let window = first(places.filter { $0.key != lastPlaced }) ?? places.first?.key { return .place(window) }
            if let raise { return .raise(raise) }
            if let window = first(sizes) { return .resize(window) }
            // One after the other, and each as a whole
            return writes.filter { $0.value.needsCheck || $0.value.needsTopLeft || $0.value.needsSize }.min { ($0.value.needsCheck ? 0 : 1, $0.value.number) < ($1.value.needsCheck ? 0 : 1, $1.value.number) }.map {
                $0.value.needsCheck ? .check($0.key) : $0.value.needsTopLeft ? .place($0.key) : .resize($0.key)
            }
        }

        /// Removes a write. The jobs that waited for it are returned.
        mutating func end(_ window: UInt32, _ end: WriteEnd) -> [@Sendable () -> Void] {
            guard let write = writes.removeValue(forKey: window) else { return [] }
            news.append(WriteNews(window: window, number: write.number, what: .ended(end, before: write.before)))
            return waiting.removeValue(forKey: write.number) ?? []
        }

        mutating func endRaise(_ end: WriteEnd) {
            guard let raise else { return }
            self.raise = nil
            news.append(WriteNews(window: raise.window, number: raise.number, what: .ended(end)))
        }
    }

    private let app: any WriterApp
    private let thread: any WriterThread
    private let isAssisted: @Sendable () -> Bool
    private let news: @Sendable (WriteNews) -> Void
    private let debt: OwedFlags.Debt
    private let state: Mutex<State>

    /// The flag is off because of this writer and not given back yet.
    var owesFlag: Bool { state.withLock { $0.owesFlag } }

    /// A position normally costs two serial replies, the flag and the move.
    /// Use the fastest recent reply so a single stall cannot change the pace.
    func needsLead(for frame: Duration) -> Bool {
        state.withLock { state in
            state.answers.count == Self.lastAnswers && state.answers.allSatisfy { $0 * 2 >= frame }
                || state.moves.count == Self.lastAnswers && state.moves.allSatisfy { $0 >= frame }
        }
    }

    /// Never complete or skip a write on this basis. A fresher report may
    /// still replace a pure move while the flag check is in flight.
    func repeatsPosition(_ id: UInt32) -> Bool {
        state.withLock { state in
            guard !state.isClosed, state.finishBy == nil, state.lastPlaced == id,
                  let point = state.lastPosition ?? state.inFlight, let write = state.writes[id],
                  write.wanted.size == nil, !write.wantsBefore, write.canWait == .nothing else { return false }
            return write.needsTopLeft && !write.needsSize && write.wanted.topLeft == point
        }
    }

    /// The app hasn't answered since a request went without an answer.
    var isSilent: Bool { state.withLock { $0.silentUntil != nil } }

    /// `news` is called on the app's thread or inside a call on the caller's, in the order things happened. It should
    /// only pass them on, in order. `isAssisted` says whether VoiceOver or Switch Control runs, which need the flag. It
    /// is called on the app's thread. `debt` is what outlives a crash of it: the flag that an earlier writer has left off is
    /// given back like one of its own.
    init(
        app: any WriterApp,
        thread: any WriterThread,
        isAssisted: @escaping @Sendable () -> Bool = { AssistiveTools.shared.areRunning },
        debt: OwedFlags.Debt = OwedFlags.Debt(),
        news: @escaping @Sendable (WriteNews) -> Void,
    ) {
        self.app = app
        self.thread = thread
        self.isAssisted = isAssisted
        self.news = news
        self.debt = debt
        var first = State()
        if debt.isOwed {
            first.heard = .on
            first.owesFlag = true
            first.giveBackAt = thread.now + Self.holdsFlag // Its windows get their places first
        }
        state = Mutex(first)
        if debt.isOwed {
            thread.run { self.setTimer() }
            return
        }
        // The app has just answered when its windows were registered. Later it may not, and then this is what we know.
        thread.run {
            guard self.state.withLock({ $0.heard == .nothing && $0.finishBy == nil && !$0.isClosed }), !isAssisted() else { return }
            _ = self.hearFlag()
        }
    }

    /// The newest frame for a window counts, as a whole: a part that is nil isn't sent, even if the one before had it.
    /// Returns the number under which `news` tells what became of it. If the same frame is still open for that window,
    /// that is its number, and `.placed` may have been told already. A frame that has ended is sent again.
    ///
    /// `isFocused`: goes before the app's other windows. `wantsFrameBefore`: for parking, asks the app where the window
    /// is right before it moves, and the end tells it. Nil there if the app didn't answer, or if this joined a request
    /// whose position was already on its way.
    @discardableResult
    func ask(_ window: UInt32, _ wanted: WantedFrame, isFocused: Bool = false, wantsFrameBefore: Bool = false, canWait: Waiting = .nothing) -> Int {
        let now = thread.now
        let (number, jobs, startsWork) = state.withLock { state -> (Int, [@Sendable () -> Void], Bool) in
            if let old = state.writes[window], old.wanted == wanted {
                state.writes[window]?.isFocused = isFocused
                state.writes[window]?.canWait = canWait
                if wantsFrameBefore { state.writes[window]?.wantsBefore = true }
                return (old.number, [], false)
            }
            state.lastNumber += 1
            let number = state.lastNumber
            let old = state.writes[window]
            let jobs = state.end(window, .replaced)
            if state.isClosed || wanted == WantedFrame() {
                state.news.append(WriteNews(window: window, number: number, what: .ended(state.isClosed ? .gone : .taken(frame: nil))))
                return (number, jobs, false)
            }
            // The frame from before belongs to the new write only if nothing was sent since
            let hasStillBefore = old.map { $0.needsTopLeft && $0.hasReadBefore } ?? false
            state.writes[window] = Write(
                number: number, canWait: canWait, wanted: wanted, isFocused: isFocused, wantsBefore: wantsFrameBefore,
                needsTopLeft: wanted.topLeft != nil, needsSize: wanted.size != nil,
                turn: old?.turn ?? state.nextTurn(),
                sizeSince: wanted.size == nil ? nil : old?.sizeSince ?? (wanted.topLeft == nil ? now : nil),
                hasReadBefore: hasStillBefore, before: hasStillBefore ? old?.before : nil,
            )
            return (number, jobs, state.startWork())
        }
        passOn(jobs)
        if startsWork { thread.run { self.work() } }
        return number
    }

    /// Makes it the app's first window, after the positions and before the sizes. The app isn't brought to the front:
    /// that is for the caller to do when the raise has ended, or when it takes too long. A newer raise replaces an older one.
    @discardableResult
    func raise(_ window: UInt32) -> Int {
        let now = thread.now
        let (number, startsWork) = state.withLock { state in
            if let open = state.raise, open.window == window { return (open.number, false) }
            state.lastNumber += 1
            state.endRaise(.replaced)
            state.raise = Raise(number: state.lastNumber, window: window, since: now, turn: state.nextTurn())
            if state.isClosed {
                state.endRaise(.gone)
                return (state.lastNumber, false)
            }
            return (state.lastNumber, state.startWork())
        }
        passOn()
        if startsWork { thread.run { self.work() } }
        return number
    }

    /// Before the window is closed, minimized or sent to native fullscreen: nothing more is sent for it, no raise either.
    /// What the app is handling right now can't be stopped. A job queued on the thread after this comes after it.
    func withdraw(_ window: UInt32) {
        let jobs = state.withLock { state in
            if state.lastPlaced == window { state.inFlight = nil }
            if state.raise?.window == window { state.endRaise(.withdrawn) }
            return state.end(window, .withdrawn)
        }
        passOn(jobs)
    }

    /// For reading a frame back: runs `body` on the app's thread once the write that is open for this window has ended.
    func afterWrites(of window: UInt32, _ body: @escaping @Sendable () -> Void) {
        let isWaiting = state.withLock { state in
            guard let write = state.writes[window] else { return false }
            state.waiting[write.number, default: []].append(body)
            return true
        }
        if !isWaiting { thread.run(body) }
    }

    /// For quitting, right after the last frames were asked for. Call it for **every** app, also one without a frame: it
    /// may still owe its flag. On the app's thread it sends the open positions without looking at the flag, since a
    /// slide does no harm any more, then gives the flag back, then sends sizes while there is time, and mends what
    /// didn't come out right. Each request waits only for its share of the time left, so that all are in the app's queue
    /// before the end even if the app answers none. Then `done` runs on the app's thread. Nothing here needs the main
    /// thread. A request that is under way when this is called can take up to `answerLimit`, so `limit` should be
    /// longer.
    func finish(within limit: Duration, _ done: @escaping @Sendable () -> Void = {}) {
        let end = thread.now + limit
        let isClosed = state.withLock { state in
            if state.isClosed { return true }
            state.inFlight = nil
            state.finishBy = end
            state.endRaise(.withdrawn)
            return false
        }
        passOn()
        if isClosed { return done() }
        thread.run {
            self.finishNow(end)
            done()
        }
    }

    /// Finishes all apps side by side and blocks until they are done or the time is over. Returns how many were done.
    static func finish(_ writers: [AppWriter], within limit: Duration) -> Int {
        let end = DispatchTime.now() + (limit / .seconds(1))
        let isDone = DispatchSemaphore(value: 0)
        for writer in writers { writer.finish(within: limit) { isDone.signal() } }
        return writers.prefix { _ in isDone.wait(timeout: end) == .success }.count
    }

    /// The app has quit or isn't managed any more. Call it before the thread is told to stop. Ends everything as `gone`
    /// and gives the flag back.
    func close() {
        let jobs: [@Sendable () -> Void]? = state.withLock { state in
            if state.isClosed { return nil }
            state.inFlight = nil
            state.isClosed = true
            state.endRaise(.gone)
            return state.writes.sorted { $0.value.number < $1.value.number }.flatMap { state.end($0.key, .gone) }
        }
        guard let jobs else { return }
        passOn(jobs)
        thread.run {
            // No timer will run any more. An unanswered request stays in the app's queue, a refused one is sent again.
            for _ in 0 ..< 3 where self.owesFlag { self.giveBack() }
        }
    }

    private func passOn(_ jobs: [@Sendable () -> Void] = []) {
        for job in jobs { thread.run(job) }
        let isMine = state.withLock { state in
            defer { state.isPassingOn = true }
            return !state.isPassingOn
        }
        if !isMine { return } // Another thread is at it, or this is called from `news`
        while let next = state.withLock({ state -> WriteNews? in
            if state.news.isEmpty {
                state.isPassingOn = false
                return nil
            }
            return state.news.removeFirst()
        }) { news(next) }
    }

    // MARK: - On the app's thread

    private func work() {
        let start = thread.now
        var placed: Set<UInt32> = []
        while true {
            let now = thread.now
            if now - start > Self.longestTurn, state.withLock({ $0.mayPause(placed) }) { return thread.run { self.work() } }
            let errand = state.withLock { state in
                let next = state.next(now)
                if next == nil { state.isWorking = false }
                return next
            }
            guard let errand else { return setTimer() }
            if case .place(let window) = errand { placed.insert(window) }
            carryOut(errand)
        }
    }

    private func carryOut(_ errand: Errand) {
        switch errand {
            case .place(let window): place(window)
            case .raise(let raise): self.raise(raise)
            case .resize(let window): resize(window)
            case .check(let window):
                let number = state.withLock { state in
                    state.writes[window]?.needsCheck = false
                    return state.writes[window]?.number
                }
                if let number { conclude(window, number) }
        }
    }

    /// For a job on the app's thread that has many questions, between two of them: what someone waits for goes first. Each window
    /// once, or a window that is dragged would never let the job go on.
    func letPass() {
        var placed: Set<UInt32> = []
        while true {
            let now = thread.now
            guard let errand = state.withLock({ $0.isWorking ? $0.nextInView(now, placed) : nil }) else { return }
            if case .place(let window) = errand { placed.insert(window) }
            carryOut(errand)
        }
    }

    /// Something else has come for the app, and nobody waits for this window. `body` marks what is left of it.
    private func givesWay(_ window: UInt32, _ number: Int, _ body: (inout Write) -> Void) -> Bool {
        state.withLock { state in
            guard var write = state.writes[window], write.number == number, write.canWait != .nothing, state.hasUrgent else { return false }
            write.canWait = .all
            body(&write)
            state.writes[window] = write
            return true
        }
    }

    private func place(_ window: UInt32) {
        if state.withLock({ $0.writes[window].map { $0.wantsBefore && !$0.hasReadBefore } ?? false }) {
            let reply = request { app.readFrame(window, limit: $0) }
            if case .gone = reply { return end(window, nil, .gone) }
            state.withLock { state in
                guard state.writes[window]?.needsTopLeft == true else { return }
                state.writes[window]?.hasReadBefore = true
                if case .answer(let frame) = reply { state.writes[window]?.before = frame }
            }
        }
        guard switchFlagOff(while: { $0.writes[window]?.needsTopLeft == true }) else { return }
        // Not what was wanted when this began, but what is wanted now
        guard let (number, topLeft, pure) = takeTopLeft(window) else { return }
        let reply = request(move: pure) { app.setTopLeft(window, topLeft, limit: $0) }
        noteWrite()
        switch reply {
            case .answer: break
            case .refused:
                switch request({ app.readFrame(window, limit: $0) }) {
                    case .answer(let frame) where frame.origin.isAbout(topLeft): break
                    case .gone: return end(window, nil, .gone)
                    default: return end(window, number, .failed)
                }
            case .silent: return wasNotAnswered(window, number)
            case .gone: return end(window, nil, .gone)
        }
        guard let write = state.withLock({ state -> Write? in
            // A reversal can replace the request while the app answers.
            if state.lastPlaced == window { state.lastPosition = topLeft }
            guard let write = state.writes[window], write.number == number else { return nil }
            state.news.append(WriteNews(window: window, number: number, what: .placed))
            return write
        }) else { return }
        passOn()
        if write.needsSize { return }
        if write.hasFailed { return end(window, number, .failed) }
        write.wanted.size == nil ? end(window, number, .taken(frame: nil)) : conclude(window, number)
    }

    private func resize(_ window: UInt32) {
        guard switchFlagOff(while: { $0.writes[window]?.needsSize == true }) else { return }
        guard let (number, size) = takeSize(window) else { return }
        let reply = request { app.setSize(window, size, limit: $0) }
        noteWrite()
        switch reply {
            case .answer: if !givesWay(window, number, { $0.needsCheck = true }) { conclude(window, number) }
            case .refused: conclude(window, number, hasRefused: true)
            case .silent: wasNotAnswered(window, number)
            case .gone: end(window, nil, .gone)
        }
    }

    /// The rest is sent all the same: an app that hangs has to find both in its queue when it wakes up.
    private func wasNotAnswered(_ window: UInt32, _ number: Int) {
        let hasMore = state.withLock { state in
            guard let write = state.writes[window], write.number == number, write.needsTopLeft || write.needsSize else { return false }
            state.writes[window]?.hasFailed = true
            return true
        }
        if !hasMore { end(window, number, .failed) }
    }

    /// Position and size are out. Asks the app what became of them.
    private func conclude(_ window: UInt32, _ number: Int, hasRefused: Bool = false) {
        guard let write = state.withLock({ $0.writes[window] }), write.number == number, !write.needsTopLeft else { return }
        let wanted = write.wanted, hasRefused = hasRefused || write.hasFailed
        /// The app has said where it is now. Its size gets a second chance.
        func conclude(_ frame: CGRect) {
            let now = thread.now
            let isRepeated = state.withLock { state in
                guard let write = state.writes[window], write.number == number, !write.hasRepeatedSize,
                      let size = write.wanted.size, !frame.size.isAbout(size) else { return false }
                state.writes[window]?.hasRepeatedSize = true
                state.writes[window]?.needsSize = true
                state.writes[window]?.sizeSince = now
                return true
            }
            if !isRepeated { end(window, number, .taken(frame: frame)) }
        }
        for isSecond in [false, true] {
            switch request({ app.readFrame(window, limit: $0) }) {
                case .gone: return end(window, nil, .gone)
                case .refused, .silent: return end(window, number, hasRefused ? .failed : .taken(frame: nil))
                case .answer(let frame):
                    guard let topLeft = wanted.topLeft, !frame.origin.isAbout(topLeft) else { return conclude(frame) }
                    if let insistsOn = write.insistsOn, frame.origin.isAbout(Point(x: insistsOn.x, y: insistsOn.y)) { return conclude(frame) }
                    if isSecond {
                        if write.hasFailed { return end(window, number, .failed) }
                        // It has answered every question, so it can also refuse its size. Asking again would change nothing
                        state.withLock { if $0.writes[window]?.number == number { $0.writes[window]?.insistsOn = frame.origin } }
                        return conclude(frame)
                    }
                    if !hasRefused, givesWay(window, number, { $0.needsTopLeft = true }) { return }
                    // With its old size the window may not have fitted there
                    guard switchFlagOff(while: { $0.writes[window]?.number == number }) else {
                        // Replaced, closed, or finishing: then it is still to be done
                        return state.withLock { if $0.writes[window]?.number == number { $0.writes[window]?.needsTopLeft = true } }
                    }
                    let reply = request { app.setTopLeft(window, topLeft, limit: $0) }
                    noteWrite()
                    if case .silent = reply { return end(window, number, .failed) }
                    if !hasRefused, givesWay(window, number, { $0.needsCheck = true }) { return }
            }
        }
    }

    private func raise(_ raise: Raise) {
        let reply = request { app.raise(raise.window, limit: $0) }
        state.withLock { state in
            guard state.raise?.number == raise.number else { return }
            switch reply {
                case .answer: state.endRaise(.taken(frame: nil))
                case .refused, .silent: state.endRaise(.failed)
                case .gone: state.endRaise(.gone)
            }
        }
        passOn()
    }

    private func takeTopLeft(_ window: UInt32, isFinishing: Bool = false) -> (number: Int, topLeft: Point, pure: Bool)? {
        let now = thread.now
        return state.withLock { state in
            guard let write = state.writes[window], write.needsTopLeft, let topLeft = write.wanted.topLeft,
                  isFinishing || state.finishBy == nil else { return nil }
            state.writes[window]?.needsTopLeft = false
            let turn = state.nextTurn()
            state.writes[window]?.turn = turn
            if write.needsSize && write.sizeSince == nil { state.writes[window]?.sizeSince = now }
            state.lastPlaced = window
            state.lastPosition = nil
            let pure = write.wanted.size == nil && !write.wantsBefore
            state.inFlight = !isFinishing && pure && write.canWait == .nothing ? topLeft : nil
            return (write.number, topLeft, pure)
        }
    }

    private func takeSize(_ window: UInt32, isFinishing: Bool = false) -> (number: Int, size: CGSize)? {
        state.withLock { state in
            guard let write = state.writes[window], write.needsSize, let size = write.wanted.size,
                  isFinishing || state.finishBy == nil else { return nil }
            state.writes[window]?.needsSize = false
            state.writes[window]?.sizeSince = nil
            let turn = state.nextTurn()
            state.writes[window]?.turn = turn
            return (write.number, size)
        }
    }

    /// Ends the write unless a newer one has replaced it. Without a number it ends whatever is open: the window is gone.
    private func end(_ window: UInt32, _ number: Int?, _ end: WriteEnd) {
        let jobs = state.withLock { state in
            guard number == nil || state.writes[window]?.number == number else { return [] as [@Sendable () -> Void] }
            return state.end(window, end)
        }
        passOn(jobs)
    }

    /// One request. Remembers whether the app answers, and how fast.
    private func request<T>(within share: Duration? = nil, move: Bool = false, _ body: (Duration) -> AppReply<T>) -> AppReply<T> {
        let start = thread.now
        let isSilent = state.withLock { $0.isSilent(start) }
        let limit = share ?? (isSilent ? Self.shortLimit : Self.answerLimit)
        let reply = body(limit)
        let now = thread.now
        state.withLock { state in
            if move { state.inFlight = nil }
            switch reply {
                case .answer:
                    if move {
                        if state.moves.count == Self.lastAnswers { state.moves.removeFirst() }
                        state.moves.append(now - start)
                    }
                default: state.moves.removeAll()
            }
            if case .silent = reply {
                if limit >= Self.answerLimit { state.silentUntil = now + Self.trustsSilence }
            } else {
                state.silentUntil = nil
                state.answers = Array((state.answers + [now - start]).suffix(Self.lastAnswers))
            }
        }
        return reply
    }

    // MARK: - The flag

    /// Asks for the flag unless the app is silent just now.
    private func hearFlag(within limit: Duration? = nil) -> AppReply<Bool> {
        let start = thread.now
        if state.withLock({ $0.isSilent(start) }) { return .silent }
        let reply = request(within: limit) { app.readFlag(limit: $0) }
        if case .answer(let isOn) = reply {
            let now = thread.now
            state.withLock { state in
                if isOn {
                    state.heard = .on
                    state.isOnUntil = now + Self.expectsFlag
                } else if !state.owesFlag { // Else it may be our own doing
                    state.heard = .off
                    state.isOnUntil = nil
                }
            }
        }
        return reply
    }

    /// The write has to follow at once, without another request in between. False if there is nothing to write any more.
    private func switchFlagOff(while isNeeded: (State) -> Bool) -> Bool {
        func mayGoOn() -> Bool { state.withLock { $0.finishBy == nil && !$0.isClosed && isNeeded($0) } }
        for _ in 0 ... Self.extraChecks {
            guard mayGoOn() else { return false }
            if isAssisted() {
                giveBack()
                return mayGoOn()
            }
            let start = thread.now
            let (isExpected, wasOn, usual) = state.withLock { state in
                (state.owesFlag || state.isOnUntil.map { start < $0 } ?? false, state.heard == .on, state.answers.min())
            }
            if isExpected { break }
            switch hearFlag(within: wasOn ? Self.quickAnswer : nil) {
                case .answer(false):
                    let took = thread.now - start
                    if took <= Self.slowAnswer || usual.map({ took <= $0 * 2 }) == true { return mayGoOn() }
                    continue
                case .answer(true): break
                case .refused, .silent, .gone:
                    // Unknown. Switched off only if it was on when the app last said so: nobody could give back a flag
                    // that we don't know of.
                    if !wasOn { return mayGoOn() }
            }
            break
        }
        guard mayGoOn() else { return false }
        // Also after too many slow answers in a row, but only if it is on as far as we know
        if state.withLock({ $0.owesFlag || $0.heard == .on }) { sendOff() }
        return mayGoOn()
    }

    /// Not if VoiceOver or Switch Control has started in the meantime.
    private func sendOff() {
        if isAssisted() { return giveBack() }
        let now = thread.now
        let isNew = state.withLock { state in
            defer { state.owesFlag = true }
            state.giveBackAt = now + Self.holdsFlag
            return !state.owesFlag
        }
        if isNew { debt.note(true) }
        _ = request(within: Self.offAnswer) { app.setFlag(false, limit: $0) }
    }

    private func noteWrite() {
        let now = thread.now
        state.withLock { $0.giveBackAt = now + Self.holdsFlag }
    }

    private func giveBack(within limit: Duration? = nil) {
        guard var isRepeated = state.withLock({ $0.owesFlag ? $0.failedGiveBacks > 0 : nil }) else { return }
        if limit != nil { isRepeated = false } // No time to look first
        func isOn() -> Bool { if case .answer(true) = request(within: limit, { app.readFlag(limit: $0) }) { true } else { false } }
        var isBack = isRepeated && isOn() // The last one was carried out after all, or somebody else has done it
        var isRefused = false
        if !isBack {
            switch request(within: limit, { app.setFlag(true, limit: $0) }) {
                case .answer, .gone: isBack = true
                case .silent: isBack = state.withLock { $0.isClosed }
                case .refused: // Electron takes the value and answers with an error
                    isBack = isOn()
                    isRefused = !isBack
            }
        }
        let now = thread.now
        let isOver = state.withLock { state in
            if isRefused { state.refusedGiveBacks += 1 }
            if isBack || state.refusedGiveBacks >= Self.refusedGiveBacks {
                state.owesFlag = false
                state.failedGiveBacks = 0
                state.refusedGiveBacks = 0
            } else {
                state.failedGiveBacks += 1
                state.giveBackAt = now + .seconds(min(1 << min(state.failedGiveBacks - 1, 5), 30))
            }
            return !state.owesFlag
        }
        if isOver { debt.note(false) }
        setTimer()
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

    // MARK: - Quitting

    private func finishNow(_ end: ContinuousClock.Instant) {
        func share(_ count: Int) -> Duration {
            min(max((end - thread.now) / max(count, 1), .milliseconds(5)), Self.answerLimit)
        }
        func count() -> (positions: Int, sizes: Int) {
            state.withLock { state in (state.writes.values.count { $0.needsTopLeft }, state.writes.values.count { $0.needsSize }) }
        }
        func note<T>(_ window: UInt32, _ number: Int, _ reply: AppReply<T>) {
            if case .gone = reply { return self.end(window, nil, .gone) }
            let hasFailed = if case .answer = reply { false } else { true }
            let whole: WriteEnd? = state.withLock { state in
                guard let write = state.writes[window], write.number == number else { return nil }
                state.writes[window]?.hasFailed = write.hasFailed || hasFailed
                if write.needsTopLeft || write.needsSize { return nil }
                return write.hasFailed || hasFailed ? .failed : .taken(frame: nil)
            }
            if let whole { self.end(window, number, whole) }
        }
        func next(_ isWanted: (Write) -> Bool) -> UInt32? {
            state.withLock { state in state.writes.filter { isWanted($0.value) }.min { $0.value.turn < $1.value.turn }?.key }
        }

        while let window = next({ $0.needsTopLeft }) {
            let left = count().positions + (owesFlag ? 1 : 0)
            guard let (number, topLeft, _) = takeTopLeft(window, isFinishing: true) else { continue }
            note(window, number, request(within: share(left)) { app.setTopLeft(window, topLeft, limit: $0) })
        }
        for _ in 0 ..< 2 where owesFlag { giveBack(within: share(1 + count().sizes)) }
        var sent: [(window: UInt32, wanted: WantedFrame, size: CGSize)] = []
        while let window = next({ $0.needsSize }) {
            let left = count().sizes
            guard let (number, size) = takeSize(window, isFinishing: true) else { continue }
            if thread.now >= end { note(window, number, AppReply<Void>.silent) } else {
                let reply = request(within: share(left)) { app.setSize(window, size, limit: $0) }
                if case .answer = reply, let wanted = state.withLock({ $0.writes[window]?.wanted }) { sent.append((window, wanted, size)) }
                note(window, number, reply)
            }
        }
        // With the time that is left: which of them were cut, or didn't fit with their old size?
        for (index, (window, wanted, size)) in sent.enumerated() where thread.now < end {
            let left = (sent.count - index) * 3
            guard case .answer(let frame) = request(within: share(left), { app.readFrame(window, limit: $0) }) else { break }
            if let topLeft = wanted.topLeft, !frame.origin.isAbout(topLeft), thread.now < end {
                _ = request(within: share(left)) { app.setTopLeft(window, topLeft, limit: $0) }
            }
            if !frame.size.isAbout(size), thread.now < end { _ = request(within: share(left)) { app.setSize(window, size, limit: $0) } }
        }
        // If the process lives on after all, so does the writer
        let startsWork = state.withLock { state in
            state.finishBy = nil
            return !state.writes.isEmpty || state.raise != nil ? state.startWork() : false
        }
        if startsWork { thread.run { self.work() } }
        setTimer()
    }
}

extension CGPoint {
    fileprivate func isAbout(_ other: Point) -> Bool { abs(x - other.x) < 1 && abs(y - other.y) < 1 }
}

extension CGSize {
    /// As close as `CGRect.isInPlace` demands. Some apps snap to whole lines.
    fileprivate func isAbout(_ other: CGSize) -> Bool { abs(width - other.width) <= 3 && abs(height - other.height) <= 12 }
}

/// WorkspaceMenu: whether VoiceOver or Switch Control runs, kept up to date so that every thread can ask at any time.
final class AssistiveTools: Sendable {
    static let shared = AssistiveTools()
    private let isRunning = Mutex(false)
    private let observations = Mutex<[NSKeyValueObservation]>([])

    var areRunning: Bool { isRunning.withLock { $0 } }

    private init() {
        update()
        let observations = [\NSWorkspace.isVoiceOverEnabled, \NSWorkspace.isSwitchControlEnabled].map {
            NSWorkspace.shared.observe($0) { [weak self] _, _ in self?.update() }
        }
        self.observations.withLock { $0 = observations }
    }

    private func update() {
        let isRunning = NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
        self.isRunning.withLock { $0 = isRunning }
    }
}

// MARK: - The real app and its thread

/// WorkspaceMenu: an app over Accessibility. The closures are called on its thread, where its elements live.
struct AxWriterApp: WriterApp {
    let app: @Sendable () -> AXUIElement
    /// Nil when the window is not known (any more).
    let window: @Sendable (UInt32) -> AXUIElement?

    func readFlag(limit: Duration) -> AppReply<Bool> {
        ask(app(), limit) { app in
            var raw: AnyObject?
            return switch unsafe AXUIElementCopyAttributeValue(app, Ax.enhancedUserInterfaceAttr.key as CFString, &raw) {
                case .success: .success(raw as? Bool ?? false)
                case .attributeUnsupported, .noValue, .notImplemented: .success(false) // An app without the flag
                case let error: .failure(Failure(error))
            }
        }
    }
    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> {
        ask(app(), limit) { result($0.setAndGetError(Ax.enhancedUserInterfaceAttr, value)) }
    }

    func readFrame(_ id: UInt32, limit: Duration) -> AppReply<CGRect> {
        guard let window = window(id) else { return .gone }
        return ask(window, limit) { window in
            switch window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr) {
                case (.succ(let topLeft), .succ(let size)): return .success(CGRect(origin: topLeft.asCGPoint, size: size))
                case (.timeout, _), (_, .timeout): return .failure(Failure(.cannotComplete))
                default: break
            }
            var raw: AnyObject? // Only to learn whether the window still exists
            return .failure(Failure(unsafe AXUIElementCopyAttributeValue(window, Ax.topLeftCornerAttr.key as CFString, &raw)))
        }
    }
    func setTopLeft(_ id: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        window(id).map { ask($0, limit) { result($0.setAndGetError(Ax.topLeftCornerAttr, topLeft)) } } ?? .gone
    }
    func setSize(_ id: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> {
        window(id).map { ask($0, limit) { result($0.setAndGetError(Ax.sizeAttr, size)) } } ?? .gone
    }
    func raise(_ id: UInt32, limit: Duration) -> AppReply<Void> {
        guard let window = window(id) else { return .gone }
        return ask(window, limit) { window in
            // Not every window can be the main one. An app that doesn't answer isn't asked twice.
            if window.setAndGetError(Ax.isMainAttr, true) == .cannotComplete { return .failure(Failure(.cannotComplete)) }
            if serverArgs.isReadOnly { return .failure(Failure(.failure)) }
            return result(AXUIElementPerformAction(window, kAXRaiseAction as CFString))
        }
    }

    private struct Failure: Error {
        let error: AXError
        init(_ error: AXError) { self.error = error }
    }

    private func result(_ error: AXError) -> Result<Void, Failure> { error == .success ? .success(()) : .failure(Failure(error)) }

    private func ask<T>(_ element: AXUIElement, _ limit: Duration, _ body: (AXUIElement) -> Result<T, Failure>) -> AppReply<T> {
        let hasOwnLimit = limit < AppWriter.answerLimit
        if hasOwnLimit { AXUIElementSetMessagingTimeout(element, Float(limit / .seconds(1))) }
        defer { if hasOwnLimit { AXUIElementSetMessagingTimeout(element, 0) } } // Back to the one for the whole process
        let start = ContinuousClock.now
        switch body(element) {
            case .success(let value): return .answer(value)
            case .failure(let failure):
                return switch failure.error {
                    case .invalidUIElement: .gone
                    // Also the error for a process that can't be reached. Only being too late takes its time.
                    case .cannotComplete: .now - start >= limit / 2 ? .silent : .refused
                    default: .refused
                }
        }
    }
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
