@testable import AppBundle
import AppKit
import Common
import Testing

/// The checks that 3.0 has to pass (rows 1 to 7 and 10 of its table), on a Mac with the delays measured on a real one: apps that
/// answer in 0.3 to 4 ms and show it up to 8 ms later, a browser that draws for a while, a chat app that comes to the front late,
/// a terminal with whole character cells, and other programs that switch `AXEnhancedUserInterface` on. The time is made up, so a
/// busy computer changes nothing here.
@Suite(.serializedGlobally) @MainActor struct CheckTableTest {
    private static func measured(_ seed: UInt64) -> MacWorld {
        func app(_ cost: FakeApp.Cost, comes: ClosedRange<Micro> = 5.ms ... 20.ms, _ more: (inout FakeApp.Traits) -> Void = { _ in }) -> MacWorld.App {
            var traits = FakeApp.Traits(cost: cost, showsAfter: 0 ... 8.ms, comesAfter: comes, tellsAfter: 0 ... 3.ms)
            traits.leavesWithLastWindow = false
            more(&traits)
            return MacWorld.App(traits: traits, flag: true)
        }
        let plain = app(.steady(300))
        let browser = app(.steady(1.ms)) { ($0.resizesAfter, $0.draws, $0.errsOnFlag) = (10.ms ... 65.ms, 10.ms, true) }
        let chat = app(.steady(4.ms), comes: 30.ms ... 80.ms) { ($0.flagInFront, $0.smallest) = (5.ms ... 80.ms, CGSize(width: 500, height: 400)) }
        let terminal = app(.steady(500)) { $0.cell = CGSize(width: 8, height: 17) }
        let editor = app(.spiky(300, 20.ms, oneIn: 50)) { $0.flagInFront = 5.ms ... 80.ms }
        var habits = FakeMac.Habits()
        (habits.programComesAfter, habits.readsList, habits.thinks) = (1.ms ... 15.ms, 1.ms ... 3.ms, 300 ... 2.ms)
        return MacWorld(seed: seed, displays: seed % 2 == 0 ? [.wide, .right] : [.wide], habits: habits, apps: [plain, browser, chat, terminal, editor],
                        windows: (0 ..< 9).map { MacWorld.Window(app: $0 % 5, workspace: $0 % 4 + 1) })
    }

    /// Ten Macs, and ten switches on each.
    @Test func hundredSwitches() {
        var times = SwitchTimes()
        for seed in 1 ... 10 as ClosedRange<UInt64> {
            var random = BenchRandom(seed: seed), last = 1
            let steps = (0 ..< 10).flatMap { _ -> [MacStep] in
                last = random.pick((1 ... 4).filter { $0 != last })
                return [.key("workspace \(last)"), .wait(1500)]
            }
            let sequence = MacSequence(world: Self.measured(seed), steps: steps), outcome = sequence.run()
            // No bare desktop, no slides, one write for each window, the right window with the keys, nothing old on top
            #expect(outcome.findings.isEmpty, "Mac \(seed): \(steps)")
            times += outcome.times
        }
        func limit(_ name: String, _ all: [Micro], median: Micro? = nil, _ p95: Micro) {
            let sorted = all.sorted()
            #expect(sorted.count >= 40, "\(name)")
            guard !sorted.isEmpty else { return }
            if let median { #expect(sorted[sorted.count / 2] <= median, "\(name), median") }
            #expect(sorted[min(sorted.count - 1, sorted.count * 95 / 100)] <= p95, "\(name), 95 of 100")
        }
        limit("the first new window", times.firstNew, median: 65.ms, 100.ms)
        limit("the last new window after the first", times.lastNew, 60.ms)
        limit("the old ones gone after the first new one", times.oldGone, 100.ms)
        limit("the keys", times.keys, median: 60.ms, 100.ms)
        #expect(times.taken.isEmpty)
        if ProcessInfo.processInfo.environment["WM_CASE_LOGS"] != nil { print(times.text) }
    }

    /// The last key wins, whatever the apps on the way do.
    @Test(arguments: [[4, 3, 2, 1, 4], [1, 2, 3], [1, 2, 1], [2, 3], [3, 1, 3]], [40, 60, 120]) func bursts(_ keys: [Int], _ pause: Int) {
        for seed in 1 ... 4 as ClosedRange<UInt64> {
            let steps = keys.flatMap { [MacStep.key("workspace \($0)"), .wait(pause)] } + [.wait(1500)]
            #expect(MacSequence(world: Self.measured(seed), steps: steps).run().findings.isEmpty, "Mac \(seed)")
        }
    }

    /// An app says that it is in front up to a second after it is. That changes nothing, and a real click or Cmd-Tab is followed.
    @Test(arguments: [0, 50, 200, 500, 1000]) func lateReports(_ late: Int) {
        for seed in 1 ... 5 as ClosedRange<UInt64> {
            var world = Self.measured(seed)
            for index in world.apps.indices { world.apps[index].traits.tellsAfter = late.ms ... late.ms }
            let switches = [MacStep.key("workspace 2"), .wait(60), .key("workspace 3"), .wait(1500)]
            #expect(MacSequence(world: world, steps: switches + [.key("workspace 1"), .wait(2500)]).run().findings.isEmpty, "Mac \(seed)")
            #expect(MacSequence(world: world, steps: switches + [.pick(app: Int(seed) % 5, isDock: false), .wait(2500)]).run().findings.isEmpty, "Mac \(seed), Cmd-Tab")
            #expect(MacSequence(world: world, steps: switches + [.click(Int(seed)), .wait(2500)]).run().findings.isEmpty, "Mac \(seed), a click")
        }
    }
}
