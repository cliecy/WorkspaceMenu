@testable import AppBundle
import AppKit
import Common
import Testing

// The test bench for the layout pass: made-up apps, windows, displays and a made-up window server around the engine's
// own `runLightSession` and `runRefreshPass`. Nothing here talks to a real app, a real window or the pointer.
//
//     let bench = try await PassBench()
//     let old = bench.window("old", on: "1"), new = bench.window("new", on: "2")
//     try await bench.show("2"); try await bench.show("1")          // Everything has happened, the log is empty
//     new.app.answers = .held                                       // Answers when told
//     let pass = bench.command("workspace 2")
//     try await bench.until("old is hidden") { bench.log.has(.hide("old")) }
//     new.app.answers = .after(40)
//     try await bench.settle()
//     #expect(bench.log.inOrder(.hide("old"), .moved("new")))
//     try await bench.finish()
//
// Time is the bench's own (`BenchClock`, in milliseconds). It only moves when every task waits, so an app that takes
// 200 ms takes no time in the test, and the log is the same on every machine. The engine's own limits run on the same
// clock (`EngineTime`). It still reads the real one in one place, `cornerSafeRect` (half a second after a window leaves its
// corner).

// MARK: - Log

/// Everything that happened between the engine and the made-up Mac, in order.
@MainActor
final class BenchLog {
    struct Event: Equatable, CustomStringConvertible {
        let mark: Mark
        let at: Int
        let detail: String
        var description: String { "\(at) ms: \(mark)\(detail.isEmpty ? "" : " " + detail)" }
    }

    /// What happened to whom. Tests look for these.
    struct Mark: Equatable, CustomStringConvertible {
        let what: String
        let who: String
        var description: String { who.isEmpty ? what : "\(what) \(who)" }

        // The engine asks an app for something
        static func ask(_ window: String) -> Mark { .init(what: "ask", who: window) }
        /// Asked to go where nothing of it can be seen.
        static func hide(_ window: String) -> Mark { .init(what: "hide", who: window) }
        static func read(_ window: String) -> Mark { .init(what: "read", who: window) }
        static func askFocus(_ window: String) -> Mark { .init(what: "ask focus", who: window) }
        /// Asks the app in front which of its windows has the focus.
        static func readFocus(_ app: String) -> Mark { .init(what: "read focus", who: app) }
        /// Asks an app which windows it has.
        static func readWindows(_ app: String) -> Mark { .init(what: "read windows", who: app) }
        // The app gets to it
        /// It took the position. A slide that this starts ends with `landed`.
        static func moved(_ window: String) -> Mark { .init(what: "moved", who: window) }
        /// It took a size: a step of its own, before or after `moved`. In between the window has the new size at the old
        /// place, or the other way round.
        static func sized(_ window: String) -> Mark { .init(what: "sized", who: window) }
        static func slides(_ window: String) -> Mark { .init(what: "slides", who: window) }
        static func landed(_ window: String) -> Mark { .init(what: "landed", who: window) }
        /// It took another size than the one it was asked for.
        static func refused(_ window: String) -> Mark { .init(what: "refused", who: window) }
        static func failed(_ window: String) -> Mark { .init(what: "failed", who: window) }
        /// A newer request replaced this one before the app got to it.
        static func dropped(_ window: String) -> Mark { .init(what: "dropped", who: window) }
        static func answered(_ window: String) -> Mark { .init(what: "answered", who: window) }
        /// The window is in front and has the keyboard.
        static func focused(_ window: String) -> Mark { .init(what: "focused", who: window) }
        // From outside the engine
        static func movedItself(_ window: String) -> Mark { .init(what: "moved itself", who: window) }
        static func clicked(_ window: String) -> Mark { .init(what: "clicked", who: window) }
        static func chosen(_ window: String) -> Mark { .init(what: "chosen", who: window) }
        static func opened(_ window: String) -> Mark { .init(what: "opened", who: window) }
        static func closed(_ window: String) -> Mark { .init(what: "closed", who: window) }
        /// A refresh takes a new window into the tree. Its rules run then.
        static func joined(_ window: String) -> Mark { .init(what: "joined", who: window) }
        /// `AXEnhancedUserInterface`, switched by another program.
        static func animates(_ app: String) -> Mark { .init(what: "animates", who: app) }
        static let displays = Mark(what: "displays", who: "")
        // The window server and the pictures
        static let list = Mark(what: "list", who: "")
        static let spaces = Mark(what: "spaces", who: "")
        static func picture(_ call: String) -> Mark { .init(what: "picture", who: call) }
        static func pictured(_ call: String) -> Mark { .init(what: "pictured", who: call) }
        // The test
        static func session(_ what: String) -> Mark { .init(what: "session", who: what) }
        static func ended(_ what: String) -> Mark { .init(what: "ended", who: what) }
    }

    /// WM_BENCH_LIVE=1 prints everything at once and with the session behind it, for a run that ends in a crash.
    static let isLive = ProcessInfo.processInfo.environment["WM_BENCH_LIVE"] == "1"

    fileprivate let clock: BenchClock
    private(set) var events: [Event] = []

    fileprivate init(_ clock: BenchClock) { self.clock = clock }

    func add(_ mark: Mark, _ detail: String = "") {
        clock.activity += 1
        events.append(Event(mark: mark, at: clock.now, detail: detail))
        if Self.isLive { FileHandle.standardError.write(Data("\(events.last!)\(BenchSession.current.map { "   [\($0)]" } ?? "")\n".utf8)) }
    }

    func clear() { events = [] }
    func has(_ mark: Mark) -> Bool { events.contains { $0.mark == mark } }
    func count(_ mark: Mark) -> Int { events.count { $0.mark == mark } }
    func all(_ what: String) -> [Event] { events.filter { $0.mark.what == what } }

    /// Each one happened after the one before it. Others may lie in between.
    func inOrder(_ marks: Mark...) -> Bool {
        var rest = events[...]
        for mark in marks {
            guard let index = rest.firstIndex(where: { $0.mark == mark }) else { return false }
            rest = rest[(index + 1)...]
        }
        return true
    }

    var text: String { events.map(\.description).joined(separator: "\n") }
}

// MARK: - Clock

/// Milliseconds since the bench was made.
@MainActor
final class BenchClock {
    private(set) var now = 0
    /// Goes up with everything that happens, so the bench can tell when nothing more does.
    fileprivate(set) var activity = 0
    private var timers: [(at: Int, order: Int, isLimit: Bool, action: @MainActor () -> Void)] = []
    private var order = 0

    /// `isLimit`: the end of someone's patience. `settle` doesn't wait for it when everything else is done.
    func after(_ milliseconds: Int, isLimit: Bool = false, _ action: @escaping @MainActor () -> Void) {
        order += 1
        activity += 1
        timers.append((now + max(0, milliseconds), order, isLimit, action))
    }

    fileprivate var next: Int? { timers.filter { !$0.isLimit }.map(\.at).min() }

    /// Moves on to the next thing that is due, but not past `limit`. False when there is none.
    fileprivate func fireNext(until limit: Int = .max) -> Bool {
        guard let index = timers.indices.min(by: { (timers[$0].at, timers[$0].order) < (timers[$1].at, timers[$1].order) }),
              timers[index].at <= limit else { return false }
        let timer = timers.remove(at: index)
        now = max(now, timer.at)
        activity += 1
        timer.action()
        return true
    }

    fileprivate func skip(to time: Int) { now = max(now, time) }
    fileprivate func forgetAll() { timers = [] }

    /// The same time for the engine's limits.
    fileprivate var engineTime: EngineTime {
        let start = ContinuousClock.now
        return EngineTime(
            now: { [self] in start + .milliseconds(now) },
            sleep: { [self] until in
                let time = Int((until - start) / .milliseconds(1))
                let sleeper = Sleeper()
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        sleeper.continuation = continuation
                        if Task.isCancelled { sleeper.wake(); return }
                        after(time - now, isLimit: true) { sleeper.wake() }
                        sleeper.timer = order
                    }
                } onCancel: {
                    Task { @MainActor in self.timers.removeAll { $0.order == sleeper.timer }; sleeper.wake() }
                }
            },
        )
    }

    private final class Sleeper: @unchecked Sendable {
        @MainActor var continuation: CheckedContinuation<Void, Never>?
        @MainActor var timer = 0
        @MainActor func wake() { continuation?.resume(); continuation = nil }
    }
}

// MARK: - Displays

/// A display whose Dock and menu bar take space.
struct BenchDisplay: MonitorInfo {
    enum Dock { case none, left, right, bottom }

    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    var isMain: Bool { rect.topLeftX == 0 && rect.topLeftY == 0 }

    init(_ id: Int, _ name: String, x: CGFloat = 0, y: CGFloat = 0, _ width: CGFloat, _ height: CGFloat, menuBar: CGFloat = 25, dock: Dock = .none) {
        monitorAppKitNsScreenScreensId = id
        self.name = name
        rect = Rect(topLeftX: x, topLeftY: y, width: width, height: height)
        let side: CGFloat = 80
        visibleRect = Rect(
            topLeftX: x + (dock == .left ? side : 0),
            topLeftY: y + menuBar,
            width: width - (dock == .left || dock == .right ? side : 0),
            height: height - menuBar - (dock == .bottom ? side : 0),
        )
    }

    static let wide = BenchDisplay(1, "Wide", 1920, 1080)
    static let tall = BenchDisplay(1, "Tall", 1080, 1920)
    static func wide(dock: Dock) -> BenchDisplay { BenchDisplay(1, "Wide", 1920, 1080, dock: dock) }
}

extension [BenchDisplay] {
    static var one: Self { [.wide] }
    static var portrait: Self { [.tall] }
    static func dock(_ dock: BenchDisplay.Dock) -> Self { [.wide(dock: dock)] }
    /// The main display on the left.
    static var sideBySide: Self { [.wide, BenchDisplay(2, "Right", x: 1920, y: 0, 1600, 900)] }
    /// A portrait display on the right that is taller than its neighbour.
    static var wideAndTall: Self { [.wide, BenchDisplay(2, "Tall", x: 1920, y: -367, 1080, 1920)] }
}

// MARK: - Apps

/// An app that handles one request at a time, in order, like an app's Accessibility thread.
final class BenchApp: AbstractApp {
    enum Answers: Equatable {
        /// Each request takes this many milliseconds.
        case after(Int)
        /// Only when told: `answerOne()`, or another value here. Never told is an app that hangs.
        case held
    }

    let pid: Int32
    let name: String?
    let rawAppBundleId: String?
    let execPath: String? = nil
    let bundlePath: String? = nil
    fileprivate unowned let bench: PassBench

    @MainActor var answers: Answers = .after(0) { didSet { handleNext() } }
    /// This many requests from now on fail: frames are not taken and reads return nothing.
    @MainActor var failures = 0
    /// How long each single call of a frame write takes: reading, the size, the position. The window list shows what is
    /// in between, for example a window at its new place with its old size.
    @MainActor var callTakes = 0
    /// As `MacApp.frameWriter`.
    @MainActor fileprivate let frameWriter = FrameWriter()
    /// `AXEnhancedUserInterface`. While it is on, a window that is asked to move 5 points or more slides there.
    @MainActor var animates = false
    /// Another program, such as a screen reader, switches `animates` on when the app comes to the front.
    @MainActor var getsAnimatesInFront = false
    /// From the moment macOS or the app takes the engine's request until the app is in front. Nothing stops it any more in
    /// that time: an app that is late comes to the front after a newer request, and on top of its window.
    @MainActor var comesToFrontAfter = 0
    /// Runs before each single Accessibility call of a frame write, with the calls of this write before it. For what
    /// happens in the middle of a write: a cancellation, or `animates` coming back on.
    @MainActor var beforeCall: (@MainActor (_ call: String, _ index: Int) -> Void)?

    /// With Cmd-H.
    @MainActor fileprivate(set) var isHidden = false
    @MainActor fileprivate(set) var hasQuit = false

    /// The window with the keyboard while this app is in front.
    @MainActor fileprivate(set) var focusedWindow: BenchWindow?
    /// The engine's `lastFocusedNativeWindowOpaqueId`.
    @MainActor fileprivate var lastFocusedId: OpaqueWindowId?

    fileprivate struct Request { let job: RunLoopJob; let body: @MainActor (RunLoopJob) -> Void; let forgotten: (@MainActor () -> Void)? }
    @MainActor private var requests: [Request] = []
    @MainActor private var isBusy = false

    @MainActor fileprivate init(_ name: String, pid: Int32, _ bench: PassBench) {
        self.name = name
        self.pid = pid
        rawAppBundleId = "bench.\(name)"
        self.bench = bench
    }

    /// Requests the app has not finished.
    @MainActor var openRequests: Int { requests.count }

    /// Handles the oldest request although the app is held.
    @MainActor func answerOne() {
        guard !isBusy, !requests.isEmpty else { return }
        finishFirst()
    }

    @MainActor fileprivate func send(_ job: RunLoopJob, forgotten: (@MainActor () -> Void)? = nil, _ body: @escaping @MainActor (RunLoopJob) -> Void) {
        bench.clock.activity += 1
        requests.append(Request(job: job, body: body, forgotten: forgotten))
        handleNext()
    }

    @MainActor private func handleNext() {
        guard !isBusy, let request = requests.first, case .after(let time) = answers else { return }
        isBusy = true
        bench.clock.after(request.job.isCancelled ? 0 : time) { [self] in
            isBusy = false
            if case .held = answers { return } // It got stuck in the middle
            finishFirst()
            handleNext()
        }
    }

    @MainActor private func finishFirst() {
        guard !requests.isEmpty else { return }
        let request = requests.removeFirst()
        request.body(request.job)
    }

    /// Asks the app something. The answer arrives when it gets to it. A cancelled question still waits for its turn,
    /// as in `Thread.runInLoop`.
    @MainActor fileprivate func ask<T: Sendable>(_ cm: CancellationMode, _ answer: @escaping @MainActor () -> T) async throws -> T {
        try checkCancellation(cm)
        let job = RunLoopJob(cm)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                send(job, forgotten: { continuation.resume(throwing: CancellationError()) }) { job in
                    if job.isCancelled { continuation.resume(throwing: CancellationError()) } else { continuation.resume(returning: answer()) }
                }
            }
        } onCancel: {
            job.cancel()
        }
    }

    @MainActor fileprivate func takesFailure() -> Bool {
        guard failures > 0 else { return false }
        failures -= 1
        return true
    }

    /// The engine is gone: nobody waits for these any more.
    @MainActor fileprivate func forgetRequests() {
        let forgotten = requests
        requests = []
        for request in forgotten { request.forgotten?() }
    }

    /// The app in front is asked through `BenchFront`.
    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? { focusedWindow }

    /// As `MacApp.windows`. An app that says nothing for a second is silent.
    @MainActor fileprivate func readWindows() async throws -> AppWindows {
        if hasQuit { return .quit }
        bench.log.add(.readWindows(name ?? ""))
        let known = Set(bench.windows.filter { $0.benchApp === self && $0.isBound }.map(\.windowId))
        return try await askForASecond(orElse: .silent) { [self] in
            if takesFailure() { return .silent }
            let windows = windowsNow
            guard case .has(let has, let missing, let unread) = windows else { return windows }
            for window in bench.windows where missing.contains(window.windowId) && window.isLeftOut > 0 { window.isLeftOut -= 1 }
            return .has(has, missing: missing.intersection(known), unread: unread)
        }
    }

    /// What it would say at once. A background tab that the engine knows still answers, although the app doesn't list it.
    @MainActor fileprivate var windowsNow: AppWindows {
        if hasQuit { return .quit }
        let mine = bench.windows.filter { $0.benchApp === self }
        let listed = mine.filter { !$0.isClosed && $0.isLeftOut == 0 && ($0.isBound || !$0.isBackgroundTab) }
        return .has(Dictionary(uniqueKeysWithValues: listed.filter { !$0.isUnread }.map { ($0.windowId, .alive) }),
                    missing: Set(mine.filter(\.isBound).map(\.windowId)).subtracting(listed.map(\.windowId)),
                    unread: Set(listed.filter(\.isUnread).map(\.windowId)))
    }

    /// The engine waits a second for an answer (`AXUIElementSetMessagingTimeout`).
    @MainActor fileprivate func askForASecond<T: Sendable>(orElse silence: T, _ answer: @escaping @MainActor () -> T) async throws -> T {
        try checkCancellation(.cancellable)
        let job = RunLoopJob(.cancellable)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                var isOver = false
                func end(_ result: Result<T, any Error>) {
                    if isOver { return }
                    isOver = true
                    continuation.resume(with: result)
                }
                send(job, forgotten: { end(.failure(CancellationError())) }) { job in end(job.isCancelled ? .failure(CancellationError()) : .success(answer())) }
                if !isOver { bench.clock.after(1000, isLimit: true) { if !job.isCancelled { job.cancel(); end(.success(silence)) } } }
            }
        } onCancel: {
            job.cancel()
        }
    }
}

// MARK: - Windows

/// Where a window really is, over time. Tabs of one tab group share it.
@MainActor
final class BenchPlace {
    private struct Move { let at: Int; let from: Rect; let to: Rect; let slide: Int }
    private var moves: [Move]

    fileprivate init(_ frame: Rect) { moves = [Move(at: .min / 2, from: frame, to: frame, slide: 0)] }

    /// Where it is going. An app that slides a window answers with this at once.
    var end: Rect { moves.last!.to }

    func frame(at time: Int) -> Rect {
        let move = moves.last { $0.at <= time } ?? moves[0]
        guard move.slide > 0, time < move.at + move.slide else { return move.to }
        let part = CGFloat(time - move.at) / CGFloat(move.slide)
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        return Rect(topLeftX: between(move.from.minX, move.to.minX), topLeftY: between(move.from.minY, move.to.minY),
                    width: between(move.from.width, move.to.width), height: between(move.from.height, move.to.height))
    }

    /// A later move doesn't stop a slide. It follows it.
    fileprivate func move(to frame: Rect, at now: Int, slide: Int) -> Int {
        let last = moves.last!
        let start = max(now, last.at + last.slide)
        moves.append(Move(at: start, from: last.to, to: frame, slide: slide))
        if moves.count > 200 { moves.removeFirst(100) }
        return start + slide
    }
}

/// A window of a `BenchApp`. It gets frames the way `MacWindow` and `MacApp` send them.
final class BenchWindow: Window, CustomStringConvertible, @unchecked Sendable {
    let label: String
    let bench: PassBench
    let benchApp: BenchApp

    @MainActor fileprivate(set) var place: BenchPlace
    /// It takes no smaller size.
    @MainActor var smallest = CGSize.zero
    @MainActor var refusesSizes = false
    /// It says yes and stays where it is.
    @MainActor var refusesPositions = false
    @MainActor fileprivate(set) var isClosed = false
    /// Its app took the frame that quitting sent.
    @MainActor private(set) var isRestored = false
    /// Another tab of its group shows.
    @MainActor fileprivate(set) var isBackgroundTab = false
    @MainActor fileprivate var isDialog = false
    /// Its app leaves it out of this many answers although it is there.
    @MainActor var isLeftOut = 0
    /// Its app lists it but says nothing about it, or the mouse button is down.
    @MainActor var isUnread = false
    /// It stays although its close button is pressed.
    @MainActor var refusesToClose = false
    @MainActor var nativeState = MacosWindowNativeState.normal
    @MainActor private var frameJob: (job: RunLoopJob, topLeft: Point?, size: CGSize?, isDone: Bool)?
    /// The last position and size the engine asked for, since `PassBench.forgetAsked()`.
    @MainActor fileprivate(set) var asked: (topLeft: Point?, size: CGSize?) = (nil, nil)

    /// It isn't in the engine's tree before `PassBench.register`.
    @MainActor fileprivate init(_ id: UInt64, _ label: String, _ app: BenchApp, frame: Rect) {
        self.label = label
        bench = app.bench
        benchApp = app
        place = BenchPlace(frame)
        super.init(id: OpaqueWindowId(id), app, lastFloatingSize: frame.size, parent: NilTreeNode.instance, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    nonisolated var description: String { label }

    /// Where it is now, not where it was asked to go.
    @MainActor var frame: Rect { place.frame(at: bench.clock.now) }
    @MainActor var isInCorner: Bool { bench.isOutOfSight(frame) }

    /// The window moves without being asked.
    @MainActor func movesItself(to topLeft: Point) {
        bench.log.add(.movedItself(label), benchText(topLeft))
        _ = place.move(to: Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: place.end.width, height: place.end.height), at: bench.clock.now, slide: 0)
        bench.reportMove(self)
    }

    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { MainActor.assumeIsolated { send(topLeft, size) } }

    @MainActor private func send(_ topLeft: Point?, _ size: CGSize?) {
        guard !inNativeSpace, !bench.hasQuit else { return }
        asked = (topLeft ?? asked.topLeft, size ?? asked.size)
        let moved = topLeft == nil ? nil : bench.engine.willMove(self)
        let request = size.map { size in // As `MacWindow.setAxFrame`
            let tiling = parent as? TilingContainer
            return SizeRequest(window: windowId, topLeft: topLeft, size: size, display: nodeMonitorInfo?.rect.cgRect,
                               layout: tiling.map { "\($0.layout) \($0.orientation) \($0.children.count)" })
        }
        if bench.engine.joinsSameFrame, let frameJob, !frameJob.isDone, !frameJob.job.isCancelled, frameJob.topLeft == topLeft, frameJob.size == size { return }
        frameJob?.job.cancel()
        let frame = Rect(topLeftX: topLeft?.x ?? place.end.minX, topLeftY: topLeft?.y ?? place.end.minY,
                         width: size?.width ?? place.end.width, height: size?.height ?? place.end.height)
        bench.log.add(topLeft != nil && bench.isOutOfSight(frame) ? .hide(label) : .ask(label), benchText(topLeft, size))
        let job = RunLoopJob(.cancellable)
        frameJob = (job, topLeft, size, false)
        benchApp.send(job) { [self] job in
            if self.frameJob?.job === job { self.frameJob?.isDone = true }
            if isClosed { moved?(); return }
            if job.isCancelled { bench.log.add(.dropped(label)); return }
            if benchApp.takesFailure() {
                bench.log.add(.failed(label))
                moved?() // `MacWindow` says so too when the app doesn't answer
                return
            }
            let ax = BenchAx(window: self)
            try? bench.engine.write(ax, topLeft, size, job, request) { ax.whenDone { moved?() } }
        }
    }

    /// The write that quitting sends. Nothing cancels it, and what was asked before it no longer matters.
    @MainActor fileprivate func restoreForQuit(_ frame: CGRect) {
        frameJob?.job.cancel()
        let topLeft = Point(x: frame.minX, y: frame.minY)
        bench.log.add(.ask(label), benchText(topLeft, frame.size))
        benchApp.send(RunLoopJob(.nonCancellable)) { [self] job in
            if benchApp.takesFailure() { bench.log.add(.failed(label)); return }
            isRestored = true
            try? bench.engine.write(BenchAx(window: self), topLeft, frame.size, job, nil) {}
        }
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        bench.log.add(.read(label))
        return try await benchApp.ask(cm) { [self] in
            if benchApp.takesFailure() { bench.log.add(.failed(label)); return nil }
            bench.log.add(.answered(label))
            return isClosed ? nil : place.end
        }
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { try await getAxRect(cm)?.size }
    override func getTitle(_ cm: CancellationMode) async throws -> String { label }
    @MainActor override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState { nativeState }

    /// As `MacWindow.closeAxWindow`.
    override func closeAxWindow() {
        MainActor.assumeIsolated {
            RefreshOwner.shared.closing(self)
            benchApp.send(RunLoopJob(.cancellable)) { [self] _ in if !refusesToClose { bench.close(self) } }
        }
    }

    @MainActor override func nativeFocus() { bench.mac.askFocus(self) }
}

/// The single Accessibility calls of one frame write, as the engine's `FrameWriter` makes them. The size and the
/// position are two steps, as in every real app. The writer itself runs at one moment of the bench's clock, so with
/// `callTakes` a newer request can't stop it in the middle; `beforeCall` can.
@MainActor
final class BenchAx: @MainActor FrameTarget {
    /// How long AppKit slides a window.
    static let slide = 230
    /// The engine's weights drift in their last decimals with every layout. macOS puts windows on whole points and says
    /// nothing about that; without this each layout would report a move, and each report ask for a layout.
    private static let noChange: CGFloat = 0.01

    let window: BenchWindow
    private var calls = 0
    private var takes = 0
    private var bench: PassBench { window.bench }

    fileprivate init(window: BenchWindow) { self.window = window }

    private func handle(_ call: String) {
        window.benchApp.beforeCall?(call, calls)
        calls += 1
        takes += window.benchApp.callTakes
    }

    /// Now, or once the calls so far have taken their time.
    fileprivate func whenDone(_ action: @escaping @MainActor () -> Void) {
        if takes == 0 { action() } else { bench.clock.after(takes, action) }
    }

    private func log(_ mark: BenchLog.Mark, _ detail: String = "") { whenDone { [bench] in bench.log.add(mark, detail) } }

    func readAnimates() -> Bool? { handle("animates?"); return window.benchApp.animates }
    func setAnimates(_ value: Bool) -> Bool { handle(value ? "on" : "off"); window.benchApp.animates = value; return true }
    func readFrame() -> Rect? { handle("frame?"); return window.place.end }

    func setSize(_ size: CGSize) -> Bool {
        handle("size")
        let old = window.place.end
        let took = window.refusesSizes ? old.size : CGSize(width: max(size.width, window.smallest.width), height: max(size.height, window.smallest.height))
        if abs(took.width - size.width) > 0.5 || abs(took.height - size.height) > 0.5 { log(.refused(window.label), "took \(benchText(nil, took))") }
        guard abs(took.width - old.width) > Self.noChange || abs(took.height - old.height) > Self.noChange else { return true }
        _ = window.place.move(to: Rect(topLeftX: old.minX, topLeftY: old.minY, width: took.width, height: took.height), at: bench.clock.now + takes, slide: 0)
        log(.sized(window.label), benchText(nil, took))
        whenDone { [bench, window] in bench.reportMove(window) }
        return true
    }

    func setTopLeft(_ topLeft: Point) {
        handle("position")
        if window.refusesPositions { log(.moved(window.label), "not really"); return }
        let old = window.place.end
        let distance = max(abs(old.minX - topLeft.x), abs(old.minY - topLeft.y))
        let isSlide = window.benchApp.animates && distance >= 5
        if distance > Self.noChange {
            let end = window.place.move(to: Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: old.width, height: old.height),
                                        at: bench.clock.now + takes, slide: isSlide ? Self.slide : 0)
            if isSlide {
                log(.slides(window.label))
                bench.clock.after(end - bench.clock.now) { [bench, window] in bench.log.add(.landed(window.label)); bench.reportMove(window) }
            } else {
                whenDone { [bench, window] in bench.reportMove(window) }
            }
        }
        log(.moved(window.label))
    }
}

/// The parts of `MacApp` and `MacWindow` the bench has to play itself, because they need a real app. They follow
/// today's code. A package that changes one of them on its branch changes it here, or sets it in its test.
@MainActor
struct BenchEngine {
    /// `MacApp.setAxFrame`, on the app's thread. The last argument is called once the position is taken.
    var write: @MainActor (BenchAx, Point?, CGSize?, RunLoopJob, SizeRequest?, @escaping () -> Void) throws -> Void = { ax, topLeft, size, job, request, moved in
        try ax.window.benchApp.frameWriter.write(to: ax, topLeft, size, job, request: request, moved: moved)
    }
    /// Told before a frame with a position is sent. What it returns is called once the app has taken it.
    var willMove: @MainActor (BenchWindow) -> (@MainActor () -> Void)? = { $0.bench.arrivals.willMove($0) }
    /// Asking again for a frame that is still on its way sends nothing (`FrameJob`).
    var joinsSameFrame = true
}

/// `CornerArrivals` with its two limits on the bench's clock. The engine counts them in real time, which has nothing to
/// do with the bench's. So the engine's never run out here (`PassBench.init`), and when one does on the bench's clock,
/// the window's entry is replaced by one whose limit is over.
@MainActor
final class BenchArrivals {
    private unowned let bench: PassBench
    private let limit = 300, focusLimit = 100
    private var last = 0
    private var numbers: [OpaqueWindowId: Int] = [:]

    fileprivate init(_ bench: PassBench) {
        self.bench = bench
        check(CornerArrivals.defaultLimit == .milliseconds(limit) && CornerArrivals.defaultFocusLimit == .milliseconds(focusLimit))
        forever()
    }

    private func forever() {
        CornerArrivals.shared.limit = .seconds(1_000_000)
        CornerArrivals.shared.focusLimit = .seconds(1_000_000)
    }

    fileprivate func willMove(_ window: BenchWindow) -> (@MainActor () -> Void)? {
        let id = window.windowId
        let isNew = CornerArrivals.shared.positionIfStillParked(window) == nil
        guard CornerArrivals.shared.willMove(window) != nil else { return nil }
        if isNew {
            last += 1
            let number = last
            numbers[id] = number
            bench.clock.after(focusLimit, isLimit: true) { [self] in runOut(window, number) { CornerArrivals.shared.focusLimit = .zero } }
            bench.clock.after(limit, isLimit: true) { [self] in
                runOut(window, number) { CornerArrivals.shared.limit = .zero; CornerArrivals.shared.focusLimit = .zero }
            }
        }
        let number = numbers[id]
        return { [self] in
            Task { @MainActor in if isUnderWay(window, number) { CornerArrivals.shared.forget(id) } }
        }
    }

    /// It has not been hidden, and shown again, since.
    private func isUnderWay(_ window: BenchWindow, _ number: Int?) -> Bool {
        numbers[window.windowId] == number && CornerArrivals.shared.positionIfStillParked(window) != nil
    }

    private func runOut(_ window: BenchWindow, _ number: Int, _ setLimits: () -> Void) {
        guard isUnderWay(window, number), let position = CornerArrivals.shared.positionIfStillParked(window) else { return }
        setLimits()
        defer { forever() }
        CornerArrivals.shared.forget(window.windowId) // Wakes those who wait
        CornerArrivals.shared.leave(window, position: position)
        _ = CornerArrivals.shared.willMove(window)
    }
}

// MARK: - The Mac

/// Which window is in front, and who is told.
@MainActor
final class BenchMac {
    private unowned let bench: PassBench
    /// Front to back.
    fileprivate(set) var order: [BenchWindow] = []
    /// The window with the keyboard.
    private(set) var front: BenchWindow?
    private var focusJob: RunLoopJob?

    fileprivate init(_ bench: PassBench) { self.bench = bench }

    /// As `MacApp.nativeFocus`: on one display, an app with one window, or whose window already has the focus, comes to
    /// the front without being asked anything. Otherwise the app raises the window first.
    fileprivate func askFocus(_ window: BenchWindow) {
        guard !bench.hasQuit else { return }
        focusJob?.cancel()
        bench.log.add(.askFocus(window.label))
        let app = window.benchApp
        let windows = bench.windows.count { $0.benchApp === app && $0.isBound }
        if bench.displays.count == 1, app.lastFocusedId == window.windowId || windows == 1 {
            bench.clock.after(app.comesToFrontAfter) { [self] in bringToFront(window) }
        } else {
            let job = RunLoopJob(.cancellable)
            focusJob = job
            app.send(job) { [self] job in
                if job.isCancelled || app.takesFailure() { return }
                bench.clock.after(app.comesToFrontAfter) { [self] in bringToFront(window) }
            }
        }
    }

    fileprivate func bringToFront(_ window: BenchWindow) {
        guard !window.isClosed else { return }
        let window = window.isBackgroundTab ? order.first { $0.place === window.place && !$0.isBackgroundTab } ?? window : window
        order.removeAll { $0 === window }
        order.insert(window, at: 0)
        window.benchApp.focusedWindow = window
        let isNew = front !== window, isNewApp = front?.benchApp !== window.benchApp
        front = window
        bench.log.add(.focused(window.label))
        if window.benchApp.getsAnimatesInFront, !window.benchApp.animates {
            window.benchApp.animates = true
            bench.log.add(.animates(window.benchApp.name ?? ""))
        }
        // macOS tells the engine about every app that comes to the front, also about one it asked for itself
        if isNewApp {
            RefreshOwner.shared.request(.look, .globalObserver("didActivateApplication"))
            RefreshOwner.shared.request(.again(window.app.pid), .globalObserver("didActivateApplication"))
        } else if isNew {
            bench.report(window.benchApp, kAXFocusedWindowChangedNotification)
        }
    }

    fileprivate func add(_ window: BenchWindow) { order.append(window) }

    fileprivate func remove(_ window: BenchWindow) {
        order.removeAll { $0 === window }
        let app = window.benchApp
        if app.focusedWindow === window { app.focusedWindow = order.first { $0.benchApp === app && !$0.isBackgroundTab } }
        if front === window { front = app.focusedWindow }
    }
}

/// `appForTests`: answers for the app in front.
private final class BenchFront: AbstractApp {
    let pid: Int32 = -1
    let name: String? = nil, rawAppBundleId: String? = nil, execPath: String? = nil, bundlePath: String? = nil
    private unowned let bench: PassBench

    init(_ bench: PassBench) { self.bench = bench }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        guard let app = bench.mac.front?.benchApp else { return report(nil) }
        bench.log.add(.readFocus(app.name ?? ""))
        let window = try await app.ask(cm) { app.takesFailure() ? nil : app.focusedWindow }
        return report(window)
    }

    /// `updateFocusCache` runs right after this.
    @MainActor private func report(_ window: BenchWindow?) -> Window? {
        guard let window, !window.isClosed else { return nil }
        if !window.isBound { bench.register(window) } // As `MacApp.getFocusedWindow`
        window.benchApp.lastFocusedId = window.windowId
        return window
    }
}

// MARK: - The window server

/// Where windows are, as the window server lists them: not where they were asked to go, and possibly a little late.
@MainActor
final class BenchWindowServer {
    struct Row: Equatable { let id: UInt64; let pid: Int32; let layer: Int; let frame: CGRect }

    private unowned let bench: PassBench
    /// The list shows windows where they were this many milliseconds ago.
    var lag = 0
    /// The list can't be read.
    var fails = false
    /// Windows of programs the engine doesn't manage, in front of all others.
    var others: [Row] = []

    fileprivate init(_ bench: PassBench) { self.bench = bench }

    /// Windows on screen, front to back. A window parked with one point on a display is one of them.
    func onScreen() -> [Row]? {
        bench.log.add(.list)
        if fails { return nil }
        return others + bench.mac.order.filter { !$0.isBackgroundTab }.map { row($0) }.filter { row in
            bench.displays.contains { !$0.rect.cgRect.intersection(row.frame).isEmpty }
        }
    }

    /// Without a line in the log, for checks in tests.
    func row(_ window: BenchWindow) -> Row {
        Row(id: window.windowId.rawId, pid: window.app.pid, layer: 0, frame: window.place.frame(at: bench.clock.now - lag).cgRect)
    }

    /// What the engine asks today, for native tabs.
    fileprivate var forNativeTabs: NativeTabsServer {
        NativeTabsServer(
            shown: { [bench, unowned self] in
                bench.log.add(.spaces)
                return fails ? nil : Set(bench.mac.order.filter { !$0.isBackgroundTab }.map(\.windowId.rawId))
            },
            frames: { [bench, unowned self] ids in
                Dictionary(uniqueKeysWithValues: bench.windows.filter { !$0.isClosed && ids.contains($0.windowId) }.map { ($0.windowId, row($0).frame) })
            },
            now: { [bench] in TimeInterval(bench.clock.now) / 1000 },
        )
    }
}

// MARK: - Pictures

/// Stands in for whatever draws pictures over a display. It knows nothing about them: it logs each call by name and
/// answers after some time, or when told.
@MainActor
final class BenchPictures {
    private unowned let bench: PassBench
    var answers: BenchApp.Answers = .after(0) { didSet { if case .after = answers { answerAll() } } }
    private var waiting: [(call: String, continuation: CheckedContinuation<Void, Never>)] = []

    fileprivate init(_ bench: PassBench) { self.bench = bench }

    func call(_ name: String) async {
        bench.log.add(.picture(name))
        await withCheckedContinuation { continuation in
            waiting.append((name, continuation))
            if case .after(let time) = answers { bench.clock.after(time) { [self] in answer(name) } }
        }
    }

    func answer(_ name: String) {
        guard let index = waiting.firstIndex(where: { $0.call == name }) else { return }
        let call = waiting.remove(at: index)
        bench.log.add(.pictured(name))
        call.continuation.resume()
    }

    fileprivate func answerAll() { for call in waiting { answer(call.call) } }
    var openCalls: Int { waiting.count }
}

// MARK: - The bench

/// One run of `runLightSession`, or a pass that `PassBench.onePass` started.
@MainActor
final class BenchSession {
    /// The session that the running code belongs to, for `BenchLog.isLive`.
    @TaskLocal static var current: String?
    private static var count = 0
    let what: String
    fileprivate let name: String
    fileprivate(set) var isDone = false
    fileprivate(set) var error: (any Error)?
    fileprivate var task: Task<Void, Never>?
    fileprivate init(_ what: String) { self.what = what; Self.count += 1; name = "\(Self.count % 1000) \(what)" }
    func cancel() { task?.cancel() }
}

struct BenchStuck: Error, CustomStringConvertible { let description: String }

@MainActor
final class PassBench {
    let clock = BenchClock()
    let log: BenchLog
    private(set) lazy var mac = BenchMac(self)
    private(set) lazy var server = BenchWindowServer(self)
    private(set) lazy var pictures = BenchPictures(self)
    private lazy var frontApp = BenchFront(self)
    fileprivate private(set) lazy var arrivals = BenchArrivals(self)
    var engine = BenchEngine()

    private(set) var displays: [BenchDisplay]
    private(set) var apps: [BenchApp] = []
    private(set) var windows: [BenchWindow] = []
    private(set) var sessions: [BenchSession] = []
    private(set) var hasQuit = false

    /// `RefreshOwner` refreshes after every session and for everything that apps and macOS report, as in the app. Off, a
    /// test sees one pass at a time.
    var refreshesFollow = false {
        didSet {
            if refreshesFollow == oldValue { return }
            if refreshesFollow { RefreshOwner.shared.reset() } // What happened before doesn't count
            RefreshOwner.shared.source = refreshesFollow ? source : nil
        }
    }
    /// The screen is locked, for example.
    var isAway = false
    private let appCenter = NotificationCenter(), workspaceCenter = NotificationCenter()
    /// Where the focus belongs after the user's last command or click: a workspace and, if it is known, a window. Nil
    /// after something else that may move the focus, such as a window that opens or closes.
    private(set) var wish: (workspace: String?, window: BenchWindow?)? { didSet { wishes += 1 } }
    private var wishes = 0

    /// Use it in a suite with `.serializedGlobally`, and call `finish()` at the end.
    init(_ displays: [BenchDisplay] = .one, gaps: Gaps = .zero) async throws {
        self.displays = displays
        log = BenchLog(clock)
        setUpWorkspacesForTests()
        TrayMenuModel.shared.isEnabled = true
        // As in the app. The callbacks could move the pointer or start programs.
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.defaultRootContainerOrientation = .auto
        config.onFocusChanged = .empty
        config.onFocusedMonitorChanged = .empty
        config.onWindowDetected = []
        config.execOnWorkspaceChange = []
        config.workspaceToMonitorForceAssignment = [:]
        config.gaps = gaps
        currentlyManipulatedWithMouseWindowId = nil
        updateFocusCache(nil) // It remembers the last window of the test before
        workspaceMenuSwitchRequested = nil
        resetClosedWindowsCache()
        unsafe testMonitorInfos = displays
        rearrangeMonitorsForTests()
        check(Workspace.get(byName: "1").focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces()
        _ = arrivals
        appForTests = frontApp
        nativeTabsServerForTests = server.forNativeTabs
        EngineTime.current = clock.engineTime
        GlobalObserver.observe(app: appCenter, workspace: workspaceCenter)
    }

    /// The bench's apps, as `RefreshSource.live` has those of the Mac.
    private(set) lazy var source = RefreshSource(
        apps: { [unowned self] in Set(apps.filter { !$0.hasQuit }.map(\.pid)) },
        ask: { [unowned self] pid in try await apps.first { $0.pid == pid }?.readWindows() ?? .quit },
        register: { [unowned self] id, _ in
            guard let window = windows.first(where: { $0.windowId == id }) else { return nil }
            // As `MacWindow.getOrRegister`: its frame, the workspace, and what kind of window it is
            _ = try await window.benchApp.askForASecond(orElse: false) { true }
            let workspace = globalFocus.workspace.name
            guard try await window.benchApp.askForASecond(orElse: false, { !window.isClosed }) else { return nil }
            register(window, on: Workspace.get(byName: workspace))
            log.add(.joined(window.label))
            return window
        },
        isAway: { [unowned self] in isAway },
    )

    /// An app tells the engine something, as `refreshObs` hears it.
    fileprivate func report(_ app: BenchApp, _ notification: String) { RefreshOwner.shared.request(.app(app.pid), .ax(notification)) }

    // MARK: Setting up

    func app(_ name: String) -> BenchApp {
        if let app = apps.first(where: { $0.name == name }) { return app }
        let app = BenchApp(name, pid: Int32(1000 + apps.count), self)
        apps.append(app)
        return app
    }

    /// A window that is already there, in an app of the same name unless told otherwise.
    @discardableResult
    func window(_ label: String, on workspace: String, app name: String? = nil, floating: Bool = false, at frame: Rect? = nil) -> BenchWindow {
        let window = make(label, app(name ?? label), frame)
        register(window, on: Workspace.get(byName: workspace), floating: floating)
        return window
    }

    private func make(_ label: String, _ app: BenchApp, _ frame: Rect?) -> BenchWindow {
        let id = UInt64(windows.count + 1)
        let origin = displays[0].visibleRect.topLeftCorner
        let frame = frame ?? Rect(topLeftX: origin.x + 40 * CGFloat(id), topLeftY: origin.y + 30 * CGFloat(id), width: 640, height: 480)
        let window = BenchWindow(id, label, app, frame: frame)
        windows.append(window)
        mac.add(window)
        return window
    }

    /// As `MacWindow.getOrRegister`: a dialog and a window on a workspace that keeps no layout float, others are tiled
    /// behind the most recent window.
    fileprivate func register(_ window: BenchWindow, on workspace: Workspace = globalFocus.workspace, floating: Bool = false) {
        guard !window.isBound, !window.isClosed else { return }
        if floating || window.isDialog || workspace.floatsByMode {
            window.bindAsFloatingWindow(to: workspace)
            recordNewWindowOrigin(window.windowId, floating ? nil : window.isDialog ? .dialog : .modeFloat)
        } else if let (parent, index) = workspace.mostRecentWindowRecursive?.nearestAliveTilingParent() {
            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index + 1)
        } else {
            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
    }

    // MARK: What the engine does

    @discardableResult
    func session(_ what: String, _ event: RefreshSessionEvent = .hotkeyBinding, _ body: @escaping @MainActor () async throws -> Void) -> BenchSession {
        start(what) { try await runLightSession(event, .forceRun, body: body) }
    }

    private func start(_ what: String, _ body: @escaping @MainActor () async throws -> Void) -> BenchSession {
        let session = BenchSession(what)
        sessions.removeAll(where: \.isDone)
        sessions.append(session)
        session.task = Task { @MainActor [self] in
            defer { session.isDone = true; clock.activity += 1 }
            if Task.isCancelled || hasQuit { return }
            log.add(.session(what))
            do {
                try await BenchSession.$current.withValue(session.name) { try await body() }
                if !hasQuit { log.add(.ended(what)) } // After quitting they end in any order
            } catch {
                session.error = error
                if !hasQuit { log.add(.ended(what), "\(error)") }
            }
        }
        return session
    }

    /// A command as its shortcut runs it. Nothing happens while paused.
    @discardableResult
    func command(_ raw: String) -> BenchSession {
        guard TrayMenuModel.shared.isEnabled else {
            let ignored = BenchSession(raw)
            ignored.isDone = true
            return ignored
        }
        let words = raw.split(separator: " ")
        wish = words.count == 2 && words[0] == "workspace" && Int(words[1]) != nil ? (String(words[1]), nil) : nil
        let number = wishes
        return session(raw) { [self] in
            _ = await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin)
            // The others depend on where the focus was. Their result counts unless the user has asked for more since.
            if number == wishes, wish == nil { wish = (globalFocus.workspace.name, globalFocus.windowOrNil as? BenchWindow); wishes = number }
        }
    }

    /// The user clicks somewhere: every app is asked.
    func refresh() { RefreshOwner.shared.request(.everything, .globalObserverLeftMouseUp) }

    func pause() -> BenchSession { wish = nil; return session("pause") { TrayMenuModel.shared.isEnabled = false } }

    func resume() -> BenchSession {
        wish = nil
        return session("resume") {
            guard !TrayMenuModel.shared.isEnabled else { return }
            TrayMenuModel.shared.isEnabled = true
            for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) where window.isFloating {
                window.lastFloatingSize = (try? await window.getAxSize(.nonCancellable)) ?? window.lastFloatingSize
            }
        }
    }

    /// Quits: windows in a corner go back to where they were, each app has `limit` milliseconds, and then the engine is
    /// gone. As `WindowPlaces.quitFrames` in the app and `workspaceMenuRestoreFramesForQuit`.
    func quit(limit: Int = 1000) {
        hasQuit = true
        RefreshOwner.shared.stop()
        for session in sessions { session.cancel() }
        for placement in workspaceMenuWindowPlacements() {
            guard let window = windows.first(where: { $0.windowId.rawId == placement.id }), let area = placement.monitorVisibleFrame,
                  let monitor = placement.monitorFrame, placement.hiddenInCorner || !placement.keepsGeometry else { continue }
            let known = placement.floating ? placement.floatingSize ?? placement.tileFrame?.size : placement.tileFrame?.size ?? placement.floatingSize
            let size = known ?? CGSize(width: area.width * 2 / 3, height: area.height * 2 / 3)
            var frame = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
            if placement.hiddenInCorner, let position = placement.hiddenPosition {
                frame.origin = CGPoint(x: min(max(monitor.minX + monitor.width * position.x, area.minX), max(area.minX, area.maxX - size.width)),
                                       y: min(max(monitor.minY + monitor.height * position.y, area.minY), max(area.minY, area.maxY - size.height)))
            }
            window.restoreForQuit(frame)
        }
        let end = clock.now + limit
        while clock.fireNext(until: end) {}
        clock.skip(to: end)
    }

    // MARK: What happens to the Mac

    /// The user clicks the window. macOS brings it to the front and tells the engine.
    func click(_ window: BenchWindow) {
        guard !window.isClosed, !window.isInCorner else { return }
        log.add(.clicked(window.label))
        wish = (window.nodeWorkspace?.name, window)
        mac.bringToFront(window)
    }

    /// Cmd-Tab or the Dock: the app comes to the front without a click on a window of it.
    /// Nothing happens, and nobody is told, if it is there already: also if another app is on its way.
    func chooseApp(of window: BenchWindow) {
        guard !window.isClosed, mac.front?.benchApp !== window.benchApp else { return }
        log.add(.chosen(window.label))
        wish = (window.nodeWorkspace?.name, window)
        mac.bringToFront(window)
    }

    /// A window opens, usually in front. The engine hears of it with the next refresh.
    @discardableResult
    func open(_ label: String, app name: String? = nil, dialog: Bool = false, inFront: Bool = true) -> BenchWindow {
        let window = make(label, app(name ?? label), nil)
        window.isDialog = dialog
        log.add(.opened(label))
        wish = nil
        report(window.benchApp, kAXWindowCreatedNotification)
        if inFront { mac.bringToFront(window) }
        return window
    }

    /// Its app says that something changed, without a window that opens or closes.
    func changeTitle(of window: BenchWindow) { report(window.benchApp, kAXFocusedWindowChangedNotification) }

    func close(_ window: BenchWindow) {
        guard !window.isClosed else { return }
        log.add(.closed(window.label))
        window.isClosed = true
        wish = nil
        mac.remove(window)
        report(window.benchApp, kAXUIElementDestroyedNotification)
    }

    /// The app ends, and all its windows with it.
    func quit(_ app: BenchApp) {
        for window in windows where window.benchApp === app && !window.isClosed {
            log.add(.closed(window.label))
            window.isClosed = true
            mac.remove(window)
        }
        wish = nil
        app.hasQuit = true
        RefreshOwner.shared.request(.app(app.pid), .globalObserver("didTerminateApplication"))
    }

    /// Cmd-H, or the app comes back.
    func hide(_ app: BenchApp, _ isHidden: Bool = true) {
        app.isHidden = isHidden
        RefreshOwner.shared.request(.app(app.pid), .globalObserver("didUnhideApplication"))
    }

    /// Another tab of the window's tab group shows in its place: a new one, or one that was there before.
    @discardableResult
    func selectTab(_ label: String, insteadOf old: BenchWindow) -> BenchWindow {
        let known = windows.first { $0.label == label && !$0.isClosed }
        let new = known ?? make(label, old.benchApp, nil)
        wish = nil
        new.place = old.place
        new.isBackgroundTab = false
        old.isBackgroundTab = true
        log.add(.opened(label), "in place of \(old.label)")
        report(new.benchApp, kAXWindowCreatedNotification)
        if mac.front === old { mac.bringToFront(new) }
        return new
    }

    /// Displays are added, removed or changed. macOS moves windows from a removed display to the first one.
    func setDisplays(_ new: [BenchDisplay]) {
        let removed = displays.filter { old in !new.contains { $0.monitorAppKitNsScreenScreensId == old.monitorAppKitNsScreenScreensId } }
        displays = new
        wish = nil
        unsafe testMonitorInfos = new
        log.add(.displays, new.map(\.name).joined(separator: ", "))
        for window in mac.order {
            let frame = window.place.end
            guard let area = new.first?.visibleRect,
                  let old = removed.first(where: { $0.rect.cgRect.contains(CGPoint(x: frame.minX, y: frame.minY)) }) else { continue }
            window.movesItself(to: Point(x: min(area.minX + frame.minX - old.rect.minX, area.maxX - 1), y: min(max(area.minY, area.minY + frame.minY - old.rect.minY), area.maxY - 1)))
        }
        appCenter.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func wake() { workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: nil) }
    func changeSpace() { workspaceCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil) }

    /// As `movedObs` and `resizedObs` hear it.
    fileprivate func reportMove(_ window: BenchWindow) {
        RefreshOwner.shared.moved(window.isBound ? window : nil, of: window.app.pid, .ax(kAXMovedNotification))
    }

    // MARK: Looking

    /// At most two points of it are on any display.
    func isOutOfSight(_ frame: Rect) -> Bool {
        displays.allSatisfy { display in
            let part = display.rect.cgRect.intersection(frame.cgRect)
            return part.isNull || part.width <= 2 || part.height <= 2
        }
    }

    func forgetAsked() { for window in windows { window.asked = (nil, nil) } }

    // MARK: Time

    /// How often every task gets its turn without anything happening before that counts as all of them waiting. The
    /// engine takes about four turns to start and end a group of tasks.
    private static let calm = 16

    /// Lets every task run until all of them wait for something. No time passes.
    func quiet() async {
        var calm = 0, last = clock.activity
        while calm < Self.calm {
            await Task.yield()
            if clock.activity == last { calm += 1 } else { calm = 0; last = clock.activity }
        }
    }

    /// Lets this much time pass.
    func pass(_ milliseconds: Int) async {
        let end = clock.now + milliseconds
        repeat { await quiet() } while clock.fireNext(until: end)
        clock.skip(to: end)
    }

    /// Lets time pass until it is so. Fails when nothing is left that could make it so.
    func until(_ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ condition: @MainActor () -> Bool) async throws {
        try await run(what, sourceLocation, condition)
    }

    /// Lets time pass until every session has ended and every app is done. A held app has to be released first.
    func settle(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await run("everything is done", sourceLocation) { waiting.isEmpty && clock.next == nil }
    }

    /// What still waits, for `settle` and for the checks after a random sequence.
    var waiting: [String] {
        sessions.filter { !$0.isDone }.map { "session \($0.what)" }
            + (RefreshOwner.shared.isAtRest ? [] : ["a refresh"])
            + apps.filter { $0.openRequests > 0 }.map { "\($0.openRequests) requests to \($0.name ?? "")" }
            + (pictures.openCalls > 0 ? ["\(pictures.openCalls) picture calls"] : [])
    }

    private func run(_ what: String, _ sourceLocation: SourceLocation, _ condition: @MainActor () -> Bool) async throws {
        var idle = 0
        for _ in 0 ..< 200_000 {
            await quiet()
            if condition() { return }
            if clock.fireNext() { idle = 0; continue }
            // Nothing is due on the bench's clock. The engine may wait for the real one.
            idle += 1
            if idle > 1500 { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        let text = "Never happened: \(what). Waiting: \(waiting). Log:\n\(log.text)"
        Issue.record(Comment(rawValue: text), sourceLocation: sourceLocation)
        throw BenchStuck(description: text)
    }

    // MARK: Steps that tests share

    /// Shows a workspace, waits until everything is done and empties the log.
    func show(_ workspace: String) async throws {
        command("workspace \(workspace)")
        try await settle()
        log.clear()
    }

    /// One pass with nothing else to do. Also while paused, as when pausing. The apps aren't asked for their windows first,
    /// unless `refreshesFollow`.
    func onePass() async throws {
        if !TrayMenuModel.shared.isEnabled {
            session("pass while paused", .menuBarButton) {}
        } else if refreshesFollow {
            refresh()
        } else {
            var work = RefreshRequests.Work()
            for app in apps { work.answers[app.pid] = .init(asked: EngineTime.current.now(), hasNews: true, windows: app.windowsNow) }
            _ = start("pass") { [self] in _ = await runRefreshPass(work, from: source, .globalObserver("bench")) }
        }
        try await settle()
    }

    /// Releases everything, so that nothing of this test runs into the next one.
    func finish() async throws {
        refreshesFollow = false
        engine = BenchEngine()
        for session in sessions { session.cancel() }
        for app in apps { app.beforeCall = nil; if hasQuit { app.forgetRequests() } else { app.answers = .after(0) } }
        pictures.answers = .after(0)
        if hasQuit { await quiet() } else { try await settle() }
        RefreshOwner.shared.reset()
        clock.forgetAll()
        TrayMenuModel.shared.isEnabled = true
        appForTests = nil
        nativeTabsServerForTests = nil
        EngineTime.current = .real
        CornerArrivals.shared.forgetAll()
        CornerArrivals.shared.limit = CornerArrivals.defaultLimit
        CornerArrivals.shared.focusLimit = CornerArrivals.defaultFocusLimit
        NativeTabs.shared.reset()
        // Whole trees: unbinding a window looks up the names in its call stack, which takes milliseconds
        for node in Workspace.all.flatMap(\.children) { node.unbindFromParent() }
        #expect(MacApp.allAppsMap.isEmpty && MacWindow.allWindowsMap.isEmpty, "The bench reached the real Mac")
    }
}

func benchText(_ topLeft: Point?, _ size: CGSize? = nil) -> String {
    func text(_ value: CGFloat) -> String {
        let tenths = (value * 10).rounded() / 10
        return tenths == tenths.rounded() ? String(Int(tenths)) : String(Double(tenths))
    }
    return [topLeft.map { "\(text($0.x)),\(text($0.y))" }, size.map { "\(text($0.width))x\(text($0.height))" }].compactMap(\.self).joined(separator: " ")
}
