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

final class FakeClock: @unchecked Sendable {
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

    private init() {
        let thread = Thread { [self] in
            while true {
                turn.wait()
                body()
                back.signal()
            }
        }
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
        back.signal()
        turn.wait()
    }
}

/// The main actor of the program under test: one job after another, and each takes time. While one runs, macOS and the
/// apps go on, but no other job starts.
final class FakeMain: @unchecked Sendable {
    struct Job {
        let what: String
        let body: @MainActor () async -> Void
    }

    private let clock: FakeClock
    private var jobs: [Job] = []
    private(set) var isBusy = false
    /// How long the longest job held up all others, and which it was.
    private(set) var longest: (time: Micro, what: String, at: Micro) = (0, "", 0)
    /// Each job takes at least this long.
    var least: Micro = 50

    init(_ clock: FakeClock) { self.clock = clock }

    var wantsTurn: Bool { !isBusy && !jobs.isEmpty }
    var openJobs: [String] { jobs.map(\.what) }

    func post(_ what: String, _ body: @escaping @MainActor () async -> Void) { jobs.append(Job(what: what, body: body)) }
    func forgetAll() { jobs = [] }

    @MainActor func runNext() async {
        let job = jobs.removeFirst(), start = clock.now
        isBusy = true
        await job.body()
        spend(least)
        isBusy = false
        if clock.now - start > longest.time { longest = (clock.now - start, job.what, start) }
    }

    /// In a job: it takes this long, and the world goes on meanwhile.
    func spend(_ time: Micro) { block(atMost: time) { false } }

    /// In a job: the main thread stands still until it is so, but only this long.
    func block(atMost time: Micro, until isDone: () -> Bool) {
        var isOver = false
        let end = clock.after(time) { isOver = true }
        while !isOver, !isDone() { clock.fire() }
        end.cancel()
    }
}

/// The thread on which the engine talks to one app: one job after another.
final class FakeAppThread: WriterThread, @unchecked Sendable {
    private let clock: FakeClock, main: FakeMain
    private var thread: FakeThread!
    private var jobs: [() -> Void] = []
    private var isRunning = false
    private(set) var openTimers = 0
    /// The run is over: calls take no time any more, and nothing new starts.
    private(set) var isOver = false

    init(_ clock: FakeClock, _ main: FakeMain) {
        (self.clock, self.main) = (clock, main)
        thread = .take { [unowned self] in
            while !jobs.isEmpty { jobs.removeFirst()() }
            isRunning = false
        }
    }

    var openJobs: Int { jobs.count + (isRunning ? 1 : 0) }
    var now: ContinuousClock.Instant { clock.instant }

    func run(_ body: @escaping @Sendable () -> Void) {
        if isOver { return }
        jobs.append(body)
        if isRunning { return }
        isRunning = true
        clock.after(0) { [self] in thread.run() }
    }

    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) {
        openTimers += 1
        clock.after(delay.micro) { [self] in
            openTimers -= 1
            run(body)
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

    /// On the main thread: the program has ended, and its threads with it. What the app has been asked stays asked.
    func finish() {
        if isOver { return }
        isOver = true
        while isRunning { thread.run() }
        jobs = []
        thread.giveBack()
    }
}
