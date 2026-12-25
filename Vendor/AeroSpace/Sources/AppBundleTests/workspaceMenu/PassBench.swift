@testable import AppBundle
import AppKit
import Common
import Testing

// The test bench for the layout pass: made-up apps, windows, displays and a made-up window server around the engine's
// own `runLightSession`. Nothing here talks to a real app, a real window or the pointer.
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
        /// The command itself starts, after the engine has asked what is in front.
        static func runs(_ command: String) -> Mark { .init(what: "runs", who: command) }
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
    fileprivate func forgetAll() { timers = [] }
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
    /// `AXEnhancedUserInterface`. While it is on, a window that is asked to move 5 points or more slides there.
    @MainActor var animates = false
    /// Another program, such as a screen reader, switches `animates` on when the app comes to the front.
    @MainActor var getsAnimatesInFront = false
    /// From the moment macOS or the app takes the engine's request until the app is in front. Nothing stops it any more in
    /// that time: an app that is late comes to the front after a newer request, and on top of its window.
    @MainActor var comesToFrontAfter = 0
    /// This many requests from now on to come to the front are lost.
    @MainActor var ignoresFocus = 0 { didSet { hasIgnoredFocus = true } }
    @MainActor private(set) var hasIgnoredFocus = false
    /// Runs before each single Accessibility call of a frame write, with the calls of this write before it. For what
    /// happens in the middle of a write: a cancellation, or `animates` coming back on.
    @MainActor var beforeCall: (@MainActor (_ call: String, _ index: Int) -> Void)?

    /// The window with the keyboard while this app is in front.
    @MainActor fileprivate(set) var focusedWindow: BenchWindow?
    @MainActor fileprivate let frameWriter = FrameWriter()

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
    @MainActor fileprivate(set) var isMinimized = false
    /// Its app took the frame that quitting sent.
    @MainActor private(set) var isRestored = false
    /// Another tab of its group shows.
    @MainActor fileprivate(set) var isBackgroundTab = false
    @MainActor fileprivate var isDialog = false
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
        bench.noteMove(self)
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
    override func closeAxWindow() { MainActor.assumeIsolated { bench.close(self) } }

    @MainActor override func nativeFocus(raise: Bool) { bench.mac.askFocus(self, raise: raise) }
    @MainActor override func hasEnded() async -> Bool { (try? await benchApp.ask(.cancellable) { self.isClosed || self.isMinimized }) ?? false }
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
        whenDone { [bench, window] in bench.noteMove(window) }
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
                bench.clock.after(end - bench.clock.now) { [bench, window] in bench.log.add(.landed(window.label)); bench.noteMove(window) }
            } else {
                whenDone { [bench, window] in bench.noteMove(window) }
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
    var willMove: (@MainActor (BenchWindow) -> (@Sendable () -> Void)?) = { CornerArrivals.shared.willMove($0) }
    /// Asking again for a frame that is still on its way sends nothing (`FrameJob`).
    var joinsSameFrame = true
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
    /// The app's invisible window has the keyboard, as on an empty workspace.
    private(set) var isDesktop = false
    /// How long our own app takes to come to the front.
    var desktopComesAfter = 0
    private var focusJob: RunLoopJob?

    fileprivate init(_ bench: PassBench) { self.bench = bench }

    /// As `MacApp.nativeFocus`: on one display, an app with one window comes to the front without being asked anything.
    /// Otherwise the app raises the window first. If it doesn't within 100 ms, the app comes with the window it has.
    fileprivate func askFocus(_ window: BenchWindow, raise: Bool) {
        guard !bench.hasQuit else { return }
        focusJob?.cancel()
        bench.log.add(.askFocus(window.label))
        let app = window.benchApp
        if app.ignoresFocus > 0 { app.ignoresFocus -= 1; return }
        let windows = bench.windows.count { $0.benchApp === app && $0.isBound }
        func activate(_ window: BenchWindow?) {
            bench.clock.after(app.comesToFrontAfter) { [self] in
                if let window = window ?? app.focusedWindow ?? order.first(where: { $0.benchApp === app }) { bringToFront(window) }
            }
        }
        if !raise, bench.displays.count == 1, windows == 1 { return activate(nil) }
        let job = RunLoopJob(.cancellable)
        focusJob = job
        var isRaised = false
        app.send(job) { job in
            if job.isCancelled { return }
            isRaised = true
            activate(app.takesFailure() ? nil : window)
        }
        if !isRaised { bench.clock.after(100) { if !isRaised, !job.isCancelled { activate(nil) } } }
    }

    fileprivate func activate(pid: Int32) {
        if pid == myPid {
            bench.log.add(.askFocus("desktop"))
            bench.clock.after(desktopComesAfter) { [self] in
                let isNew = !isDesktop
                front = nil
                isDesktop = true
                bench.log.add(.focused("desktop"))
                if isNew, TrayMenuModel.shared.isEnabled { FocusOwner.shared.cameToFront(pid: myPid) }
                if isNew, bench.refreshesFollow { bench.refresh("after the desktop got the focus") }
            }
            return
        }
        guard let app = bench.apps.first(where: { $0.pid == pid }), let window = app.focusedWindow else { return }
        bench.log.add(.askFocus(window.label), "its app")
        bench.clock.after(app.comesToFrontAfter) { [self] in bringToFront(window) }
    }

    /// A panel or our settings open: no window that the engine knows has the keyboard.
    func openPanel() {
        front = nil
        isDesktop = false
        bench.log.add(.focused("a panel"))
    }

    /// As `MacApp.withdrawFocus`.
    fileprivate func withdrawFocus() { focusJob?.cancel() }

    fileprivate func bringToFront(_ window: BenchWindow) {
        guard !window.isClosed else { return }
        let window = window.isBackgroundTab ? order.first { $0.place === window.place && !$0.isBackgroundTab } ?? window : window
        order.removeAll { $0 === window }
        order.insert(window, at: 0)
        window.benchApp.focusedWindow = window
        let isNew = front !== window, isNewApp = front?.benchApp !== window.benchApp
        front = window
        isDesktop = false
        bench.log.add(.focused(window.label))
        if window.benchApp.getsAnimatesInFront, !window.benchApp.animates {
            window.benchApp.animates = true
            bench.log.add(.animates(window.benchApp.name ?? ""))
        }
        if isNewApp, TrayMenuModel.shared.isEnabled { FocusOwner.shared.cameToFront(pid: window.app.pid) }
        // macOS tells the engine about every app that comes to the front, also about one it asked for itself
        if isNew, bench.refreshesFollow { bench.refresh("after \(window.label) got the focus") }
    }

    fileprivate func add(_ window: BenchWindow) { order.append(window) }

    fileprivate func remove(_ window: BenchWindow, quits: Bool) {
        order.removeAll { $0 === window }
        let app = window.benchApp
        if app.focusedWindow === window { app.focusedWindow = order.first { $0.benchApp === app && !$0.isBackgroundTab } }
        guard front === window else { return }
        front = app.focusedWindow
        if quits, front == nil, let next = order.first(where: { !$0.isBackgroundTab }) { bringToFront(next) }
    }
}

/// `appForTests`: answers for the app in front. Only the bench's own sessions may ask. The engine's full refresh is
/// refused here, because its next step looks at the real apps of this Mac (`PassBench.parkRealRefreshes`).
private final class BenchFront: AbstractApp {
    let pid: Int32 = -1
    let name: String? = nil, rawAppBundleId: String? = nil, execPath: String? = nil, bundlePath: String? = nil
    private unowned let bench: PassBench

    init(_ bench: PassBench) { self.bench = bench }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        guard FocusTurn.isReading else {
            Issue.record("A real refresh got through. The bench must never let it reach the apps of this Mac.")
            throw CancellationError()
        }
        guard let app = bench.mac.front?.benchApp else { return report(nil) }
        bench.log.add(.readFocus(app.name ?? ""))
        let window = try await app.ask(cm) { app.takesFailure() ? nil : app.focusedWindow }
        return report(window)
    }

    @MainActor private func report(_ window: BenchWindow?) -> Window? {
        guard let window, !window.isClosed else { return nil }
        if !window.isBound { bench.register(window) } // As `MacApp.getFocusedWindow`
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

/// One run of `runLightSession`.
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
    var engine = BenchEngine()

    private(set) var displays: [BenchDisplay]
    private(set) var apps: [BenchApp] = []
    private(set) var windows: [BenchWindow] = []
    private(set) var sessions: [BenchSession] = []
    private(set) var hasQuit = false

    /// Schedules the refresh that follows every session and every move an app reports, as the engine does. It is a
    /// session with nothing to do. Off, a test sees one pass at a time.
    var refreshesFollow = false
    private var activeRefresh: BenchSession?
    /// Where the focus belongs after the user's last command or click: a workspace and, if it is known, a window. Nil
    /// after something else that may move the focus, such as a window that opens or closes.
    /// Where the user wants to be. Without a workspace it is the window, wherever a command that was under way has put it.
    private(set) var wish: (workspace: String?, window: BenchWindow?)? { didSet { wishes += 1 } }
    private var wishes = 0
    private var toRegister: [BenchWindow] = []
    private var toForget: [BenchWindow] = []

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
        workspaceMenuSwitchRequested = nil
        workspaceMenuHoldDesktop = { _ in true }
        workspaceMenuDesktopHasKeyboard = { [weak self] in self?.mac.isDesktop == true }
        resetClosedWindowsCache()
        unsafe testMonitorInfos = displays
        rearrangeMonitorsForTests()
        check(Workspace.get(byName: "1").focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces()
        try await Self.parkRealRefreshes()
        appForTests = frontApp
        nativeTabsServerForTests = server.forNativeTabs
        EngineTime.current = clock.engineTime
        FocusOwner.shared.refresh = { [weak self] in if self?.refreshesFollow == true { self?.refresh("to check the focus") } }
        FocusOwner.shared.activate = { [weak self] pid in self?.mac.activate(pid: pid) }
        FocusOwner.shared.withdraw = { [weak self] in self?.mac.withdrawFocus() }
    }

    // MARK: Keeping away from the real Mac

    private static var parked: CheckedContinuation<Void, Never>?

    private final class NeverAnswers: AbstractApp {
        let pid: Int32 = -2
        let name: String? = nil, rawAppBundleId: String? = nil, execPath: String? = nil, bundlePath: String? = nil
        @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
            await withCheckedContinuation { PassBench.parked = $0 }
            throw CancellationError()
        }
    }

    /// Every session of the engine schedules a full refresh after it, which looks at the running apps of this Mac and
    /// would lay out their windows. Each refresh first waits for the one before. So the first one stops for good at its
    /// first question, before it reaches any app, and all later ones wait behind it. If one ever gets past it,
    /// `BenchFront` refuses it at the same place and the test fails.
    private static func parkRealRefreshes() async throws {
        if parked != nil { return }
        let before = appForTests
        appForTests = NeverAnswers()
        scheduleCancellableCompleteRefreshSession(.globalObserver("bench"))
        for _ in 0 ..< 100_000 where parked == nil { await Task.yield() }
        // Cancels the first one too: should it ever wake up, it ends at its next step
        scheduleCancellableCompleteRefreshSession(.globalObserver("bench"))
        appForTests = before
        guard parked != nil else {
            TrayMenuModel.shared.isEnabled = false // A paused engine doesn't refresh
            throw BenchStuck(description: "The engine's refresh did not stop where the bench holds it")
        }
    }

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
        toRegister.removeAll { $0 === window }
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
    func session(_ what: String, _ event: RefreshSessionEvent = .hotkeyBinding, picksWorkspace: Bool = false, picksFocus: Bool = false,
                 _ body: @escaping @MainActor () async throws -> Void) -> BenchSession {
        activeRefresh?.cancel()
        activeRefresh = nil
        return start(what, event, picksWorkspace: picksWorkspace, picksFocus: picksFocus, after: nil) { [self] in
            try await body()
            return refreshesFollow
        }
    }

    /// `body` returns whether a refresh follows.
    private func start(_ what: String, _ event: RefreshSessionEvent, picksWorkspace: Bool = false, picksFocus: Bool = false, after previous: BenchSession?,
                       _ body: @escaping @MainActor () async throws -> Bool) -> BenchSession {
        let session = BenchSession(what)
        sessions.removeAll(where: \.isDone)
        sessions.append(session)
        session.task = Task { @MainActor [self] in
            defer { session.isDone = true; clock.activity += 1 }
            await previous?.task?.value
            if Task.isCancelled || hasQuit || (previous != nil || event.isRefresh) && !TrayMenuModel.shared.isEnabled { return }
            log.add(.session(what))
            do {
                let isFollowed = try await BenchSession.$current.withValue(session.name) {
                    if event.isRefresh {
                        try await FocusTurn.$current.withValue(nil) { try await runRefresh(event, body) } // As in `scheduleCancellableCompleteRefreshSession`
                        return false
                    }
                    return try await runLightSession(event, .forceRun, picksWorkspace: picksWorkspace, picksFocus: picksFocus, body: body)
                }
                if !hasQuit { log.add(.ended(what)) } // After quitting they end in any order
                if isFollowed { refresh("after \(what)") }
            } catch {
                session.error = error
                if !hasQuit { log.add(.ended(what), "\(error)") }
            }
        }
        return session
    }

    /// The steps of `runHeavyCompleteRefreshSession`, which itself would look at the real apps of the Mac.
    private func runRefresh(_ event: RefreshSessionEvent, _ body: @escaping @MainActor () async throws -> Bool) async throws {
        try await $refreshSessionEvent.withValue(event) {
            let read = FocusOwner.shared.nextRead()
            let front = try await FocusTurn.$isReading.withValue(true) { try await getNativeFocusedWindow(.cancellable) }
            await FocusOwner.shared.reported(front, read: read)
            try checkCancellation(.cancellable)
            try await FocusTurn.$cause.withValue(read) {
                await refreshModel_nonCancellable()
                _ = try await body()
                try checkCancellation(.cancellable)
                FocusOwner.shared.askIfUnasked()
                try await layoutWorkspaces()
            }
        }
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
        let before = wish
        wish = words.count == 2 && words[0] == "workspace" && Int(words[1]) != nil ? (String(words[1]), nil) : nil
        let number = wishes
        let command = parseCommand(raw).cmdOrDie
        FocusOwner.shared.usedShortcut()
        return session(raw, picksWorkspace: command.picksWorkspace, picksFocus: command.picksFocus) { [self] in
            log.add(.runs(raw))
            _ = await command.run(.defaultEnv, .emptyStdin)
            // The others depend on where the focus was. Their result counts unless the user has asked for more since.
            if number == wishes, wish == nil {
                // One that left the focus alone while the app chosen before it hasn't said which window it has
                let requests = FocusOwner.shared.requests
                wish = requests.newest?.app != nil && !requests.isUnasked ? before : (globalFocus.workspace.name, globalFocus.windowOrNil as? BenchWindow)
                wishes = number
            }
        }
    }

    /// The engine's full refresh, without the question to macOS which apps run: windows that opened and closed, displays
    /// and one layout pass. A newer refresh or session cancels it.
    @discardableResult
    func refresh(_ why: String = "refresh") -> BenchSession {
        activeRefresh?.cancel()
        let previous = activeRefresh
        let session = start(why.hasPrefix("refresh") ? why : "refresh \(why)", .globalObserver("bench"), after: previous) { [self] in
            for window in toForget { forget(window) }
            for window in toRegister { register(window) }
            for window in windows where window.isMinimized && window.isBound && window.parent !== macosMinimizedWindowsContainer { // As `normalizeLayoutReason`
                window.layoutReason = .macos(prevParentKind: .tilingContainer)
                window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            }
            for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) { window.lifeStatus = .alive }
            gcMonitors()
            return false
        }
        activeRefresh = session
        return session
    }

    /// As `MacWindow.garbageCollect`.
    private func forget(_ window: BenchWindow) {
        toForget.removeAll { $0 === window }
        guard window.isBound else { return }
        let workspace = window.nodeWorkspace
        window.unbindFromParent()
        guard let workspace else { return }
        if workspace == globalFocus.workspace { _ = setFocus(to: globalFocus) }
        FocusOwner.shared.closed(window, on: workspace)
    }

    func pause() -> BenchSession { wish = nil; return session("pause") { TrayMenuModel.shared.isEnabled = false } }

    func resume() -> BenchSession {
        wish = nil
        return session("resume") {
            guard !TrayMenuModel.shared.isEnabled else { return }
            TrayMenuModel.shared.isEnabled = true
            FocusOwner.shared.resumed()
            self.wish = nil // Also what the user has chosen since the key
            for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) where window.isFloating {
                window.lastFloatingSize = (try? await window.getAxSize(.nonCancellable)) ?? window.lastFloatingSize
            }
        }
    }

    /// Quits: windows in a corner go back to where they were, each app has `limit` milliseconds, and then the engine is
    /// gone. As `WindowPlaces.quitFrames` in the app and `workspaceMenuRestoreFramesForQuit`.
    func quit(limit: Int = 1000) {
        hasQuit = true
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
        let decision = FocusOwner.shared.requests.newest?.number
        if TrayMenuModel.shared.isEnabled { FocusOwner.shared.clicked(window.isBound ? window : nil) }
        // Not on a window that is just being hidden: that was meant for what is there now
        if !TrayMenuModel.shared.isEnabled || window.nodeWorkspace?.isVisible != false || decision != FocusOwner.shared.requests.newest?.number { wish = (nil, window) }
        // The engine doesn't know the window yet. It could be the menu bar, and that click doesn't undo a key that still waits
        if !window.isBound, sessions.contains(where: { !$0.isDone }) { wish = nil }
        mac.bringToFront(window)
    }

    /// Cmd-Tab or the Dock: the app comes to the front without a click on a window of it.
    /// Nothing happens, and nobody is told, if it is there already: also if another app is on its way.
    func chooseApp(of window: BenchWindow) {
        guard !window.isClosed, mac.front?.benchApp !== window.benchApp else { return }
        log.add(.chosen(window.label))
        wish = (nil, window)
        // The same app was asked for a moment ago, perhaps for another window, and macOS says nothing that tells the two apart
        let requests = FocusOwner.shared.requests
        if let newest = requests.newest, newest.state == .sent, newest.target?.pid == window.app.pid { wish = nil }
        if requests.onTheWay.contains(where: { $0.pid == window.app.pid }) { wish = nil }
        if !toForget.isEmpty { wish = nil } // The engine hears of the closed window only later: as after Cmd-W, see `close`
        FocusOwner.shared.pressed(isCommand: true)
        mac.bringToFront(window)
    }

    /// The app comes to the front without the user: a link that was clicked a while ago, or a program that wants to.
    func comesByItself(_ window: BenchWindow) {
        guard !window.isClosed, window.isBound, mac.front?.benchApp !== window.benchApp else { return }
        // An app that was asked for comes once. Twice looks as if the user had chosen it
        if FocusOwner.shared.requests.onTheWay.contains(where: { $0.pid == window.app.pid }) { return }
        log.add(.chosen(window.label), "by itself")
        // Right after a command that is no reason to leave the workspace. Later it is
        if let asked = FocusOwner.shared.requests.askedAt, EngineTime.current.now() < asked + .milliseconds(900), window.nodeWorkspace != globalFocus.workspace {} else { wish = nil }
        mac.bringToFront(window)
    }

    /// A window opens in front. The engine hears of it with the next refresh.
    @discardableResult
    func open(_ label: String, app name: String? = nil, dialog: Bool = false) -> BenchWindow {
        let window = make(label, app(name ?? label), nil)
        window.isDialog = dialog
        log.add(.opened(label))
        toRegister.append(window)
        wish = nil
        mac.bringToFront(window)
        return window
    }

    /// `quits`: with its last window the app goes too, and macOS brings the next one to the front.
    func close(_ window: BenchWindow, quits: Bool = false) {
        guard !window.isClosed else { return }
        log.add(.closed(window.label))
        window.isClosed = true
        // The user stays there, whatever macOS brings to the front
        wish = wish.flatMap { wish in (wish.workspace ?? wish.window?.nodeWorkspace?.name).map { ($0, nil) } }
        // Cmd-Tab a moment ago looks the same to the engine as Cmd-W, after which macOS picked that app
        if FocusOwner.shared.requests.newest?.app != nil { wish = nil }
        mac.remove(window, quits: quits)
        toRegister.removeAll { $0 === window }
        toForget.append(window)
        if refreshesFollow { refresh("after closing") }
    }

    /// Cmd-M. macOS brings the next window to the front, whatever workspace it is on.
    func minimize(_ window: BenchWindow) {
        log.add(.closed(window.label), "minimized")
        window.isMinimized = true
        mac.remove(window, quits: true)
        if refreshesFollow { refresh("after minimizing") }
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
        if known == nil { toRegister.append(new) }
        if mac.front === old { mac.bringToFront(new) }
        if refreshesFollow { refresh("after a tab change") }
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
            guard let old = removed.first(where: { $0.rect.cgRect.contains(CGPoint(x: frame.minX, y: frame.minY)) }) else { continue }
            let area = new[0].visibleRect
            window.movesItself(to: Point(x: min(area.minX + frame.minX - old.rect.minX, area.maxX - 1), y: min(max(area.minY, area.minY + frame.minY - old.rect.minY), area.maxY - 1)))
        }
        if refreshesFollow { refresh("after a display change") }
    }

    /// An app reports that its window moved. Every report starts a refresh today.
    fileprivate func noteMove(_ window: BenchWindow) {
        if refreshesFollow, !hasQuit { refresh("after \(window.label) moved") }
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
    /// Sessions started one another without end while no time passed. The bench broke the circle.
    private(set) var isRestless = false
    private var turns = 0, turnsAt = 0

    /// Lets every task run until all of them wait for something. No time passes.
    func quiet() async {
        var calm = 0, last = clock.activity
        while calm < Self.calm {
            await Task.yield()
            if clock.now != turnsAt { turns = 0; turnsAt = clock.now }
            turns += 1
            if turns > 50_000, refreshesFollow { isRestless = true; refreshesFollow = false }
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
            + apps.filter { $0.openRequests > 0 }.map { "\($0.openRequests) requests to \($0.name ?? "")" }
            + (FocusOwner.shared.requests.newest.map { [.waiting, .sent].contains($0.state) && TrayMenuModel.shared.isEnabled } == true && refreshesFollow ? ["focus request"] : [])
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

    /// One layout pass with nothing else to do. Also while paused, as when pausing.
    func onePass() async throws {
        if TrayMenuModel.shared.isEnabled { refresh() } else { session("pass while paused", .menuBarButton) {} }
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
        clock.forgetAll()
        TrayMenuModel.shared.isEnabled = true
        appForTests = nil
        nativeTabsServerForTests = nil
        workspaceMenuHoldDesktop = nil
        workspaceMenuDesktopHasKeyboard = nil
        EngineTime.current = .real
        FocusOwner.shared.reset()
        CornerArrivals.shared.forgetAll()
        NativeTabs.shared.reset()
        // Whole trees: unbinding a window looks up the names in its call stack, which takes milliseconds
        for node in Workspace.all.flatMap(\.children) { node.unbindFromParent() }
        #expect(MacApp.allAppsMap.isEmpty && MacWindow.allWindowsMap.isEmpty, "The bench reached the real Mac")
    }
}

extension RefreshSessionEvent {
    fileprivate var isRefresh: Bool { if case .globalObserver = self { true } else { false } }
}

func benchText(_ topLeft: Point?, _ size: CGSize? = nil) -> String {
    func text(_ value: CGFloat) -> String {
        let tenths = (value * 10).rounded() / 10
        return tenths == tenths.rounded() ? String(Int(tenths)) : String(Double(tenths))
    }
    return [topLeft.map { "\(text($0.x)),\(text($0.y))" }, size.map { "\(text($0.width))x\(text($0.height))" }].compactMap(\.self).joined(separator: " ")
}
