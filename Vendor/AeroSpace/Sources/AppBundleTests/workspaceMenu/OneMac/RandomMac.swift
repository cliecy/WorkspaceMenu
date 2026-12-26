import AppKit
import Common
@testable import AppBundle

// A Mac and what happens on it, from one number.

extension MacSequence {
    init(seed: UInt64, length: Int = 24) {
        if seed > Self.desks { self = .desk(seed); return }
        var random = BenchRandom(seed: seed)
        world = MacWorld.random(&random, seed: seed)
        steps = []
        while steps.count < (seed > Self.closers ? 8 : length) {
            // Someone looking for a workspace: several keys, 40 ms apart
            if random.number(0 ... 19) == 0 {
                for _ in 0 ..< random.number(3 ... 5) { steps += [.key("workspace \(random.number(1 ... 4))"), .wait(40)] }
            } else {
                steps.append(.random(&random))
            }
        }
        // Sometimes a shortcut while a window is in the hand. With dice of its own, like all that came later
        var more = BenchRandom(seed: ~(seed &* 104_729))
        if more.number(0 ... 7) == 0 {
            let grab = MacStep.grab(more.number(0 ... 11), x: more.pick([-300, 60, 400]), y: more.pick([-60, 0, 120]))
            steps.insert(contentsOf: [grab, .key("workspace \(more.number(1 ... 4))"), .wait(more.pick([5, 60, 250, 1500])), .letGo, .wait(600)], at: more.number(0 ... steps.count))
        }
        for piece in Self.scrolling(world, seed) + Self.leaving(seed) + Self.closing(seed) { steps.insert(contentsOf: piece, at: more.number(0 ... steps.count)) }
        // Then a look at every workspace, a pause, or the end. Some faults only show there
        switch random.number(0 ... 9) {
            case ..<3: steps += [.wait(1500)] + (1 ... 4).flatMap { [.key("workspace \($0)"), .wait(1500)] }
            case ..<4: steps += [.pause, .wait(1500)]
            case ..<6: steps.append(.quit)
            default: break
        }
    }
}

extension MacSequence {
    /// People hide, close, minimise and quit what is in front, and go on. The seeds up to 10,000 are quoted in reports, so they
    /// stay as they are.
    private static func leaving(_ seed: UInt64) -> [[MacStep]] {
        if seed <= 10_000 || seed > closers { return [] }
        var random = BenchRandom(seed: ~(seed &* 32_452_843))
        return (0 ..< 5).map { _ in
            func goes() -> [MacStep] {
                switch random.number(0 ... 4) {
                    case 0: []
                    case 1: [.click(random.number(0 ... 11))]
                    case 2: [.pick(app: random.number(0 ... 4), isDock: random.number(0 ... 1) == 1)]
                    default: [.key("workspace \(random.number(1 ... 4))")]
                }
            }
            let there = goes() + [.wait(random.pick([60, 250, 600, 1500]))]
            let leaves: MacStep = random.pick([.hide(app: MacStep.front), .hide(app: MacStep.front), .close(MacStep.front), .minimise(MacStep.front), .quits(app: MacStep.front)])
            let back: [MacStep] = random.pick([[], [.unhide(app: 0)], [.restore(0)]])
            return there + [leaves, .wait(random.pick([5, 60, 250, 1500]))] + goes() + back + [.wait(random.pick([40, 600]))]
        }
    }

    /// The seeds above this are people who close windows and tabs, some of them faster than anything can follow.
    static let closers: UInt64 = 20_000

    private static func closing(_ seed: UInt64) -> [[MacStep]] {
        if seed <= closers { return [] }
        var random = BenchRandom(seed: ~(seed &* 49_979_687))
        func pause() -> MacStep { .wait(random.pick([30, 50, 80, 150, 250, 400, 700, 1000, 1500])) }
        func goes() -> MacStep {
            switch random.number(0 ... 4) {
                case 0: .click(random.number(0 ... 11))
                case 1: .key("workspace \(random.number(1 ... 4))")
                case 2: .pick(app: random.number(0 ... 4), isDock: random.number(0 ... 1) == 1)
                default: .key("focus \(random.pick(["left", "right"]))")
            }
        }
        // Every other tab is a new one, and the others were there before
        func changesTab() -> MacStep { .tab(random.pick([MacStep.front, MacStep.front, MacStep.next, random.number(0 ... 11)])) }
        return (0 ..< 7).map { _ in
            var steps: [MacStep] = [.open(app: random.number(0 ... 4)), pause()]
            if random.number(0 ... 2) > 0 { steps += [goes(), pause()] }
            for _ in 0 ..< random.pick([0, 0, 1, 1, 2, 3]) { steps += [changesTab(), pause()] }
            for _ in 0 ..< random.number(1 ... 3) {
                switch random.number(0 ... 7) {
                    case 0: steps += [goes(), pause()]
                    case 1: steps += [changesTab(), pause()]
                    case 2: steps += [.close(MacStep.front), pause()]
                    default: break
                }
                steps += [.key("close"), pause()]
            }
            return steps + [.wait(random.pick([30, 600, 1500]))]
        }
    }

    /// What people do in a scrolling workspace, if this Mac has one.
    private static func scrolling(_ world: MacWorld, _ seed: UInt64) -> [[MacStep]] {
        guard let number = world.layouts.first(where: { $0.value == .scrolling })?.key else { return [] }
        var random = BenchRandom(seed: ~(seed &* 15_485_863))
        return (0 ..< 5).map { _ in
            let there: [MacStep] = [.key("workspace \(number)"), .wait(random.pick([20, 60, 600, 1500]))], side = random.pick(["left", "right"])
            switch random.number(0 ... 9) {
                // Through the columns, slowly or not
                case ..<4: return there + (0 ..< random.number(2 ... 5)).flatMap { _ in [.key("focus \(side)"), .wait(random.pick([5, 40, 120, 600]))] }
                case ..<7:
                    let command = random.pick(["move left", "move right", "join-with left", "join-with right", "resize width +150", "resize width -150", "fullscreen", "balance-sizes",
                                               "flatten-workspace-tree", "layout floating tiling", "close"])
                    return there + [.key("focus \(side)"), .wait(random.pick([5, 600])), .key(command), .wait(random.pick([40, 600]))]
                // Away in the middle of a scroll, and back
                case ..<9: return there + [.key("focus \(side)"), .wait(random.pick([5, 20, 60])), .key("workspace \(number % 4 + 1)"), .wait(random.pick([20, 60, 600])), .key("workspace \(number)"), .wait(600)]
                // An app whose column may be out of view
                default: return there + [.pick(app: random.number(0 ... 4), isDock: false), .wait(600)]
            }
        }
    }
}

extension MacStep {
    static func random(_ random: inout BenchRandom) -> MacStep {
        let number = random.number(1 ... 4), app = random.number(0 ... 4), window = random.number(0 ... 11)
        switch random.number(0 ... 199) {
            // Our shortcuts
            case ..<46: return .key("workspace \(number)")
            case ..<52: return .key("workspace-back-and-forth")
            case ..<60: return .key("move-node-to-workspace \(number)")
            case ..<64: return .key("move-node-to-workspace --focus-follows-window \(number)")
            case ..<70: return .key("focus --boundaries-action wrap-around-the-workspace \(random.pick(["left", "right", "up", "down"]))")
            case ..<73: return .key("focus-monitor --wrap-around next")
            case ..<76: return .key("move \(random.pick(["left", "right", "up", "down"]))")
            case ..<81: return .key(random.pick(["fullscreen", "layout floating tiling", "resize smart +80", "list-workspaces --focused"]))
            case ..<83: return .key("close")
            // Time
            case ..<121: return .wait(random.pick([5, 20, 40, 60, 120, 250, 600, 600, 1500, 1500]))
            // The person's hands
            case ..<128: return .click(window)
            case ..<131: return .clickLate(window)
            case ..<136: return .pick(app: app, isDock: random.number(0 ... 1) == 1)
            case ..<139: return .drag(window, x: random.pick([-300, 60, 400]), y: random.pick([-60, 0, 120]))
            case ..<142: return .open(app: app)
            case ..<145: return .close(window)
            case ..<147: return .minimise(window)
            case ..<149: return .restore(window)
            case ..<151: return .fullscreen
            case ..<153: return .leaveFullscreen
            case ..<155: return .hide(app: app)
            case ..<158: return .unhide(app: app)
            case ..<160: return .tab(window)
            case ..<163: return .missionControl(random.pick([200, 600, 1500]))
            case ..<165: return .lock(random.pick([50, 1000, 4000]))
            // Apps
            case ..<168: return .movesItself(window)
            case ..<171: return .comes(app: app)
            case ..<177: return .hangs(app: app, random.pick([150, 400, 900, 2500]))
            case ..<180: return .fails(app: app, random.number(1 ... 3))
            case ..<183: return .ignores(app: app)
            case ..<187: return .flag(app: app)
            case ..<188: return .quits(app: app)
            // The Mac
            case ..<190: return .unplug
            case ..<193: return .plug
            case ..<194: return .resolution
            case ..<195: return .noDisplay(random.pick([50, 500]))
            case ..<197: return .unreadable(random.pick([50, 800]))
            case ..<198: return .pause
            default: return .resume
        }
    }
}

extension MacWorld {
    static func random(_ random: inout BenchRandom, seed: UInt64) -> MacWorld {
        let docks: [BenchDisplay.Dock] = [.bottom, .bottom, .left, .right, .none]
        let dock = random.pick(docks)
        var displays = [FakeMac.Display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), dock: dock)]
        if random.number(0 ... 3) > 0 { displays.append(.right) }
        // The first thousand seeds are quoted in reports, so they keep their displays
        if seed > 1000, seed % 2 == 0, displays.count == 2 { displays = [FakeMac.Display(1, FakeMac.Display.desk[0].frame, menuBar: 33, dock: dock), FakeMac.Display.desk[1]] }
        var habits = FakeMac.Habits()
        habits.tellsDisplaysAfter = 0 ... 40.ms
        habits.repeatsAfter = 40.ms ... 250.ms
        habits.programComesAfter = 1.ms ... 15.ms
        habits.pullsAfterWaking = random.pick([0, 0, 50, 100])
        habits.readsList = random.pick([500 ... 1.ms, 1.ms ... 3.ms, 4.ms ... 9.ms])
        habits.thinks = 300 ... 2.ms
        // Every fourth Mac slides pictures. The dice are others, so that the same seed is the same Mac otherwise
        if seed % 4 == 0 {
            var random = BenchRandom(seed: ~seed)
            habits.covers = random.pick([.works, .works, .works, .works, .saysPlain, .neverAnswers])
            habits.coversAfter = random.pick([1.ms ... 4.ms, 8.ms ... 12.ms, 40.ms ... 150.ms])
        }
        // Every fifth Mac loses the first request for the empty desktop, and half of these the second one, too
        if seed % 5 == 0 { habits.losesProgramFor = seed % 10 == 0 ? 200.ms : 50.ms }
        // Most tell late that an app is hidden
        habits.tellsHiddenAfter = [0, 40.ms, 150.ms][Int(seed % 7 + 2) / 3]
        // On two of three its windows go a little later than the app hides
        habits.hidesWindowsAfter = [0, 15.ms, 30.ms][Int(seed / 7 % 3)]
        // Three of four close, hide and quit with Command and a key
        habits.holdsCommandFor = seed % 4 == 3 ? nil : (60 + Int(seed / 2 % 4) * 40).ms
        // Two of three slide their desktops, and most say late that a window is in the Dock
        habits.slidesSpacesFor = [0, 450.ms, 600.ms][Int(seed / 3 % 3)]
        habits.tellsMinimisedAfter = [0, 330.ms, 330.ms, 200.ms][Int(seed / 4 % 4)]
        // Some apps do as they are told, some don't
        var apps = (0 ..< 5).map { _ in App(traits: .random(&random), flag: random.number(0 ... 1) == 1) }
        // Beside the upright display each of these leaves a strip over there (33). Nothing else would be seen on that desk
        if displays.last?.frame == FakeMac.Display.desk[1].frame { for index in apps.indices { apps[index].traits.sliver = nil } }
        // What came later has dice of its own, too
        var more = BenchRandom(seed: ~(seed &* 7919))
        for index in apps.indices { apps[index].traits.addRandom(&more) }
        let layouts: [LayoutRecipe?] = (1 ... 4).map { _ in random.pick([nil, .followScreen, .evenSplit, .grid(stacked: nil), .centered(stacked: nil)]) }
        // Two windows on each workspace. Apps 0 to 2 have windows on several
        var windows = (0 ..< 8).map { Window(app: $0 % 5, workspace: $0 % 4 + 1) }
        for _ in 0 ..< random.number(0 ... 3) { windows[random.number(0 ... 7)].isFree = true }
        var kept: [Int: WorkspaceMenuTilingLayout] = Dictionary(uniqueKeysWithValues: layouts.enumerated().compactMap { index, recipe in recipe.map { (index + 1, .shaped($0)) } })
        // Every third Mac has a workspace that scrolls, with most of the windows
        if seed % 3 == 0 {
            let number = more.number(1 ... 4)
            kept[number] = .scrolling
            for index in windows.indices where more.number(0 ... 1) == 0 { windows[index].workspace = number }
        }
        if seed <= MacSequence.closers { return MacWorld(seed: seed, displays: displays, habits: habits, apps: apps, windows: windows, layouts: kept) }
        var tabs = BenchRandom(seed: ~(seed &* 86_028_121))
        for index in windows.indices { windows[index].tabs = tabs.pick([1, 1, 1, 2, 3, 4]) }
        habits.swapsTabsAfter = tabs.pick([0, 5.ms, 30.ms, 70.ms])
        return MacWorld(seed: seed, displays: displays, habits: habits, apps: apps, windows: windows, layouts: kept)
    }
}

extension FakeApp.Traits {
    static func random(_ random: inout BenchRandom) -> FakeApp.Traits {
        var traits = FakeApp.Traits()
        traits.cost = random.pick([.steady(100), .steady(300), .steady(300), .steady(1.ms), .steady(1.ms), .steady(4.ms), .steady(15.ms), .steady(40.ms), .steady(70.ms), .steady(100.ms), .spiky(300, 100.ms, oneIn: 20)])
        traits.showsAfter = random.pick([0 ... 0, 0 ... 8.ms, 0 ... 8.ms, 5.ms ... 30.ms, 20.ms ... 80.ms, 100.ms ... 260.ms])
        traits.resizesAfter = random.pick([0 ... 0, 0 ... 0, 0 ... 10.ms, 10.ms ... 65.ms])
        traits.draws = random.pick([0, 0, 10.ms, 45.ms])
        traits.comesAfter = random.pick([1.ms ... 5.ms, 5.ms ... 20.ms, 5.ms ... 20.ms, 30.ms ... 80.ms, 100.ms ... 250.ms])
        traits.tellsAfter = random.pick([0 ... 3.ms, 0 ... 3.ms, 5.ms ... 40.ms, 30.ms ... 100.ms])
        traits.lift = random.pick([0, 0, 0, 28, 51])
        if random.number(0 ... 9) == 0 { traits.sliver = CGSize(width: 18, height: 76) }
        if random.number(0 ... 5) == 0 { traits.smallest = random.pick([CGSize(width: 500, height: 400), CGSize(width: 820, height: 300)]) }
        if random.number(0 ... 5) == 0 { traits.cell = CGSize(width: 8, height: 17) }
        if random.number(0 ... 19) == 0 { traits.refusesSizes = true }
        if random.number(0 ... 9) == 0 { traits.shift = random.pick([CGPoint(x: 0, y: 6), CGPoint(x: 0, y: 30)]) }
        traits.flagInFront = random.pick([nil, nil, 5.ms ... 80.ms])
        traits.flagAgainAfter = random.pick([nil, nil, nil, nil, 30.ms])
        traits.errsOnFlag = random.number(0 ... 4) == 0
        return traits
    }

    fileprivate mutating func addRandom(_ random: inout BenchRandom) {
        endsWithLastWindow = random.number(0 ... 2) == 0 ? 5.ms ... 80.ms : nil
        asksBeforeClosing = random.number(0 ... 9) == 0
        opensAfter = random.pick([0 ... 0, 0 ... 0, 0 ... 20.ms, 10.ms ... 60.ms])
        cutsSizesFor = random.pick([0, 0, 30.ms, 80.ms])
    }
}
