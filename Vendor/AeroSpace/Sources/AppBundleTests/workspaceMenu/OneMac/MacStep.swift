import AppKit
import Common
@testable import AppBundle

/// One thing that the person, an app or macOS does. Windows and apps are numbers that count round, so a sequence still makes
/// sense when steps are taken out of it.
enum MacStep: Equatable, CustomStringConvertible {
    /// A shortcut of ours.
    case key(String)
    case wait(Int)
    // The person
    case click(Int), clickLate(Int)
    /// Cmd-Tab, or a click in the Dock.
    case pick(app: Int, isDock: Bool)
    case drag(Int, x: Int, y: Int)
    case open(app: Int), close(Int), minimise(Int), restore(Int)
    /// Native fullscreen, of the window with the keys.
    case fullscreen, leaveFullscreen
    case hide(app: Int), unhide(app: Int)
    case tab(Int)
    case missionControl(Int)
    /// Locked, or asleep, for this long.
    case lock(Int)
    case pause, resume, quit
    // Apps
    case movesItself(Int)
    /// A link, a script: it comes to the front and nobody asked.
    case comes(app: Int)
    case hangs(app: Int, Int), fails(app: Int, Int), ignores(app: Int), flag(app: Int)
    case quits(app: Int)
    // Displays
    case unplug, plug, resolution, noDisplay(Int)
    /// The window list can't be read for this long.
    case unreadable(Int)

    var description: String {
        switch self {
            case .key(let raw): raw
            case .wait(let time): "wait \(time) ms"
            case .click(let window): "click window \(window)"
            case .clickLate(let window): "click window \(window) that is on its way out"
            case .pick(let app, let isDock): "\(isDock ? "Dock" : "Cmd-Tab") to app \(app)"
            case .drag(let window, let x, let y): "drag window \(window) by \(x),\(y)"
            case .open(let app): "app \(app) opens a window"
            case .close(let window): "window \(window) closes"
            case .minimise(let window): "window \(window) goes to the Dock"
            case .restore(let window): "window \(window) comes from the Dock"
            case .fullscreen: "native fullscreen"
            case .leaveFullscreen: "out of native fullscreen"
            case .hide(let app): "hide app \(app)"
            case .unhide(let app): "unhide app \(app)"
            case .tab(let window): "tab change in window \(window)"
            case .missionControl(let time): "Mission Control for \(time) ms"
            case .lock(let time): "locked for \(time) ms"
            case .pause: "pause"
            case .resume: "resume"
            case .quit: "quit"
            case .movesItself(let window): "window \(window) moves itself"
            case .comes(let app): "app \(app) comes forward by itself"
            case .hangs(let app, let time): "app \(app) hangs for \(time) ms"
            case .fails(let app, let count): "app \(app) fails \(count) times"
            case .ignores(let app): "app \(app) ignores an activation"
            case .flag(let app): "app \(app) gets the flag"
            case .quits(let app): "app \(app) quits"
            case .unplug: "the second display goes"
            case .plug: "the second display comes"
            case .resolution: "the first display changes its size"
            case .noDisplay(let time): "no display for \(time) ms"
            case .unreadable(let time): "no window list for \(time) ms"
        }
    }
}

/// The Mac and the arrangement that a run begins with.
struct MacWorld {
    struct App {
        var traits = FakeApp.Traits()
        var flag = false
    }

    struct Window {
        var app: Int
        var workspace: Int
        var isFree = false
        var frame: CGRect?
    }

    var seed: UInt64 = 1
    var displays: [FakeMac.Display] = [.wide]
    var habits = FakeMac.Habits()
    var apps: [App]
    var windows: [Window]
    /// By workspace. The others keep the windows as they come.
    var layouts: [Int: LayoutRecipe] = [:]
    /// What the smallest job on the main thread takes.
    var least: Micro = 50

    /// Everything happens at once.
    static func perfect(displays: [FakeMac.Display] = [.wide], windows: [Window]) -> MacWorld {
        MacWorld(displays: displays, apps: (0 ... (windows.map(\.app).max() ?? 0)).map { _ in App() }, windows: windows, least: 0)
    }

    /// One app each, two windows on every workspace.
    static func perfect(displays: [FakeMac.Display] = [.wide]) -> MacWorld { .perfect(displays: displays, windows: (0 ..< 8).map { Window(app: $0, workspace: $0 % 4 + 1) }) }
}

/// A switch that can be put on the fake Mac.
enum Contestant: String, CaseIterable {
    case a = "A", b = "B"

    @MainActor func make(_ mac: FakeMac, _ tree: EngineTree) -> any SwitchUnderTest {
        switch self {
            case .a: NewSwitch(mac, tree, BrainA(mac.displays, now: 0))
            case .b: NewSwitch(mac, tree, BrainB(mac.displays))
        }
    }
}

/// One run: a Mac, a program on it, and the judge who watches.
@MainActor
final class MacRun {
    let mac: FakeMac
    let tree: EngineTree
    let program: any SwitchUnderTest
    private(set) var judge: SwitchJudge!
    /// The program has ended.
    private(set) var hasQuit = false
    private let spare: [FakeMac.Display]
    private var held = 0

    convenience init(_ world: MacWorld, _ contestant: Contestant) async { await self.init(world) { contestant.make($0, $1) } }

    init(_ world: MacWorld, _ make: (FakeMac, EngineTree) -> any SwitchUnderTest) async {
        let mac = FakeMac(world.displays, seed: world.seed)
        self.mac = mac
        mac.habits = world.habits
        mac.main.least = world.least
        spare = world.displays
        let tree = EngineTree(mac)
        self.tree = tree
        for (index, app) in world.apps.enumerated() { _ = mac.makeApp("app\(index)", app.traits, flag: app.flag) }
        workspaceMenuSetTilingLayouts(default: .free, workspaces: Dictionary(uniqueKeysWithValues: world.layouts.map { ("\($0)", .shaped($1)) }))
        for number in 1 ... 4 { _ = Workspace.get(byName: "\(number)") }
        if world.displays.count > 1 {
            let second = unsafe testMonitorInfos[1]
            for name in ["3", "4"] { _ = second.bindWorkspace(Workspace.get(byName: name)) }
            _ = second.setVisibleWorkspace(Workspace.get(byName: "3"))
        }
        for (index, window) in world.windows.enumerated() {
            let area = world.displays[world.displays.count > 1 && window.workspace > 2 ? 1 : 0].area
            let frame = window.frame ?? CGRect(x: area.minX + 40 * CGFloat(index + 1), y: area.minY + 30 * CGFloat(index + 1), width: 640, height: 480)
            tree.add(mac.makeWindow(mac.apps[window.app], frame), on: Workspace.get(byName: "\(window.workspace)"), floating: window.isFree)
        }
        // The first window has the keys
        let first = mac.windows.values.min { $0.id < $1.id }
        _ = first.flatMap { tree.windows[$0.id] }?.focusWindow()
        program = make(mac, tree)
        first.map { mac.comesToFront($0.app, $0) }
        await program.start()
        await settle()
        // Everybody knows the size of every window by now
        for number in [2, 3, 4, 1] {
            await press("workspace \(number)")
            await settle()
        }
        judge = SwitchJudge(mac, program)
    }

    private func press(_ raw: String) async {
        mac.main.post("key") { [program] in await program.pressed(raw) }
        await mac.pass(1.ms)
    }

    private func settle() async {
        await mac.pass(400.ms)
        for _ in 0 ..< 40 where !isStill { await mac.pass(200.ms) }
    }

    private var isStill: Bool {
        program.waiting.isEmpty && mac.main.openJobs.isEmpty && mac.underWay == 0 && mac.apps.allSatisfy { $0.openRequests == 0 && $0.thread.openJobs == 0 }
            && mac.windows.values.allSatisfy { $0.settles <= mac.clock.now }
    }

    // MARK: Steps

    private var living: [FakeWindow] { mac.windows.values.filter { $0.place == .desktop && !$0.app.isHidden }.sorted { $0.id < $1.id } }

    private func window(_ number: Int, _ windows: [FakeWindow]) -> FakeWindow? { windows.isEmpty ? nil : windows[number % windows.count] }
    private func app(_ number: Int) -> FakeApp? {
        let apps = mac.apps.filter { !$0.hasEnded }
        return apps.isEmpty ? nil : apps[number % apps.count]
    }

    private func isInView(_ window: FakeWindow) -> Bool { mac.openPoint(of: window) != nil }
    private func isShown(_ window: FakeWindow) -> Bool { tree.windows[window.id]?.nodeWorkspace?.isVisible ?? false }

    private func press(on window: FakeWindow) {
        mac.tell("button") { $0.buttonDown(on: window.id, of: window.app.pid) }
        mac.comesToFront(window.app, window)
    }

    func play(_ step: MacStep) async {
        if hasQuit { return }
        switch step {
            case .key(let raw):
                judge.presses(raw)
                mac.main.post("key") { [program] in await program.pressed(raw) }
            case .wait(let time):
                // In parts, so that the judge sees every rest
                for _ in 0 ..< time / 100 { await mac.pass(100.ms); judge.looksAround() }
                await mac.pass((time % 100).ms)
            case .click(let number):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                judge.picks(window.id)
                press(on: window)
                await mac.pass(60.ms)
                mac.tell("button") { $0.buttonUp() }
            case .clickLate(let number):
                guard judge.canSayWhoFollows, let window = window(number, living.filter { isInView($0) && !isShown($0) }) else { break }
                judge.clicksLate(window.id)
                press(on: window)
                await mac.pass(60.ms)
                mac.tell("button") { $0.buttonUp() }
            case .pick(let number, let isDock):
                guard let app = app(number), !app.isHidden, app !== mac.front else { break }
                judge.picks(app.mainWindow?.id)
                mac.tell("person") { if isDock { $0.buttonDown(on: nil, of: nil) } else { $0.pressedCommandKey() } }
                await mac.pass(mac.pick(5.ms ... 30.ms))
                mac.comesToFront(app)
                if isDock { mac.tell("button") { $0.buttonUp() } }
            case .drag(let number, let x, let y):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                judge.picks(window.id)
                judge.moves(window.id)
                press(on: window)
                let start = window.shown
                for step in 1 ... 5 {
                    await mac.pass(10.ms)
                    if window.place == .desktop { mac.put(window, at: start.offsetBy(dx: CGFloat(x * step / 5), dy: CGFloat(y * step / 5))) }
                }
                await mac.pass(30.ms)
                judge.moves(window.id)
                if tree.windows[window.id]?.isFloating == true { judge.drops(window.id, on: mac.display(of: window)) }
                mac.tell("button") { $0.buttonUp() }
            case .open(let number):
                guard let app = app(number), !app.isHidden, mac.windows.values.count(where: { $0.place != .closed }) < 14 else { break }
                let area = mac.displays.first?.area ?? .zero
                judge.opens(mac.open(app, CGRect(x: area.minX + 100, y: area.minY + 80, width: 700, height: 500)).id)
            case .close(let number):
                guard let window = window(number, living), living.count > 3 else { break }
                judge.loses([window.id])
                mac.close(window)
            case .minimise(let number):
                guard let window = window(number, living.filter(isInView)), living.count > 3 else { break }
                judge.loses([window.id])
                mac.take(window, to: .dock)
            case .restore(let number):
                guard let window = window(number, mac.windows.values.filter { $0.place == .dock && !$0.app.isHidden }.sorted { $0.id < $1.id }) else { break }
                judge.opens(window.id)
                mac.bringBack(window)
            case .fullscreen:
                guard let window = mac.keyWindow, window.place == .desktop, isInView(window), isShown(window) else { break }
                judge.disturbs()
                mac.take(window, to: .fullscreen)
            case .leaveFullscreen:
                guard let window = mac.keyWindow, window.place == .fullscreen else { break }
                judge.picks(window.id)
                judge.moves(window.id)
                mac.bringBack(window)
            case .hide(let number):
                guard let app = app(number), !app.isHidden, mac.apps.count(where: { !$0.isHidden && !$0.hasEnded }) > 2 else { break }
                judge.hides(app.windows.map(\.id))
                mac.hide(app)
            case .unhide(let number):
                let hidden = mac.apps.filter { $0.isHidden && !$0.hasEnded }
                guard !hidden.isEmpty else { break }
                let app = hidden[number % hidden.count]
                judge.disturbs()
                judge.picks(app.mainWindow?.id)
                mac.unhide(app)
            case .tab(let number):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                let new = mac.changeTab(window)
                judge.changesTab(window.id, new.id)
            case .missionControl(let time):
                judge.disturbs()
                mac.beginsMissionControl()
                await mac.pass(time.ms)
                mac.endsMissionControl()
            case .lock(let time):
                judge.disturbs()
                mac.lock()
                await mac.pass(time.ms)
                mac.wake()
            case .pause:
                if !TrayMenuModel.shared.isEnabled { break }
                judge.pauses()
                mac.main.post("pause") { [program] in program.pause() }
            case .resume:
                if TrayMenuModel.shared.isEnabled { break }
                judge.resumes()
                mac.main.post("resume") { [program] in await program.resume() }
            case .quit:
                judge.quits()
                hasQuit = true
                mac.main.post("quit") { [program] in program.quit() }
            case .movesItself(let number):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                judge.moves(window.id)
                mac.put(window, at: window.own.offsetBy(dx: 40, dy: 20))
            case .comes(let number):
                guard judge.canSayWhoFollows, let app = app(number), !app.isHidden, app !== mac.front else { break }
                judge.comesByItself(app.mainWindow?.id)
                mac.comesToFront(app)
            case .hangs(let number, let time):
                judge.isDisturbedBy(app(number))
                app(number)?.hangs(for: time.ms)
            case .fails(let number, let count):
                judge.isDisturbedBy(app(number))
                app(number)?.failures = count
            case .ignores(let number):
                judge.isDisturbedBy(app(number))
                app(number)?.ignoredActivations = 1
            case .flag(let number): app(number)?.othersSetFlag(true)
            case .quits(let number):
                guard let app = app(number), mac.apps.count(where: { !$0.hasEnded }) > 3 else { break }
                judge.loses(app.windows.map(\.id))
                mac.quits(app)
            case .unplug:
                guard mac.displays.count == 2 else { break }
                judge.displaysChange()
                mac.setDisplays([mac.displays[0]])
            case .plug:
                guard mac.displays.count == 1, spare.count == 2 else { break }
                judge.displaysChange()
                mac.setDisplays([mac.displays[0], spare[1]])
            case .resolution:
                guard let first = mac.displays.first else { break }
                judge.displaysChange()
                let isSmall = first.frame.width < 1700, wide = FakeMac.Display.wide
                mac.setDisplays([isSmall ? wide : FakeMac.Display(1, CGRect(x: 0, y: 0, width: 1512, height: 982))] + mac.displays.dropFirst())
            case .noDisplay(let time):
                let before = mac.displays
                judge.displaysChange()
                mac.setDisplays([])
                await mac.pass(time.ms)
                mac.setDisplays(before)
            case .unreadable(let time):
                mac.isListReadable = false
                mac.clock.after(time.ms) { [mac] in mac.isListReadable = true }
        }
        await mac.pass(1.ms)
        judge.looksAround()
    }

    struct Outcome {
        var findings: [Finding]
        var times: SwitchTimes
        var log: String
    }

    /// Every app answers again, and nothing else happens.
    func end() async -> Outcome {
        for app in mac.apps {
            app.failures = 0
            app.ignoredActivations = 0
            app.wakesUp()
        }
        mac.isListReadable = true
        for _ in 0 ..< 50 { await mac.pass(100.ms); judge.looksAround() }
        judge.ends()
        let outcome = Outcome(findings: judge.findings, times: judge.times, log: mac.trace.text)
        mac.finish()
        tree.finish()
        return outcome
    }
}

// MARK: - Sequences

/// A world and what happens in it.
struct MacSequence {
    var world: MacWorld
    var steps: [MacStep]

    @MainActor func run(_ contestant: Contestant, isTraced: Bool = false) async -> MacRun.Outcome {
        await run(isTraced: isTraced) { contestant.make($0, $1) }
    }

    @MainActor func run(isTraced: Bool = false, _ make: (FakeMac, EngineTree) -> any SwitchUnderTest) async -> MacRun.Outcome {
        let run = await MacRun(world, make)
        run.mac.trace.isOn = isTraced
        for step in steps {
            run.mac.trace.add("-- \(step)")
            await run.play(step)
        }
        return await run.end()
    }

    /// Takes out steps as long as this is still found.
    @MainActor func shortened(keeping question: Question, _ contestant: Contestant, isExcused: Bool) async -> MacSequence {
        var best = self
        var size = max(1, steps.count / 2)
        while true {
            var index = 0
            while index < best.steps.count {
                var shorter = best
                shorter.steps.removeSubrange(index ..< min(index + size, best.steps.count))
                let findings = await shorter.run(contestant).findings
                if findings.contains(where: { $0.question == question && $0.isExcused == isExcused }) { best = shorter } else { index += size }
            }
            if size == 1 { return best }
            size /= 2
        }
    }
}
