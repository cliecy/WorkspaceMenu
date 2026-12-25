@testable import AppBundle
import AppKit
import Common
import Testing

/// The same numbers for the same seed, on every machine.
struct BenchRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 { // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func pick<T>(_ items: [T]) -> T { items[Int(next() % UInt64(items.count))] }
    mutating func number(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
}

/// One thing the user, an app or macOS does. Windows and apps are numbers that count round, so a sequence still makes
/// sense when steps are taken out of it.
enum BenchStep: Equatable, CustomStringConvertible {
    case command(String)
    case refresh
    case wait(Int)
    case answers(app: Int, BenchApp.Answers)
    case fails(app: Int, Int)
    case animates(app: Int)
    case comesLate(app: Int, Int)
    case click(Int)
    case chooses(Int)
    case comesByItself(Int)
    case ignoresFocus(app: Int)
    case open(app: Int)
    case close(Int)
    case tab(Int)
    case movesItself(Int)
    case pause, resume
    case unplug, plug
    case quit

    var description: String {
        switch self {
            case .command(let raw): raw
            case .refresh: "refresh"
            case .wait(let time): "wait \(time) ms"
            case .answers(let app, .held): "app \(app) stops answering"
            case .answers(let app, .after(let time)): "app \(app) answers in \(time) ms"
            case .fails(let app, let count): "app \(app) fails \(count) times"
            case .animates(let app): "app \(app) starts to animate"
            case .comesLate(let app, let time): "app \(app) comes to the front \(time) ms after it was asked"
            case .click(let window): "click window \(window)"
            case .chooses(let window): "Cmd-Tab to window \(window)"
            case .comesByItself(let window): "the app of window \(window) comes to the front by itself"
            case .ignoresFocus(let app): "app \(app) misses that it is asked to the front"
            case .open(let app): "app \(app) opens a window"
            case .close(let window): "window \(window) closes"
            case .tab(let window): "tab change in window \(window)"
            case .movesItself(let window): "window \(window) moves itself"
            case .pause: "pause"
            case .resume: "resume"
            case .unplug: "the second display goes"
            case .plug: "the second display comes"
            case .quit: "quit"
        }
    }
}

struct BenchFinding: Hashable, CustomStringConvertible {
    enum Kind: String {
        case inCorner = "a window of a visible workspace is in a corner"
        case lost = "a window is on no workspace"
        case focusElsewhere = "the focus is not where the model says"
        /// An app the user has left again came to the front after the last one asked for, and the model followed it.
        case lateApp = "a late app pulled the focus back"
        case wishLost = "the last request of the user did not win"
        case waiting = "something still waits"
        case restless = "sessions start one another without end"
        case inCornerAfterQuit = "a window is in a corner after quitting"
        /// Not one of the four checks of the specification, but the same rule seen from the other side.
        case leftOnScreen = "a window of a hidden workspace is on screen"
    }

    let kind: Kind
    let who: String
    /// Gone after one more refresh, which nothing starts by itself.
    var isRepaired = false
    var description: String { "\(kind.rawValue): \(who)\(isRepaired ? " (until the next refresh)" : "")" }
}

/// A random sequence from its seed. `run` plays it on today's code and checks what is left when everything is done.
@MainActor
struct RandomSequence {
    let seed: UInt64
    var steps: [BenchStep]
    /// The arrangement at the start also comes from the seed.
    private let hasTwoDisplays: Bool
    private let layouts: [LayoutRecipe?]
    /// How long each app takes to come to the front.
    private let delays: [Int]
    /// How long each app takes for every single call of a frame write, so that a size and a position are apart.
    private let callTimes: [Int]

    init(seed: UInt64, length: Int = 30, slowCalls: Bool = true) {
        self.seed = seed
        var random = BenchRandom(seed: seed)
        hasTwoDisplays = random.number(0 ... 1) == 1
        layouts = (1 ... 4).map { _ in random.pick([nil, .followScreen, .evenSplit, .grid(stacked: nil), .centered(stacked: nil)]) }
        delays = (0 ..< 5).map { _ in random.pick([0, 10, 30, 80]) }
        var added = 0
        var others = BenchRandom(seed: ~seed) // Its own numbers, so that the steps are the same with and without
        callTimes = (0 ..< 5).map { _ in slowCalls ? others.pick([0, 1, 4, 15]) : 0 }
        steps = []
        var count = 0
        var user = BenchRandom(seed: seed &+ 1_000_000)
        while count < length {
            defer { count = steps.count - added }
            switch user.number(0 ... 39) {
                case 0, 1: steps.append(.chooses(user.number(0 ... 9))); added += 1
                case 2: steps.append(.comesByItself(user.number(0 ... 9))); added += 1
                case 3: steps.append(.ignoresFocus(app: user.number(0 ... 4))); added += 1
                default: break
            }
            // Someone looking for a workspace: several keys, 40 ms apart
            if random.number(0 ... 24) == 0 {
                for _ in 0 ..< random.number(3 ... 5) { steps += [.command("workspace \(random.number(1 ... 4))"), .wait(40)] }
            } else {
                steps.append(Self.step(&random))
            }
        }
        if random.number(0 ... 4) == 0 { steps.append(.quit) }
    }

    private static func step(_ random: inout BenchRandom) -> BenchStep {
        let number = random.number(1 ... 4), app = random.number(0 ... 4), window = random.number(0 ... 9)
        switch random.number(0 ... 99) {
            case ..<24: return .command("workspace \(number)")
            case ..<28: return .command("workspace-back-and-forth")
            case ..<33: return .command("move-node-to-workspace \(number)")
            case ..<36: return .command("move-node-to-workspace --focus-follows-window \(number)")
            case ..<41: return .command("focus --boundaries-action wrap-around-the-workspace \(random.pick(["left", "right", "up", "down"]))")
            case ..<43: return .command("focus-monitor --wrap-around next")
            case ..<45: return .command("move \(random.pick(["left", "right", "up", "down"]))")
            case ..<48: return .command(random.pick(["fullscreen", "layout floating tiling", "resize smart +80"]))
            case ..<52: return .refresh
            case ..<69: return .wait(random.pick([0, 5, 20, 60, 200, 600]))
            case ..<75: return .answers(app: app, random.pick([.held, .after(300), .after(80)]))
            case ..<81: return .answers(app: app, .after(random.pick([0, 0, 15])))
            case ..<83: return .fails(app: app, random.number(1 ... 3))
            case ..<84: return .animates(app: app)
            case ..<85: return .comesLate(app: app, random.pick([50, 120, 250]))
            case ..<88: return .click(window)
            case ..<90: return .open(app: app)
            case ..<92: return .close(window)
            case ..<94: return .tab(window)
            case ..<95: return .movesItself(window)
            case ..<96: return .pause
            case ..<98: return .resume
            case ..<99: return .unplug
            default: return .plug
        }
    }

    private func makeBench() async throws -> PassBench {
        let bench = try await PassBench(hasTwoDisplays ? .sideBySide : .one)
        workspaceMenuSetTilingLayouts(default: .free, workspaces: Dictionary(uniqueKeysWithValues: layouts.enumerated().compactMap { index, recipe in
            recipe.map { ("\(index + 1)", .shaped($0)) }
        }))
        if hasTwoDisplays {
            for name in ["3", "4"] { _ = bench.displays[1].bindWorkspace(Workspace.get(byName: name)) }
            _ = bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "3"))
        }
        // Two windows for each workspace; apps 0 to 2 have windows on several
        for index in 0 ..< 8 { bench.window("w\(index)", on: "\(index % 4 + 1)", app: "app\(index % 5)", floating: index == 5) }
        bench.click(bench.windows[0])
        for number in 1 ... 4 { try await bench.show("\(number)") }
        try await bench.show("1")
        for (index, delay) in delays.enumerated() { bench.app("app\(index)").comesToFrontAfter = delay }
        for (index, time) in callTimes.enumerated() { bench.app("app\(index)").callTakes = time }
        bench.refreshesFollow = true
        return bench
    }

    private func play(_ step: BenchStep, _ bench: PassBench) async {
        let live = bench.windows.filter { !$0.isClosed && !$0.isBackgroundTab }
        func window(_ number: Int) -> BenchWindow? { live.isEmpty ? nil : live[number % live.count] }
        switch step {
            case .command(let raw): bench.command(raw)
            case .refresh: bench.refresh()
            case .wait(let time): await bench.pass(time)
            case .answers(let app, let answers): bench.app("app\(app)").answers = answers
            case .fails(let app, let count): bench.app("app\(app)").failures = count
            case .animates(let app): bench.app("app\(app)").getsAnimatesInFront = true
            case .comesLate(let app, let time): bench.app("app\(app)").comesToFrontAfter = time
            case .click(let number): window(number).map(bench.click)
            case .chooses(let number): window(number).map { bench.chooseApp(of: $0) }
            case .comesByItself(let number): window(number).map(bench.comesByItself)
            case .ignoresFocus(let app): bench.app("app\(app)").ignoresFocus = 1
            case .open(let app): bench.open("n\(bench.windows.count)", app: "app\(app)")
            case .close(let number): if live.count > 3 { window(number).map { bench.close($0, quits: $0.windowId.rawId % 2 == 0) } }
            case .tab(let number): if let old = window(number), old.isBound { bench.selectTab("t\(bench.windows.count)", insteadOf: old) }
            case .movesItself(let number): if let window = window(number), !window.isInCorner { window.movesItself(to: Point(x: window.frame.minX + 40, y: window.frame.minY + 20)) }
            case .pause: if TrayMenuModel.shared.isEnabled { _ = bench.pause() }
            case .resume: if !TrayMenuModel.shared.isEnabled { _ = bench.resume() }
            case .unplug: if bench.displays.count == 2 { bench.setDisplays(.one) }
            case .plug: if bench.displays.count == 1 { bench.setDisplays(.sideBySide) }
            case .quit: bench.quit()
        }
        await bench.pass(1)
    }

    struct Outcome { var findings: [BenchFinding]; var log: String }

    func run() async throws -> Outcome {
        BenchClock.running.name = "WM_BENCH_SEED=\(seed)"
        defer { BenchClock.running.name = "" }
        let bench = try await makeBench()
        for step in steps {
            if BenchLog.isLive { FileHandle.standardError.write(Data("-- \(step)\n".utf8)) }
            await play(step, bench)
            if bench.hasQuit { break }
        }
        if bench.hasQuit {
            // An app that failed, or didn't answer before the engine was gone, can't be helped
            let findings = bench.windows.filter { !$0.isClosed && !$0.isBackgroundTab && $0.isBound && $0.isRestored && $0.isInCorner }
                .map { BenchFinding(kind: .inCornerAfterQuit, who: $0.label) }
            let log = bench.log.text
            try await bench.finish()
            return Outcome(findings: findings, log: log)
        }
        // Every app answers again. Nothing else happens.
        for app in bench.apps { app.failures = 0; app.answers = .after(0) }
        await bench.pass(5000)
        // Paused, nobody finds out that a window has closed, and it is asked to come back for 25 seconds
        if !TrayMenuModel.shared.isEnabled, !bench.waiting.isEmpty { await bench.pass(25_000) }
        // Give what waits for the real clock its time too
        for _ in 0 ..< 500 where !bench.waiting.isEmpty { try await Task.sleep(for: .milliseconds(1)); await bench.pass(1) }
        var findings = Self.check(bench)
        if bench.isRestless { findings = [BenchFinding(kind: .restless, who: "at \(bench.clock.now) ms")] }
        let log = bench.log.text
        if !findings.isEmpty, !findings.contains(where: { $0.kind == .waiting }) {
            try await bench.onePass()
            let left = Set(Self.check(bench))
            for index in findings.indices { findings[index].isRepaired = !left.contains(findings[index]) }
        }
        try await bench.finish()
        return Outcome(findings: findings, log: log)
    }

    /// What must be true whenever nothing moves any more.
    static func check(_ bench: PassBench) -> [BenchFinding] {
        var findings: [BenchFinding] = bench.waiting.map { BenchFinding(kind: .waiting, who: $0) }
        let isPaused = !TrayMenuModel.shared.isEnabled
        for window in bench.windows where !window.isClosed && !window.isBackgroundTab {
            guard let workspace = window.nodeWorkspace, Workspace.all.contains(workspace) else {
                if !isPaused { findings.append(BenchFinding(kind: .lost, who: window.label)) } // A paused engine registers nothing
                continue
            }
            if window.isInCorner {
                if workspace.isVisible || isPaused { findings.append(BenchFinding(kind: .inCorner, who: window.label)) }
            } else if !workspace.isVisible, !isPaused {
                findings.append(BenchFinding(kind: .leftOnScreen, who: window.label))
            }
        }
        // The app may have missed both requests
        let isMissed = FocusOwner.shared.requests.newest?.state == .missed && (globalFocus.windowOrNil?.app as? BenchApp)?.hasIgnoredFocus == true
        if !isPaused, !isMissed, let focused = globalFocus.windowOrNil, bench.mac.front !== focused {
            findings.append(BenchFinding(kind: .focusElsewhere, who: "model \(focused), macOS \(bench.mac.front?.label ?? "nothing")"))
        }
        // On an empty workspace no window has the keyboard
        if !isPaused, globalFocus.windowOrNil == nil, let front = bench.mac.front {
            findings.append(BenchFinding(kind: .focusElsewhere, who: "model empty workspace \(globalFocus.workspace.name), macOS \(front.label)"))
        }
        if !isPaused, let wish = bench.wish {
            // A window that has moved on since counts by the workspace it was on. Another tab may show in its place
            let shown = wish.window.flatMap { old in bench.windows.first { $0.place === old.place && !$0.isBackgroundTab } }
            let window = shown.flatMap { $0.nodeWorkspace != nil && [nil, $0.nodeWorkspace?.name].contains(wish.workspace) ? $0 : nil }
            if wish.workspace != nil && globalFocus.workspace.name != wish.workspace || window != nil && globalFocus.windowOrNil !== window {
                let last = bench.log.events.last { $0.mark.what == "focused" }?.mark.who
                let asked = bench.log.events.last { ["ask focus", "clicked"].contains($0.mark.what) }?.mark.who
                findings.append(BenchFinding(kind: last == asked ? .wishLost : .lateApp, who: "workspace \(wish.workspace ?? "")\(window.map { " \($0)" } ?? ""), but it is on \(globalFocus.workspace.name)\(globalFocus.windowOrNil.map { " \($0)" } ?? "")"))
            }
        }
        return findings
    }

    /// Takes out steps as long as a finding of this kind is still there.
    func shortened(keeping kind: BenchFinding.Kind) async throws -> RandomSequence {
        var best = self
        var size = max(1, steps.count / 2)
        while true {
            var index = 0
            while index < best.steps.count {
                var shorter = best
                shorter.steps.removeSubrange(index ..< min(index + size, best.steps.count))
                if try await shorter.run().findings.contains(where: { $0.kind == kind }) { best = shorter } else { index += size }
            }
            if size == 1 { return best }
            size /= 2
        }
    }
}

/// Random sequences on today's code. To look at one:
///
///     WM_BENCH_SEED=17 swift test --scratch-path build/swiftpm-test --filter RandomSequencesTest
///
/// prints its steps, its log and, for each kind of finding, the shortest sequence that still has it. WM_BENCH_SEQUENCES
/// sets how many seeds run, WM_BENCH_FIRST the first of them, WM_BENCH_LENGTH how many steps each has. With
/// WM_BENCH_SLOW_CALLS=0 every frame write is done at one moment, as in the first findings (#114).
///
/// A seed always gives the same steps, and nearly always the same events. The exception is several passes that go on in
/// the same millisecond: the engine's task groups (`mapConcurrentlyOnMain`) leave the main actor for an instant, and
/// Swift decides who is back first. If a finding doesn't come back, WM_BENCH_REPEAT=100 plays the seed until it does, and
/// WM_BENCH_LOG=1 prints the log of every seed with a finding. After a crash, WM_BENCH_LIVE=1
/// shows the last events and which session caused each.
@MainActor
@Suite(.serializedGlobally)
struct RandomSequencesTest {
    /// How many of the default seeds may have each kind of finding: what today's code does wrong, with a little room,
    /// because any change of the engine moves the findings to other seeds. A kind that is not here must not happen. The
    /// package that fixes one lowers its number.
    static let today: [BenchFinding.Kind: Int] = [.inCorner: 1, .inCornerAfterQuit: 1]
    static let defaultCount = 30

    nonisolated static func setting(_ name: String) -> Int? { ProcessInfo.processInfo.environment[name].flatMap { Int($0) } }

    @Test func randomSequencesEndAsTheyShould() async throws {
        let length = Self.setting("WM_BENCH_LENGTH") ?? 30
        let slowCalls = Self.setting("WM_BENCH_SLOW_CALLS") != 0
        if let seed = Self.setting("WM_BENCH_SEED") {
            let sequence = RandomSequence(seed: UInt64(seed), length: length, slowCalls: slowCalls)
            var outcome = try await sequence.run()
            for _ in 1 ..< (Self.setting("WM_BENCH_REPEAT") ?? 1) where outcome.findings.isEmpty { outcome = try await sequence.run() }
            print("Seed \(seed): \(sequence.steps)\n\(outcome.log)\nFindings: \(outcome.findings)")
            for kind in Set(outcome.findings.map(\.kind)) {
                let short = try await sequence.shortened(keeping: kind)
                let outcome = try await short.run()
                print("\nShortest for \"\(kind.rawValue)\": \(short.steps)\n\(outcome.log)\nFindings: \(outcome.findings)")
            }
            return
        }
        let count = Self.setting("WM_BENCH_SEQUENCES") ?? Self.defaultCount
        var seeds: [BenchFinding.Kind: [UInt64]] = [:]
        let first = UInt64(Self.setting("WM_BENCH_FIRST") ?? 1)
        for seed in first ..< first + UInt64(count) {
            if BenchLog.isLive || Self.setting("WM_BENCH_MARK") != nil { FileHandle.standardError.write(Data("running seed \(seed)\n".utf8)) }
            let outcome = try await RandomSequence(seed: seed, length: length, slowCalls: slowCalls).run()
            let findings = outcome.findings
            if findings.isEmpty { continue }
            defer { fflush(nil) }
            print("Seed \(seed): \(findings.map(\.description).joined(separator: "; "))")
            for kind in Set(findings.map(\.kind)) { seeds[kind, default: []].append(seed) }
            if Self.setting("WM_BENCH_LOG") != nil { print(outcome.log) }
        }
        print("\(count) random sequences. " + seeds.map { "\($0.key.rawValue): seeds \($0.value)" }.sorted().joined(separator: "; "))
        if count != Self.defaultCount || length != 30 || first != 1 || !slowCalls { return } // The numbers are for the default run
        for (kind, seeds) in seeds {
            #expect(seeds.count <= Self.today[kind] ?? 0, "More than before: \(kind.rawValue), seeds \(seeds)")
        }
    }

    /// These ended the engine before `PassChangesTest` and its fix, or, for 174, never came to an end because the
    /// bench's app took rounding for a move. They must get to their end with every window on a workspace. What else they
    /// find is counted by `randomSequencesEndAsTheyShould` and is not looked at here.
    @Test(arguments: [
        134, 209, 626, 753, 1066, 1377, // A workspace was dropped while a pass waited
        163, 241, 438, 688, 735, 843, 890, 1398, 1432, // A display went while a pass waited
        174, 1106,
        302, 482, 1010, 1535, // Hidden tiles that took smaller slots were taken for Mission Control
        3148, // The ask of a tab was replaced by one of the tab before it
    ] as [UInt64])
    func theEngineOutlivesWhatEndedItOnce(seed: UInt64) async throws {
        let findings = try await RandomSequence(seed: seed).run().findings
        #expect(!findings.contains { [.lost, .waiting, .leftOnScreen].contains($0.kind) }, "\(findings)")
    }

    /// The keyboard was elsewhere than the engine thought, or the user was not where they had asked to be, with an earlier
    /// form of the rules in `FocusRequests`.
    @Test(arguments: [
        8, 55, 151, // A window closed or moved, and macOS was not asked for the next one
        56, 577, 600, 1294, 1370, 1773, 2019, 2182, 2420, 6356, 8808, // A late app was followed, or the newest request was forgotten
        3742, 4392, 8221, // An app that the user had chosen was given up when a late one came on top, or a late one was forgotten during a pause
        1279, 1316, // A workspace was dropped while a command waited, which ended the engine
        1072, 2197, 6810, 8265, // A new tab was followed before it was known whose tab it is
        1510, 2172, 7033, 7146, // A window that its app was slow to report passed for one that had opened after the request
        4749, // The engine asked for a window that had become a background tab
        3264, // An app that came by itself passed for the one chosen with Cmd-Tab, although a shortcut had followed
        6926, // A click passed for the late answer to an earlier request
        237, // A wait in a canceled refresh went round in circles
    ] as [UInt64])
    func theLastRequestWins(seed: UInt64) async throws {
        let findings = try await RandomSequence(seed: seed).run().findings
        #expect(!findings.contains { [.lateApp, .wishLost, .focusElsewhere, .waiting, .lost].contains($0.kind) }, "\(findings)")
    }

    @Test func aSeedAlwaysGivesTheSameSteps() {
        for seed in 1 ... 20 as ClosedRange<UInt64> {
            #expect(RandomSequence(seed: seed).steps == RandomSequence(seed: seed).steps)
            #expect(RandomSequence(seed: seed).steps == RandomSequence(seed: seed, slowCalls: false).steps)
        }
        #expect(RandomSequence(seed: 1).steps != RandomSequence(seed: 2).steps)
    }
}
