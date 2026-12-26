@testable import AppBundle
import AppKit
import Common
import Testing

/// Random sequences on the engine. `make test` runs a few, and none of them may turn a question red. To look for faults in more:
///
///     SWIFT_DETERMINISTIC_HASHING=1 WM_HUNT_COUNT=2000 WM_HUNT_OUT=/tmp/hunt.tsv swift test --scratch-path build/swiftpm-test --filter SwitchHuntTest
///
/// WM_HUNT_FIRST is the first seed, or WM_HUNT_SEEDS="30,43" are all of them, and WM_HUNT_OUT a file for one line per finding. While it runs, the file next to it that ends
/// in `.seed` has the seed that is on and its steps, in case one ends the program or never ends.
///
///     SWIFT_DETERMINISTIC_HASHING=1 WM_HUNT_LOOK="shown:2,26;corner:80;17" WM_HUNT_DIR=/tmp/looks swift test …
///
/// writes the shortest sequences that still turn a question red to a file each, with everything that happened. Without a question
/// it is all that were found. With WM_HUNT_FULL=1 it is the whole sequence instead.
///
///     WM_HUNT_PLAY="6: workspace 3; wait 40; workspace 1" WM_HUNT_DIR=/tmp/looks swift test …
///
/// plays this on the Mac of that seed and writes `play.txt`. See `MacStep.init`.
///
/// With WM_HUNT_PACE=150 the person leaves at least that many milliseconds between two things they do, in all of these. The seeds
/// from 10,001 on are people who hide, close, minimise and quit what is in front, and those from 20,001 on close windows and tabs.
///
/// They do that with the pointer. With WM_HUNT_COMMAND=80 it is Cmd-W and the like, and Command stays down that many milliseconds. With
/// WM_HUNT_COMMAND=keep it stays down until they do something without it: Cmd-W, and then only Tab. With WM_HUNT_STYLE=soft scrolling rows
/// glide to their places, as they do in the seeds above 60,000. With WM_HUNT_PICTURES=0 the fingers move the windows of a row themselves, not
/// pictures of them.
@MainActor
@Suite(.serializedGlobally)
struct SwitchHuntTest {
    private static func setting(_ name: String) -> String? { ProcessInfo.processInfo.environment[name] }

    private static func sequence(_ seed: UInt64) -> MacSequence {
        var sequence = MacSequence(seed: seed)
        if let pace = setting("WM_HUNT_PACE").flatMap({ Int($0) }) { sequence.world.breath = pace.ms }
        if setting("WM_HUNT_STYLE") == "soft" { sequence.world.habits.glides = sequence.world.habits.covers == .none }
        // As the app has it: with the slide, and with the soft style for people who allow it to record the screen
        if setting("WM_HUNT_PICTURES") != "0" {
            sequence.world.habits.swipesPictures = true
            if sequence.world.habits.glides, sequence.world.habits.allowsPictures { sequence.world.habits.covers = .works }
        }
        if let command = setting("WM_HUNT_COMMAND") {
            sequence.world.habits.holdsCommandFor = (Int(command) ?? 2000).ms
            sequence.world.habits.keepsCommand = command == "keep"
        }
        return sequence
    }

    @Test func randomSequences() throws {
        // The first run of a process is 0.1 ms late here and there. This isn't all yet: 10133 with WM_HUNT_COMMAND=keep and WM_HUNT_PACE=400
        // is another run alone than after an earlier one
        var idle = Self.sequence(1)
        idle.steps = []
        _ = idle.run()
        if let looks = Self.setting("WM_HUNT_LOOK") {
            for look in looks.split(separator: ";") { try self.look(String(look)) }
            return
        }
        if let play = Self.setting("WM_HUNT_PLAY") { return try self.play(play) }
        let some = Self.setting("WM_HUNT_SEEDS")?.split(separator: ",").compactMap { UInt64($0) }
        guard let count = some?.count ?? Self.setting("WM_HUNT_COUNT").flatMap({ Int($0) }) else { return Self.judgeSome() }
        let first = some?.first ?? Self.setting("WM_HUNT_FIRST").flatMap { UInt64($0) } ?? 1
        let out = Self.setting("WM_HUNT_OUT")
        var lines: [String] = [], times = SwitchTimes(), runs: [Question: (red: Int, excused: Int, seeds: [UInt64])] = [:]
        let began = ContinuousClock.now
        for seed in some ?? Array(first ..< first + UInt64(count)) {
            let sequence = Self.sequence(seed)
            if let out { try "\(seed) \(sequence.steps)\n".write(toFile: out + ".seed", atomically: false, encoding: .utf8) }
            let outcome = sequence.run()
            times += outcome.times
            for finding in outcome.findings { lines.append("\(seed)\t\(finding.isExcused ? "hangs" : "red")\t\(finding.question)\t\(finding.at / 1000)\t\(finding.what)") }
            for question in Set(outcome.findings.map(\.question)) {
                let isRed = outcome.findings.contains { $0.question == question && !$0.isExcused }
                var known = runs[question] ?? (0, 0, [])
                if isRed { known.red += 1; known.seeds.append(seed) } else { known.excused += 1 }
                runs[question] = known
            }
        }
        print("\n\(count) sequences from \(first) in \(ContinuousClock.now - began)")
        for question in Question.allCases {
            let known = runs[question] ?? (0, 0, [])
            print("  \(question.rawValue): \(known.red) runs\(known.excused > 0 ? ", \(known.excused) more where an app hangs" : "")\(known.seeds.isEmpty ? "" : "; seeds \(known.seeds.prefix(12).map(String.init).joined(separator: " "))")")
        }
        print(times.text)
        if let out { try lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8) }
    }

    private static func judgeSome() {
        for seed in 1 ... 60 as ClosedRange<UInt64> {
            let found = MacSequence(seed: seed).run().faults
            let open = OpenFaults.of(seed)
            withKnownIssue(open, isIntermittent: true) { #expect(found.isEmpty, "Seed \(seed). To see it: WM_HUNT_LOOK=\(seed)") } when: { open != nil }
        }
    }

    private func play(_ text: String) throws {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        var sequence = Self.sequence(UInt64(parts[0]) ?? 1)
        sequence.steps = parts[1].split(separator: ";").map { MacStep($0.trimmingCharacters(in: .whitespaces)) }
        let outcome = sequence.run(isTraced: true)
        try "\(sequence.steps)\n\(sequence.world)\n\(outcome.findings.map(\.description).joined(separator: "\n"))\n\(outcome.log)".write(toFile: (Self.setting("WM_HUNT_DIR") ?? NSTemporaryDirectory()) + "/play.txt", atomically: true, encoding: .utf8)
    }

    /// "shown:2,26": which question, and which seeds. Only the seeds have to be there.
    private func look(_ what: String) throws {
        let parts = what.split(separator: ":").map(String.init), seeds = parts.last!.split(separator: ",").compactMap { UInt64($0) }
        let question = Question.allCases.first { parts.count > 1 && "\($0)" == parts[0] }
        for seed in seeds {
            let sequence = Self.sequence(seed), isFull = Self.setting("WM_HUNT_FULL") != nil, outcome = sequence.run(isTraced: isFull)
            var text = "Seed \(seed): \(sequence.steps)\n" + outcome.findings.map(\.description).joined(separator: "\n")
            if isFull { text += "\n\(sequence.world)\n\(outcome.log)" }
            var seen: Set<Question> = isFull ? Set(Question.allCases) : []
            for finding in outcome.findings where (question == nil || question == finding.question) && seen.insert(finding.question).inserted {
                let short = sequence.shortened(keeping: finding.question, isExcused: finding.isExcused)
                let outcome = short.run(isTraced: true)
                text += "\n\nShortest for \"\(finding.question.rawValue)\": \(short.steps)\n\(short.world)\n" + outcome.findings.map(\.description).joined(separator: "\n") + "\n\(outcome.log)"
            }
            try text.write(toFile: (Self.setting("WM_HUNT_DIR") ?? NSTemporaryDirectory()) + "/\(question.map { "\($0)" } ?? "all")-\(seed).txt", atomically: true, encoding: .utf8)
        }
    }
}

extension SwitchTimes {
    var text: String {
        func part(_ name: String, _ times: [Micro]) -> String {
            if times.isEmpty { return "  \(name): -" }
            let sorted = times.sorted()
            func at(_ share: Double) -> Int { sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] / 1000 }
            return "  \(name): median \(at(0.5)), p95 \(at(0.95)), most \(sorted.last! / 1000) ms (\(times.count))"
        }
        return [part("first new window", firstNew), part("last new after the first", lastNew), part("old gone after the first new", oldGone),
                part("all new there and nothing old over them", whole), part("keys", keys), part("keys lost again", taken), "  bare: \(bare / 1000) ms in all",
                "  " + SwitchTimes.Count.allCases.map { "\($0.rawValue): \(counts[$0] ?? 0)" }.joined(separator: ", ")].joined(separator: "\n")
    }
}
