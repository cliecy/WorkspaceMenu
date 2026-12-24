@testable import AppBundle
import AppKit
import Common
import Testing

/// Who has the focus after quick keys, late apps, clicks and Cmd-Tab, on the bench. The rules without the engine around
/// them are in `FocusRequestsTest`.
@MainActor
@Suite(.serializedGlobally)
struct FocusBenchTest {
    /// One window on each workspace, all visited once, the last one showing. What macOS reports starts refreshes.
    private func bench(_ names: [String], _ displays: [BenchDisplay] = .one) async throws -> PassBench {
        let bench = try await PassBench(displays)
        for name in names { bench.window("w\(name)", on: name) }
        for name in names { try await bench.show(name) }
        bench.refreshesFollow = true
        return bench
    }

    private func press(_ names: [String], every gap: Int, _ bench: PassBench) async {
        for name in names { bench.command("workspace \(name)"); await bench.pass(gap) }
    }

    private func expectEnd(_ name: String, _ bench: PassBench, _ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let model = globalFocus.workspace.name, front = bench.mac.front?.label
        #expect(model == name && front == "w\(name)", "\(what): the model is on \(model), \(front ?? "nothing") is in front\n\(bench.log.text)", sourceLocation: sourceLocation)
    }

    private static let bursts: [(keys: [String], gap: Int)] = [
        (["4", "3", "2", "1", "9"], 40), (["1", "2", "3"], 40), (["1", "2", "1"], 40), (["1", "2", "3"], 120), (["1", "2", "1"], 60),
    ]
    private static let delays = [0, 5, 20, 39, 40, 41, 60, 100, 160, 250, 400, 499, 500, 501, 700, 959, 1000]

    // MARK: - The last key wins

    @Test func anyAppOfABurstComesLate() async throws {
        for (keys, gap) in Self.bursts {
            let others = Set(keys).union(["5"]).sorted()
            for late in Set(keys).sorted() {
                for delay in Self.delays {
                    let bench = try await bench(others)
                    bench.app("w\(late)").comesToFrontAfter = delay
                    await press(keys, every: gap, bench)
                    try await bench.settle()
                    expectEnd(keys.last!, bench, "\(keys) every \(gap) ms, the app of \(late) comes \(delay) ms late")
                    try await bench.finish()
                }
            }
        }
    }

    @Test func allAppsOfABurstComeLateInAnyOrder() async throws {
        var random = BenchRandom(seed: 1)
        for _ in 0 ..< 60 {
            let (keys, gap) = random.pick(Self.bursts)
            let bench = try await bench(Set(keys).union(["5"]).sorted())
            var text = "\(keys) every \(gap) ms"
            for key in Set(keys).sorted() {
                let app = bench.app("w\(key)")
                app.comesToFrontAfter = random.number(0 ... 1000)
                app.answers = .after(random.pick([0, 0, 15, 80, 150]))
                text += ", w\(key) comes after \(app.comesToFrontAfter) and answers in \(app.answers)"
            }
            await press(keys, every: gap, bench)
            try await bench.settle()
            expectEnd(keys.last!, bench, text)
            try await bench.finish()
        }
    }

    /// Bench seeds 4, 24, 28 …: the older command waits for the slow app in front, the newer one doesn't.
    @Test(arguments: [80, 300]) func anOlderCommandThatWaitsLonger(answersIn: Int) async throws {
        let bench = try await bench(["4", "2", "1", "3"])
        bench.app("w3").answers = .after(answersIn)
        bench.command("workspace 1") // Asks the slow app in front
        await bench.pass(1)
        bench.click(bench.windows[3])
        bench.app("w4").comesToFrontAfter = 0
        bench.command("workspace 2")
        await bench.pass(5)
        bench.command("workspace 4")
        try await bench.settle()
        expectEnd("4", bench, "w3 answers in \(answersIn) ms")
        try await bench.finish()
    }
}
