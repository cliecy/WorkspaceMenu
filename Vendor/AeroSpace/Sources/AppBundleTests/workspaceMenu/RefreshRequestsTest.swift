@testable import AppBundle
import Common
import Foundation
import Testing

/// The decisions alone, in a pretend world whose time is a number. How the engine carries them out is in
/// RefreshOwnerTest.
struct RefreshRequestsTest {
    // MARK: One at a time

    @Test func anEventAsksItsOwnApp() {
        var world = PretendMac(apps: 15)
        world.request(.app(3))
        world.settle()
        #expect(world.asks.map(\.pid) == [3])
        #expect(world.passes.count == 1)
    }

    @Test func eventsDuringAQuestionAskOnceMore() {
        var world = PretendMac(apps: 2)
        world.request(.app(1))
        for _ in 0 ..< 20 { world.request(.app(1)) } // While the first question is open
        world.settle()
        #expect(world.asks.map(\.pid) == [1, 1])
        #expect(world.passes.count == 1)
    }

    /// The second one gets everything that came while the first one ran.
    @Test func onePassRunsAndOneWaits() {
        var world = PretendMac(apps: 4)
        world.passTime = 50
        world.request(.layout)
        #expect(world.passes.count == 1)
        for pid in 1 ... 4 { world.request(.app(pid_t(pid))) }
        world.request(.window(OpaqueWindowId(7), of: 9))
        world.request(.layout)
        world.wait(40)
        #expect(world.passes.count == 1)
        world.settle()
        #expect(world.passes.count == 2)
        #expect(Set(world.passes[1].work.answers.keys) == [1, 2, 3, 4])
        #expect(world.passes[1].work.windows == [OpaqueWindowId(7): 9])
    }

    // MARK: Waiting for apps

    @Test func anAppThatDoesNotAnswerHoldsNobodyUp() {
        var world = PretendMac(apps: 3)
        world.apps[2]?.hangsUntil = .max
        world.request(.everything)
        world.wait(99)
        #expect(world.passes.isEmpty) // It may just be a little late
        world.wait(1)
        #expect(world.passes.map { Set($0.work.answers.keys) } == [[1, 3]])
        world.request(.app(1)) // The open question is old by now
        world.wait(world.apps[1]!.delay)
        #expect(world.passes.count == 2)
    }

    /// A click on a close button. All apps are asked when the button is released, and the window closes a moment later. Its
    /// app had already answered by then, and another one is slow.
    @Test func aChangeWaitsForNobody() {
        var world = PretendMac(apps: 3)
        world.apps[2]?.delay = 80
        world.request(.everything)
        world.wait(10)
        #expect(world.passes.isEmpty)
        world.apps[1]?.windows.remove(OpaqueWindowId(10))
        world.request(.app(1))
        world.wait(world.apps[1]!.delay)
        #expect(world.passes.map { $0.work.answers.keys.sorted() } == [[1, 3]] && world.out == [OpaqueWindowId(10)])
        world.settle()
        #expect(world.isTreeRight)
    }

    @Test func aLateAnswerGetsItsOwnPass() {
        var world = PretendMac(apps: 3)
        world.apps[2]?.delay = 400
        world.request(.everything)
        world.settle()
        #expect(world.passes.map { $0.work.answers.keys.sorted() } == [[1, 3], [2]])
    }

    /// Cmd-Tab, while a pass waits for an app, and while a command does.
    @Test func whatTheUserLooksAtWaitsForNothing() {
        var world = PretendMac(apps: 3)
        world.passTime = 1000
        world.request(.app(1))
        world.wait(10)
        #expect(world.pass != nil)
        world.request(.look)
        world.command(700)
        world.wait(10)
        world.request(.look)
        #expect(world.looks == [10, 20])
        world.settle()
        #expect(world.looks.count == 2)
    }

    @Test func theFocusIsAskedBeforeTheList() {
        var requests = RefreshRequests()
        let now = ContinuousClock.now
        requests.request(.app(1), now: now)
        requests.request(.look, now: now)
        #expect(requests.next(now: now, allApps: { [1] }) == [.look, .ask(1)])
        requests.request(.app(1), now: now)
        requests.answered(1, .quit, changesTree: true, now: now)
        let actions = requests.next(now: now, allApps: { [1] })
        #expect(actions.count == 2 && actions.last == .ask(1), "\(actions)") // The pass, then the question
    }

    // MARK: Later

    @Test func aBurstOfDisplayChangesGetsOneScanAfterTheLast() {
        var world = PretendMac(apps: 5)
        for _ in 0 ..< 10 {
            world.request(.displays, .afterQuiet(.milliseconds(300)))
            world.wait(200)
        }
        #expect(world.asks.isEmpty && world.passes.isEmpty)
        world.wait(99)
        #expect(world.asks.isEmpty)
        world.wait(1)
        #expect(world.looks == [world.now]) // The windows go to the new displays without waiting for any app
        world.settle()
        #expect(world.asks.count == 5 && world.passes.count == 1)
    }

    /// What runs is cut, and nothing is lost. A display that is back is no change, and a command goes by the ones that are there.
    @Test(arguments: [nil, 150, 1000] as [Int?], [false, true]) func nothingStartsBeforeTheLastStepOfADisplayChange(isBackAfter: Int?, hasCommand: Bool) {
        var world = PretendMac(apps: 3)
        world.isStrict = true
        world.passTime = 50
        world.request(.app(1))
        world.wait(10)
        #expect(world.pass?.isCut == false)
        world.changeDisplays(for: isBackAfter)
        #expect(world.pass?.isCut == true)
        world.wait(60)
        let (asks, passes) = (world.asks.count, world.passes.count)
        world.open(in: 2)
        world.request(.look)
        world.wait(60)
        #expect(world.asks.count == asks && world.passes.count == passes && world.looks.isEmpty)
        if hasCommand {
            world.command(10)
            #expect(world.looks == [world.now])
        }
        world.settle()
        world.checkRequests()
        #expect(world.isTreeRight && world.problems.isEmpty, "\(world.problems) \(world.log)")
    }

    @Test func movesAreCollectedFromTheFirstOn() {
        var world = PretendMac(apps: 5)
        for id in 0 ..< 50 { // It never stops, and is seen to all the same
            world.request(.window(OpaqueWindowId(UInt64(id % 8)), of: 1))
            world.wait(10)
        }
        #expect((3 ... 5).contains(world.passes.count))
        world.settle()
        #expect(world.asks.isEmpty) // Nobody's list was needed
        #expect(Set(world.passes.flatMap(\.work.windows.keys)).count == 8)
    }

    // MARK: Commands

    @Test func aCommandCutsWhatRunsAndAllAppsAreAskedAgainAfterIt() {
        var world = PretendMac(apps: 6)
        world.passTime = 50
        world.request(.app(1))
        world.wait(20)
        #expect(world.passes.count == 1)
        world.request(.app(2))
        world.request(.window(OpaqueWindowId(3), of: 3))
        world.command(30)
        #expect(world.questions.isEmpty && world.pass?.isCut == true)
        world.wait(30)
        let asked = world.asks.count
        world.wait(99)
        #expect(world.asks.count == asked)
        world.settle()
        #expect(world.asks.dropFirst(asked).map(\.pid) == [1, 2, 3, 4, 5, 6])
        #expect(world.passes.count == 2)
    }

    @Test func aKeyHeldDownCostsOneScan() {
        var world = PretendMac(apps: 15)
        for _ in 0 ..< 100 {
            world.command(10)
            world.wait(30)
        }
        #expect(world.asks.count == 15 && world.passes.count == 1) // After two seconds
        world.settle()
        #expect(world.asks.count == 30 && world.passes.count == 2)
    }

    /// A key held down, or a script that asks something every 70 ms. A new window doesn't wait until that ends.
    @Test(arguments: [0, 120, 400]) func whatHasNewsHasALatestMomentHoweverManyCommandsCome(delay: Int) {
        var world = PretendMac(apps: 5)
        world.apps[3]?.delay = delay
        world.passTime = 20
        world.command(10)
        world.wait(60)
        world.open(in: 3)
        let opened = world.now
        for _ in 0 ..< 20 {
            world.command(10)
            world.wait(60)
        }
        let taken = world.passes.first { $0.isDone && $0.work.answers[3] != nil }
        #expect(taken.map { $0.at - opened <= 150 + delay + 20 } == true, "\(world.log)")
        #expect(world.asks.allSatisfy { $0.pid == 3 }) // Nobody else has news
        world.settle()
        #expect(world.isTreeRight && world.problems.isEmpty, "\(world.problems)")
    }

    @Test func nothingStartsDuringACommandUnlessItHangs() {
        var world = PretendMac(apps: 2)
        world.command(5000)
        world.request(.app(1))
        world.wait(149)
        #expect(world.passes.isEmpty && world.asks.isEmpty)
        world.wait(1)
        #expect(world.asks.map(\.pid) == [1])
        world.wait(849)
        #expect(world.asks.count == 1)
        world.wait(1)
        #expect(world.asks.map(\.pid) == [1, 1, 2])
        world.wait(1000)
        world.request(.app(1))
        world.wait(100)
        #expect(world.asks.count == 4 && world.passes.count == 3)
        world.settle()
        #expect(world.asks.count == 6) // It can have changed things until its end
    }

    // MARK: Apps that can't be read

    @Test func aSilentAppIsAskedLessAndLessOften() {
        var world = PretendMac(apps: 2)
        world.apps[1]?.hangsUntil = .max
        let windows = world.tree
        world.request(.app(1))
        world.settle()
        let waits = zip(world.asks, world.asks.dropFirst()).map { $1.at - $0.at - PretendMac.timeout }
        #expect(waits == (0 ..< 8).map { 100 << $0 }) // Half a minute in all
        #expect(world.passes.isEmpty && world.tree == windows)
        world.request(.everything) // It is still asked with the others
        world.settle()
        #expect(world.asks.count == 9 + 2)
    }

    @Test func anAppThatAnswersAgainStartsAfresh() {
        var world = PretendMac(apps: 1)
        world.apps[1]?.hangsUntil = 5000
        world.request(.app(1))
        world.settle()
        let asks = world.asks.count
        #expect(world.passes.count == 1)
        let now = world.now
        world.apps[1]?.hangsUntil = now + 1500
        world.request(.app(1))
        world.settle()
        #expect(world.asks.count == asks + 2)
    }

    // MARK: What an app answers

    /// Its list leaves out windows on another Space. They answer all the same, and so they stay, however often they are not
    /// in the list.
    @Test func aWindowIsThereIfItAnswers() {
        let reading = WindowReading(
            known: [1: "listed", 2: "on another Space", 3: "slow", 4: "closed", 5: "closed long ago", 6: "with a new element"],
            listed: [(1, "listed"), (6, "its new element"), (7, "new"), (8, "new and slow"), (9, "not a window"), (0, "its number came too late")],
            inTree: [1, 2, 3, 4, 6, 10],
            answers: { ["listed", "on another Space"].contains($0) ? .succ(1) : $0 == "slow" ? .timeout : .fail },
            add: { _, window in window == "new and slow" ? .timeout : .succ(window == "not a window" ? nil : window) },
        )
        #expect(reading.there == [1: "listed", 2: "on another Space", 3: "slow", 6: "its new element", 7: "new"])
        #expect(reading.missing == [4: "closed", 5: "closed long ago"] && reading.unread == [0, 8])
    }

    /// The tree has it, and the app lists it. Then it is not missing, even if nothing can be done with it.
    @Test func aWindowOfTheTreeThatCanNotBeReadIsNotMissing() {
        let reading = WindowReading(known: [1: "old element"], listed: [(1, "new element")], inTree: [1], answers: { _ in .fail }, add: { _, _ in .succ(nil) })
        #expect(reading.there.isEmpty && reading.missing.isEmpty && reading.unread == [1])
    }

    // MARK: Missing windows

    private static let start = ContinuousClock.now
    private func at(_ time: Int) -> ContinuousClock.Instant { Self.start + .milliseconds(time) }
    private let one = OpaqueWindowId(1)
    /// What the app said to a question of `asked`, and when a pass took it.
    private func look(_ doubts: inout WindowDoubts, asked: Int, taken: Int? = nil, hasNews: Bool = false, _ windows: AppWindows) -> WindowDoubts.Finding {
        doubts.find(one, in: .init(asked: at(asked), hasNews: hasNews, windows: windows), now: at(taken ?? asked))
    }
    private var has: AppWindows { .has([one: .alive]) }
    private var lacks: AppWindows { .has([:], missing: [one]) }

    @Test func aWindowMissingOnceStaysAndTwiceGoes() {
        var doubts = WindowDoubts()
        let looks = [
            look(&doubts, asked: 0, taken: 5, lacks),
            look(&doubts, asked: 0, taken: 500, lacks), // The same answer again says nothing new
            look(&doubts, asked: 104, taken: 500, lacks),
            look(&doubts, asked: 105, lacks),
        ]
        #expect(looks == [.unknown, .unknown, .unknown, .gone])
        doubts.removed(one)
        #expect(!doubts.contains(one) && look(&doubts, asked: 300, lacks) == .unknown)
    }

    @Test func aWindowThatIsThereAgainStartsAfresh() {
        var doubts = WindowDoubts()
        let looks = [
            look(&doubts, asked: 0, taken: 30, lacks),
            look(&doubts, asked: 10, taken: 40, has), // Asked again before the first answer was taken
            look(&doubts, asked: 1000, lacks),
        ]
        #expect(looks == [.unknown, .there, .unknown])
    }

    /// An ordinary close: the others get its space at once.
    @Test func aWindowCountsAsClosedAtOnceIfItsAppHadNews() {
        var doubts = WindowDoubts()
        let closed = [look(&doubts, asked: 0, hasNews: true, lacks), look(&doubts, asked: 100, lacks)]
        #expect(closed == [.out, .gone])
        doubts.removed(one)
        let mistake = [look(&doubts, asked: 0, lacks), look(&doubts, asked: 20, hasNews: true, lacks), look(&doubts, asked: 40, has)]
        #expect(mistake == [.unknown, .out, .there])
    }

    @Test func anAppThatSaysNothingKeepsItsWindows() {
        var doubts = WindowDoubts()
        let looks = [
            look(&doubts, asked: 0, .silent),
            look(&doubts, asked: 200, hasNews: true, .has([:], unread: [one])),
            look(&doubts, asked: 400, .has([:])), // It came into the tree after the question
            look(&doubts, asked: 600, lacks),
            look(&doubts, asked: 800, .has([:], unread: [one])),
            look(&doubts, asked: 1000, .silent),
        ]
        #expect(looks == Array(repeating: .unknown, count: 6))
        let quit = look(&doubts, asked: 1200, .quit)
        #expect(quit == .gone)
    }

    @Test func anAppHasAMomentToCloseAWindowAndCanRefuse() {
        var doubts = WindowDoubts()
        doubts.closing(one, now: at(0))
        let slow = [look(&doubts, asked: 100, has), look(&doubts, asked: 200, .silent), look(&doubts, asked: 210, lacks), look(&doubts, asked: 310, lacks)]
        #expect(slow == [.out, .unknown, .out, .gone])
        doubts.closing(one, now: at(0))
        let refused = [look(&doubts, asked: 299, has), look(&doubts, asked: 300, has), look(&doubts, asked: 400, lacks)]
        #expect(refused == [.out, .there, .unknown])
        // It refuses, and its answers miss the window now and then
        doubts = WindowDoubts()
        doubts.closing(one, now: at(0))
        let mistakes = [look(&doubts, asked: 10, lacks), look(&doubts, asked: 120, has), look(&doubts, asked: 240, lacks), look(&doubts, asked: 340, has)]
        #expect(mistakes == [.out, .out, .out, .there])
    }

    @Test func theSecondLookFollowsByItself() {
        var world = PretendMac(apps: 3)
        world.apps[2]?.windows = [OpaqueWindowId(20)] // 21 is gone
        world.request(.app(2))
        world.settle()
        #expect(world.asks.map(\.pid) == [2, 2])
        #expect(world.asks[1].at >= world.asks[0].at + 100)
        #expect(world.isTreeRight)
    }

    // MARK: A constant stream

    /// Windows that move, open and close, apps that come to the front, all the time. Every app is still asked and every
    /// answer still taken, again and again.
    @Test func aScanEndsWhileEventsKeepComing() {
        var world = PretendMac(apps: 15)
        world.apps[4]?.hangsUntil = .max
        world.apps[5]?.delay = 300
        world.passTime = 30
        var random = BenchRandom(seed: 1), scans = 0, since = 0
        world.request(.everything)
        while world.now < 10_000 {
            let pid = pid_t(random.number(1 ... 15))
            switch random.number(0 ... 9) {
                case 0: world.request(.look); world.request(.app(pid))
                case 1 ... 4: world.request(.app(pid))
                case 5: world.request(.displays, .afterQuiet(.milliseconds(300)))
                default: world.request(.window(OpaqueWindowId(UInt64(pid)), of: pid))
            }
            world.wait(random.number(0 ... 6))
            let taken = world.passes.filter { $0.isDone }.flatMap { $0.work.answers.filter { world.time($0.value.asked) >= since }.keys }
            if Set(taken).count == 14 { // All but the one that hangs
                scans += 1
                since = world.now
                world.request(.everything)
            }
        }
        #expect(scans >= 10, "\(scans) scans in 10 seconds")
        #expect(world.problems.isEmpty, "\(world.problems)")
    }

    // MARK: Random orders

    /// Requests of every kind, commands, apps that are slow, hang, quit or give a wrong answer, pause and resume, in any order.
    /// Afterwards each request has been seen to, and the tree has exactly the windows that the apps have.
    /// `WM_REFRESH_SEED=<seed>` runs one of them and prints what happened.
    @Test func noRequestIsLostInRandomOrders() {
        let environment = ProcessInfo.processInfo.environment
        if let seed = environment["WM_REFRESH_SEED"].flatMap(UInt64.init) {
            let (problems, log) = Self.randomOrder(seed)
            print(log.joined(separator: "\n"))
            #expect(problems.isEmpty, "Seed \(seed): \(problems)")
            return
        }
        var failed = 0, asks = 0
        for seed in 1 ... UInt64(10_000) {
            let (problems, log) = Self.randomOrder(seed)
            asks += log.count
            if problems.isEmpty { continue }
            failed += 1
            if failed <= 5 { Issue.record("Seed \(seed): \(problems.joined(separator: "; "))") }
        }
        #expect(failed == 0, "\(failed) of 10000 random orders")
    }

    private static func randomOrder(_ seed: UInt64) -> (problems: [String], log: [String]) {
        var random = BenchRandom(seed: seed)
        var world = PretendMac(apps: random.number(1 ... 6))
        world.isStrict = true
        for pid in world.apps.keys.sorted() { world.apps[pid]?.delay = random.pick([0, 1, 3, 10, 40, 150, 350]) }
        for _ in 0 ..< random.number(5 ... 40) {
            world.passTime = random.pick([0, 0, 2, 10, 60, 300])
            let pid = random.pick(world.apps.keys.sorted())
            switch random.number(0 ... 19) {
                case 0, 1, 2: world.open(in: pid)
                case 3, 4, 5: world.close(in: pid, &random)
                case 6, 7: if let id = world.apps[pid]?.windows.sorted().first { world.request(.window(id, of: pid)) }
                case 8: world.request(.look)
                case 9: world.request(.layout, random.pick([.now, .after(.milliseconds(280))]))
                case 10: world.request(.everything)
                case 11: world.changeDisplays(for: random.pick([nil, 0, 150, 600]))
                case 12:
                    world.request(.everything)
                    world.request(.everything, .afterQuiet(.milliseconds(400)))
                case 13: world.hang(pid, for: random.pick([50, 900, 1500, 8000, nil]))
                case 14: world.quit(pid)
                case 15: world.misses(in: pid, &random)
                case 16, 17: world.command(random.pick([0, 5, 30, 60, 1500]), closing: random.pick([nil, pid]), closesAfter: random.pick([0, 0, 40, 150, 290, 600, nil]))
                case 18: world.pause(random.number(0 ... 1) == 0)
                default: break
            }
            world.wait(random.pick([0, 0, 1, 4, 20, 90, 110, 500]))
        }
        world.pause(false)
        world.settle()
        world.checkRequests()
        if !world.isTreeRight { world.problems.append("the tree is wrong") }
        return (world.problems, world.log)
    }
}

/// Apps, a tree and time for `RefreshRequests`. Answers are as old as they can be: an app says what it had when it was asked.
/// The pass changes the tree when it ends.
private struct PretendMac {
    struct App {
        var windows: Set<OpaqueWindowId>
        var delay = 2
        var hangsUntil = 0
        var hasQuit = false
        /// Left out of the next answer although it is there. Only if the tree has it: nobody can miss an unknown window.
        var omitted: OpaqueWindowId?
    }
    struct Question { let pid: pid_t; let at: Int; let ends: Int; let windows: AppWindows; let index: Int }
    struct Ask { let pid: pid_t; let at: Int; var isSilent = false }
    struct Pass {
        let work: RefreshRequests.Work
        let at: Int
        var ends: Int
        var isCut = false, isDone = false
        var came: RefreshRequests.Unsettled?
    }
    struct Made {
        let subject: RefreshRequests.Subject
        let at: Int, from: Int
        /// It came while displays changed.
        let waits: Bool
    }

    /// As long as an app that hangs keeps an Accessibility call waiting.
    static let timeout = 1000

    var apps: [pid_t: App] = [:]
    var tree: [OpaqueWindowId: pid_t] = [:]
    var passTime = 0
    /// Checks every step.
    var isStrict = false
    /// Which displays there are, and which ones the tree has.
    private var displays = 0, treeDisplays = 0
    private var displaysAreBackAt: Int?
    private var displaysSettleAt = 0
    private(set) var now = 0
    private(set) var questions: [Question] = []
    private(set) var pass: Pass?
    private(set) var asks: [Ask] = []
    private(set) var passes: [Pass] = []
    private(set) var looks: [Int] = []
    private(set) var log: [String] = []
    var problems: [String] = []

    private var requests = RefreshRequests()
    private var doubts = WindowDoubts()
    private var commands: [Int] = []
    private var lastCommand: (began: Int, ended: Int)?
    private var isPaused = false
    private var made: [Made] = []
    /// Told to close by a command, and when each really closes. An app can refuse.
    private var closing: [(id: OpaqueWindowId, pid: pid_t, at: Int)] = []
    private var closesInTime: Set<OpaqueWindowId> = []
    /// In the tree, but counted as closed.
    private(set) var out: Set<OpaqueWindowId> = []
    private var lastWindow: UInt64 = 100
    /// When a window was left out of an answer, until the tree got a later answer with it.
    private var omittedAt: [OpaqueWindowId: Int] = [:]
    private let start = ContinuousClock.now

    init(apps count: Int) {
        for pid in 1 ... count {
            let ids = (0 ..< 2).map { OpaqueWindowId(UInt64(pid * 10 + $0)) }
            apps[pid_t(pid)] = App(windows: Set(ids))
            for id in ids { tree[id] = pid_t(pid) }
        }
    }

    func time(_ instant: ContinuousClock.Instant) -> Int { Int((instant - start) / .milliseconds(1)) }
    private var instant: ContinuousClock.Instant { start + .milliseconds(now) }

    // MARK: What happens

    /// As in `RefreshOwner`: while paused it goes nowhere.
    mutating func request(_ subject: RefreshRequests.Subject, _ when: RefreshRequests.Time = .now) {
        if isPaused { return }
        note("request \(subject) \(when)")
        let from = if case .afterQuiet(let time) = when { now + Int(time / .milliseconds(1)) } else { now }
        made.append(Made(subject: subject, at: now, from: from, waits: displays != treeDisplays && now < displaysSettleAt))
        requests.request(subject, when, now: instant)
        step()
    }

    mutating func open(in pid: pid_t) {
        guard isAwake(pid) else { return }
        lastWindow += 1
        apps[pid]?.windows.insert(OpaqueWindowId(lastWindow))
        note("open \(lastWindow) in \(pid)")
        request(.app(pid))
    }

    mutating func close(in pid: pid_t, _ random: inout BenchRandom) {
        guard isAwake(pid), let ids = apps[pid]?.windows.sorted(), !ids.isEmpty else { return }
        let id = random.pick(ids)
        apps[pid]?.windows.remove(id)
        note("close \(id) in \(pid)")
        request(.app(pid))
    }

    /// The next answer lacks a window that is there. Not twice in a row: then nobody could tell.
    mutating func misses(in pid: pid_t, _ random: inout BenchRandom) {
        guard let ids = apps[pid]?.windows.subtracting(omittedAt.keys).sorted(), !ids.isEmpty, apps[pid]?.omitted == nil else { return }
        let id = random.pick(ids)
        apps[pid]?.omitted = id
        note("\(pid) will leave out \(id)")
        request(random.pick([.app(pid), .again(pid), .everything]))
    }

    /// They are back after this time. Nil: they stay so.
    mutating func changeDisplays(for time: Int?) {
        displays += 1
        displaysAreBackAt = time.map { now + $0 }
        reportDisplays()
    }

    private mutating func reportDisplays() {
        displaysSettleAt = now + 300
        request(.displays, .afterQuiet(.milliseconds(300)))
    }

    mutating func hang(_ pid: pid_t, for time: Int?) {
        apps[pid]?.hangsUntil = time.map { now + $0 } ?? .max
        note("\(pid) hangs")
    }

    mutating func quit(_ pid: pid_t) {
        guard apps[pid]?.hasQuit == false else { return }
        apps[pid]?.hasQuit = true
        apps[pid]?.windows = []
        note("\(pid) quits")
        request(.app(pid))
    }

    mutating func pause(_ isPaused: Bool) {
        command(0)
        self.isPaused = isPaused
        note(isPaused ? "pause" : "resume")
    }

    mutating func command(_ time: Int, closing pid: pid_t? = nil, closesAfter: Int? = 0) {
        note("command")
        treeDisplays = displays
        if requests.commandBegan(now: instant) { cut() }
        commands.append(now + time)
        lastCommand = (now, lastCommand?.ended ?? 0)
        if let pid, isAwake(pid), let id = apps[pid]?.windows.sorted().first(where: { tree[$0] == pid && !out.contains($0) }) {
            note("it closes \(id) after \(closesAfter.map(String.init) ?? "never")")
            doubts.closing(id, now: instant)
            out.insert(id)
            if let closesAfter { closing.append((id, pid, now + closesAfter)) }
            if closesAfter.map({ $0 < 300 }) == true { closesInTime.insert(id) }
        }
        step()
        wait(0)
    }

    private mutating func cut() {
        questions = []
        cutPass()
    }

    private mutating func cutPass() {
        guard var pass, !pass.isCut else { return }
        pass.isCut = true
        // It stops soon, but not at once. It can also be through with everything and only not have said so yet
        pass.ends = min(pass.ends, now + now % 40)
        if now % 3 == 0 { pass.came = take(pass.work) }
        self.pass = pass
    }

    private func isAwake(_ pid: pid_t) -> Bool { apps[pid].map { !$0.hasQuit && $0.hangsUntil <= now } ?? false }

    // MARK: Time

    mutating func wait(_ time: Int) { run(until: now + time) }
    /// Until nothing more happens by itself.
    mutating func settle() {
        run(until: now + 1_000_000)
        if requests.due != nil && !isPaused || !questions.isEmpty || pass != nil { problems.append("it never settles") }
    }

    private mutating func run(until end: Int) {
        while true {
            let due = isPaused ? nil : requests.due.map(self.time)
            let next = (questions.map(\.ends) + commands + closing.map { $0.at } + [pass?.ends, due, displaysAreBackAt].compactMap(\.self)).min()
            guard let next, next <= end else { break }
            now = max(now, next)
            if let time = displaysAreBackAt, time <= now {
                (displays, displaysAreBackAt) = (displays - 1, nil)
                reportDisplays()
            } else if let index = closing.firstIndex(where: { $0.at <= now }) {
                let (id, pid, _) = closing.remove(at: index)
                if apps[pid]?.windows.remove(id) != nil { note("\(id) has closed"); request(.app(pid)) }
            } else if let index = commands.firstIndex(where: { $0 <= now }) {
                commands.remove(at: index)
                note("command ends")
                treeDisplays = displays
                if requests.commandEnded(now: instant) { cut() }
                lastCommand = (lastCommand?.began ?? now, now)
            } else if let index = questions.firstIndex(where: { $0.ends <= now }) {
                let question = questions.remove(at: index)
                note("\(question.pid) says \(question.windows)")
                if question.windows == .silent { asks[question.index].isSilent = true }
                let changesTree = switch question.windows {
                    case .has(let has, let missing, _): !missing.isEmpty || has.keys.contains { tree[$0] == nil }
                    case .silent: false
                    case .quit: true
                }
                requests.answered(question.pid, question.windows, changesTree: changesTree, now: instant)
            } else if let pass, pass.ends <= now {
                self.end(pass)
            }
            step()
        }
        if end < 1_000_000 { now = max(now, end) }
    }

    private mutating func step() {
        if isPaused { return }
        let apps = apps, tree = tree
        let haveMoved = displays != treeDisplays
        let actions = requests.next(now: instant, haveDisplaysMoved: { haveMoved }) { Set(apps.filter { !$0.value.hasQuit }.keys).union(tree.values) }
        if requests.isBetweenDisplays { cutPass() }
        if haveMoved, now < displaysSettleAt, !actions.isEmpty { problems.append("\(now): \(actions) while displays change") }
        for action in actions {
            if action == .look {
                note("look")
                looks.append(now)
                continue
            }
            if isStrict, !requests.isOverdue, let lastCommand {
                let isHeld = commands.isEmpty ? now < lastCommand.ended + 100 : now < lastCommand.began + 1000
                if isHeld { problems.append("\(now): \(action) during a command") }
            }
            switch action {
                case .ask(let pid): ask(pid)
                case .pass(let work):
                    note("pass \(work.answers.keys.sorted()) \(work.windows.keys.sorted())")
                    if pass != nil { problems.append("\(now): two passes at a time") }
                    treeDisplays = displays
                    pass = Pass(work: work, at: now, ends: now + passTime)
                    passes.append(pass!)
                case .look: break
            }
        }
        if let due = requests.due, due <= instant { problems.append("\(now): due at once, again and again") }
    }

    private mutating func ask(_ pid: pid_t) {
        note("ask \(pid)")
        if questions.contains(where: { $0.pid == pid }) { problems.append("\(now): two questions to \(pid) at a time") }
        let app = apps[pid]
        var answer = AppWindows.quit, ends = now
        if let app, !app.hasQuit {
            var windows = app.windows
            if let omitted = app.omitted, tree[omitted] != nil { windows.remove(omitted) }
            let missing = Set(tree.filter { $0.value == pid }.keys).subtracting(windows)
            answer = .has(Dictionary(uniqueKeysWithValues: windows.map { ($0, .alive) }), missing: missing)
            ends = max(now, app.hangsUntil == .max ? .max - 10_000 : app.hangsUntil) + app.delay
            if ends > now + Self.timeout {
                (answer, ends) = (.silent, now + Self.timeout)
            } else if let omitted = app.omitted {
                apps[pid]?.omitted = nil
                if tree[omitted] != nil { omittedAt[omitted] = now }
            }
        }
        questions.append(Question(pid: pid, at: now, ends: ends, windows: answer, index: asks.count))
        asks.append(Ask(pid: pid, at: now))
    }

    private mutating func end(_ pass: Pass) {
        self.pass = nil
        let came = pass.isCut ? pass.came : take(pass.work)
        note(came == nil ? "pass was cut" : "pass ends")
        passes[passes.count - 1].isDone = came != nil
        requests.passEnded(pass.work, came, now: instant)
    }

    private mutating func take(_ work: RefreshRequests.Work) -> RefreshRequests.Unsettled {
        var unsettled = RefreshRequests.Unsettled()
        for (pid, answer) in work.answers {
            if answer.windows == .silent { problems.append("\(now): a pass got a silent app") }
            for id in tree.filter({ $0.value == pid }).keys {
                switch doubts.find(id, in: answer, now: instant) {
                    case .unknown: break
                    case .there:
                        if out.remove(id) != nil { note("\(id) is back") }
                        if closesInTime.contains(id) { problems.append("\(now): \(id) is back although a command closed it") }
                    case .out:
                        out.insert(id)
                        note("\(id) is out")
                    case .gone:
                        tree[id] = nil
                        doubts.removed(id)
                        out.remove(id)
                        note("\(id) is gone")
                        if apps[pid]?.windows.contains(id) == true { problems.append("\(now): \(id) was missing only once") }
                }
                if doubts.contains(id) || !answer.windows.isAbout(id) { unsettled.inDoubt.insert(pid) }
            }
            guard case .has(let windows, _, _) = answer.windows else { continue }
            for id in windows.keys {
                if let time = omittedAt[id], self.time(answer.asked) > time { omittedAt[id] = nil }
                if tree[id] == nil { tree[id] = pid }
            }
        }
        return unsettled
    }

    private mutating func note(_ text: String) { log.append("\(now): \(text)") }

    // MARK: Checks

    /// Apps that hang keep what they had.
    var isTreeRight: Bool {
        apps.allSatisfy { pid, app in
            app.hangsUntil > now || Set(tree.filter { $0.value == pid }.keys) == app.windows && app.windows.isDisjoint(with: out)
        }
    }

    mutating func checkRequests() {
        let done = passes.filter(\.isDone)
        func isAsked(_ pid: pid_t, since time: Int) -> Bool {
            done.contains { $0.work.answers[pid].map { self.time($0.asked) >= time } == true }
                || apps[pid].map { $0.hangsUntil > now } == true && asks.contains { $0.pid == pid && $0.at >= time && $0.isSilent }
        }
        for one in made {
            let isServed = switch one.subject {
                case .app(let pid), .again(let pid): isAsked(pid, since: one.from)
                case .window(let id, of: let pid):
                    done.contains { $0.at >= one.from && $0.work.windows[id] != nil } || isAsked(pid, since: one.from)
                case .layout: done.contains { $0.at >= one.from }
                case .look: looks.contains { one.waits ? $0 >= one.at : $0 == one.at }
                case .displays, .everything:
                    done.contains { $0.at >= one.from } && apps.allSatisfy { $1.hasQuit || isAsked($0, since: one.from) }
                        && (one.subject == .everything || looks.contains { $0 >= one.from })
            }
            if !isServed { problems.append("nobody saw to \(one.subject) of \(one.at)") }
        }
    }
}

extension OpaqueWindowId: Comparable {
    public static func < (a: OpaqueWindowId, b: OpaqueWindowId) -> Bool { a.rawId < b.rawId }
}
