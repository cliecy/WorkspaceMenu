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
// clock (`EngineTime`).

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
        /// The command itself starts, after the engine has asked what is in front.
        static func runs(_ command: String) -> Mark { .init(what: "runs", who: command) }
    }

    /// WM_BENCH_LIVE=1 prints everything at once and with the session behind it, for a run that ends in a crash.
    static let isLive = ProcessInfo.processInfo.environment["WM_BENCH_LIVE"] == "1"

    fileprivate let clock: BenchClock
    private(set) var events: [Event] = []

    fileprivate init(_ clock: BenchClock) {
        self.clock = clock
        clock.lastEvents = { [weak self] in self?.events.suffix(80).map(\.description).joined(separator: "\n") ?? "" }
    }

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
    fileprivate(set) var activity = 0 { didSet { countActivity() } }
    private var timers: [(at: Int, order: Int, isLimit: Bool, action: @MainActor () -> Void)] = []
    private var order = 0

    // MARK: The hard end

    /// What runs, for example a seed. It is named if it never ends.
    static let running = Running()
    final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var value = ""
        var name: String {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }
    /// So many things at one moment, or in one run, only happen if something goes round in circles. A test like that once
    /// took all the memory of the Mac, so it ends the process at once.
    private static let mostAtOnce = 100_000, most = 3_000_000
    private var countedAt = 0, count = 0
    fileprivate var lastEvents: () -> String = { "" }

    /// The last resort, on a thread of its own: a loop that never comes to the clock or the log can only be seen by its memory.
    private static let watch: Void = {
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 0.2)
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                let result = unsafe withUnsafeMutablePointer(to: &info) { pointer in
                    unsafe pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { unsafe task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
                }
                guard result == KERN_SUCCESS, info.phys_footprint > 4_000_000_000 else { continue }
                FileHandle.standardError.write(Data("RUNAWAY \(running.name): more than 4 GB of memory\n".utf8))
                abort()
            }
        }
    }()
    init() { Self.watch }

    private func countActivity() {
        if now != countedAt { (countedAt, count) = (now, 0) }
        count += 1
        if count <= Self.mostAtOnce, activity <= Self.most { return }
        let what = Self.running.name
        FileHandle.standardError.write(Data("RUNAWAY \(what): \(count) things at \(now) ms, \(activity) in all. The last:\n\(lastEvents())\n".utf8))
        fatalError("The bench never came to rest. \(what)")
    }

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
                        if Task.isCancelled { self.activity += 1; sleeper.wake(); return }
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
    fileprivate func forgetLimits() { timers.removeAll(where: \.isLimit) }
}

// MARK: - Displays

/// A display whose Dock and menu bar take space.
struct BenchDisplay: MonitorInfo {
    enum Dock { case none, left, right, bottom }

    let monitorAppKitNsScreenScreensId: Int
    let name: String
    /// What macOS tells it apart by. Without one the engine goes by the name.
    var uuid: String?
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
final class BenchApp: AbstractApp, @unchecked Sendable {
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
    /// How long an answer takes to reach the engine. What it says can be over by then.
    @MainActor var answersTravel = 0
    /// This many requests from now on fail: frames are not taken and reads return nothing.
    @MainActor var failures = 0
    /// macOS refuses every request to it. The engine notes that where it wanted to know something.
    @MainActor var isRefused = false
    /// How often the engine has asked it for anything.
    @MainActor fileprivate(set) var timesAsked = 0
    /// How long each single call of a frame write takes: reading, the size, the position. The window list shows what is
    /// in between, for example a window at its new place with its old size.
    @MainActor var callTakes = 0
    /// For so long after a window has come to another display, its size is cut at the edge of the old one.
    @MainActor var cutsFor = 0
    /// Asked for a frame, it repeats the size it was asked for, whatever became of it.
    @MainActor var claimsItsSize = false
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

    /// With Cmd-H.
    @MainActor fileprivate(set) var isHidden = false
    @MainActor var isAccessory = false
    /// Its windows are gone from the screen already. macOS says so (`isHidden`) a moment later.
    @MainActor fileprivate(set) var isHiding = false
    @MainActor fileprivate(set) var hasQuit = false
    @MainActor private(set) var launchedAt = 0

    /// The window with the keyboard while this app is in front.
    @MainActor fileprivate(set) var focusedWindow: BenchWindow?
    @MainActor var writer: AppWriter {
        if let writerNow { return writerNow }
        let writer = makeWriter()
        writerNow = writer
        return writer
    }
    /// Each run of the engine has its own.
    @MainActor private var writerNow: AppWriter?
    @MainActor private func makeWriter() -> AppWriter { AppWriter(app: BenchAx(app: self), thread: BenchThread(app: self), isAssisted: { false }) { [pid, bench, run = bench.run] news in
        MainActor.assumeIsolated {
            if bench.hasQuit || bench.run != run { return }
            if self.isBusyFor == 0 { SwitchDriver.hear(news, from: pid) } else { bench.clock.after(self.isBusyFor) { if bench.run == run { SwitchDriver.hear(news, from: pid) } } }
        }
    } }
    /// The calls of one job happen at one moment of the bench's clock. With `callTakes`, what they do shows up later.
    @MainActor private var busyUntil = 0
    @MainActor fileprivate var isBusyFor: Int { max(0, busyUntil - bench.clock.now) }
    @MainActor fileprivate var calls = 0
    @MainActor fileprivate func handle(_ call: String) {
        beforeCall?(call, calls)
        calls += 1
        busyUntil = max(busyUntil, bench.clock.now) + callTakes
    }

    fileprivate struct Request { let job: RunLoopJob; let body: @MainActor (RunLoopJob) -> Void; let forgotten: (@MainActor () -> Void)? }
    @MainActor private var requests: [Request] = []
    @MainActor private var isBusy = false

    @MainActor fileprivate init(_ name: String, pid: Int32, _ bench: PassBench) {
        self.name = name
        self.pid = pid
        rawAppBundleId = "bench.\(name)"
        self.bench = bench
        launchedAt = bench.clock.now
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
        timesAsked += 1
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

    /// What a question gets when it is its turn.
    @MainActor fileprivate func reply<T>(orElse silence: T, _ answer: () -> T) -> T {
        if !isRefused { return answer() }
        RefusedApps.shared.refused(pid)
        return silence
    }

    /// Asks the app something. The answer arrives when it gets to it. A cancelled question still waits for its turn,
    /// as in `Thread.runInLoop`.
    @MainActor fileprivate func ask<T: Sendable>(_ cm: CancellationMode, orElse silence: T, _ answer: @escaping @MainActor () -> T) async throws -> T {
        try checkCancellation(cm)
        let job = RunLoopJob(cm)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                send(job, forgotten: { continuation.resume(throwing: CancellationError()) }) { [self] job in
                    if job.isCancelled { continuation.resume(throwing: CancellationError()) } else { continuation.resume(returning: reply(orElse: silence, answer)) }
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
        writerNow = nil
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
            RefusedApps.shared.answered(pid)
            let windows = windowsNow
            guard case .has(let has, let missing, let unread) = windows else { return windows }
            for window in bench.windows where missing.contains(window.windowId) && window.isLeftOut > 0 { window.isLeftOut -= 1 }
            for window in bench.windows where has[window.windowId] != nil { window.hasNoElement = false }
            return .has(has, missing: missing.intersection(known), unread: unread)
        }
    }

    /// What it would say at once. A background tab that the engine knows still answers, although the app doesn't list it.
    @MainActor fileprivate var windowsNow: AppWindows {
        if hasQuit { return .quit }
        let mine = bench.windows.filter { $0.benchApp === self }
        let listed = mine.filter { !$0.isClosed && !$0.isLocked && $0.isLeftOut == 0 && ($0.isBound || !$0.isBackgroundTab) }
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
                send(job, forgotten: { end(.failure(CancellationError())) }) { [self] job in
                    if job.isCancelled { return end(.failure(CancellationError())) }
                    let said = reply(orElse: silence, answer)
                    if answersTravel == 0 { end(.success(said)) } else { bench.clock.after(answersTravel) { end(.success(said)) } }
                }
                if !isOver {
                    bench.clock.after(1000, isLimit: true) {
                        if isOver || job.isCancelled { return }
                        RefusedApps.shared.silent(self.pid)
                        job.cancel()
                        end(.success(silence))
                    }
                }
            }
        } onCancel: {
            job.cancel()
        }
    }
}

// MARK: - Windows

/// Which tabs of a window move when one of them is asked to. Nobody has measured what macOS does.
enum BenchTabs: CaseIterable {
    case together
    /// Only the one that is asked, also if it isn't shown any more.
    case apart
    /// The one that is shown, whichever is asked.
    case shown
}

/// Where a window really is, over time.
@MainActor
final class BenchPlace {
    private struct Move { let at: Int; let from: Rect; let to: Rect; let slide: Int }
    private var moves: [Move]

    fileprivate init(_ frame: Rect) { moves = [Move(at: .min / 2, from: frame, to: frame, slide: 0)] }
    fileprivate init(_ other: BenchPlace) { moves = other.moves }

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
    /// The tabs of one window have the same.
    @MainActor fileprivate(set) var tabGroup = BenchTabGroup()
    /// It takes no smaller size.
    @MainActor var smallest = CGSize.zero
    /// Its width is a multiple of this, as in a terminal, which only takes whole characters.
    @MainActor var snapsTo: CGFloat = 1
    @MainActor var refusesSizes = false
    /// It still counts as being there.
    @MainActor fileprivate var oldDisplay: (rect: CGRect, until: Int)?
    @MainActor fileprivate var claimedSize: CGSize?
    /// It says yes and stays where it is.
    @MainActor var refusesPositions = false
    @MainActor fileprivate(set) var isClosed = false
    /// Its app has only taken it off the screen. The window server still knows it, and it can come back: `PassBench.reopen`.
    @MainActor fileprivate(set) var isOrderedOut = false
    /// Our invisible window had the keyboard when it opened.
    @MainActor fileprivate var cameOverDesktop = false
    /// The screen is locked, and its app doesn't say that it has it: `PassBench.lock`.
    @MainActor fileprivate(set) var isLocked = false
    /// Its app took the frame that quitting sent.
    @MainActor fileprivate(set) var isRestored = false
    /// Another tab of its group shows.
    @MainActor fileprivate(set) var isBackgroundTab = false
    /// What its app calls it.
    @MainActor var kind = AxUiElementWindowType.window
    /// The window server's. 0 is an ordinary window.
    @MainActor var layer = 0
    /// Until then its app has it, but it isn't on screen.
    @MainActor fileprivate(set) var showsAt = 0
    override var isNewSince: ContinuousClock.Instant? {
        didSet { MainActor.assumeIsolated { if oldValue != nil, isNewSince == nil, nodeWorkspace != nil { bench.log.add(.joined(label)) } } }
    }
    /// The engine puts it on no workspace, like a video in a window of its own or a launcher.
    @MainActor var isPopup: Bool { kind == .popup || layer > 3 && layer != 8 && layer != 101 }
    /// Its app leaves it out of this many answers although it is there.
    @MainActor var isLeftOut = 0
    /// Its app lists it but says nothing about it, or the mouse button is down.
    @MainActor var isUnread = false
    /// It is on another Space, or its app has taken it off the screen.
    @MainActor var isElsewhere = false
    /// It stays although its close button is pressed.
    @MainActor var refusesToClose = false
    /// Its app only takes it off the screen when `close` closes it: `PassBench.close`.
    @MainActor var isKept = false
    /// The engine has pressed its close button and can't ask it for anything before it finds it in the list of its app again.
    @MainActor fileprivate var hasNoElement = false
    @MainActor var nativeState = MacosWindowNativeState.normal
    /// Where macOS keeps it when it is on no desktop.
    enum Away { case nativeFullscreen, minimized, hiddenApp }
    @MainActor var title: String
    /// The last position and size the engine asked for, since `PassBench.forgetAsked()`.
    @MainActor fileprivate(set) var asked: (topLeft: Point?, size: CGSize?) = (nil, nil)

    /// It isn't in the engine's tree before `PassBench.detect`.
    @MainActor fileprivate init(_ id: UInt64, _ label: String, _ app: BenchApp, frame: Rect) {
        self.label = label
        title = label
        bench = app.bench
        benchApp = app
        place = BenchPlace(frame)
        super.init(id: OpaqueWindowId(id), app, lastFloatingSize: frame.size, parent: NilTreeNode.instance, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    /// The same window of the Mac as the next run of the engine finds it: `PassBench.start`.
    @MainActor fileprivate convenience init(foundAgain old: BenchWindow) {
        self.init(old.windowId.rawId, old.label, old.benchApp, frame: old.place.end)
        (place, tabGroup, title, smallest) = (old.place, old.tabGroup, old.title, old.smallest)
        (refusesSizes, refusesPositions) = (old.refusesSizes, old.refusesPositions)
        (isBackgroundTab, kind, layer, nativeState) = (old.isBackgroundTab, old.kind, old.layer, old.nativeState)
        (isClosed, isOrderedOut) = (old.isClosed, old.isOrderedOut)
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

    /// Somebody else puts it there, while the engine doesn't run.
    @MainActor func isPut(at frame: Rect) {
        bench.log.add(.movedItself(label), benchText(frame.topLeftCorner))
        _ = place.move(to: frame, at: bench.clock.now, slide: 0)
    }

    /// Its app makes it this big and keeps it so.
    @MainActor func resizesItself(to size: CGSize) {
        bench.log.add(.movedItself(label), benchText(nil, size))
        _ = place.move(to: Rect(topLeftX: place.end.minX, topLeftY: place.end.minY, width: size.width, height: size.height), at: bench.clock.now, slide: 0)
        refusesSizes = true
        bench.reportMove(self)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        if !isLeftMouseButtonDown, let frame = SwitchDriver.shared.frame(of: self) { return frame } // As `MacWindow`
        return try await askAxRect(cm)
    }

    @MainActor override func askAxRect(_ cm: CancellationMode) async throws -> Rect? {
        bench.log.add(.read(label))
        return try await benchApp.ask(cm, orElse: nil) { [self] in
            if benchApp.takesFailure() { bench.log.add(.failed(label)); return nil }
            bench.log.add(.answered(label))
            return isClosed ? nil : place.end
        }
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { try await getAxRect(cm)?.size }
    /// How long its app takes to say the title. Rules can ask for it.
    @MainActor var titleTakes = 0
    override func getTitle(_ cm: CancellationMode) async throws -> String { await titleInTime() }
    @MainActor private func titleInTime() async -> String {
        if titleTakes > 0 { await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(titleTakes)) }
        return title
    }
    /// Its app says nothing about that.
    @MainActor var hidesNativeState = false
    /// As `MacApp.getMacosWindowNativeState`: an app that doesn't name the window doesn't say this either.
    @MainActor override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        benchApp.timesAsked += 1
        return benchApp.reply(orElse: nil) { hidesNativeState || isClosed || isLocked || isLeftOut > 0 || hasNoElement ? nil : nativeState }
    }

    /// As `MacApp.getAxUiElementWindowType`.
    @MainActor override func getWindowType(_ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType>? {
        try await benchApp.askForASecond(orElse: .timeout) { [self] in
            isClosed || isLocked ? nil : .succ(place.end.size.isTooSmallToUse ? .popup : kind)
        }
    }

    /// As `MacWindow.closeAxWindow`.
    override func closeAxWindow() {
        MainActor.assumeIsolated {
            RefreshOwner.shared.closing(self)
            benchApp.send(RunLoopJob(.cancellable)) { [self] _ in
                hasNoElement = true
                if !refusesToClose { bench.close(self, keeps: isKept) }
            }
        }
    }

    @MainActor override func nativeFocus(raise: Bool) { bench.mac.askFocus(self, raise: raise) }
    @MainActor override func hasEnded() async -> Bool {
        (try? await benchApp.ask(.cancellable, orElse: false) { self.isClosed || self.isLocked || self.nativeState == .nativeMinimized || self.benchApp.isHidden }) ?? false
    }
}

final class BenchTabGroup {}

/// The single Accessibility calls, as `AppWriter` makes them.
struct BenchAx: WriterApp {
    /// How long AppKit slides a window.
    static let slide = 230
    /// macOS puts windows on whole points and says nothing about less.
    private static let noChange: CGFloat = 0.01

    let app: BenchApp

    @MainActor private var bench: PassBench { app.bench }

    @MainActor private func whenDone(_ action: @escaping @MainActor () -> Void) {
        let delay = app.isBusyFor
        if delay == 0 { action() } else { bench.clock.after(delay, action) }
    }

    @MainActor private func log(_ mark: BenchLog.Mark, _ detail: String = "") { whenDone { [bench] in bench.log.add(mark, detail) } }

    private func ask<T: Sendable>(_ call: String, _ id: UInt32? = nil, _ body: @MainActor (BenchWindow?) -> AppReply<T>) -> AppReply<T> {
        MainActor.assumeIsolated {
            let window = id.flatMap { id in bench.windows.first { $0.number == id } }
            if app.isRefused { return .refused }
            if id != nil, window?.isClosed != false || window?.hasNoElement == true { return .gone }
            app.handle(call)
            return body(window)
        }
    }

    func readFlag(limit: Duration) -> AppReply<Bool> { ask("animates?") { _ in .answer(app.animates) } }
    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> { ask(value ? "on" : "off") { _ in app.animates = value; return .answer(()) } }
    func readFrame(_ id: UInt32, limit: Duration) -> AppReply<CGRect> { ask("frame?", id) { .answer(CGRect(origin: $0!.place.end.cgRect.origin, size: app.claimsItsSize ? $0!.claimedSize ?? $0!.place.end.size : $0!.place.end.size)) } }

    @MainActor private func display(of frame: CGRect) -> CGRect? {
        func shared(_ display: CGRect) -> CGFloat { let part = display.intersection(frame); return part.isNull ? 0 : part.width * part.height }
        return bench.displays.map(\.rect.cgRect).max { shared($0) < shared($1) }
    }
    func raise(_ id: UInt32, limit: Duration) -> AppReply<Void> { .answer(()) } // `BenchMac.askFocus` plays that

    /// The one that moves when this one is asked to.
    @MainActor private func moving(_ window: BenchWindow) -> BenchWindow { bench.tabs == .shown ? bench.shownTab(of: window) : window }

    func setSize(_ id: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> {
        ask("size", id) { window in
            let window = moving(window!)
            if app.takesFailure() { log(.failed(window.label)); return .refused }
            let old = window.place.end
            window.claimedSize = size
            var took = window.refusesSizes ? old.size : CGSize(width: max(size.width, window.smallest.width), height: max(size.height, window.smallest.height))
            if window.snapsTo > 1, !window.refusesSizes { took.width = (took.width / window.snapsTo).rounded(.down) * window.snapsTo }
            if let last = window.oldDisplay, bench.clock.now + app.isBusyFor < last.until {
                if old.minX < last.rect.maxX { took.width = min(took.width, last.rect.maxX - old.minX) }
                if old.minY < last.rect.maxY { took.height = min(took.height, last.rect.maxY - old.minY) }
            }
            if abs(took.width - size.width) > 0.5 || abs(took.height - size.height) > 0.5 { log(.refused(window.label), "took \(benchText(nil, took))") }
            guard abs(took.width - old.width) > Self.noChange || abs(took.height - old.height) > Self.noChange else { return .answer(()) }
            _ = window.place.move(to: Rect(topLeftX: old.minX, topLeftY: old.minY, width: took.width, height: took.height), at: bench.clock.now + app.isBusyFor, slide: 0)
            log(.sized(window.label), benchText(nil, took))
            whenDone { [bench] in bench.reportMove(window) }
            return .answer(())
        }
    }

    func setTopLeft(_ id: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        ask("position", id) { window in
            let window = moving(window!)
            if app.takesFailure() { log(.failed(window.label)); return .refused }
            if bench.hasQuit { window.isRestored = true }
            if window.refusesPositions { log(.moved(window.label), "not really"); return .answer(()) }
            let old = window.place.end
            let distance = max(abs(old.minX - topLeft.x), abs(old.minY - topLeft.y))
            let isSlide = app.animates && distance >= 5
            if distance > Self.noChange {
                let from = display(of: old.cgRect)
                if app.cutsFor > 0, let from, from != display(of: CGRect(origin: topLeft.asCGPoint, size: old.size)) { window.oldDisplay = (from, bench.clock.now + app.isBusyFor + app.cutsFor) }
                let end = window.place.move(to: Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: old.width, height: old.height),
                                            at: bench.clock.now + app.isBusyFor, slide: isSlide ? Self.slide : 0)
                if isSlide {
                    log(.slides(window.label))
                    bench.clock.after(end - bench.clock.now) { [bench] in bench.log.add(.landed(window.label)); bench.reportMove(window) }
                } else {
                    whenDone { [bench] in bench.reportMove(window) }
                }
            }
            log(.moved(window.label))
            return .answer(())
        }
    }
}

/// An app's thread is its queue of requests. Everything on the bench runs on the main thread.
struct BenchThread: WriterThread {
    let app: BenchApp
    func run(_ body: @escaping @Sendable () -> Void) {
        MainActor.assumeIsolated { app.send(RunLoopJob(.nonCancellable)) { _ in app.calls = 0; body() } }
    }
    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) {
        MainActor.assumeIsolated { app.bench.clock.after(Int(delay / .milliseconds(1)), isLimit: true) { run(body) } }
    }
    var now: ContinuousClock.Instant { MainActor.assumeIsolated { EngineTime.current.now() } }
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
    /// macOS loses this many requests for our own app.
    var ignoresDesktop = 0
    /// macOS lets no app bring itself or another to the front, because the user has done nothing in it: after a command from the
    /// command line, for example.
    var refusesActivation = false
    private var focusJob: RunLoopJob?
    /// The app that macOS names as the one in front, also without a window. It stays in front when its last one closes.
    fileprivate private(set) var frontPid: Int32?

    fileprivate init(_ bench: PassBench) { self.bench = bench }

    /// As `MacApp.nativeFocus`: on one display, an app with one window comes to the front without being asked anything.
    /// Otherwise the app raises the window first. If it doesn't within 100 ms, the app comes with the window it has, and a raise
    /// after that doesn't bring the app to the front once more.
    fileprivate func askFocus(_ window: BenchWindow, raise: Bool) {
        guard !bench.hasQuit else { return }
        focusJob?.cancel()
        bench.log.add(.askFocus(window.label))
        let app = window.benchApp
        if app.ignoresFocus > 0 { app.ignoresFocus -= 1; return }
        if refusesActivation { // Raised, but behind the app in front
            app.focusedWindow = window
            return FocusOwner.shared.activated(app.pid)
        }
        let windows = bench.windows.count { $0.benchApp === app && $0.isBound }
        func activate(_ window: BenchWindow?) {
            FocusOwner.shared.activated(app.pid)
            bench.clock.after(app.comesToFrontAfter) { [self] in
                if let window = window ?? app.focusedWindow ?? order.first(where: { $0.benchApp === app }) { bringToFront(window) }
            }
        }
        if !raise, bench.displays.count == 1, windows == 1 { return activate(nil) }
        let job = RunLoopJob(.cancellable)
        focusJob = job
        var isAsked = false
        app.send(job) { [self] job in
            if job.isCancelled { return }
            let hasFailed = app.isRefused || app.takesFailure()
            if isAsked { // Only the window comes, and only inside its app
                if hasFailed || window.isClosed || window.isBackgroundTab { return }
                if frontPid == app.pid { bringToFront(window) } else { app.focusedWindow = window }
                return
            }
            isAsked = true
            activate(hasFailed ? nil : window)
        }
        if !isAsked { bench.clock.after(100) { if !isAsked, !job.isCancelled { isAsked = true; activate(nil) } } }
    }

    /// As `FocusOwner.realInsist`: macOS doesn't refuse this. An app that is only slow comes for both requests, if another one has
    /// come between them.
    fileprivate func insist(pid: Int32) {
        guard refusesActivation else {
            guard let app = bench.apps.first(where: { $0.pid == pid }) else { return }
            return bench.clock.after(app.comesToFrontAfter) { [self] in
                if frontPid != pid, let window = app.focusedWindow { bringToFront(window) }
            }
        }
        refusesActivation = false
        defer { refusesActivation = true }
        if pid != myPid, let app = bench.apps.first(where: { $0.pid == pid }), let window = app.focusedWindow {
            bench.log.add(.askFocus(window.label), "insists")
            return bench.clock.after(app.comesToFrontAfter) { [self] in bringToFront(window) }
        }
        activate(pid: pid)
    }

    fileprivate func activate(pid: Int32) {
        FocusOwner.shared.activated(pid)
        if refusesActivation { return }
        guard let app = bench.apps.first(where: { $0.pid == pid }), let window = app.focusedWindow else { return }
        bench.log.add(.askFocus(window.label), "its app")
        bench.clock.after(app.comesToFrontAfter) { [self] in bringToFront(window) }
    }

    /// As `OwnFront.come`: macOS doesn't refuse this either.
    fileprivate func activateDesktop() {
        bench.log.add(.askFocus("desktop"))
        if ignoresDesktop > 0 { ignoresDesktop -= 1; return }
        bench.clock.after(desktopComesAfter) { [self] in
            let isNew = !isDesktop
            front = nil
            isDesktop = true
            frontPid = myPid
            bench.log.add(.focused("desktop"))
            if isNew, TrayMenuModel.shared.isEnabled { FocusOwner.shared.cameToFront(pid: myPid) }
            if isNew {
                RefreshOwner.shared.request(.look, .globalObserver("didActivateApplication"))
                RefreshOwner.shared.request(.again(myPid), .globalObserver("didActivateApplication"))
            }
        }
    }

    /// A panel or our settings open: no window that the engine knows has the keyboard.
    func openPanel() {
        front = nil
        isDesktop = false
        frontPid = 1
        bench.log.add(.focused("a panel"))
    }

    /// Our settings open while the empty desktop has the keyboard. Our app is in front already.
    func openSettings() {
        front = nil
        isDesktop = false
        frontPid = myPid
        bench.log.add(.focused("our settings"))
    }

    /// Our settings close, and AppKit gives the keyboard to our invisible window. Our app was in front all the time.
    func closeSettings() {
        front = nil
        isDesktop = true
        frontPid = myPid
        bench.log.add(.focused("desktop"), "after our settings")
    }

    /// As `MacApp.withdrawFocus`.
    fileprivate func withdrawFocus() { focusJob?.cancel() }

    fileprivate func bringToFront(_ window: BenchWindow) {
        guard !window.isClosed else { return }
        let window = bench.shownTab(of: window)
        order.removeAll { $0 === window }
        order.insert(window, at: 0)
        window.benchApp.focusedWindow = window
        let isNew = front !== window, isNewApp = front?.benchApp !== window.benchApp
        front = window
        frontPid = window.app.pid
        isDesktop = false
        if window.benchApp.isHiding { // macOS shows it again
            (window.benchApp.isHiding, window.benchApp.isHidden) = (false, false)
            bench.log.add(.focused(window.label), "shown again")
        }
        bench.log.add(.focused(window.label))
        if window.benchApp.getsAnimatesInFront, !window.benchApp.animates {
            window.benchApp.animates = true
            bench.log.add(.animates(window.benchApp.name ?? ""))
        }
        if isNewApp, TrayMenuModel.shared.isEnabled { FocusOwner.shared.cameToFront(pid: window.app.pid) }
        // macOS tells the engine about every app that comes to the front, also about one it asked for itself
        if isNewApp {
            RefreshOwner.shared.request(.look, .globalObserver("didActivateApplication"))
            RefreshOwner.shared.request(.again(window.app.pid), .globalObserver("didActivateApplication"))
        } else if isNew {
            bench.report(window.benchApp, kAXFocusedWindowChangedNotification)
        }
    }

    /// When the app in front goes, macOS brings this one.
    func bringLastForTests(_ window: BenchWindow) {
        order.removeAll { $0 === window }
        order.insert(window, at: front == nil ? 0 : 1)
    }

    /// Its app comes to the front, and nobody hears of a key or a click.
    func bringToFrontForTests(_ window: BenchWindow) { bringToFront(window) }

    fileprivate func add(_ window: BenchWindow) { order.append(window) }

    /// The next run of the engine has its own objects for the same windows.
    fileprivate func replace(_ new: [OpaqueWindowId: BenchWindow]) {
        order = order.map { new[$0.windowId] ?? $0 }
        front = front.map { new[$0.windowId] ?? $0 }
        if isDesktop { (isDesktop, front) = (false, order.first { !$0.isBackgroundTab }) } // Our window went with it, and macOS chose the next one
        for app in bench.apps { app.focusedWindow = app.focusedWindow.map { new[$0.windowId] ?? $0 } }
    }

    fileprivate func remove(_ window: BenchWindow, quits: Bool) {
        order.removeAll { $0 === window }
        let app = window.benchApp
        if app.focusedWindow === window { app.focusedWindow = order.first { $0.benchApp === app && !$0.isBackgroundTab } }
        guard front === window else { return }
        front = app.focusedWindow
        if quits, front == nil { goOn() }
    }

    /// The app in front has quit or was hidden, and macOS goes on with the next one, whatever workspace it is on.
    fileprivate func goOn() {
        front = nil
        frontPid = nil
        if let next = order.first(where: { !$0.isBackgroundTab && !$0.benchApp.isHiding && !$0.benchApp.hasQuit }) { bringToFront(next) }
    }

    /// What had the keyboard before gets it back: another window of its app if there is one, our invisible one, or the next app.
    fileprivate func removeOverlay(_ window: BenchWindow) {
        let hadKeyboard = front === window
        remove(window, quits: hadKeyboard && !window.cameOverDesktop)
        if hadKeyboard, front == nil { activateDesktop() }
    }
}

/// `appForTests`: answers for the app in front.
private final class BenchFront: AbstractApp {
    let pid: Int32 = -1
    let name: String? = nil, rawAppBundleId: String? = nil, execPath: String? = nil, bundlePath: String? = nil
    private unowned let bench: PassBench

    init(_ bench: PassBench) { self.bench = bench }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        guard let app = bench.mac.front?.benchApp else { return nil }
        bench.log.add(.readFocus(app.name ?? ""))
        let window = try await app.ask(cm, orElse: nil) { app.takesFailure() ? nil : app.focusedWindow }
        return try await report(window)
    }

    @MainActor private func report(_ window: BenchWindow?) async throws -> Window? {
        guard let window, !window.isClosed, !window.isLocked else { return nil }
        if !window.isBound || window.isNewSince != nil { try await bench.detect(window) } // As `MacApp.getFocusedWindow`
        return window
    }
}

// MARK: - The window server

/// Where windows are, as the window server lists them: not where they were asked to go, and possibly a little late.
@MainActor
final class BenchWindowServer {
    /// When the list of windows was read.
    /// When it was asked for some windows. One look may ask for the whole list as well, if these prove nothing.
    var looks: [Int] = []
    struct Row: Equatable { let id: UInt64; let pid: Int32; let layer: Int; let frame: CGRect }

    private unowned let bench: PassBench
    /// The list shows windows where they were this many milliseconds ago.
    var lag = 0
    /// The list can't be read.
    var fails = false
    /// It has other displays already, or still.
    var displays: [CGRect]?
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
        Row(id: window.windowId.rawId, pid: window.app.pid, layer: window.layer, frame: window.place.frame(at: bench.clock.now - lag).cgRect)
    }

    /// What `WindowSight` asks.
    fileprivate var source: WindowListSource {
        func rows(_ windows: [BenchWindow]) -> [[String: Any]]? {
            if fails { return nil }
            return windows.map { window in
                let row = row(window)
                return [
                    kCGWindowNumber as String: row.id, kCGWindowOwnerPID as String: row.pid, kCGWindowLayer as String: row.layer,
                    kCGWindowBounds as String: row.frame.dictionaryRepresentation, kCGWindowIsOnscreen as String: isOnScreen(window),
                ]
            }
        }
        func isOnScreen(_ window: BenchWindow) -> Bool {
            !window.isBackgroundTab && !window.isElsewhere && !window.benchApp.isHiding && window.nativeState != .nativeMinimized && !window.isClosed && bench.clock.now >= window.showsAt
        }
        return WindowListSource(
            onScreen: { [bench, unowned self] in
                return rows(bench.mac.order.filter(isOnScreen))
            },
            only: { [bench, unowned self] ids in
                looks.append(bench.clock.now)
                return rows(bench.windows.filter { ids.contains($0.number) && (!$0.isClosed || $0.isOrderedOut) })
            },
            displays: { [bench, unowned self] in displays ?? bench.displays.map(\.rect.cgRect) },
            now: { EngineTime.current.now() },
        )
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
    /// What the switch asks of the Mac.
    private var outside: SwitchDriver.Outside {
        SwitchDriver.Outside(
            list: server.source,
            writer: { ($0 as? BenchWindow)?.benchApp.writer },
            writers: { [unowned self] in apps.map(\.writer) },
            strayWriter: { [unowned self] _, pid in apps.first { $0.pid == pid }?.writer },
            askSize: { window, answer in
                guard let window = window as? BenchWindow else { return answer(nil) }
                window.benchApp.send(RunLoopJob(.nonCancellable)) { _ in answer(window.benchApp.reply(orElse: nil) { window.isClosed ? nil : window.place.end.size }) }
            },
            note: { [unowned self] window, wanted in
                guard let window = window as? BenchWindow else { return }
                window.asked = (wanted.topLeft ?? window.asked.topLeft, wanted.size ?? window.asked.size)
                let place = wanted.topLeft ?? window.place.end.topLeftCorner, size = wanted.size ?? window.place.end.size
                let frame = Rect(topLeftX: place.x, topLeftY: place.y, width: size.width, height: size.height)
                log.add(wanted.topLeft != nil && isOutOfSight(frame) ? .hide(window.label) : .ask(window.label), benchText(wanted.topLeft, wanted.size))
            },
            motion: motion,
        )
    }

    private(set) var displays: [BenchDisplay]
    var tabs = BenchTabs.together
    private let motion: (@MainActor (SwitchDriver) -> SwitchMotion)?
    private let gaps: Gaps
    private(set) var apps: [BenchApp] = []
    private(set) var windows: [BenchWindow] = []
    private(set) var sessions: [BenchSession] = []
    private(set) var hasQuit = false
    /// How often the engine has been started.
    fileprivate private(set) var run = 0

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
    /// What macOS says about the permission. The apps are told on their own (`BenchApp.isRefused`).
    var isAllowed = true
    /// An app that refuses us also tells nothing by itself. Nobody has reported yet which of the two macOS does.
    var refusingAppsAreMute = false
    private let appCenter = NotificationCenter(), workspaceCenter = NotificationCenter()
    /// Where the focus belongs after the user's last command or click: a workspace and, if it is known, a window. Nil
    /// after something else that may move the focus, such as a window that opens or closes.
    /// Where the user wants to be. Without a workspace it is the window, wherever a command that was under way has put it.
    private(set) var wish: (workspace: String?, window: BenchWindow?)? { didSet { wishes += 1 } }
    private var wishes = 0
    private var lastId: UInt64 = 0

    /// Use it in a suite with `.serializedGlobally`, and call `finish()` at the end.
    init(_ displays: [BenchDisplay] = .one, gaps: Gaps = .zero, motion: (@MainActor (SwitchDriver) -> SwitchMotion)? = nil) async throws {
        self.displays = displays
        self.motion = motion
        self.gaps = gaps
        log = BenchLog(clock)
        Self.bringPoolToMain(true)
        setUpEngine()
        GlobalObserver.observe(app: appCenter, workspace: workspaceCenter)
    }

    /// An engine that has just loaded its config and knows no window.
    private func setUpEngine() {
        setUpWorkspacesForTests()
        WindowPermission.shared.ask = { [weak self] in self?.isAllowed != false }
        WindowPermission.shared.askApps = { [weak self] in
            for app in self?.apps ?? [] where !app.hasQuit {
                let hasAnswer = try? await app.askForASecond(orElse: false) { !app.takesFailure() }
                if hasAnswer == true { return true }
            }
            return false
        }
        WindowPermission.shared.registered = { [weak self] in Set(self?.apps.filter { !$0.hasQuit }.map(\.pid) ?? []) }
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
        clock.forgetLimits()
        appForTests = frontApp
        nativeTabsServerForTests = server.forNativeTabs
        EngineTime.current = clock.engineTime
        FocusOwner.shared.activate = { [weak self] pid in self?.mac.activate(pid: pid) }
        FocusOwner.shared.insist = { [weak self] pid in self?.mac.insist(pid: pid) }
        FocusOwner.shared.comeForward = { [weak self] _ in self?.mac.activateDesktop() }
        FocusOwner.shared.windows = { [weak self] tell in tell(self.map { Set($0.windows.filter { !$0.isClosed }.map(\.number)) }) }
        FocusOwner.shared.appInFront = { [weak self] in self?.mac.frontPid }
        FocusOwner.shared.app = { [weak self] pid in self?.apps.first { $0.pid == pid } }
        FocusOwner.shared.keys = { [weak self] in
            guard let self else { return (false, .seconds(3600)) }
            return (isCommandDown, .milliseconds(typedAt.map { clock.now - $0 } ?? 3_600_000))
        }
        FocusOwner.shared.withdraw = { [weak self] in self?.mac.withdrawFocus() }
        SwitchDriver.shared = SwitchDriver(outside)
        nameDisplays()
    }

    private func nameDisplays() {
        SavedPlaces.shared.displayUUIDs = { [unowned self] in displays.compactMap { display in display.uuid.map { (display.rect.cgRect.origin, $0) } } }
    }

    /// The bench's apps, as `RefreshSource.live` has those of the Mac.
    private(set) lazy var source = RefreshSource(
        apps: { [unowned self] in Set(apps.filter { !$0.hasQuit }.map(\.pid)).union(Window.all.map(\.app.pid)) },
        ask: { [unowned self] pid in try await apps.first { $0.pid == pid }?.readWindows() ?? .quit },
        register: { [unowned self] id, _ in
            guard let window = windows.first(where: { $0.windowId == id }) else { return nil }
            try await detect(window)
            return window
        },
        isAway: { [unowned self] in isAway },
    )

    /// An app tells the engine something, as `refreshObs` hears it.
    fileprivate func report(_ app: BenchApp, _ notification: String) {
        if app.isRefused, refusingAppsAreMute { return }
        RefreshOwner.shared.request(.app(app.pid), .ax(notification))
    }

    // MARK: Setting up

    func app(_ name: String) -> BenchApp {
        if let app = apps.first(where: { $0.name == name && !$0.hasQuit }) { return app }
        let app = BenchApp(name, pid: Int32(1000 + apps.count), self)
        apps.append(app)
        return app
    }

    /// A window that is already there, in an app of the same name unless told otherwise.
    @discardableResult
    func window(_ label: String, on workspace: String, app name: String? = nil, floating: Bool = false, at frame: Rect? = nil) -> BenchWindow {
        let window = make(label, app(name ?? label), frame), workspace = Workspace.get(byName: workspace)
        window.bind(to: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        if floating {
            window.bindAsFloatingWindow(to: workspace)
            recordNewWindowOrigin(window.windowId, nil)
        } else {
            window.relayoutWindow(as: .window, on: workspace)
        }
        return window
    }

    /// The window with this label, as the engine knows it now: `start` makes new objects.
    subscript(_ label: String) -> BenchWindow { windows.last { $0.label == label }! }

    private func make(_ label: String, _ app: BenchApp, _ frame: Rect?) -> BenchWindow {
        lastId += 1
        let id = lastId
        let origin = displays[0].visibleRect.topLeftCorner
        let frame = frame ?? Rect(topLeftX: origin.x + 40 * CGFloat(id), topLeftY: origin.y + 30 * CGFloat(id), width: 640, height: 480)
        let window = BenchWindow(id, label, app, frame: frame)
        windows.append(window)
        mac.add(window)
        return window
    }

    /// As `MacWindow.getOrRegister`.
    fileprivate func detect(_ window: BenchWindow) async throws {
        if !window.isBound {
            let frame = try await window.benchApp.askForASecond(orElse: nil) { window.isClosed ? nil : window.place.end }
            if !window.isBound {
                window.bind(to: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                windowsForTests = Dictionary(uniqueKeysWithValues: windows.filter { $0.isBound && !$0.isClosed }.map { ($0.windowId, $0) })
                return try await RefreshOwner.shared.appeared(window, at: frame)
            }
        }
        if window.isNewSince != nil { try await RefreshOwner.shared.settle(window) }
    }

    // MARK: What the engine does

    @discardableResult
    func session(_ what: String, _ event: RefreshSessionEvent = .hotkeyBinding, picksWorkspace: WorkspacePick? = nil, picksFocus: Bool = false, closes: Bool = false,
                 _ body: @escaping @MainActor () async throws -> Void) -> BenchSession {
        start(what) { try await runLightSession(event, .forceRun, picksWorkspace: picksWorkspace, picksFocus: picksFocus, closes: closes, body: body) }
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
                if error is WindowPermissionMissing { wish = nil } // The user got nothing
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
        let before = wish
        wish = words.count == 2 && words[0] == "workspace" && Int(words[1]) != nil ? (String(words[1]), nil) : nil
        let number = wishes
        let command = parseCommand(raw).cmdOrDie
        FocusOwner.shared.usedShortcut()
        return session(raw, picksWorkspace: command.picksWorkspace, picksFocus: command.picksFocus, closes: command.closes) { [self] in
            log.add(.runs(raw))
            let clicked = wish?.window, place = clicked?.nodeWorkspace
            let places = Dictionary(uniqueKeysWithValues: windows.map { (ObjectIdentifier($0), $0.nodeWorkspace) })
            _ = await command.run(.defaultEnv, .emptyStdin)
            // It waited, and has moved the window that the user has clicked since. To go after it or to stay is both right
            if number != wishes, let clicked, clicked === wish?.window, clicked.nodeWorkspace !== place { wish = nil }
            // The others depend on where the focus was. Their result counts unless the user has asked for more since.
            if number == wishes, wish == nil {
                // One that left the focus alone while the app chosen before it hasn't said which window it has
                let requests = FocusOwner.shared.requests
                let focused = globalFocus.windowOrNil as? BenchWindow
                // The user had clicked a tab that the engine takes for a new window here until it knows its group
                let isTabFromElsewhere = focused.map { tab in places[ObjectIdentifier(tab)] == tab.nodeWorkspace && windows.contains { $0 !== tab && $0.tabGroup === tab.tabGroup && $0.isBound && $0.nodeWorkspace !== tab.nodeWorkspace } } ?? false
                let isBefore = requests.newest?.app != nil && !requests.isUnasked || isTabFromElsewhere && before?.window === focused
                wish = isBefore ? before : (globalFocus.workspace.name, focused)
                wishes = number
            }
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
            FocusOwner.shared.resumed()
            self.wish = nil // Also what the user has chosen since the key
        }
    }

    /// Quits: windows in a corner go back to where they were, each app has `limit` milliseconds, and then the engine is
    /// gone. As the app does it, with the bench's own `workspaceMenuRestoreFramesForQuit`. Without `namesPlaces` the engine has to
    /// know them by itself, as for windows on a display that has just gone.
    func quit(limit: Int = 1000, namesPlaces: Bool = true) {
        hasQuit = true
        RefreshOwner.shared.stop()
        for session in sessions { session.cancel() }
        let main = displays[0]
        let frames = WindowPlaces.quitFrames(workspaceMenuWindowPlacements(), fallback: ScreenArea(frame: main.rect.cgRect, visible: main.visibleRect.cgRect))
        let places = Dictionary(uniqueKeysWithValues: windows.compactMap { window in frames[window.windowId.rawId].map { (window.number, $0) } })
        SwitchDriver.shared.askForQuit(namesPlaces ? places : [:])
        for app in apps { app.writer.finish(within: .milliseconds(limit)) }
        let end = clock.now + limit
        while clock.fireNext(until: end) {}
        clock.skip(to: end)
    }

    // MARK: Starting again

    /// What the app writes to its file now, read back from it.
    func save() -> SavedArrangement {
        var saved = workspaceMenuArrangement()
        for index in saved.windows.indices {
            guard let window = windows.last(where: { $0.windowId.rawId == saved.windows[index].id }) else { continue }
            saved.windows[index].title = SavedArrangement.hash(title: window.title, salt: saved.salt)
        }
        return SavedArrangement.decode(saved.encoded())!
    }

    /// Quits, or crashes, and starts again with what was saved. `meanwhile` is what the user does in between.
    func restart(crash: Bool = false, finding order: [String]? = nil, meanwhile: @MainActor (PassBench) -> Void = { _ in },
                 _ settings: @MainActor () -> Void = {}) async throws {
        let saved = save()
        if !crash { quit() }
        meanwhile(self)
        try await start(finding: order, from: saved, settings)
    }

    /// The Mac is started again: no app runs, and the numbers of windows and processes start over. Displays may be others.
    func reboot(_ settings: @MainActor () -> Void = {}) async throws {
        let saved = save()
        quit()
        for app in apps { end(app) }
        (apps, windows, lastId) = ([], [], 0)
        try await start(from: saved, sameSession: false, settings)
    }

    /// The app is started anew after `quit()` or, without it, after a crash. The Mac has gone on: windows are where they
    /// were left, and apps that were asked something no longer have to answer. `settings` is what the host installs before
    /// the engine starts. `order` is how the apps answer: the engine finds their windows in that order.
    func start(finding order: [String]? = nil, from saved: SavedArrangement? = nil, sameSession: Bool = true,
               _ settings: @MainActor () -> Void = {}) async throws {
        for session in sessions { session.cancel() }
        SwitchDriver.shared.askForQuit([:]) // Nothing of the last run goes on
        RefreshOwner.shared.reset()
        FocusOwner.shared.reset()
        run += 1
        for app in apps { app.forgetRequests() }
        await quiet()
        forgetTrees()
        (sessions, wish, hasQuit) = ([], nil, false)
        let again = Dictionary(uniqueKeysWithValues: windows.filter { !$0.isClosed || $0.isOrderedOut }.map { ($0.windowId, BenchWindow(foundAgain: $0)) })
        windows = windows.compactMap { again[$0.windowId] }
        mac.replace(again)
        setUpEngine()
        settings()
        workspaceMenuRestore(saved, sameSession: sameSession)
        SavedPlaces.shared.isRunning = { [unowned self] pid in apps.contains { $0.pid == pid && !$0.hasQuit } }
        SavedPlaces.shared.startingApps = { [unowned self] in
            Set(apps.filter { !$0.hasQuit && clock.now - $0.launchedAt <= Int(SavedPlaces.appTime * 1000) }.compactMap(\.rawAppBundleId))
        }
        nameDisplays()

        // As `initAppBundle` in the app
        _ = start("start") { [self] in
            showFirstWorkspaces()
            try await $refreshSessionEvent.withValue(.startup) { for label in order ?? [] { try await detect(self[label]) } }
            await RefreshOwner.shared.start(source)
            if !refreshesFollow { RefreshOwner.shared.source = nil }
            try await runLightSession(.startup, .forceRun) { try await layoutAtStartup() }
        }
        try await settle()
    }

    /// Whole trees: unbinding a window looks up the names in its call stack, which takes milliseconds.
    private func forgetTrees() {
        for node in Workspace.all.flatMap(\.children) + macosMinimizedWindowsContainer.children { node.unbindFromParent() }
        windowsForTests = [:]
        LeftPlaces.resetForTests()
    }

    // MARK: What happens to the Mac

    /// The screen is locked, and nothing says so: every app has no windows, the window server says nothing, and the engine takes
    /// them for closed.
    func lock() async throws {
        for window in windows { window.isLocked = true }
        server.fails = true
        try await onePass()
        await pass(1100) // Within a second of a window's end, one of the same app at the same frame counts as another tab of it
        try await onePass()
        #expect(Window.all.isEmpty)
    }

    /// The screen was unlocked, and these windows are there again. The engine has new objects for them.
    func unlock(_ labels: [String]) async throws {
        server.fails = false
        let again = Dictionary(uniqueKeysWithValues: labels.map { (self[$0].windowId, BenchWindow(foundAgain: self[$0])) })
        windows = windows.map { again[$0.windowId] ?? $0 }
        mac.replace(again)
        try await onePass()
    }

    /// The user clicks the window. macOS brings it to the front and tells the engine.
    func click(_ window: BenchWindow) {
        guard !window.isClosed, !window.isInCorner else { return }
        log.add(.clicked(window.label))
        let decision = FocusOwner.shared.requests.newest?.number
        if TrayMenuModel.shared.isEnabled { FocusOwner.shared.clicked(window.isBound ? window : nil, number: window.number) }
        // Not on a window that is just being hidden: that was meant for what is there now
        if !TrayMenuModel.shared.isEnabled || window.nodeWorkspace?.isVisible != false || decision != FocusOwner.shared.requests.newest?.number { wish = (nil, window) }
        if window.isPopup { wish = nil }
        // The engine doesn't know the window yet. It could be the menu bar, and that click doesn't undo a key that still waits
        if !window.isBound, sessions.contains(where: { !$0.isDone }) { wish = nil }
        mac.bringToFront(window)
    }

    /// Cmd-Tab or the Dock: the app comes to the front without a click on a window of it.
    /// Nothing happens, and nobody is told, if it is there already: also if another app is on its way.
    /// `isHeard`: the engine hears the key.
    func chooseApp(of window: BenchWindow, isHeard: Bool = true) {
        guard !window.isClosed, mac.front?.benchApp !== window.benchApp else { return }
        log.add(.chosen(window.label))
        wish = (nil, window)
        // The same app was asked for a moment ago, perhaps for another window, and macOS says nothing that tells the two apart
        let requests = FocusOwner.shared.requests
        if let newest = requests.newest, newest.state == .sent, newest.target?.pid == window.app.pid { wish = nil }
        if requests.onTheWay.contains(where: { $0.pid == window.app.pid }) { wish = nil }
        if windows.contains(where: { $0.isClosed && $0.isBound }) { wish = nil } // The engine hears of the closed window only later: as after Cmd-W, see `close`
        if isHeard { (typedAt, _) = (clock.now, FocusOwner.shared.pressed(isCommand: true)) }
        mac.bringToFront(window)
    }

    /// The app comes to the front without the user: a link that was clicked a while ago, or a program that wants to.
    func comesByItself(_ window: BenchWindow) {
        guard !window.isClosed, window.isBound, mac.front?.benchApp !== window.benchApp else { return }
        // An app that was asked for comes once. Twice looks as if the user had chosen it
        if FocusOwner.shared.requests.onTheWay.contains(where: { $0.pid == window.app.pid }) { return }
        log.add(.chosen(window.label), "by itself")
        // For a second after a command, and as long as what the user asked for is still on its way, that is no reason to leave the
        // workspace. Later it is, and also if a key has gone down since
        let requests = FocusOwner.shared.requests, newest = requests.newest
        let isPending = newest?.state == .waiting || newest?.state == .sent
            || newest?.state == .confirmed && newest?.target != nil && !requests.isChoiceOpen && requests.isRecent(EngineTime.current.now())
        if !isPending || window.nodeWorkspace == globalFocus.workspace || (globalFocus.windowOrNil?.app as? BenchApp)?.hasIgnoredFocus == true { wish = nil }
        mac.bringToFront(window)
    }

    /// A window opens, usually in front. The engine hears of it with the next refresh. `showsAfter`: only then is it on screen.
    @discardableResult
    func open(_ label: String, app name: String? = nil, title: String? = nil, dialog: Bool = false, popup: Bool = false, layer: Int = 0, showsAfter: Int = 0,
              inFront: Bool = true, at frame: Rect? = nil) -> BenchWindow {
        let window = make(label, app(name ?? label), frame)
        window.title = title ?? label
        window.kind = dialog ? .dialog : popup ? .popup : .window
        window.layer = layer
        window.benchApp.hasQuit = false
        wish = nil
        show(window, after: showsAfter, inFront: inFront)
        return window
    }

    private func show(_ window: BenchWindow, after time: Int = 0, inFront: Bool = true) {
        window.showsAt = clock.now + time
        log.add(.opened(window.label))
        report(window.benchApp, kAXWindowCreatedNotification)
        if inFront { mac.bringToFront(window) }
    }

    /// A launcher or another overlay: above everything, over the whole display, and it takes the keyboard. Its app calls it an
    /// ordinary window. The user stays where they are.
    func openOverlay(_ label: String, app name: String? = nil) -> BenchWindow {
        let wish = wish, isOverDesktop = mac.isDesktop
        defer { self.wish = wish }
        let window = open(label, app: name, layer: 1000, at: displays[0].rect)
        window.cameOverDesktop = isOverDesktop
        return window
    }

    /// It is gone from the screen, and macOS gives the keyboard back. Its app keeps the window: `reopen`.
    func closeOverlay(_ window: BenchWindow) {
        log.add(.closed(window.label))
        (window.isClosed, window.isOrderedOut) = (true, true)
        mac.removeOverlay(window)
        report(window.benchApp, kAXUIElementDestroyedNotification)
    }

    /// The same window with the same number. If the engine has forgotten it, it is a new one for it.
    func reopen(_ window: BenchWindow) -> BenchWindow {
        let again = window.isBound ? window : BenchWindow(foundAgain: window)
        (again.isClosed, again.isOrderedOut, again.cameOverDesktop) = (false, false, mac.isDesktop)
        windows = windows.map { $0.windowId == again.windowId ? again : $0 }
        mac.add(again)
        show(again)
        return again
    }

    /// Its app says that something changed, without a window that opens or closes.
    func changeTitle(of window: BenchWindow) { report(window.benchApp, kAXFocusedWindowChangedNotification) }

    /// `quits`: with its last window the app goes too, and macOS brings the next one to the front. `later`: that takes the app
    /// some time after its window has closed. `keeps`: its app only takes it off the screen, and may show it again: `reopen`.
    func close(_ window: BenchWindow, quits: Bool = false, later: Int = 0, keeps: Bool = false) {
        guard !window.isClosed else { return }
        log.add(.closed(window.label))
        (window.isClosed, window.isOrderedOut) = (true, keeps)
        // The user stays there, whatever macOS brings to the front
        wish = wish.flatMap { wish in (wish.workspace ?? wish.window?.nodeWorkspace?.name).map { ($0, nil) } }
        // Cmd-Tab a moment ago looks the same to the engine as Cmd-W, after which macOS picked that app
        if FocusOwner.shared.requests.newest?.app != nil { wish = nil }
        let app = window.benchApp
        func quit() { if !windows.contains(where: { $0.benchApp === app && !$0.isClosed }) { app.hasQuit = true } }
        if quits, later == 0 { quit() }
        mac.remove(window, quits: quits && later == 0)
        report(app, kAXUIElementDestroyedNotification)
        if quits, later > 0 {
            clock.after(later) { [self] in
                quit()
                if app.hasQuit, mac.frontPid == app.pid { mac.goOn() }
                RefreshOwner.shared.request(.app(app.pid), .globalObserver("didTerminateApplication"))
            }
        }
    }

    /// The app ends, and all its windows with it.
    func quit(_ app: BenchApp) {
        for window in windows where window.benchApp === app && !window.isClosed {
            log.add(.closed(window.label))
            window.isClosed = true
            mac.remove(window, quits: false)
        }
        wish = nil
        app.hasQuit = true
        if mac.front == nil, mac.frontPid == app.pid { mac.goOn() } // It had no window left
        RefreshOwner.shared.request(.app(app.pid), .globalObserver("didTerminateApplication"))
    }

    /// Cmd-H, or the app comes back. macOS goes on with the next app, whatever workspace it is on.
    func hide(_ app: BenchApp, _ isHidden: Bool = true, saysSoAfter delay: Int = 0) {
        app.isHiding = isHidden
        let say: @MainActor @Sendable () -> Void = { [self] in
            if app.isHiding != isHidden { return }
            app.isHidden = isHidden
            if isHidden, !config.automaticallyUnhideMacosHiddenApps { workspaceCenter.post(name: NSWorkspace.didHideApplicationNotification, object: nil) }
        }
        if delay == 0 { say() } else { clock.after(delay) { say() } }
        if isHidden, mac.frontPid == app.pid { mac.goOn() }
        RefreshOwner.shared.request(.app(app.pid), .globalObserver("didUnhideApplication"))
    }

    /// The window goes to a Space of its own, to the Dock, or is hidden with its app, and comes back for nil.
    func away(_ window: BenchWindow, _ away: BenchWindow.Away?) async throws {
        window.nativeState = switch away {
            case .nativeFullscreen: .nativeFullscreen
            case .minimized: .nativeMinimized
            case .hiddenApp, nil: .normal
        }
        (window.benchApp.isHiding, window.benchApp.isHidden) = (away == .hiddenApp, away == .hiddenApp)
        try await onePass()
    }

    /// The app is quit, with all its windows. The next one with this name is another process.
    func end(_ app: BenchApp) { quit(app) }

    private var isCommandDown = false
    /// When the last key went down. macOS says so when it is asked, and nobody hears of it.
    private var typedAt: Int?

    /// Command goes down, and another key with it. Command is let go after `held` ms.
    func pressCommand(typing: Bool = true, held: Int = 60) {
        isCommandDown = true
        FocusOwner.shared.commandChanged(isDown: true)
        FocusOwner.shared.pressed(isCommand: true)
        if typing { typedAt = clock.now }
        clock.after(held) { [self] in
            isCommandDown = false
            FocusOwner.shared.commandChanged(isDown: false)
        }
    }

    /// Tab with Command kept down. Nobody hears of it.
    func pressTab() { typedAt = clock.now }

    /// Cmd-H as the keys: Command goes down first, and is what the engine hears of it.
    func pressCmdH(saysSoAfter delay: Int = 0) {
        guard let app = mac.front?.benchApp else { return }
        pressCommand()
        hide(app, saysSoAfter: delay)
    }

    /// Cmd-M. The app stays in front, with its next window if it has one.
    func minimize(_ window: BenchWindow) {
        log.add(.closed(window.label), "minimized")
        window.nativeState = .nativeMinimized
        mac.remove(window, quits: false)
        report(window.benchApp, kAXWindowMiniaturizedNotification)
    }

    fileprivate func shownTab(of window: BenchWindow) -> BenchWindow {
        window.isBackgroundTab ? windows.first { $0.tabGroup === window.tabGroup && !$0.isBackgroundTab && !$0.isClosed } ?? window : window
    }

    /// Another tab of the window's tab group shows in its place: a new one, or one that was there before.
    @discardableResult
    func selectTab(_ label: String, insteadOf old: BenchWindow) -> BenchWindow {
        let known = windows.first { $0.label == label && !$0.isClosed }
        let new = known ?? make(label, old.benchApp, nil)
        wish = nil
        new.tabGroup = old.tabGroup
        new.place = tabs == .apart ? BenchPlace(old.place) : old.place
        if tabs == .shown { old.place = BenchPlace(old.frame) } // What is on its way goes on with the new one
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
        if window.benchApp.isRefused, refusingAppsAreMute { return }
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
    /// Sessions started one another without end while no time passed. The bench broke the circle.
    private(set) var isRestless = false
    private var turns = 0, turnsAt = 0

    /// `Task.yield` goes through the thread pool of Swift. On a busy Mac it sometimes comes back before work that was ready
    /// earlier: a chain of 8 steps took 5 turns as a rule and up to 189 (3 of 1000 times more than 16), and then `quiet` ended in the
    /// middle of it. While a bench runs, the pool's work goes to the main thread too, and everything has one order.
    private static func bringPoolToMain(_ isOn: Bool) {
        typealias Original = @convention(thin) (UnownedJob) -> Void
        typealias Hook = @convention(thin) (UnownedJob, Original) -> Void
        let hook = unsafe dlsym(dlopen(nil, RTLD_LAZY), "swift_task_enqueueGlobal_hook") ?? dieT("This Swift runtime has no hook for the thread pool")
        unsafe hook.assumingMemoryBound(to: Hook?.self).pointee = isOn ? { job, _ in unsafe MainActor.shared.enqueue(job) } : nil
    }

    /// Lets every task run until all of them wait for something. No time passes.
    func quiet() async {
        var calm = 0, last = clock.activity
        while calm < Self.calm {
            await Task.yield()
            if clock.now != turnsAt { turns = 0; turnsAt = clock.now }
            turns += 1
            if turns > 200_000 { clock.activity += 1000 } // Tasks go on and on without telling the log
            if turns > 50_000, refreshesFollow { isRestless = true; refreshesFollow = false }
            if clock.activity == last { calm += 1 } else { calm = 0; last = clock.activity }
        }
    }

    /// Lets this much time pass.
    /// `look` at everything after each thing that happens.
    func pass(_ milliseconds: Int, _ look: @MainActor () -> Void = {}) async {
        let end = clock.now + milliseconds
        repeat { await quiet(); look() } while clock.fireNext(until: end)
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
            + (SwitchDriver.shared.isAtRest ? [] : ["the switch (\(SwitchDriver.shared.waiting))"])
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
        isAllowed = true
        for app in apps { app.isRefused = false }
        refreshesFollow = false
        for session in sessions { session.cancel() }
        for app in apps { app.beforeCall = nil; if hasQuit { app.forgetRequests() } else { app.answers = .after(0) } }
        pictures.answers = .after(0)
        if hasQuit { await quiet() } else { try await settle() }
        RefreshOwner.shared.reset()
        clock.forgetAll()
        TrayMenuModel.shared.isEnabled = true
        appForTests = nil
        nativeTabsServerForTests = nil
        RefusedApps.shared.reset()
        WindowPermission.shared = WindowPermission(refused: .shared)
        workspaceMenuHoldDesktop = nil
        workspaceMenuDesktopHasKeyboard = nil
        EngineTime.current = .real
        FocusOwner.shared.reset()
        SwitchDriver.shared = SwitchDriver(.none)
        NativeTabs.shared.reset()
        forgetTrees()
        Self.bringPoolToMain(false)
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

extension SwitchDriver.Outside {
    /// No apps and no screen.
    @MainActor static let none = SwitchDriver.Outside(
        list: WindowListSource(onScreen: { nil }, only: { _ in nil }, displays: { [] }, now: { EngineTime.current.now() }),
        writer: { _ in nil }, writers: { [] }, strayWriter: { _, _ in nil }, askSize: { _, answer in answer(nil) },
    )
}
