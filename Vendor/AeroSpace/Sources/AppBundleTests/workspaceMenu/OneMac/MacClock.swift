import AppKit
import Common
import Foundation
@testable import AppBundle

// The fake Mac's time and threads.
//
// Time is counted in microseconds and only moves when nothing is left to do now. So a run needs no real time, and the
// same seed always gives the same run.
//
// The writer talks to an app in a loop on that app's own thread, and each call takes time in which everything else goes
// on. So the apps' threads are real ones, but nothing ever runs at the same time as anything else: the threads take
// turns. The main thread has the turn whenever nobody else does, and works off what is due.

/// Microseconds.
typealias Micro = Int

extension Int {
    var ms: Micro { self * 1000 }
}

extension Double {
    var ms: Micro { Micro((self * 1000).rounded()) }
}

extension Duration {
    var micro: Micro {
        let (seconds, attoseconds) = components
        return Micro(seconds) * 1_000_000 + Micro(attoseconds / 1_000_000_000_000)
    }
}

final class MacClock: @unchecked Sendable {
    final class Event {
        let at: Micro
        fileprivate let order: Int
        fileprivate var body: (() -> Void)?

        fileprivate init(_ at: Micro, _ order: Int, _ body: @escaping () -> Void) { (self.at, self.order, self.body) = (at, order, body) }
        func cancel() { body = nil }
        fileprivate func isBefore(_ other: Event) -> Bool { (at, order) < (other.at, other.order) }
    }

    private(set) var now: Micro = 0
    /// A heap: the next event is the first.
    private var events: [Event] = []
    private var count = 0
    /// The same moment for code that asks for an `Instant`.
    private let start = ContinuousClock.now
    var instant: ContinuousClock.Instant { start + .microseconds(now) }
    func time(of instant: ContinuousClock.Instant) -> Micro { (instant - start).micro }

    /// What is due at the same time happens in the order it was asked for.
    @discardableResult
    func at(_ time: Micro, _ body: @escaping () -> Void) -> Event {
        count += 1
        let event = Event(max(time, now), count, body)
        events.append(event)
        var index = events.count - 1
        while index > 0, events[index].isBefore(events[(index - 1) / 2]) {
            events.swapAt(index, (index - 1) / 2)
            index = (index - 1) / 2
        }
        return event
    }

    @discardableResult
    func after(_ delay: Micro, _ body: @escaping () -> Void) -> Event { at(now + max(0, delay), body) }

    /// When the next thing happens.
    var next: Micro {
        while let first = events.first {
            if first.body != nil { return first.at }
            removeFirst()
        }
        return .max
    }

    /// Lets the next thing happen.
    func fire() {
        guard next != .max, let event = events.first, let body = event.body else { return }
        removeFirst()
        event.body = nil
        now = event.at
        body()
    }

    /// Only if nothing is due before.
    func skip(to time: Micro) { now = max(now, time) }

    private func removeFirst() {
        let last = events.removeLast()
        if events.isEmpty { return }
        events[0] = last
        var index = 0
        while true {
            var first = index
            for child in [2 * index + 1, 2 * index + 2] where child < events.count && events[child].isBefore(events[first]) { first = child }
            if first == index { return }
            events.swapAt(index, first)
            index = first
        }
    }
}

/// A real thread that only runs while it has the turn.
final class FakeThread: @unchecked Sendable {
    private let turn = DispatchSemaphore(value: 0), back = DispatchSemaphore(value: 0)
    private var body: () -> Void = {}
    private static let idle = Pool()

    private final class Pool: @unchecked Sendable {
        var threads: [FakeThread] = []
    }

    private static let mark = "FakeThread"
    /// This code runs on one of them.
    static var isCurrent: Bool { Thread.current.name == mark }

    private init() {
        let thread = Thread { [self] in
            while true {
                turn.wait()
                body()
                back.signal()
            }
        }
        thread.name = Self.mark
        thread.stackSize = 1 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// `body` runs from the beginning each time `run` is called and it doesn't wait in the middle.
    static func take(_ body: @escaping () -> Void) -> FakeThread {
        let thread = idle.threads.popLast() ?? FakeThread()
        thread.body = body
        return thread
    }

    /// Its body must have ended.
    func giveBack() {
        body = {}
        Self.idle.threads.append(self)
    }

    /// On the main thread: this one runs until it waits or is done.
    func run() {
        turn.signal()
        back.wait()
    }

    /// On this thread: somebody else goes on until `run` is called again.
    func wait() {
        precondition(pthread_main_np() == 0, "Only the thread for an app can ask it for something")
        back.signal()
        turn.wait()
    }
}

/// The main thread of the program under test: one job after another, and each takes time. While one runs, macOS and the
/// apps go on, but no other job starts. A job is a block of the main queue, or what a task does from one `await` to the next.
/// Both come in the order they were asked for, as on a real Mac.
final class FakeMain: @unchecked Sendable {
    private enum Job {
        case closure(String, @MainActor () -> Void)
        case task(UnownedJob)

        var what: String { if case .closure(let what, _) = self { what } else { "a task" } }
    }

    private let clock: MacClock
    private var jobs: [Job] = []
    private(set) var isBusy = false
    /// How long the longest job held up all others, and which it was.
    private(set) var longest: (time: Micro, what: String, at: Micro) = (0, "", 0)
    /// Each job takes at least this long.
    var least: Micro = 10
    /// The process has ended. Nothing runs here any more.
    private(set) var isOver = false
    private var isEnding = false
    /// All jobs so far.
    private(set) var count = 0

    init(_ clock: MacClock) { self.clock = clock }

    var wantsTurn: Bool { !isBusy && !isOver && !jobs.isEmpty }
    var openJobs: [String] { isOver ? [] : jobs.map(\.what) }

    func post(_ what: String, _ body: @escaping @MainActor () -> Void) { jobs.append(.closure(what, body)) }

    func stops() { isOver = true }
    /// The process that comes after it. Nothing waits there yet.
    func starts() { (jobs, isOver, isEnding, isBusy, longest) = ([], false, false, false, (0, "", 0)) }

    /// After a run: whatever still waits here comes to its end, and no time passes. Something that never ends is left behind.
    @MainActor func endsEverything() {
        isEnding = true
        var count = 0
        while !jobs.isEmpty, count < 20000 {
            runNext()
            count += 1
        }
        jobs = []
        isOver = true
    }

    /// For the log of a run.
    var afterJob: (@MainActor () -> Void)?

    @MainActor func runNext() {
        let job = jobs.removeFirst(), start = clock.now
        count += 1
        isBusy = true
        switch job {
            case .closure(_, let body): body()
            case .task(let body): unsafe body.runSynchronously(on: Self.executor.asUnownedSerialExecutor())
        }
        afterJob?()
        spend(least)
        isBusy = false
        if clock.now - start > longest.time { longest = (clock.now - start, job.what, start) }
    }

    /// In a job: it takes this long, and the world goes on meanwhile.
    func spend(_ time: Micro) { if time > 0, !isEnding { block(atMost: time) { false } } }

    /// In a job: the main thread stands still until it is so, but only this long.
    func block(atMost time: Micro, until isDone: () -> Bool) {
        if isEnding { return }
        var isOver = false
        let end = clock.after(time) { isOver = true }
        while !isOver, !isDone() { clock.fire() }
        end.cancel()
    }

    // MARK: Tasks

    // Swift asks which executor the main actor has. While a run is on, the answer is this one, and nothing that a task does
    // reaches the real main thread. So the engine's tasks need no real time, nobody has to guess when all of them wait, and the
    // order is the same in every run.

    private final class Executor: SerialExecutor {
        nonisolated(unsafe) var main: FakeMain?

        func asUnownedSerialExecutor() -> UnownedSerialExecutor { unsafe UnownedSerialExecutor(ordinary: self) }
        func checkIsolated() { precondition(pthread_main_np() != 0) }

        func enqueue(_ job: consuming ExecutorJob) { take(UnownedJob(job)) }
        func take(_ job: UnownedJob) {
            if let main = unsafe main { return main.jobs.append(.task(job)) }
            // Something of a run that is over
            DispatchQueue.main.async { unsafe job.runSynchronously(on: self.asUnownedSerialExecutor()) }
        }

        /// Other suites go on beside this one, on other threads.
        var isAsked: Bool { unsafe main != nil && (pthread_main_np() != 0 || FakeThread.isCurrent) }
    }

    private static let executor = Executor()

    private typealias RealGetMain = @convention(thin) () -> UnownedSerialExecutor
    private typealias RealIsMain = @convention(thin) (UnownedSerialExecutor) -> Bool
    private typealias RealEnqueue = @convention(thin) (UnownedJob) -> Void
    private typealias GetMain = @convention(thin) (RealGetMain) -> UnownedSerialExecutor
    private typealias IsMain = @convention(thin) (UnownedSerialExecutor, RealIsMain) -> Bool
    private typealias Enqueue = @convention(thin) (UnownedJob, RealEnqueue) -> Void

    private static func hook<T>(_ name: String, _ body: T?) {
        guard let symbol = unsafe dlsym(dlopen(nil, RTLD_LAZY), name) else { die("The Swift runtime has no \(name) any more") }
        unsafe symbol.assumingMemoryBound(to: T?.self).pointee = body
    }

    /// From now on the main actor is here. Nothing may wait with `await` for a task in between, so a run is one plain function.
    @MainActor func takesTasks() {
        unsafe precondition(Self.executor.main == nil, "One run at a time")
        unsafe Self.executor.main = self
        let getMain: GetMain = { real in unsafe FakeMain.executor.isAsked ? FakeMain.executor.asUnownedSerialExecutor() : real() }
        let isMain: IsMain = { it, real in
            // Its object, then its protocol table
            unsafe unsafeBitCast(it, to: (UInt, UInt).self).0 == UInt(bitPattern: Unmanaged.passUnretained(FakeMain.executor).toOpaque()) || real(it)
        }
        // What belongs to no actor runs here too
        let enqueue: Enqueue = { job, real in if FakeMain.executor.isAsked { FakeMain.executor.take(job) } else { real(job) } }
        unsafe Self.hook("swift_task_getMainExecutor_hook", getMain)
        unsafe Self.hook("swift_task_isMainExecutor_hook", isMain)
        Self.hook("swift_task_enqueueGlobal_hook", enqueue)
    }

    /// The real one again.
    @MainActor func leavesTasks() {
        unsafe Self.hook("swift_task_getMainExecutor_hook", nil as GetMain?)
        unsafe Self.hook("swift_task_isMainExecutor_hook", nil as IsMain?)
        Self.hook("swift_task_enqueueGlobal_hook", nil as Enqueue?)
        unsafe Self.executor.main = nil
    }
}

/// The thread on which the engine talks to one app: one job after another, and the app's notices. A run loop takes all jobs that
/// wait and then one notice, so many notices don't keep a job waiting.
final class FakeAppThread: WriterThread, @unchecked Sendable {
    private let clock: MacClock, main: FakeMain
    private var thread: FakeThread!
    private var jobs: [() -> Void] = [], notices: [() -> Void] = []
    private var isRunning = false
    private(set) var openTimers = 0
    /// The run is over: calls take no time any more, and nothing new starts.
    private(set) var isOver = false

    init(_ clock: MacClock, _ main: FakeMain) {
        (self.clock, self.main) = (clock, main)
        thread = .take { [unowned self] in
            while !jobs.isEmpty || !notices.isEmpty {
                let waiting = jobs
                jobs = []
                for job in waiting { job() }
                if !notices.isEmpty { notices.removeFirst()() }
            }
            isRunning = false
        }
    }

    var openJobs: Int { jobs.count + notices.count + (isRunning ? 1 : 0) }
    var now: ContinuousClock.Instant { clock.instant }

    func run(_ body: @escaping @Sendable () -> Void) {
        if isOver { return }
        jobs.append(body)
        starts()
    }

    /// As the callback of an `AXObserver`.
    func hears(_ body: @escaping @Sendable () -> Void) {
        if isOver { return }
        notices.append(body)
        starts()
    }

    private func starts() {
        if isRunning { return }
        isRunning = true
        clock.after(0) { [self] in if !isOver { thread.run() } }
    }

    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) {
        if isOver { return }
        openTimers += 1
        clock.after(delay.micro) { [self] in
            openTimers -= 1
            run(body)
        }
    }

    /// As `Thread.runInLoop`: a task waits for the answer. A question that is no longer needed when its turn comes isn't asked.
    @MainActor func ask<T>(_ cm: CancellationMode, _ body: @escaping @Sendable (RunLoopJob) throws -> T) async throws -> T {
        try checkCancellation(cm)
        let job = RunLoopJob(cm)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if isOver { return continuation.resume(throwing: CancellationError()) }
                run {
                    do {
                        try job.checkCancellation()
                        continuation.resume(returning: try body(job))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            job.cancel()
        }
    }

    /// On this thread: this much time passes.
    func spend(_ time: Micro) {
        if isOver { return }
        let end = clock.now + time
        // Most calls end before anything else happens. Then nobody else needs the turn.
        if clock.next > end, !main.wantsTurn { return clock.skip(to: end) }
        clock.at(end) { [self] in if !isOver { thread.run() } }
        thread.wait()
    }

    /// On this thread: waits until the returned closure, which it hands to `body` first, is called on the main thread.
    func wait(_ body: (_ goOn: @escaping () -> Void) -> Void) {
        if isOver { return }
        var isDone = false
        body { [self] in
            if isDone || isOver { return }
            isDone = true
            thread.run()
        }
        thread.wait()
    }

    /// On the main thread: the program has ended, and its threads with it. What the app has been asked stays asked. What still
    /// waits here comes to its end without an answer.
    func finish() {
        if isOver { return }
        isOver = true
        if !jobs.isEmpty || !notices.isEmpty { isRunning = true }
        while isRunning { thread.run() }
        thread.giveBack()
    }
}
