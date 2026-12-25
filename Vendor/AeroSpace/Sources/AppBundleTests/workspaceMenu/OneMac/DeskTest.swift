import AppKit
import Common
import Testing
@testable import AppBundle

/// One to four displays in any arrangement, with direction keys, fingers on a scrolling row, mouse buttons that stand for shortcuts, and tabs
/// that change by themselves.
@Suite(.serializedGlobally) @MainActor struct DeskTest {
    /// On a Mac where everything happens at once the engine and `DirectionRule` go the same way, on every desk.
    @Test(arguments: 1 ... 40) func everyKeyLeadsWhereTheRuleSays(_ number: Int) {
        var world = MacWorld.desk(MacSequence.desks + UInt64(number))
        world.makePerfect()
        var random = BenchRandom(seed: UInt64(number)), steps: [MacStep] = []
        for _ in 0 ..< 60 {
            let command = random.pick(["focus --boundaries all-monitors-outer-frame", "focus --boundaries all-monitors-outer-frame", "focus --boundaries all-monitors-outer-frame",
                                       "move --boundaries all-monitors-outer-frame", "swap", "focus-monitor", "move-node-to-monitor --focus-follows-window"])
            steps += [.key("\(command) \(random.pick(["left", "down", "up", "right"]))"), .wait(random.pick([100, 400, 400, 400, 11_000]))]
        }
        let outcome = MacSequence(world: world, steps: steps).run(isTraced: true)
        #expect(outcome.findings.isEmpty, "\(outcome.findings)")
    }

    /// With everything that apps and people do.
    @Test func randomDesks() {
        for seed in MacSequence.desks + 1 ... MacSequence.desks + 40 {
            let found = MacSequence(seed: seed).run().faults
            #expect(found.isEmpty, "Seed \(seed). To see it: WM_HUNT_LOOK=\(seed)")
        }
    }
}

extension MacWorld {
    /// The desk stays, and nothing takes any time.
    fileprivate mutating func makePerfect() {
        let hasSeparateSpaces = habits.hasSeparateSpaces
        habits = FakeMac.Habits()
        habits.hasSeparateSpaces = hasSeparateSpaces
        apps = apps.map { _ in App() }
        for index in windows.indices { windows[index].tabs = 1 }
        least = 0
    }
}
