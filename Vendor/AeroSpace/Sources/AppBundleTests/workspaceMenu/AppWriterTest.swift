@testable import AppBundle
import AppKit
import Common
import Testing

/// Runs what it is given one after another, on a clock of its own.
private final class ManualThread: WriterThread, @unchecked Sendable {
    private var jobs: [@Sendable () -> Void] = []
    private var timers: [(at: ContinuousClock.Instant, body: @Sendable () -> Void)] = []
    private(set) var now = ContinuousClock.now

    func run(_ body: @escaping @Sendable () -> Void) { jobs.append(body) }
    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) { timers.append((now + delay, body)) }

    func spend(_ time: Duration) { now += time }
    func runJobs() { while !jobs.isEmpty { jobs.removeFirst()() } }
    /// Runs the timers that are due on the way too.
    func pass(_ time: Duration) {
        runJobs()
        let end = now + time
        while let next = timers.indices.min(by: { timers[$0].at < timers[$1].at }), timers[next].at <= end {
            now = max(now, timers[next].at)
            timers.remove(at: next).body()
            runJobs()
        }
        now = max(now, end)
    }
}

/// Follows AppKit: size and position are separate requests, the flag counts when a position is handled, and a change of
/// 5 points or more slides while it is on. Every other program can switch the flag on before any request.
private final class FakeApp: WriterApp, @unchecked Sendable {
    enum Fault: CaseIterable { case silentButDone, silentAndLost, refusedButDone, refused }

    let thread: ManualThread
    var flag: Bool
    var frames: [UInt32: CGRect] = [1: parked, 2: parked, 3: parked]
    var smallestWidth: CGFloat = 0
    var isDead = false
    var calls: [String] = []
    var takes: (String) -> Duration = { _ in .microseconds(100) }
    /// Runs before the app handles a request.
    var before: (String) -> Void = { _ in }
    var fault: (String) -> Fault? = { _ in nil }

    /// The last thing the writer heard or did about the flag says that it is on.
    private var isKnownOn = false
    private(set) var writesUnderAKnownFlag = 0
    private(set) var slides = 0
    /// The writer switched off a flag it could not know was on, because every answer since then was missing.
    private(set) var wasSwitchedOffUnheard = false
    private var isOffByWriter = false
    private var hasToldOn = false
    private(set) var hasEverBeenOn: Bool

    init(_ thread: ManualThread, flag: Bool) {
        self.thread = thread
        self.flag = flag
        hasEverBeenOn = flag
    }

    func otherProgramSwitchesOn() {
        flag = true
        hasEverBeenOn = true
        wasSwitchedOffUnheard = false
    }

    private func handle<T>(_ call: String, _ window: UInt32? = nil, _ body: () -> T) -> AppReply<T> {
        before(call)
        calls.append(call)
        thread.spend(takes(call))
        if isDead || window.map({ frames[$0] == nil }) == true { return .gone }
        switch fault(call) {
            case nil: return .answer(body())
            case .silentButDone: _ = body(); return .silent
            case .silentAndLost: return .silent
            case .refusedButDone: _ = body(); return .refused
            case .refused: return .refused
        }
    }

    func readFlag() -> AppReply<Bool> {
        let reply = handle("on?") { flag }
        if case .answer(let value) = reply {
            isKnownOn = value
            if value { hasToldOn = true } else if !isOffByWriter { hasToldOn = false }
        }
        return reply
    }
    func setFlag(_ value: Bool) -> AppReply<Void> {
        isKnownOn = value
        let reply = handle(value ? "on" : "off") {
            if !value && flag && !hasToldOn { wasSwitchedOffUnheard = true }
            flag = value
        }
        isOffByWriter = !value
        return reply
    }
    func readFrame(_ window: UInt32) -> AppReply<CGRect> {
        handle("frame\(window)?", window) { frames[window]! }
    }
    func setTopLeft(_ window: UInt32, _ topLeft: Point) -> AppReply<Void> {
        if isKnownOn { writesUnderAKnownFlag += 1 }
        return handle("position\(window)", window) {
            let old = frames[window]!.origin
            if flag && max(abs(old.x - topLeft.x), abs(old.y - topLeft.y)) >= 5 { slides += 1 }
            frames[window]!.origin = topLeft.asCGPoint
        }
    }
    func setSize(_ window: UInt32, _ size: CGSize) -> AppReply<Void> {
        if isKnownOn { writesUnderAKnownFlag += 1 }
        return handle("size\(window)", window) { frames[window]!.size = CGSize(width: max(size.width, smallestWidth), height: size.height) }
    }
}

private final class News: @unchecked Sendable {
    var all: [WriteNews] = []
    func ends(_ write: Int) -> [WriteEnd] {
        all.compactMap { if $0.write == write, case .ended(let end) = $0.what { end } else { nil } }
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

private let parked = CGRect(x: 1511, y: 950, width: 1506, height: 942)
private let corner = WantedFrame(topLeft: Point(x: 1511, y: 950), size: nil)
private let home = WantedFrame(topLeft: Point(x: 3, y: 36), size: CGSize(width: 1506, height: 942))
private let half = WantedFrame(topLeft: Point(x: 3, y: 36), size: CGSize(width: 752, height: 942))
private let otherHalf = WantedFrame(topLeft: Point(x: 758, y: 36), size: CGSize(width: 752, height: 942))
private func rect(_ frame: WantedFrame) -> CGRect { CGRect(origin: frame.topLeft!.asCGPoint, size: frame.size!) }

@Suite
struct AppWriterTest {
    private let thread = ManualThread()
    private let news = News()

    private func make(flag: Bool, isAssisted: Bool = false) -> (FakeApp, AppWriter) {
        let app = FakeApp(thread, flag: flag)
        return (app, AppWriter(app: app, thread: thread, isAssisted: { isAssisted }, news: { [news] in news.all.append($0) }))
    }
    private func calls(_ app: FakeApp, _ body: () -> Void) -> [String] {
        app.calls = []
        body()
        thread.runJobs()
        return app.calls
    }

    // MARK: - The order of requests

    @Test(arguments: [false, true]) func thePositionGoesBeforeTheSizeAndEachIsChecked(_ flag: Bool) {
        let (app, writer) = make(flag: flag)
        let check = flag ? ["on?", "off", "on?"] : ["on?"]
        let sent = calls(app) { writer.ask(1, half) }
        #expect(sent == ["frame1?"] + check + ["position1", "on?", "size1", "frame1?"])
        #expect(app.frames[1] == rect(half) && app.slides == 0)
        #expect(news.all.map(\.what) == [.placed, .ended(.taken(frame: rect(half), refusedSize: nil))])
    }

    @Test func theSizeIsOnlySentIfItChanges() {
        let (app, writer) = make(flag: false)
        #expect(calls(app) { writer.ask(1, home) } == ["frame1?", "on?", "position1", "frame1?"])
        #expect(calls(app) { writer.ask(1, half) } == ["frame1?", "on?", "size1", "frame1?"])
        #expect(calls(app) { writer.ask(1, corner) } == ["frame1?", "on?", "position1", "frame1?"])
        #expect(app.frames[1]?.width == 752)
    }

    @Test func theWindowAskedForFirstMovesFirstAndSizesWaitForAllPositions() {
        let (app, writer) = make(flag: false)
        let sent = calls(app) { writer.ask(2, half); writer.ask(1, otherHalf) }
        #expect(sent.filter { !$0.hasSuffix("?") } == ["position2", "position1", "size2", "size1"])
    }

    @Test func aPositionThatOnlyFitsTheNewSizeIsSentAgain() {
        let (app, writer) = make(flag: true)
        app.before = { [app] call in if call == "size1" { app.frames[1]?.origin.y = 0 } }
        let sent = calls(app) { writer.ask(1, half) }
        #expect(sent.filter { !$0.hasSuffix("?") } == ["off", "position1", "size1", "position1"])
        #expect(app.frames[1] == rect(half))
    }

    // MARK: - The flag

    /// Another program switches it on before any single request. Only right before the position it can't be noticed.
    @Test(arguments: [home, half], 0 ..< 14) func anotherProgramSwitchesItOnOnce(_ wanted: WantedFrame, _ index: Int) {
        for flag in [false, true] {
            let (app, writer) = make(flag: flag)
            var isTheOpenGap = false
            app.before = { [app] call in
                guard app.calls.count == index else { return }
                app.otherProgramSwitchesOn()
                isTheOpenGap = call == "position1"
            }
            writer.ask(1, wanted)
            thread.pass(.seconds(2))
            #expect(app.slides == 0 || isTheOpenGap)
            #expect(app.writesUnderAKnownFlag == 0 && app.frames[1] == rect(wanted))
            #expect(app.flag == (flag || app.calls.count > index) || !app.calls.contains("off"))
            #expect(!writer.owesFlag)
        }
    }

    @Test func anotherProgramSwitchesItOnBeforeEveryRequest() {
        let (app, writer) = make(flag: true)
        app.before = { [app] _ in app.otherProgramSwitchesOn() }
        let sent = calls(app) { writer.ask(1, home) }
        // One check and four more, each with an answer, and then the window has to come all the same
        #expect(sent == ["frame1?"] + (0 ..< 5).flatMap { _ in ["on?", "off"] } + ["position1", "frame1?"])
        #expect(app.writesUnderAKnownFlag == 0)
    }

    @Test func aSlowOffAnswerIsCheckedAgain() {
        let (app, writer) = make(flag: false)
        app.takes = { [app] call in call == "on?" && app.calls.count == 2 ? .milliseconds(3) : .microseconds(100) }
        app.before = { [app] _ in if app.calls.count == 2 { app.otherProgramSwitchesOn() } } // While the read was queued
        #expect(calls(app) { writer.ask(1, home) } == ["frame1?", "on?", "on?", "off", "on?", "position1", "frame1?"])
        #expect(app.slides == 0)
    }

    @Test func noAnswerIsUnknownAndNotOff() {
        let (app, writer) = make(flag: true)
        app.fault = { $0 == "on?" ? .silentButDone : nil }
        #expect(calls(app) { writer.ask(1, home) } == ["frame1?", "on?", "off", "position1", "frame1?"])
        #expect(app.slides == 0)
        // Not even the first question was answered: no more questions, each would take a second
        app.fault = { _ in .silentButDone }
        #expect(calls(app) { writer.ask(1, corner) } == ["frame1?", "off", "position1"])
        #expect(news.all.last?.what == .ended(.failed))
    }

    @Test func itIsGivenBackAQuarterSecondAfterTheLastWrite() {
        let (app, writer) = make(flag: true)
        writer.ask(1, home)
        thread.pass(.milliseconds(200))
        writer.ask(2, home)
        thread.pass(.milliseconds(200))
        #expect(!app.flag && writer.owesFlag && !app.calls.contains("on"))
        thread.pass(.milliseconds(100))
        #expect(app.flag && !writer.owesFlag && app.calls.count { $0 == "on" } == 1)
        app.calls = []
        thread.pass(.seconds(60))
        #expect(app.calls == [])
    }

    @Test func itIsNotSwitchedOnIfItWasOff() {
        let (app, writer) = make(flag: false)
        writer.ask(1, home)
        app.fault = { $0 == "on?" ? .silentButDone : nil }
        writer.ask(2, home)
        thread.pass(.seconds(60))
        #expect(app.calls.contains("off") && !app.calls.contains("on") && !app.flag)
    }

    @Test(arguments: [FakeApp.Fault.silentAndLost, .refused]) fileprivate func givingItBackIsTriedAgain(_ fault: FakeApp.Fault) {
        let (app, writer) = make(flag: true)
        writer.ask(1, home)
        app.fault = { $0 == "on" ? fault : nil }
        thread.pass(.seconds(5))
        #expect(!app.flag && writer.owesFlag)
        // A write in between must not make it wait for the long timer
        app.fault = { _ in nil }
        writer.ask(1, corner)
        thread.pass(.milliseconds(300))
        #expect(app.flag && !writer.owesFlag)
    }

    @Test func voiceOverKeepsIt() {
        let (app, writer) = make(flag: true, isAssisted: true)
        #expect(calls(app) { writer.ask(1, half) } == ["frame1?", "position1", "size1", "frame1?"])
        thread.pass(.seconds(1))
        #expect(app.flag && !app.calls.contains("on"))
    }

    @Test func finishDoesEverythingFirstAndGivesItBackAtOnce() {
        let (app, writer) = make(flag: true)
        let done = Box([String]())
        writer.ask(1, home)
        writer.ask(2, half)
        writer.finish { [app] in done.value = app.calls }
        thread.runJobs()
        #expect(done.value.last == "on" && app.flag)
        #expect(app.frames[1] == rect(home) && app.frames[2] == rect(half))
    }

    @Test func closeEndsEverythingAndGivesItBack() {
        for index in 0 ..< 12 {
            let (app, writer) = make(flag: true)
            news.all = []
            app.before = { [app] _ in if app.calls.count == index { writer.close() } }
            let writes = [writer.ask(1, half), writer.ask(2, half)]
            thread.runJobs()
            writer.close()
            writer.close()
            thread.runJobs()
            #expect(app.flag && !writer.owesFlag, "\(index)")
            #expect(writes.allSatisfy { news.ends($0).count == 1 })
            let late = writer.ask(1, home)
            app.calls = []
            thread.pass(.seconds(60))
            #expect(news.ends(late) == [.gone] && app.calls == [])
        }
    }

    // MARK: - Answers

    @Test func theNewestFrameWins() {
        let (app, writer) = make(flag: true)
        let first = writer.ask(1, half), second = writer.ask(1, otherHalf)
        #expect(news.ends(first) == [.replaced])
        thread.runJobs()
        #expect(news.ends(second) == [.taken(frame: rect(otherHalf), refusedSize: nil)])
        #expect(app.calls.count { $0 == "position1" } == 1)
    }

    @Test func aFrameReplacedAtAnyRequestIsNotContinued() {
        for index in 0 ..< 12 {
            let (app, writer) = make(flag: true)
            news.all = []
            let second = Box<Int?>(nil)
            app.before = { [app] _ in if app.calls.count == index { second.value = writer.ask(1, corner) } }
            let first = writer.ask(1, half)
            thread.pass(.seconds(1))
            #expect(news.ends(first).count == 1)
            if let second = second.value {
                #expect(news.ends(second).count == 1 && app.frames[1]?.origin == parked.origin)
            }
            #expect(app.flag && app.slides == 0)
        }
    }

    /// The app said "on" to a write that was replaced meanwhile, and nothing to the next one.
    @Test func anAnswerToAReplacedWriteIsRemembered() {
        let (app, writer) = make(flag: true)
        app.before = { [app] call in if call == "on?", app.calls.count == 1 { writer.ask(1, half) } }
        app.fault = { [app] call in call == "on?" && app.calls.count > 2 ? .silentButDone : nil }
        writer.ask(1, home)
        thread.pass(.seconds(3))
        #expect(app.calls.contains("off") && app.flag)
    }

    @Test func theSameFrameIsNotAskedForTwice() {
        let (app, writer) = make(flag: true)
        let first = writer.ask(1, half)
        #expect(writer.ask(1, half) == first)
        thread.runJobs()
        #expect(app.calls.count { $0 == "position1" } == 1 && news.ends(first).count == 1)
        var again = 0
        #expect(calls(app) { again = writer.ask(1, half) } == ["frame1?"])
        #expect(again != first && news.ends(again) == news.ends(first))
        // Somebody moved it: now it is worth asking again
        app.frames[1]?.origin.x = 300
        #expect(calls(app) { writer.ask(1, half) }.contains("position1"))
    }

    @Test func aRefusedSizeIsReportedAndNotSentAgainEvenAfterParking() {
        let (app, writer) = make(flag: true)
        app.smallestWidth = 820
        let took = CGRect(x: 3, y: 36, width: 820, height: 942)
        let refused = WriteEnd.taken(frame: took, refusedSize: took.size)
        #expect(calls(app) { writer.ask(1, half) }.contains("size1"))
        #expect(news.all.last?.what == .ended(refused))
        #expect(calls(app) { writer.ask(1, half) } == ["frame1?"])
        #expect(news.all.last?.what == .ended(refused))
        _ = calls(app) { writer.ask(1, corner) }
        let back = calls(app) { writer.ask(1, half) }
        #expect(back.contains("position1") && !back.contains("size1"))
        #expect(news.all.last?.what == .ended(refused))
        // Another frame, another size of its own, or `forget` make it a new question
        #expect(calls(app) { writer.ask(1, otherHalf) }.contains("size1"))
        writer.forget(1)
        #expect(calls(app) { writer.ask(1, otherHalf) }.contains("size1"))
        app.frames[1]?.size.width = 1000
        #expect(calls(app) { writer.ask(1, otherHalf) }.contains("size1"))
    }

    @Test func aWindowThatDidNotMoveGetsTheNextRequest() {
        let (app, writer) = make(flag: false)
        app.before = { [app] call in if call == "position1" { app.frames[1]?.origin = parked.origin } }
        let lost = Box(true)
        app.fault = { call in
            defer { if call == "position1" { lost.value = false } }
            return call == "position1" && lost.value ? .refused : nil
        }
        let first = writer.ask(1, home)
        thread.runJobs()
        #expect(news.ends(first) == [.failed])
        #expect(calls(app) { writer.ask(1, home) }.contains("position1"))
        #expect(app.frames[1] == rect(home))
    }

    /// Some apps answer with an error and do it all the same.
    @Test func anErrorIsNotBelievedBeforeLooking() {
        let (app, writer) = make(flag: true)
        app.fault = { ["position1", "size1", "off", "on"].contains($0) ? .refusedButDone : nil }
        let write = writer.ask(1, half)
        thread.pass(.seconds(1))
        #expect(news.ends(write) == [.taken(frame: rect(half), refusedSize: nil)])
        #expect(app.flag && !writer.owesFlag && app.slides == 0)
    }

    /// Its answer still names the corner, but the window is about to come out of it.
    @Test func aWindowIsParkedAgainWhenItsAppIsLate() {
        let (app, writer) = make(flag: true)
        let late = Box<CGPoint?>(nil)
        app.before = { [app] call in
            switch call {
                case "position1" where late.value == nil:
                    late.value = home.topLeft?.asCGPoint
                    writer.ask(1, corner)
                case "frame1?" where late.value != nil && app.calls.count { $0 == "position1" } == 1:
                    app.frames[1]?.origin = parked.origin // It hasn't got to the position yet
                case "position1":
                    app.frames[1]?.origin = late.value! // Now it has, and then comes the next one
                default: break
            }
        }
        writer.ask(1, home)
        thread.runJobs()
        #expect(app.calls.count { $0 == "position1" } == 2 && app.frames[1]?.origin == parked.origin)
        // Seen there, so it isn't sent a third time
        #expect(calls(app) { writer.ask(1, corner) } == ["frame1?"])
    }

    @Test func aWindowThatIsGoneDoesNotStopTheOthers() {
        let (app, writer) = make(flag: true)
        app.frames[1] = nil
        let first = writer.ask(1, home), second = writer.ask(2, home)
        thread.pass(.seconds(1))
        #expect(news.ends(first) == [.gone] && app.frames[2] == rect(home) && app.flag)
        #expect(news.ends(second) == [.taken(frame: rect(home), refusedSize: nil)])
    }

    /// While a border is dragged, the next frame can come before the app gets to the size of the last one.
    @Test func aWindowThatGetsNewFramesAllTheTimeStillGetsSizes() {
        let (app, writer) = make(flag: false)
        let count = Box(0)
        app.before = { call in
            guard call == "size1", count.value < 50 else { return }
            count.value += 1
            let width = 900 - CGFloat(count.value) * 5
            writer.ask(1, WantedFrame(topLeft: Point(x: 3, y: 36), size: CGSize(width: width, height: 942)))
            writer.ask(2, WantedFrame(topLeft: Point(x: 3 + width, y: 36), size: CGSize(width: 1503 - width, height: 942)))
        }
        writer.ask(1, half)
        writer.ask(2, otherHalf)
        thread.runJobs()
        #expect(count.value == 50 && app.calls.count { $0 == "size2" } > 10)
    }

    /// An app that is slower than the frames it is asked for must still answer the engine's other questions.
    @Test func otherJobsGetATurn() {
        let (app, writer) = make(flag: false)
        app.takes = { _ in .milliseconds(30) }
        let order = Box([Int]()), x = Box(CGFloat(100))
        app.before = { [app] _ in
            guard app.calls.count < 200 else { return }
            x.value += 10
            writer.ask(1, WantedFrame(topLeft: Point(x: x.value, y: 36), size: nil))
        }
        writer.ask(1, home)
        thread.run { [app] in order.value.append(app.calls.count) }
        thread.runJobs()
        #expect(app.calls.count >= 200 && order.value.count == 1 && order.value[0] < 20)
    }

    // MARK: - Every order

    @Test func randomOrders() {
        var unheard = 0
        for seed in 1 ... 10_000 as ClosedRange<UInt64> {
            var random = Seeded(seed)
            let thread = ManualThread(), news = News()
            let app = FakeApp(thread, flag: random.chance(70))
            let writer = AppWriter(app: app, thread: thread, isAssisted: { false }, news: { news.all.append($0) })
            var writes: Set<Int> = []
            let faults = random.chance(50) ? 0 : random.next(40), switches = random.next(30)
            var isClosed = false
            var smallest = CGFloat(0)
            if random.chance(20) { smallest = 820 }
            app.smallestWidth = smallest

            func act(_ random: inout Seeded) {
                let window = UInt32(random.next(3) + 1)
                switch random.next(100) {
                    case ..<70: writes.insert(writer.ask(window, [corner, home, half, otherHalf][random.next(4)]))
                    case ..<78: writer.withdraw(window)
                    case ..<82: writer.forget(random.chance(50) ? window : nil)
                    case ..<88: writer.finish()
                    case ..<90: app.frames[window] = nil
                    case ..<91: app.isDead = true
                    case ..<92: isClosed = true; writer.close()
                    default: app.frames[window]?.origin.x += 40 // The user
                }
            }
            var isActing = false
            app.before = { _ in
                if random.chance(switches) { app.otherProgramSwitchesOn() }
                if !isActing && random.chance(15) { isActing = true; act(&random); isActing = false }
            }
            app.takes = { _ in random.chance(10) ? .milliseconds(5) : .microseconds(100) }
            app.fault = { _ in
                guard random.chance(faults) else { return nil }
                // Nobody is left to try again after `close`. A late answer still means that it was done.
                return isClosed ? [.silentButDone, .refusedButDone][random.next(2)] : FakeApp.Fault.allCases[random.next(4)]
            }
            for _ in 0 ..< random.next(12) + 1 {
                act(&random)
                switch random.next(3) {
                    case 0: thread.runJobs()
                    case 1: thread.pass(.milliseconds(random.next(400)))
                    default: break
                }
            }
            // How it ends: quit, the app dies or is let go, or nothing special
            app.before = { _ in }
            switch random.next(4) {
                case 0: app.fault = { _ in nil }; writer.finish()
                case 1: app.isDead = true; writer.close()
                case 2: app.fault = { _ in nil }; writer.close()
                default: thread.runJobs(); app.fault = { _ in nil }
            }
            thread.pass(.seconds(120))

            #expect(app.writesUnderAKnownFlag == 0, "seed \(seed)")
            #expect(writes.allSatisfy { news.ends($0).count == 1 }, "seed \(seed)")
            #expect(Set(news.all.map(\.write)).isSubset(of: writes), "seed \(seed)")
            if !app.isDead {
                #expect(!writer.owesFlag, "seed \(seed)")
                if app.wasSwitchedOffUnheard { unheard += 1 } else {
                    #expect(app.flag == app.hasEverBeenOn, "seed \(seed) \(app.calls.suffix(12))")
                }
            }
            app.before = { _ in }
        }
        // The one case that can't be repaired. It needs an app that answered nothing since the flag went on.
        #expect(unheard < 500, "\(unheard)")
    }

    // MARK: - Real threads

    @Test func aStuckAppDoesNotDelayAnother() async {
        let slow = LoopThread(), fast = LoopThread()
        let release = DispatchSemaphore(value: 0)
        let (ends, end) = AsyncStream.makeStream(of: String.self)
        let slowApp = FakeApp(ManualThread(), flag: true), fastApp = FakeApp(ManualThread(), flag: true)
        slowApp.before = { [slowApp] _ in if slowApp.calls.isEmpty { end.yield("stuck"); release.wait() } }
        let slowWriter = AppWriter(app: slowApp, thread: slow.writerThread, isAssisted: { false }) { if case .ended = $0.what { end.yield("slow") } }
        let fastWriter = AppWriter(app: fastApp, thread: fast.writerThread, isAssisted: { false }) { if case .ended = $0.what { end.yield("fast") } }
        slowWriter.ask(1, half)
        var order: [String] = []
        for await name in ends {
            order.append(name)
            if name == "stuck" { fastWriter.ask(1, half) }
            if name == "fast" { release.signal() }
            if name == "slow" { break }
        }
        #expect(order == ["stuck", "fast", "slow"])
        // The real timer gives the flag back
        while fastWriter.owesFlag || slowWriter.owesFlag { try? await Task.sleep(for: .milliseconds(10)) }
        for (writer, thread) in [(slowWriter, slow), (fastWriter, fast)] {
            writer.close()
            thread.stop()
        }
    }
}

private final class LoopThread: @unchecked Sendable {
    private let thread: Thread
    var writerThread: RunLoopWriterThread { RunLoopWriterThread(thread: thread) }
    init() {
        thread = Thread {
            RunLoop.current.add(Port(), forMode: .common)
            CFRunLoopRun()
        }
        thread.start()
    }
    func stop() { writerThread.run { CFRunLoopStop(CFRunLoopGetCurrent()) } }
}

private struct Seeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next(_ limit: Int) -> Int {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(limit))
    }
    mutating func chance(_ percent: Int) -> Bool { next(100) < percent }
}
