import AppKit
import Common
@testable import AppBundle

/// One thing that the person, an app or macOS does. Windows and apps are numbers that count round, so a sequence still makes
/// sense when steps are taken out of it. A window's number below zero is its own: -3 is window 3, if it can be meant.
enum MacStep: Equatable, CustomStringConvertible {
    /// As a number: the window or app that is in front by then. "front" in words.
    static let front = -1000
    /// The same for `tab`, which then goes to a tab that was there before. "next" in words.
    static let next = -999

    /// A shortcut of ours.
    case key(String)
    /// A mouse button that stands for the shortcut: held, or moved in some direction. The app in front hears nothing of it.
    case mouse(String)
    /// The pointer goes to this display, into this window, or a little further in the same one. It stays there until the focus could follow.
    case point(Int), hover(Int), nudge
    /// To a place that doesn't depend on any window, by its coordinates.
    case over(Int, Int)
    /// On one of the pictures beside a scrolling row, if there is one.
    case clickPicture(Int), hoverPicture(Int)
    /// Three fingers go so many points to the right on the trackpad, or to the left, in so many milliseconds. They rest for a while before
    /// they are lifted, or stay down.
    case pan(Int, ms: Int, rest: Int), panAndHold(Int, ms: Int), lift
    case wait(Int)
    // The person
    case click(Int), clickLate(Int)
    /// A click where no window is, on this display.
    case wallpaper(Int)
    /// In the settings: so many points between the windows.
    case gaps(Int)
    /// In our panel: the card of this window is dragged onto a workspace.
    case card(Int, to: Int)
    /// Cmd-Tab, a click in the Dock, or something in a menu that opens the app. With Option held the Dock also hides the app in front.
    case pick(app: Int, isDock: Bool, isMenu: Bool = false, hidesOther: Bool = false)
    /// Cmd-Tab to an app that has no window: the Finder often, or one whose last window has closed. It is in front, and nobody has the keys.
    case pickEmpty(app: Int)
    /// ⌘`: the next window of the app in front, also one that waits in its corner.
    case cycle
    case drag(Int, x: Int, y: Int)
    /// They take the right edge of a window, or the lower one, and make it wider or higher by this.
    case edge(Int, x: Int, y: Int)
    /// The same, but they keep it in their hand and go on with shortcuts. Anything else lets it go first.
    case grab(Int, x: Int, y: Int), letGo
    case open(app: Int), close(Int), minimise(Int), restore(Int)
    /// The app in front opens a dialog over its window.
    case dialog
    /// The window with the keys shows a bubble for so many milliseconds.
    case bubble(Int)
    /// An app that didn't run is started, one like this one. It is busy with itself for so many milliseconds, and its first window shows so long after it came.
    case launch(app: Int, ms: Int, shows: Int)
    /// Native fullscreen, of the window with the keys.
    case fullscreen, leaveFullscreen
    case hide(app: Int), unhide(app: Int)
    case tab(Int)
    case missionControl(Int)
    /// Locked, or asleep, for this long.
    case lock(Int)
    /// The lid is closed for so long, and meanwhile this display goes, or one that was away comes back: another desk.
    case sleeps(display: Int, ms: Int)
    case pause, resume, quit
    /// The program ends, or crashes, and starts again so many milliseconds later.
    case restart(isCrash: Bool, after: Int)
    // Apps
    case movesItself(Int)
    /// A link, a script: it comes to the front and nobody asked.
    case comes(app: Int)
    case hangs(app: Int, Int), fails(app: Int, Int), ignores(app: Int), flag(app: Int)
    case quits(app: Int)
    /// In our panel the person changes how the workspace that they are on is laid out: "loose" and "keep" for Keep layout off and on, or the
    /// name of a layout.
    case panel(String)
    /// Another tab shows, also in the background or on a workspace that is hidden, and nobody has asked for it.
    case changesTab(Int)
    // Displays
    case unplug, plug, resolution, noDisplay(Int)
    /// For more than two: this one goes or comes, all of them get another arrangement, or one gets another size.
    case unplugs(Int), plugs(Int), arranges(Int), resizes(Int)
    /// The pointer is pushed against the lower edge of this display, and the Dock comes there from another one.
    case dockGoes(Int)
    /// The window list can't be read for this long.
    case unreadable(Int)

    /// Cmd-Tab, Cmd-W, Cmd-H and the like.
    var isWithCommand: Bool {
        switch self {
            case .pick(_, isDock: false, isMenu: false, _), .cycle, .close, .minimise, .hide, .quits: true
            default: false
        }
    }

    /// Our shortcut for it, also with `--quit-if-last-window`.
    var isClose: Bool { if case .key(let raw) = self { SwitchJudge.isClose(raw) } else { false } }

    /// The rest happens by itself, and at any time.
    var isOfPerson: Bool {
        switch self {
            case .quits(app: Self.front): true // With ⌘Q
            case .wait, .movesItself, .comes, .hangs, .fails, .ignores, .flag, .quits, .changesTab, .unplug, .plug, .resolution, .noDisplay, .unplugs, .plugs, .arranges, .resizes, .unreadable: false
            default: true
        }
    }

    /// "workspace 2", "wait 40", "hangs 1 400": the name of the step and its numbers, or a command. To try something by hand.
    init(_ text: String) {
        let words = text.split(separator: " ").map(String.init), numbers = words.dropFirst().compactMap { $0 == "front" ? Self.front : $0 == "next" ? Self.next : Int($0) }
        func number(_ index: Int) -> Int { numbers.indices.contains(index) ? numbers[index] : 0 }
        self = switch words[0] {
            case "wait": .wait(number(0))
            case "click": .click(number(0))
            case "clickLate": .clickLate(number(0))
            case "wallpaper": .wallpaper(number(0))
            case "gaps": .gaps(number(0))
            case "tabEmpty": .pickEmpty(app: number(0))
            case "card": .card(number(0), to: number(1))
            case "tab": .pick(app: number(0), isDock: false)
            case "cycle": .cycle
            case "dock": .pick(app: number(0), isDock: true)
            case "dockOption": .pick(app: number(0), isDock: true, hidesOther: true)
            case "menu": .pick(app: number(0), isDock: false, isMenu: true)
            case "drag": .drag(number(0), x: number(1), y: number(2))
            case "edge": .edge(number(0), x: number(1), y: number(2))
            case "grab": .grab(number(0), x: number(1), y: number(2))
            case "letGo": .letGo
            case "open": .open(app: number(0))
            case "dialog": .dialog
            case "bubble": .bubble(number(0))
            case "launch": .launch(app: number(0), ms: number(1), shows: number(2))
            case "shut": .close(number(0))
            case "minimise": .minimise(number(0))
            case "restore": .restore(number(0))
            case "native": .fullscreen
            case "leave": .leaveFullscreen
            case "hide": .hide(app: number(0))
            case "unhide": .unhide(app: number(0))
            case "changeTab": .tab(number(0))
            case "mission": .missionControl(number(0))
            case "lock": .lock(number(0))
            case "sleeps": .sleeps(display: number(0), ms: number(1))
            case "pause": .pause
            case "resume": .resume
            case "quit": .quit
            case "restart", "crash": .restart(isCrash: words[0] == "crash", after: number(0))
            case "moves": .movesItself(number(0))
            case "comes": .comes(app: number(0))
            case "hangs": .hangs(app: number(0), number(1))
            case "fails": .fails(app: number(0), number(1))
            case "ignores": .ignores(app: number(0))
            case "flag": .flag(app: number(0))
            case "quits": .quits(app: number(0))
            case "mouse": .mouse(words.dropFirst().joined(separator: " "))
            case "point": .point(number(0))
            case "hover": .hover(number(0))
            case "over": .over(number(0), number(1))
            case "picture": .clickPicture(number(0))
            case "hoverPicture": .hoverPicture(number(0))
            case "nudge": .nudge
            case "pan": .pan(number(0), ms: number(1), rest: number(2))
            case "panHold": .panAndHold(number(0), ms: number(1))
            case "lift": .lift
            case "panel": .panel(words.dropFirst().joined(separator: " "))
            case "tabItself": .changesTab(number(0))
            case "unplugs": .unplugs(number(0))
            case "plugs": .plugs(number(0))
            case "arranges": .arranges(number(0))
            case "resizes": .resizes(number(0))
            case "dockTo": .dockGoes(number(0))
            case "unplug": .unplug
            case "plug": .plug
            case "resolution": .resolution
            case "noDisplay": .noDisplay(number(0))
            case "unreadable": .unreadable(number(0))
            default: .key(text)
        }
    }

    var description: String {
        switch self {
            case .close(Self.front): "the window in front closes"
            case .minimise(Self.front): "the window in front goes to the Dock"
            case .hide(app: Self.front): "hide the app in front"
            case .quits(app: Self.front): "the app in front quits"
            case .tab(Self.front): "a new tab in the window in front"
            case .tab(Self.next): "the next tab in the window in front"
            case .key(let raw): raw
            case .mouse(let raw): "mouse \(raw)"
            case .point(let display): "the pointer goes to display \(display)"
            case .hover(let window): "the pointer goes to window \(window)"
            case .nudge: "the pointer moves a little"
            case .over(let x, let y): "the pointer goes to \(x),\(y)"
            case .clickPicture(let number): "click picture \(number) beside the row"
            case .hoverPicture(let number): "the pointer goes to picture \(number) beside the row"
            case .wallpaper(let display): "click the wallpaper of display \(display)"
            case .gaps(let points): "in the settings: \(points) points between the windows"
            case .pickEmpty(let app): "Cmd-Tab to app \(app), which has no window"
            case .card(let window, let workspace): "in the panel: the card of window \(window) goes onto workspace \(workspace)"
            case .cycle: "Cmd-` to the next window of the app"
            case .edge(let window, let x, let y): "drag the edge of window \(window) by \(x),\(y)"
            case .pan(let x, let time, let rest): "fingers go \(x) points in \(time) ms, rest \(rest) ms and are lifted"
            case .panAndHold(let x, let time): "fingers go \(x) points in \(time) ms and stay down"
            case .lift: "the fingers are lifted"
            case .panel(let choice): "in the panel: \(choice)"
            case .changesTab(let window): "window \(window) shows another tab by itself"
            case .unplugs(let display): "display \(display) goes"
            case .plugs(let display): "display \(display) comes"
            case .arranges(let number): "the displays are arranged anew (\(number))"
            case .resizes(let display): "display \(display) gets another size"
            case .dockGoes(let display): "the Dock goes to display \(display)"
            case .wait(let time): "wait \(time) ms"
            case .click(let window): "click window \(window)"
            case .clickLate(let window): "click window \(window) that is on its way out"
            case .pick(let app, let isDock, let isMenu, let hides): "\(isDock ? "Dock" : isMenu ? "something in a menu" : "Cmd-Tab") to app \(app)\(hides ? " with Option" : "")"
            case .drag(let window, let x, let y): "drag window \(window) by \(x),\(y)"
            case .grab(let window, let x, let y): "drag window \(window) by \(x),\(y) and hold it"
            case .letGo: "let go"
            case .open(let app): "app \(app) opens a window"
            case .dialog: "the app in front opens a dialog"
            case .bubble(let ms): "the window in front shows a bubble for \(ms) ms"
            case .launch(let app, let ms, let shows): "an app like app \(app) is started, is busy for \(ms) ms and shows its window after \(shows) ms"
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
            case .sleeps(let display, let time): "asleep for \(time) ms, and meanwhile display \(display) goes or another one comes"
            case .pause: "pause"
            case .resume: "resume"
            case .quit: "quit"
            case .restart(let isCrash, let time): "the program \(isCrash ? "crashes" : "ends") and starts again after \(time) ms"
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
        /// They were all open before the engine started, and it only ever saw the one in front.
        var tabs = 1
        /// See `FakeWindow.level`.
        var level = 0
    }

    var seed: UInt64 = 1
    var displays: [FakeMac.Display] = [.wide]
    var habits = FakeMac.Habits()
    var apps: [App]
    var windows: [Window]
    /// By workspace. The others keep the windows as they come.
    var layouts: [Int: WorkspaceMenuTilingLayout] = [:]
    /// Between windows, and around them.
    var gap = 0
    /// The display of each workspace, as a place in `displays`. Each display shows its first one.
    var places: [Int]?

    var workspaces: Int { places?.count ?? 4 }
    func place(of workspace: Int) -> Int { places?[workspace - 1] ?? (displays.count > 1 && workspace > 2 ? 1 : 0) }
    /// What the smallest job on the main thread takes.
    var least: Micro = 50
    /// Between two things that the person does.
    var breath = 30.ms

    /// Everything happens at once.
    static func perfect(displays: [FakeMac.Display] = [.wide], windows: [Window]) -> MacWorld {
        MacWorld(displays: displays, apps: (0 ... (windows.map(\.app).max() ?? 0)).map { _ in App() }, windows: windows, least: 0)
    }

    /// One app each, two windows on every workspace.
    static func perfect(displays: [FakeMac.Display] = [.wide]) -> MacWorld { .perfect(displays: displays, windows: (0 ..< 8).map { Window(app: $0, workspace: $0 % 4 + 1) }) }
}

/// One run: a Mac, the engine on it, and the judge who watches.
@MainActor
final class MacRun {
    let mac: FakeMac
    private(set) var engine: EngineOnMac
    private(set) var judge: SwitchJudge!
    /// Of the judges before the last restart.
    private var past: (findings: [Finding], times: SwitchTimes) = ([], SwitchTimes())
    /// Windows behind a native fullscreen Space when the program started again. Until the person is back there no app says anything about
    /// them, and then they have to be on these workspaces.
    private var awaited: [UInt32: String] = [:]
    /// The program has ended.
    private(set) var hasQuit = false
    private let spare: [FakeMac.Display]
    /// What the windows had been asked for when the first step began.
    private(set) var before: [UInt32: (positions: Int, sizes: Int)] = [:]
    func remember() { before = mac.windows.mapValues { ($0.positions, $0.sizes) } }

    /// With WM_CASE_SEED=100 the named cases run with other seeds: the apps and macOS take other times, in the same order of steps.
    private static let otherSeeds = ProcessInfo.processInfo.environment["WM_CASE_SEED"].flatMap { UInt64($0) } ?? 0

    init(_ world: MacWorld, _ sabotage: Sabotage = Sabotage(), isTraced: Bool = false) {
        mac = FakeMac(world.displays, seed: world.seed + Self.otherSeeds)
        fingers = FingersOnMac(mac)
        mac.habits = world.habits
        mac.main.least = world.least
        mac.trace.isOn = isTraced
        spare = world.displays
        breath = world.breath
        let gap = world.gap
        engine = EngineOnMac(mac, gaps: Gaps(inner: .init(vertical: gap, horizontal: gap), outer: .init(left: gap, bottom: gap, top: gap, right: gap)), sabotage)
        for (index, app) in world.apps.enumerated() { engine.takes(mac.makeApp("app\(index)", app.traits, flag: app.flag)) }
        layouts = Dictionary(uniqueKeysWithValues: world.layouts.map { ("\($0)", $1) })
        tellsLayouts()
        for number in 1 ... world.workspaces { _ = Workspace.get(byName: "\(number)") }
        for place in world.displays.indices.dropFirst() {
            let info = unsafe testMonitorInfos[place], all = (1 ... world.workspaces).filter { world.place(of: $0) == place }.map { Workspace.get(byName: "\($0)") }
            for workspace in all { _ = info.bindWorkspace(workspace) }
            if let first = all.first { _ = info.setVisibleWorkspace(first) }
        }
        for (index, window) in world.windows.enumerated() {
            let area = world.displays[world.place(of: window.workspace)].area
            let frame = window.frame ?? CGRect(x: area.minX + 40 * CGFloat(index + 1), y: area.minY + 30 * CGFloat(index + 1), width: 640, height: 480)
            var tab = mac.makeWindow(mac.apps[window.app], frame)
            tab.level = window.level
            for _ in 1 ..< window.tabs { tab = mac.changeTab(tab, isNew: true) }
            engine.takes(tab, on: "\(window.workspace)", isFree: window.isFree)
        }
        // The first window has the keys
        if let first = mac.windows.values.filter({ $0.place == .desktop }).min(by: { $0.id < $1.id }) {
            _ = engine.window(first.id)?.focusWindow()
            mac.comesToFront(first.app, first)
        }
        engine.start()
        settle()
        // Everybody knows the size of every window by now
        var covered: [String: SwitchJudge.Grid] = [:], lastCommand: Micro = 0
        let visited = Array(2 ... world.workspaces) + [1]
        for number in visited {
            lastCommand = mac.clock.now
            press("workspace \(number)")
            settle()
            covered.merge(SwitchJudge.covered(on: mac)) { $1 }
        }
        judge = SwitchJudge(mac, engine, covered, lastCommand: lastCommand, visited: visited.map(String.init))
        fingers.hasHeard = { [judge] in judge!.hears($0, isOnRow: $1) }
    }

    /// What the host has set before the engine starts.
    private func tellsLayouts() {
        workspaceMenuSetWindowModes(default: .automatic, workspaces: Dictionary(uniqueKeysWithValues: loose.map { ($0, .onDemand) }))
        workspaceMenuSetTilingLayouts(default: .free, workspaces: layouts)
    }

    /// As after an update. What the person has arranged must be there again.
    private func restarts(_ isCrash: Bool, after time: Int) {
        let saved = engine.save(), before = DeskPicture(mac), number = mac.windows.count, covered = judge.covered
        if !isCrash {
            judge.quits()
            mac.main.post("quit") { [engine] in engine.quit() }
            mac.pass(2200.ms)
            judge.looksAround()
        }
        mac.programEnds()
        engine.finish()
        past.findings += judge.findings
        past.times += judge.times
        for app in mac.apps { app.isLeft() }
        mac.main.starts()
        mac.pass(time.ms)
        engine = EngineOnMac(mac, gaps: config.gaps, engine.sabotage)
        tellsLayouts()
        engine.startsAgain(from: saved)
        mac.pass(1000.ms)
        settle(within: 80_000.ms) // With five apps that need 0.1 s for each answer it takes ten
        fingers = FingersOnMac(mac)
        judge = SwitchJudge(mac, engine, covered, lastCommand: mac.clock.now)
        fingers.hasHeard = { [judge] in judge!.hears($0, isOnRow: $1) }
        let known = mac.windows.values.filter { $0.isOnDesktop && !$0.app.isHidden && !$0.app.hasEnded && $0.id <= UInt32(number) }
        for change in DeskPicture(mac).changes(since: before, with: known.filter(\.isOnScreen).map(\.id)) { finds(change) }
        for window in known where !window.isOnScreen { awaited[window.id] = before.home(of: window.id) }
    }

    private func finds(_ change: String) {
        past.findings.append(Finding(question: .restart, at: mac.clock.now, what: change))
        mac.trace.add("FOUND: \(past.findings.last!)")
    }

    private func looksForAwaited() {
        for (window, home) in awaited.sorted(by: { $0.key < $1.key }) {
            guard mac.windows[window]?.isOnDesktop == true else { awaited[window] = nil; continue }
            guard let new = engine.window(window)?.nodeWorkspace?.name else { continue }
            awaited[window] = nil
            if new != home { finds("window \(window) was on workspace \(home) behind a window in native fullscreen, and is on \(new) now that somebody sees it again") }
        }
    }

    private func press(_ raw: String) {
        mac.main.post("key") { [engine] in engine.pressed(raw) }
        mac.pass(1.ms)
    }

    private func settle(within time: Micro = 8000.ms) {
        mac.pass(400.ms)
        for _ in 0 ..< time / 200.ms where !isStill { mac.pass(200.ms) }
    }

    private var isStill: Bool {
        engine.waiting.isEmpty && mac.main.openJobs.isEmpty && mac.underWay == 0 && mac.apps.allSatisfy { $0.openRequests == 0 && $0.thread.openJobs == 0 }
            && mac.windows.values.allSatisfy { $0.settles <= mac.clock.now }
    }

    // MARK: Steps

    private var living: [FakeWindow] { mac.windows.values.filter { $0.place == .desktop && !$0.app.isHidden }.sorted { $0.id < $1.id } }

    private func window(_ number: Int, _ windows: [FakeWindow]) -> FakeWindow? {
        if number == MacStep.front || number == MacStep.next { return windows.first { $0 === mac.keyWindow } }
        if number < 0 { return windows.first { $0.id == UInt32(-number) } }
        return windows.isEmpty ? nil : windows[number % windows.count]
    }
    private func app(_ number: Int) -> FakeApp? {
        if number == MacStep.front { return mac.front }
        let apps = mac.apps.filter { !$0.hasEnded }
        return apps.isEmpty ? nil : apps[number % apps.count]
    }

    private func isInView(_ window: FakeWindow) -> Bool { mac.openPoint(of: window) != nil }
    private func isShown(_ window: FakeWindow) -> Bool { engine.window(window.id)?.nodeWorkspace?.isVisible ?? false }

    private func picture(_ number: Int) -> (FakeMac.RowView, CGPoint)? {
        let all = mac.rowViews.values.sorted { $0.window < $1.window }.compactMap { view in mac.openPoint(of: view).map { (view, $0) } }
        return all.isEmpty ? nil : all[number % all.count]
    }

    /// While windows move, nobody can say which one the program finds below the pointer.
    private func rests() {
        if !mac.habits.focusFollowsPointer { return }
        for _ in 0 ..< 60 where !isStill { mac.pass(100.ms); judge.looksAround() }
    }

    private func movesPointer(to point: CGPoint) {
        let time = judge.pointerMoves(to: point)
        mac.moveHand(to: point, isDown: false)
        for _ in 0 ..< (time + 99.ms) / 100.ms { mac.pass(100.ms); judge.looksAround() }
    }

    /// The left button goes down on this window, and its app comes to the front with it.
    private func press(on window: FakeWindow, at point: CGPoint? = nil) {
        mac.moveHand(to: point ?? mac.openPoint(of: window), isDown: true)
        mac.tell("button") { $0.buttonDown(on: window.id, isMenu: false) }
        mac.comesToFront(window.app, window)
    }

    /// The window in the hand.
    private var held: FakeWindow?

    /// A hand needs an eighth of a second for a few points, and half a second from one display to the next.
    private func grabs(_ window: FakeWindow, _ x: Int, _ y: Int) {
        guard let handle = mac.openHandle(of: window) else { return }
        held = window
        judge.picks(window.id)
        judge.grabs(window.id)
        press(on: window, at: handle)
        let start = window.shown.origin, hand = mac.hand.at, steps = 8 + (abs(x) + abs(y)) / 80
        for step in 1 ... steps {
            mac.pass(16.ms)
            if window.place != .desktop { break }
            let point = mac.onDisplays(CGPoint(x: hand.x + CGFloat(x * step / steps), y: hand.y + CGFloat(y * step / steps)))
            mac.moveHand(to: point, isDown: true)
            // Meanwhile its app can still give it another size
            mac.put(window, at: CGRect(origin: CGPoint(x: start.x + point.x - hand.x, y: start.y + point.y - hand.y), size: window.own.size))
        }
    }

    private func releases() {
        guard let window = held else { return }
        held = nil
        // A free window goes where most of it is, a tile where the pointer is
        let display = engine.window(window.id)?.isFloating == true ? mac.display(of: window) : mac.displays.first { $0.frame.contains(mac.hand.at) }?.id
        judge.letsGo(of: window.id, on: display)
        letGo()
    }

    private func letGo() {
        judge.putsBelowPointer()
        mac.moveHand(isDown: false)
        mac.tell("button") { $0.buttonUp() }
    }

    /// What the host keeps for each workspace, and those with Keep layout off.
    private var layouts: [String: WorkspaceMenuTilingLayout] = [:], loose: Set<String> = []
    private static let choices: [String: WorkspaceMenuTilingLayout] = [
        "free": .free, "main": .shaped(.followScreen), "even": .shaped(.evenSplit), "grid": .shaped(.grid(stacked: nil)), "centered": .shaped(.centered(stacked: nil)),
        "maximize": .shaped(.maximize), "scrolling": .scrolling,
    ]

    var fingers: FingersOnMac
    /// The fingers that are on the trackpad now, and where the pointer was when they began.
    private var touch: (path: FingerPath, pointer: CGPoint)?

    /// The trackpad says where they are about a hundred times a second.
    private func pans(by x: Int, in time: Int) {
        if touch == nil {
            touch = (FingerPath(), mac.hand.at)
            judge.touches(mac.displays.first { $0.frame.contains(mac.hand.at) }?.id)
            says(.began)
        }
        let start = touch!.path.x, steps = max(1, time / 10)
        for step in 1 ... steps {
            mac.pass(10.ms)
            touch!.path.goes(to: start + CGFloat(x * step / steps), at: mac.clock.now)
            judge.fingersMove(to: touch!.path.x)
            says(.moved)
        }
    }

    private func lifts() {
        guard let path = touch?.path else { return }
        judge.lifts(x: path.x, speed: path.speed(at: mac.clock.now))
        says(.lifted)
        touch = nil
    }

    private func says(_ what: FingersOnMac.Touch) {
        guard let touch else { return }
        let x = touch.path.x, speed = touch.path.speed(at: mac.clock.now), pointer = touch.pointer
        mac.main.post("fingers") { [fingers] in fingers.hear(what, x: x, speed: speed, at: pointer) }
    }

    /// When the person did something last. Nobody is faster than 30 ms, not even with both hands.
    private var lastAct: Micro = .min / 2
    private let breath: Micro

    /// Cmd-W, Cmd-H and the like, which only the app in front hears. Somebody with the pointer clicks for it: on something in
    /// `window`, such as its red button, or in the menu bar.
    private func asks(_ app: FakeApp, in window: FakeWindow? = nil) {
        guard app === mac.front, !mac.habits.isDoneByProgram else { return }
        if let time = mac.habits.holdsCommandFor { return mac.pressCommand(holdingFor: time) }
        mac.moveHand(to: window.flatMap(mac.openPoint), isDown: true)
        mac.tell("person") { [id = window?.id] in $0.buttonDown(on: id, isMenu: id == nil) }
        mac.pass(60.ms)
        letGo()
    }

    /// An app that isn't in front opens a window when somebody has typed its name, or clicked it in the Dock.
    private func calls() {
        if mac.habits.isDoneByProgram { return }
        if mac.habits.holdsCommandFor != nil { return mac.pressKey() }
        mac.moveHand(isDown: true)
        mac.tell("person") { $0.buttonDown(on: nil, isMenu: false) }
        mac.pass(60.ms)
        letGo()
    }

    /// Steps in words, as `MacStep.init` reads them.
    func does(_ steps: String) { for step in steps.split(separator: ";") { play(MacStep(step.trimmingCharacters(in: .whitespaces))) } }

    func play(_ step: MacStep) {
        if held != nil, step.isOfPerson, step != .letGo { if case .key = step {} else { play(.letGo) } }
        // With the other hand they can only press keys
        if touch != nil, step.isOfPerson, !mac.habits.keepsFingers {
            switch step {
                case .key, .pan, .panAndHold, .lift: break
                default: play(.lift)
            }
        }
        looksForAwaited()
        mac.trace.add("-- \(step)")
        defer { if case .wait = step {} else { judge.lastStep = mac.clock.now } }
        if hasQuit {
            // Its last requests are still on their way
            if case .wait(let time) = step { mac.pass(time.ms) }
            return
        }
        if step.isOfPerson {
            mac.pass(max(0, lastAct + breath - mac.clock.now))
            if !mac.habits.keepsCommand || !step.isWithCommand { mac.letGoOfCommand() }
            lastAct = mac.clock.now
            if case .close = step {} else { judge.acts(isClose: step.isClose) }
        }
        switch step {
            case .key(let raw):
                if let time = mac.habits.holdsCommandForShortcuts { mac.pressCommand(holdingFor: time) } else { mac.pressKey() }
                mac.pressedShortcut()
                let press = judge.presses(raw)
                mac.main.post("key") { [engine] in engine.pressed(raw, press: press) }
            case .point(let number):
                if mac.displays.isEmpty { break }
                rests()
                let area = mac.displays[number % mac.displays.count].area
                movesPointer(to: CGPoint(x: area.midX, y: area.midY))
            case .hover(let number):
                rests()
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                movesPointer(to: mac.openPoint(of: window)!)
            case .over(let x, let y):
                rests()
                movesPointer(to: mac.onDisplays(CGPoint(x: x, y: y)))
            case .clickPicture(let number):
                guard let (view, point) = picture(number) else { break }
                judge.picks(view.window)
                mac.moveHand(to: point, isDown: true)
                mac.main.post("picture") { [engine] in engine.pictures.onPress?(view.window) }
                mac.pass(80.ms)
                judge.putsBelowPointer()
                mac.moveHand(isDown: false)
            case .hoverPicture(let number):
                rests()
                if let (_, point) = picture(number) { movesPointer(to: point) }
            case .nudge:
                rests()
                let hand = mac.hand.at, below = mac.window(at: hand)
                if let point = [3, -3].map({ CGPoint(x: hand.x + $0, y: hand.y) }).first(where: { mac.window(at: $0) === below }) { movesPointer(to: point) }
            case .wallpaper(let number):
                if mac.displays.isEmpty { break }
                let display = mac.displays[number % mac.displays.count]
                guard let point = mac.openWallpaper(of: display) else { break }
                judge.clicksWallpaper(of: display.id)
                mac.moveHand(to: point, isDown: true)
                mac.tell("button") { $0.wallpaperDown() }
                mac.comesToFront(nil)
                mac.pass(80.ms)
                letGo()
                mac.revealsOrReturns()
            case .pan(let x, let time, let rest):
                pans(by: x, in: time)
                mac.pass(rest.ms)
                lifts()
            case .panAndHold(let x, let time): pans(by: x, in: time)
            case .lift: lifts()
            case .panel(let choice):
                if !TrayMenuModel.shared.isEnabled { break }
                let name = judge.workspace
                switch choice {
                    case "loose": loose.insert(name)
                    case "keep": loose.remove(name)
                    default: layouts[name] = Self.choices[choice]
                }
                mac.touches()
                judge.arranges(name)
                mac.main.post("panel") { [engine, layouts, loose] in engine.arranges(layouts, loose: loose) }
            case .card(let number, let workspace):
                // They have opened the panel for that, so nothing is on its way by then
                guard TrayMenuModel.shared.isEnabled, judge.canSayWhoIsClicked, !judge.isBringing, let window = window(number, living.filter { !$0.app.isHung && !$0.isDialog && isShown($0) }) else { break }
                mac.touches()
                judge.sendsCard(window.id, to: "\(workspace)")
                engine.hearsFromCommandLine("move-node-to-workspace --window-id \(window.id) \(workspace)")
            case .gaps(let points):
                if !TrayMenuModel.shared.isEnabled { break }
                mac.touches()
                judge.changesSettings()
                engine.changesGaps(points)
            case .mouse(let raw):
                // For macOS it is no shortcut of ours, but something that the person has done
                mac.touches()
                let press = judge.presses(raw)
                mac.main.post("mouse") { [engine] in engine.pressed(raw, byMouse: true, press: press) }
            case .wait(let time):
                // In parts, so that the judge sees every rest
                for _ in 0 ..< time / 100 { mac.pass(100.ms); judge.looksAround() }
                mac.pass((time % 100).ms)
            case .click(let number):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                judge.picks(window.id)
                press(on: window)
                mac.pass(60.ms)
                letGo()
            case .clickLate(let number):
                guard judge.canSayWhoIsClicked, let window = window(number, living.filter { isInView($0) && !isShown($0) }) else { break }
                judge.clicksLate(window.id)
                press(on: window)
                mac.pass(60.ms)
                letGo()
            case .pick(let number, let isDock, let isMenu, let hidesOther):
                // Also to a window in native fullscreen whose Space isn't in front
                guard let app = app(number), !app.isHidden, app !== mac.front, let window = app.mainWindow, window.isOnScreen || window.place == .fullscreen else { break }
                let other = mac.front
                judge.picks(window.id)
                if isDock || isMenu {
                    mac.moveHand(isDown: true)
                    mac.tell("person") { $0.buttonDown(on: nil, isMenu: isMenu) }
                } else {
                    // macOS brings the app when Command is let go
                    mac.pressCommand(holdingFor: 0)
                }
                mac.pass(mac.pick(5.ms ... 30.ms))
                if isDock || isMenu { letGo() }
                // Our program may have raised another window of it just now. Then it comes with that one
                if let now = app.mainWindow, now !== window { judge.picks(now.id) }
                mac.comesToFront(app)
                if hidesOther, let other {
                    judge.hides(other)
                    mac.hide(other)
                }
            case .pickEmpty(let number):
                guard let app = app(number), !app.isHidden, app !== mac.front, app.windows.allSatisfy({ $0.place == .closed }) else { break }
                judge.leaves()
                mac.pressCommand(holdingFor: 0)
                mac.pass(mac.pick(5.ms ... 30.ms))
                mac.comesToFront(app)
            case .cycle:
                guard let app = mac.front, !app.isHidden, !app.isHung, let now = mac.keyWindow else { break }
                let all = app.windows.filter { $0.place == .desktop && $0.isOnScreen }.sorted { $0.id < $1.id }
                guard all.count > 1, let index = all.firstIndex(where: { $0 === now }) else { break }
                let next = all[(index + 1) % all.count]
                judge.cycles(to: next.id)
                mac.pressCommand(holdingFor: mac.habits.holdsCommandFor ?? 60.ms)
                mac.pass(mac.pick(1.ms ... 10.ms))
                if next.place == .desktop { mac.comesToFront(app, next) }
            case .drag(let number, let x, let y):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                grabs(window, x, y)
                mac.pass(30.ms)
                releases()
            case .edge(let number, let x, let y):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) && !$0.app.isHung && !$0.app.traits.refusesSizes }),
                      let handle = mac.openEdge(of: window, isRight: x != 0) else { break }
                judge.picks(window.id)
                judge.grabs(window.id)
                press(on: window, at: handle)
                let start = window.shown.size, steps = 8 + (abs(x) + abs(y)) / 80
                for step in 1 ... steps {
                    mac.pass(16.ms)
                    if window.place != .desktop { break }
                    let way = CGPoint(x: x * step / steps, y: y * step / steps)
                    mac.moveHand(to: mac.onDisplays(CGPoint(x: handle.x + way.x, y: handle.y + way.y)), isDown: true)
                    mac.put(window, at: CGRect(origin: window.own.origin, size: window.app.size(CGSize(width: max(start.width + way.x, 60), height: max(start.height + way.y, 60)))))
                }
                mac.pass(30.ms)
                judge.letsGo(of: window.id, on: mac.display(of: window))
                letGo()
            case .grab(let number, let x, let y):
                if let window = window(number, living.filter { isInView($0) && isShown($0) }) { grabs(window, x, y) }
            case .letGo: releases()
            case .open(let number):
                guard let app = app(number), !app.isHidden, !app.isHung, mac.windows.values.count(where: { $0.place != .closed }) < 14 else { break }
                let area = mac.displays.first?.area ?? .zero
                let isRace = judge.isBringing
                if app === mac.front { asks(app) } else { calls() }
                judge.opens(mac.open(app, CGRect(x: area.minX + 100, y: area.minY + 80, width: 700, height: 500)).id, isRace: isRace)
            case .dialog:
                guard let below = mac.keyWindow, below.place == .desktop, !below.isDialog, isInView(below), isShown(below), !below.app.isHung,
                      let area = mac.displays.first(where: { $0.id == mac.display(of: below) })?.area, mac.windows.values.count(where: { $0.place != .closed }) < 14 else { break }
                let app = below.app, isRace = judge.isBringing, size = app.size(CGSize(width: 520, height: 360))
                asks(app)
                // Some way below its title bar, and never over the edge
                let x = min(max(below.shown.midX - size.width / 2, area.minX), area.maxX - size.width), y = min(max(below.shown.minY + 60, area.minY), area.maxY - size.height)
                let frame = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
                let dialog = mac.open(app, frame, isDialog: true)
                if dialog.id % 2 == 0 { dialog.level = 8 } // "Open…" is above the other windows, a window with settings isn't
                judge.opensDialog(dialog.id, at: frame, isRace: isRace)
            case .bubble(let ms): if let window = mac.keyWindow, isInView(window), isShown(window) { mac.showsBubble(over: window, for: ms.ms) }
            case .launch(let number, let ms, let shows):
                guard let like = app(number), mac.apps.count(where: { !$0.hasEnded }) < 9, mac.windows.values.count(where: { $0.place != .closed }) < 14 else { break }
                calls()
                let since = mac.clock.now, area = mac.displays.first?.area ?? .zero
                mac.later(mac.pick(30.ms ... 250.ms)) { [self] in
                    MainActor.assumeIsolated {
                        judge.hasStarted(since: since)
                        let app = mac.launch(like.traits, flag: like.flagOfOthers, isBusyFor: ms.ms)
                        mac.later(shows.ms) { [self] in
                            MainActor.assumeIsolated {
                                if app.hasEnded || hasQuit { return }
                                let isRace = judge.isBringing, frame = CGRect(x: area.minX + 100, y: area.minY + 80, width: 700, height: 500)
                                if mac.front === app { judge.opens(mac.open(app, frame).id, isRace: isRace) } else { judge.opensBehind(mac.openBehind(app, frame).id) }
                            }
                        }
                    }
                }
            case .close(let number):
                guard let window = window(number, living), living.count > 3 || number < 0 else { break }
                let next = mac.tabAfter(window)
                judge.acts(closes: window.id)
                if window === mac.keyWindow { asks(window.app, in: window) }
                if next == nil { judge.loses([window.id]) }
                mac.close(window)
                if let next { judge.changesTab(window.id, next.id) }
            case .minimise(let number):
                guard let window = window(number, living.filter(isInView)), living.count > 3 || number < 0 else { break }
                if window === mac.keyWindow { asks(window.app, in: window) }
                judge.loses([window.id], isForAWhile: true)
                mac.take(window, to: .dock)
            case .restore(let number):
                guard let window = window(number, mac.windows.values.filter { $0.place == .dock && !$0.app.isHidden }.sorted { $0.id < $1.id }) else { break }
                // It was there for a moment only. If the program hasn't heard of it, the window has never left its workspace
                let isHeard = Window.get(byId: OpaqueWindowId(UInt64(window.id)))?.parent is MacosMinimizedWindowsContainer
                judge.opens(window.id, isRace: judge.isBringing || !isHeard, isBack: true)
                // With a click in the Dock
                mac.moveHand(isDown: true)
                mac.tell("person") { $0.buttonDown(on: nil, isMenu: false) }
                mac.pass(mac.pick(5.ms ... 30.ms))
                letGo()
                mac.bringBack(window)
            case .fullscreen:
                guard let window = mac.keyWindow, window.place == .desktop, isInView(window), isShown(window) else { break }
                asks(window.app, in: window)
                judge.disturbs()
                mac.take(window, to: .fullscreen)
            case .leaveFullscreen:
                guard let window = mac.keyWindow, window.place == .fullscreen else { break }
                asks(window.app)
                judge.picks(window.id)
                judge.moves(window.id)
                mac.bringBack(window)
            case .hide(let number):
                guard let app = app(number), !app.isHidden, mac.apps.count(where: { !$0.isHidden && !$0.hasEnded }) > 2 else { break }
                asks(app)
                judge.hides(app)
                mac.hide(app)
            case .unhide(let number):
                let hidden = mac.apps.filter { $0.isHidden && !$0.hasEnded }
                guard !hidden.isEmpty else { break }
                let app = hidden[number % hidden.count]
                judge.disturbs()
                judge.wants(back: app)
                mac.pressCommand(holdingFor: 0)
                mac.pass(mac.pick(5.ms ... 30.ms))
                mac.unhide(app)
            case .tab(let number):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) && !$0.app.isHung }) else { break }
                if window !== mac.keyWindow {
                    // A click on the tab
                    judge.picks(window.id)
                    press(on: window)
                    mac.pass(60.ms)
                    letGo()
                } else {
                    asks(window.app, in: window)
                }
                if window.place != .desktop { break }
                let new = mac.changeTab(window, isNew: number.isMultiple(of: 2))
                judge.changesTab(window.id, new.id)
            case .missionControl(let time):
                judge.disturbs()
                mac.beginsMissionControl()
                mac.pass(time.ms)
                mac.endsMissionControl()
            case .lock(let time):
                judge.disturbs()
                mac.lock()
                mac.pass(time.ms)
                mac.wake()
                judge.unlocks()
            case .sleeps(let number, let time):
                judge.disturbs()
                mac.lock()
                mac.pass(time.ms / 2)
                let isAnyAway = spare.contains { display in !mac.displays.contains { $0.id == display.id } }
                play(isAnyAway ? .plugs(number) : .unplugs(number))
                mac.pass(time.ms / 2)
                mac.wake()
                judge.unlocks()
            case .pause:
                if !TrayMenuModel.shared.isEnabled { break }
                judge.pauses()
                mac.main.post("pause") { [engine] in engine.enable(false) }
            case .resume:
                if TrayMenuModel.shared.isEnabled { break }
                judge.resumes()
                mac.main.post("resume") { [engine] in engine.enable(true) }
            case .quit:
                judge.quits()
                hasQuit = true
                mac.main.post("quit") { [engine] in engine.quit() }
            case .restart(let isCrash, let time):
                if !TrayMenuModel.shared.isEnabled || mac.displays.isEmpty { break }
                restarts(isCrash, after: time)
            case .movesItself(let number):
                guard let window = window(number, living.filter { isInView($0) && isShown($0) }) else { break }
                judge.moves(window.id)
                mac.put(window, at: window.own.offsetBy(dx: 40, dy: 20))
            case .comes(let number):
                guard let app = app(number), judge.canSayWhoFollows(app), !app.isHidden, app !== mac.front else { break }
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
                // Otherwise it ends by itself
                if number == MacStep.front || mac.clock.now >= lastAct + breath { asks(app) }
                judge.loses(app.windows.map(\.id))
                if app === mac.front, app.windows.isEmpty { judge.losesFront() }
                mac.quits(app)
            case .changesTab(let number):
                guard let window = window(number, living.filter { !$0.app.isHung }) else { break }
                let isHeard = window.app.mainWindow === window || number.isMultiple(of: 2) || mac.tabAfter(window) == nil
                let new = mac.changeTab(window, isNew: number.isMultiple(of: 2))
                judge.changesTab(window.id, new.id, byItself: true, isHeard: isHeard)
            case .unplugs(let number):
                guard mac.displays.count > 1 else { break }
                changes(mac.displays.filter { $0.id != mac.displays[number % mac.displays.count].id })
            case .plugs(let number):
                let away = spare.filter { display in !mac.displays.contains { $0.id == display.id } }
                guard !away.isEmpty else { break }
                // Each comes to the place that it had
                let back = away[number % away.count].id
                changes(spare.compactMap { display in display.id == back ? display : mac.displays.first { $0.id == display.id } })
            case .arranges(let number):
                // Mirrored, turned, or both
                changes(mac.displays.map { display in
                    let frame = display.frame, x = number % 2 == 0 ? -frame.maxX : frame.minX, y = number % 3 == 0 ? frame.minY : -frame.maxY
                    return display.with(CGRect(x: x, y: y, width: frame.width, height: frame.height))
                })
            case .resizes(let number):
                guard !mac.displays.isEmpty else { break }
                let one = mac.displays[number % mac.displays.count], sizes = [CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 2560, height: 1440), CGSize(width: 1080, height: 1920)]
                let next = sizes[(sizes.firstIndex(of: one.frame.size).map { $0 + 1 } ?? 0) % sizes.count]
                changes(mac.displays.map { $0.id == one.id ? $0.with(CGRect(origin: $0.frame.origin, size: next)) : $0 })
            case .dockGoes(let number):
                // On a side of the desk it stays where it is
                guard let now = mac.displays.first(where: { $0.area.maxY < $0.frame.maxY }) else { break }
                let next = mac.displays[number % mac.displays.count], height = now.frame.maxY - now.area.maxY
                if next.id == now.id { break }
                changes(mac.displays.map { display in
                    var display = display
                    if display.id == now.id { display.area.size.height += height } else if display.id == next.id { display.area.size.height -= height }
                    return display
                })
            case .unplug:
                guard mac.displays.count == 2 else { break }
                judge.displaysChange()
                mac.setDisplays([mac.displays[0]])
                judge.displaysHaveChanged()
            case .plug:
                guard mac.displays.count == 1, spare.count == 2 else { break }
                judge.displaysChange()
                mac.setDisplays([mac.displays[0], spare[1]])
                judge.displaysHaveChanged()
            case .resolution:
                guard let first = mac.displays.first else { break }
                judge.displaysChange()
                let isSmall = first.frame.width < 1700, wide = FakeMac.Display.wide
                // The other one makes room
                let others = mac.displays.dropFirst().map { isSmall && $0.frame.minX < wide.frame.maxX ? $0.moved(by: wide.frame.maxX - $0.frame.minX) : $0 }
                mac.setDisplays([isSmall ? wide : FakeMac.Display(1, CGRect(x: 0, y: 0, width: 1512, height: 982))] + others)
                judge.displaysHaveChanged()
            case .noDisplay(let time):
                let before = mac.displays
                judge.displaysChange()
                mac.setDisplays([])
                judge.displaysHaveChanged()
                mac.pass(time.ms)
                mac.setDisplays(before)
            case .unreadable(let time):
                mac.isListReadable = false
                mac.clock.after(time.ms) { [mac] in mac.isListReadable = true }
        }
        if step.isOfPerson { lastAct = mac.clock.now }
        mac.pass(1.ms)
        judge.looksAround()
    }

    /// macOS puts them so that they touch and none lies over another one.
    private func changes(_ displays: [FakeMac.Display]) {
        judge.displaysChange()
        mac.setDisplays(FakeMac.Display.settled(displays))
        judge.displaysHaveChanged()
    }

    struct Outcome {
        var findings: [Finding]
        /// Those that could have been helped.
        var faults: [Finding] { findings.filter { !$0.isExcused } }
        var times: SwitchTimes
        var log: String
    }

    /// Every app answers again, and nothing else happens. Or it is judged now, at rest or not.
    func end(now: Bool = false) -> Outcome {
        mac.endsReveal()
        if !now {
            releases()
            lifts()
            for app in mac.apps {
                app.failures = 0
                app.ignoredActivations = 0
                app.wakesUp()
            }
            mac.isPermitted = true
            mac.isListReadable = true
            for _ in 0 ..< 50 { mac.pass(100.ms); judge.looksAround() }
            // An app that takes long for everything is still at it, and one that refuses is asked again for up to 51 s
            for _ in 0 ..< 700 where !judge.isAtRest { mac.pass(100.ms) }
            if judge.isAtRest, !hasQuit {
                mac.pass(3000.ms) // Some things are put off for a while
                let before = mac.main.count
                mac.pass(10_000.ms)
                judge.wasQuiet(mac.main.count - before)
            }
        }
        looksForAwaited()
        judge.ends()
        engine.finish()
        past.times += judge.times
        return Outcome(findings: past.findings + judge.findings, times: past.times, log: mac.trace.text)
    }
}

// MARK: - Sequences

/// A world and what happens in it.
struct MacSequence {
    var world: MacWorld
    var steps: [MacStep]

    /// In one go: nothing here waits for anything real.
    @MainActor func run(_ sabotage: Sabotage = Sabotage(), isTraced: Bool = false) -> MacRun.Outcome {
        let run = MacRun(world, sabotage, isTraced: isTraced)
        for step in steps { run.play(step) }
        return run.end()
    }

    /// Takes out steps as long as this is still found.
    @MainActor func shortened(keeping question: Question, isExcused: Bool = false) -> MacSequence {
        var best = self
        var size = max(1, steps.count / 2)
        while true {
            var index = 0
            while index < best.steps.count {
                var shorter = best
                shorter.steps.removeSubrange(index ..< min(index + size, best.steps.count))
                if shorter.run().findings.contains(where: { $0.question == question && $0.isExcused == isExcused }) { best = shorter } else { index += size }
            }
            if size == 1 { return best }
            size /= 2
        }
    }
}
