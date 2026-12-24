@testable import AppBundle
import AppKit
import Common
import Testing

@Suite(.serializedGlobally) @MainActor struct OneMacTest {
    @Test func aWriterMovesAWindow() async {
        let mac = FakeMac([.wide], seed: 1)
        let app = mac.makeApp("a", FakeApp.Traits(cost: .steady(1.ms), showsAfter: 5.ms ... 5.ms), flag: true)
        let window = mac.makeWindow(app, CGRect(x: 100, y: 100, width: 600, height: 400))
        let writer = AppWriter(app: app, thread: app.thread, isAssisted: { false }) { _ in }
        await mac.pass(10.ms)
        _ = writer.ask(window.id, WantedFrame(topLeft: Point(x: 0, y: 25), size: CGSize(width: 800, height: 900)))
        await mac.pass(1000.ms)
        #expect(window.shown == CGRect(x: 0, y: 25, width: 800, height: 900))
        #expect(app.flag)
        #expect(!writer.owesFlag)
        mac.finish()
    }

    @Test(arguments: Contestant.allCases) func aPlainSwitch(_ contestant: Contestant) async {
        let sequence = MacSequence(world: .perfect(), steps: [.key("workspace 2"), .wait(1000), .key("workspace 3"), .wait(40), .key("workspace 1"), .wait(1000)])
        let outcome = await sequence.run(contestant, isTraced: true)
        print("\(contestant)\n\(outcome.log)\n\(outcome.findings)\n\(outcome.times)")
    }
}
