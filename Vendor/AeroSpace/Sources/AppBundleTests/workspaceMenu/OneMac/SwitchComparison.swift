@testable import AppBundle
import AppKit
import Common
import Testing

/// Random sequences on every contestant, with the same seeds. To look at one:
///
///     WM_JUDGE_SEED=17 swift test --scratch-path build/swiftpm-test --filter SwitchComparisonTest
///
/// prints what is found, and for each question the shortest sequence that still turns it red, with its trace. Several seeds are
/// possible ("17,20"), and WM_JUDGE_ASK keeps to some questions ("shown,lost"). WM_JUDGE_COUNT sets how many seeds run,
/// WM_JUDGE_FIRST the first of them, WM_JUDGE_WHO which contestants ("A", "B"), and WM_JUDGE_OUT a file for one line per
/// finding.
@MainActor
@Suite(.serializedGlobally)
struct SwitchComparisonTest {
    private static func setting(_ name: String) -> String? { ProcessInfo.processInfo.environment[name] }
    private static var who: [Contestant] { setting("WM_JUDGE_WHO").map { names in Contestant.allCases.filter { names.contains($0.rawValue) } } ?? Contestant.allCases }

    @Test func theSameSeedsForEveryOwner() async throws {
        if let seeds = Self.setting("WM_JUDGE_SEED") {
            for seed in seeds.split(separator: ",").compactMap({ UInt64($0) }) { await look(at: seed) }
            return
        }
        let count = Self.setting("WM_JUDGE_COUNT").flatMap { Int($0) } ?? 20, first = Self.setting("WM_JUDGE_FIRST").flatMap { UInt64($0) } ?? 1
        var lines: [String] = []
        for contestant in Self.who {
            var times = SwitchTimes(), runs: [Question: (red: Int, excused: Int, seeds: [UInt64])] = [:]
            let began = ContinuousClock.now
            for seed in first ..< first + UInt64(count) {
                if Self.setting("WM_JUDGE_LIVE") != nil { FileHandle.standardError.write(Data("\(contestant.rawValue) \(seed)\n".utf8)) }
                let outcome = await MacSequence(seed: seed).run(contestant)
                times += outcome.times
                for finding in outcome.findings { lines.append("\(contestant.rawValue)\t\(seed)\t\(finding.isExcused ? "hangs" : "red")\t\(finding.question)\t\(finding.at / 1000)\t\(finding.what)") }
                for question in Set(outcome.findings.map(\.question)) {
                    let isRed = outcome.findings.contains { $0.question == question && !$0.isExcused }
                    var known = runs[question] ?? (0, 0, [])
                    if isRed { known.red += 1; known.seeds.append(seed) } else { known.excused += 1 }
                    runs[question] = known
                }
            }
            print("\n\(contestant.rawValue): \(count) sequences from \(first) in \(ContinuousClock.now - began)")
            for question in Question.allCases {
                let known = runs[question] ?? (0, 0, [])
                print("  \(question.rawValue): \(known.red) runs\(known.excused > 0 ? ", \(known.excused) more where an app hangs" : "")\(known.seeds.isEmpty ? "" : "; seeds \(known.seeds.prefix(12).map(String.init).joined(separator: " "))")")
            }
            print("  \(times.text)")
        }
        if let path = Self.setting("WM_JUDGE_OUT") { try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }
    }

    private func look(at seed: UInt64) async {
        for contestant in Self.who {
            let sequence = MacSequence(seed: seed)
            let outcome = await sequence.run(contestant)
            print("\n\(contestant.rawValue), seed \(seed): \(sequence.steps)\n" + outcome.findings.map(\.description).joined(separator: "\n"))
            if Self.setting("WM_JUDGE_SHORT") == "0" { continue }
            var seen: Set<Question> = []
            let asked = Self.setting("WM_JUDGE_ASK")?.split(separator: ",").map(String.init)
            for finding in outcome.findings where (asked?.contains("\(finding.question)") ?? true) && seen.insert(finding.question).inserted {
                let short = await sequence.shortened(keeping: finding.question, contestant, isExcused: finding.isExcused)
                let outcome = await short.run(contestant, isTraced: true)
                print("\nShortest for \"\(finding.question.rawValue)\": \(short.steps)\n" + outcome.findings.map(\.description).joined(separator: "\n") + "\n\(outcome.log)")
            }
        }
    }
}

extension SwitchTimes {
    var text: String {
        func part(_ name: String, _ times: [Micro]) -> String {
            if times.isEmpty { return "\(name): -" }
            let sorted = times.sorted()
            func at(_ share: Double) -> Int { sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] / 1000 }
            return "\(name): median \(at(0.5)), p95 \(at(0.95)), most \(sorted.last! / 1000) ms (\(times.count))"
        }
        return [part("first new window", firstNew), part("last new after the first", lastNew), part("old gone after the first new", oldGone), part("all new there and nothing old over them", whole), part("keys", keys), part("keys lost again", taken)].joined(separator: "; ") + "; bare \(bare / 1000) ms"
    }
}
