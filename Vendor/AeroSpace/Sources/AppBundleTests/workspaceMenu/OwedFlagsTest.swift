@testable import AppBundle
import AppKit
import Common
import Testing

/// J2, seeds 60062 and 60010. The program crashes between "off" and "on", and the next start gives the flags back.
@Suite struct OwedFlagsTest {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("owed-flags-\(UUID().uuidString)/owed-flags")
    private func process(_ pid: pid_t) -> OwedFlags.Process { OwedFlags.Process(pid: pid, started: 1_766_700_000_123_456 + UInt64(pid)) }
    /// All of them still run.
    private func start() -> OwedFlags { OwedFlags(file: file) { process($0) } }

    private func writer(_ app: FakeWriterApp, _ clock: FakeClock, _ flags: OwedFlags, _ pid: pid_t) -> AppWriter {
        AppWriter(app: app, thread: clock, isAssisted: { false }, debt: flags.debt(of: process(pid)), news: { _ in })
    }
    private let home = WantedFrame(topLeft: Point(x: 3, y: 36), size: nil)
    private func app(_ clock: FakeClock, flag: Bool = true) -> FakeWriterApp {
        FakeWriterApp(clock, flag: flag, windows: [1: CGRect(x: 1511, y: 950, width: 1506, height: 942)])
    }

    /// The crash comes after every number of milliseconds, before, between and after the requests.
    @Test func theNextStartGivesBackWhatACrashLeft() {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var left = 0
        for moment in 0 ... 300 {
            let clock = FakeClock(), app = app(clock)
            app.takes = { _ in .milliseconds(3) }
            let old = writer(app, clock, start(), 7)
            clock.pass(.seconds(1))
            old.ask(1, home)
            clock.pass(.milliseconds(moment))
            // It is gone: nothing of it runs any more
            clock.crash()
            if !app.flag { left += 1 }
            let new = writer(app, clock, start(), 7)
            clock.pass(.seconds(2))
            #expect(app.flag && !new.owesFlag, "\(moment)")
            #expect(start().pids.isEmpty, "\(moment)")
        }
        #expect(left > 200)
    }

    /// Its windows get their places first, without a slide, and nobody has to write anything for the flag to come back.
    @Test func theNextWriterTreatsItAsItsOwn() {
        let clock = FakeClock(), app = app(clock, flag: false)
        let writer = AppWriter(app: app, thread: clock, isAssisted: { false }, debt: .init(isOwed: true), news: { _ in })
        writer.ask(1, home)
        clock.pass(.milliseconds(100))
        #expect(app.slides == 0 && !app.flag && app.frames[1]?.origin == CGPoint(x: 3, y: 36))
        clock.pass(.seconds(1))
        #expect(app.flag && !writer.owesFlag)
    }

    @Test func anAppThatNeverHadItDoesNotGetIt() {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let clock = FakeClock(), app = app(clock, flag: false)
        writer(app, clock, start(), 7).ask(1, home)
        clock.pass(.seconds(1))
        #expect(start().pids.isEmpty)
        let next = writer(app, clock, start(), 7)
        clock.pass(.seconds(1))
        #expect(!app.flag && !next.owesFlag)
    }

    /// The Mac has given the number to another app since then.
    @Test func anotherAppWithTheSameNumberOwesNothing() {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        start().debt(of: process(7)).note(true)
        #expect(start().pids == [7] && start().debt(of: process(7)).isOwed)
        #expect(!start().debt(of: OwedFlags.Process(pid: 7, started: 5)).isOwed)
        #expect(OwedFlags(file: file) { OwedFlags.Process(pid: $0, started: 5) }.pids.isEmpty)
        #expect(OwedFlags(file: file) { _ in nil }.pids.isEmpty)
    }

    /// Places in the file are used again, and what somebody else has put there does no harm.
    @Test func theFileStaysSmall() throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let flags = start()
        for round in 1 ... 50 {
            for pid in 1 ... 3 { flags.debt(of: process(pid_t(round * 10 + pid))).note(true) }
            for pid in 1 ... 3 where round < 50 || pid == 2 { flags.debt(of: process(pid_t(round * 10 + pid))).note(false) }
        }
        #expect(start().pids == [501, 503])
        #expect(try Data(contentsOf: file).count == 48)
        for junk in [Data(), Data([1, 2, 3]), Data(repeating: 0xFF, count: 100), Data("{\"windows\": []}".utf8)] {
            try junk.write(to: file)
            #expect(start().pids.isEmpty)
        }
    }

    @Test func aProcessKeepsItsStart() throws {
        let mine = try #require(OwedFlags.Process(living: getpid()))
        #expect(mine == OwedFlags.Process(living: getpid()) && mine.started > 1_600_000_000_000_000)
        #expect(OwedFlags.Process(living: -5) == nil)
    }
}
