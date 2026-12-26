@testable import AppBundle
import AppKit
import Common
import Testing

@Suite(.serializedGlobally) @MainActor struct OneMacTest {
    @Test func aWriterMovesAWindow() {
        let mac = FakeMac([.wide], seed: 1)
        let app = mac.makeApp("a", FakeApp.Traits(cost: .steady(1.ms), showsAfter: 5.ms ... 5.ms), flag: true)
        let window = mac.makeWindow(app, CGRect(x: 100, y: 100, width: 600, height: 400))
        let writer = AppWriter(app: app, thread: app.thread, isAssisted: { false }) { _ in }
        mac.pass(10.ms)
        _ = writer.ask(window.id, WantedFrame(topLeft: Point(x: 0, y: 25), size: CGSize(width: 800, height: 900)))
        mac.pass(1000.ms)
        #expect(window.shown == CGRect(x: 0, y: 25, width: 800, height: 900))
        #expect(app.flag)
        #expect(!writer.owesFlag)
        app.thread.finish()
    }

    /// Nothing ends a slide: a place asked for meanwhile is lost, also with the flag off.
    @Test(arguments: [0, 100, 230, 300]) func aSlideEndsWhereItWasGoing(_ pause: Int) {
        let mac = FakeMac([.wide], seed: 1)
        let app = mac.makeApp("a", FakeApp.Traits(cost: .steady(1.ms), showsAfter: 5.ms ... 5.ms), flag: true)
        let window = mac.makeWindow(app, CGRect(x: 100, y: 100, width: 600, height: 400)), id = window.id
        mac.pass(10.ms)
        app.thread.run { _ = app.setTopLeft(id, Point(x: 900, y: 100), limit: .seconds(1)) }
        mac.pass(pause.ms)
        app.thread.run {
            _ = app.setFlag(false, limit: .seconds(1))
            _ = app.setTopLeft(id, Point(x: 100, y: 100), limit: .seconds(1))
        }
        mac.pass(1000.ms)
        #expect(window.shown.minX == (pause < 250 ? 900 : 100) && window.own == window.shown)
        app.thread.finish()
    }

    /// As a run loop takes them on a real Mac.
    @Test func manyNoticesKeepNoJobWaiting() {
        final class Log: @unchecked Sendable { var lines: [String] = [] }
        let mac = FakeMac([.wide], seed: 1), log = Log()
        let app = mac.makeApp("a", FakeApp.Traits(cost: .steady(1.ms)), flag: false), thread = app.thread
        for number in 1 ... 3 {
            thread.hears {
                thread.spend(10.ms)
                log.lines.append("notice \(number)")
            }
        }
        mac.pass(5.ms)
        for number in 1 ... 2 { thread.run { log.lines.append("job \(number)") } }
        mac.pass(100.ms)
        #expect(log.lines == ["notice 1", "job 1", "job 2", "notice 2", "notice 3"])
        thread.finish()
    }

    /// The five columns of the owner's screen, and which of them can have the focus without an empty part. With a display at the right the first one can't:
    /// the second column would show 458 of its 956 points there.
    @Test func whatFillsARow() {
        func row(_ focus: Int, left: Bool = false, right: Bool = false, cuts: Bool = true) -> EmptyRow {
            var end: CGFloat = 3
            let columns = [1456, 956, 1756, 1856, 1556].map { width -> EmptyRow.Column in
                defer { end += width + 3 }
                return .init(left: end, right: end + width, reach: end + width)
            }
            // The focused one stands at the left end, and every other column that would show is parked
            let shown = columns.enumerated().map { index, column in
                var column = column.moved(by: 3 - columns[focus].left)
                column.isSeen = index == focus
                return column
            }
            return EmptyRow(columns: shown, focus: focus, view: 3 ... 1917, display: 0 ... 1920, gap: 3, isLeftShared: left, isRightShared: right, isCut: cuts)
        }
        #expect((0 ..< 5).map { row($0).empty.count } == [1, 1, 1, 1, 1])
        #expect((0 ..< 5).map { row($0).way != nil } == [true, true, true, true, true])
        #expect((0 ..< 5).map { row($0, right: true).way != nil } == [false, true, true, true, true])
        #expect((0 ..< 5).map { row($0, left: true).way != nil } == [true, true, true, true, false])
        // To the edge with the other display, but for a gap
        #expect(row(2, right: true).way == 155 && row(3, right: true).way == 55)
        // Without separate Spaces no column may hang over to the other display
        #expect(row(1, right: true, cuts: false).way == 955)
        #expect(row(1, left: true, right: true, cuts: false).way == nil)
    }

    @Test func aPlainSwitch() {
        let sequence = MacSequence(world: .perfect(), steps: [.key("workspace 2"), .wait(1000), .key("workspace 3"), .wait(40), .key("workspace 1"), .wait(1000)])
        let outcome = sequence.run(isTraced: true)
        #expect(outcome.findings.isEmpty, "\(outcome.findings)\n\(outcome.log)")
    }

    /// Nothing is left over from the run before. Else a seed is red here and green there, and nobody finds out why.
    @Test(arguments: [(10_133, 400), (20_007, 30), (30_004, 30)] as [(UInt64, Int)]) func aRunIsTheSameAfterOtherRuns(_ seed: UInt64, _ pace: Int) {
        func lines(_ seed: UInt64) -> [Substring] {
            var sequence = MacSequence(seed: seed)
            sequence.world.breath = pace.ms
            (sequence.world.habits.holdsCommandFor, sequence.world.habits.keepsCommand) = (2000.ms, true)
            return sequence.run(isTraced: true).log.split(separator: "\n")
        }
        _ = lines(1)
        let before = lines(seed)
        for other in [10_131, 20_004, 30_011] as [UInt64] { _ = lines(other) }
        let after = lines(seed), first = zip(before, after).enumerated().first { $1.0 != $1.1 }
        #expect(first == nil && before.count == after.count, "line \(first?.offset ?? 0) of \(before.count) and \(after.count):\n\(before[max(0, (first?.offset ?? 0) - 12)...].prefix(18).joined(separator: "\n"))\n--- after others:\n\(after[max(0, (first?.offset ?? 0) - 12)...].prefix(18).joined(separator: "\n"))")
    }

    /// The engine's `close` reaches the window while the person still presses the keys for its next tab.
    @Test(arguments: [nil, 100.ms]) func aWindowGoesBeforeItsTabChanges(_ holding: Micro?) {
        var world = MacWorld.perfect()
        for index in world.apps.indices { world.apps[index].traits.cost = .steady(20.ms) }
        world.habits.holdsCommandFor = holding
        let run = MacRun(world), window = run.mac.keyWindow
        run.does("close; changeTab -1; wait 1000")
        #expect(window?.place == .closed)
        #expect(run.mac.windows.count == world.windows.count)
        _ = run.end()
    }
}
