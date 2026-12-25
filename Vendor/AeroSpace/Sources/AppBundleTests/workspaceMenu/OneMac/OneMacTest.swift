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

    /// The window still slides to where it was asked to go first.
    @Test(arguments: [0, 100, 230, 300]) func theLastPlaceStays(_ pause: Int) {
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
        #expect(window.shown.minX == 100 && window.own == window.shown)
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

    @Test func aPlainSwitch() {
        let sequence = MacSequence(world: .perfect(), steps: [.key("workspace 2"), .wait(1000), .key("workspace 3"), .wait(40), .key("workspace 1"), .wait(1000)])
        let outcome = sequence.run(isTraced: true)
        #expect(outcome.findings.isEmpty, "\(outcome.findings)\n\(outcome.log)")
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
