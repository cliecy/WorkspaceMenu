import AppKit
import Common
@testable import AppBundle

// One to four displays as somebody can have put them on a desk, and people who use the direction keys, a mouse with buttons and tabs
// there. All of it from one number. These are the seeds above 30,000.

extension FakeMac.Display {
    /// In points. The first ones are the ones that most people have.
    private static let sizes = [(1920, 1080), (1920, 1080), (1512, 982), (1512, 982), (2560, 1440), (2560, 1440), (1080, 1920), (1440, 2560), (3440, 1440), (1728, 1117), (1280, 800), (1920, 1200), (1024, 768)]
        .map { CGSize(width: $0.0, height: $0.1) }

    /// The same one at another place or with another size. The menu bar and the Dock stay where they are on it.
    func with(_ frame: CGRect) -> FakeMac.Display {
        var display = self
        display.frame = frame
        display.area = CGRect(x: frame.minX + area.minX - self.frame.minX, y: frame.minY + area.minY - self.frame.minY,
                              width: frame.width - self.frame.width + area.width, height: frame.height - self.frame.height + area.height)
        return display
    }

    /// As macOS has them: the first one at zero, none over another one, and each touches one before it, if only at a corner. One that
    /// doesn't is moved to the nearest place where it does.
    static func settled(_ wanted: [FakeMac.Display]) -> [FakeMac.Display] {
        guard let first = wanted.first?.frame else { return [] }
        return wanted.reduce(into: []) { placed, display in
            let frame = display.frame.offsetBy(dx: -first.minX, dy: -first.minY)
            placed.append(display.with(placed.isEmpty ? frame : nearest(to: frame, beside: placed.map(\.frame))))
        }
    }

    private static func nearest(to frame: CGRect, beside others: [CGRect]) -> CGRect {
        func shares(_ a: CGRect, _ b: CGRect) -> (CGFloat, CGFloat) { (min(a.maxX, b.maxX) - max(a.minX, b.minX), min(a.maxY, b.maxY) - max(a.minY, b.minY)) }
        func isFree(_ frame: CGRect) -> Bool { others.allSatisfy { let (x, y) = shares(frame, $0); return x <= 0 || y <= 0 } }
        if isFree(frame), others.contains(where: { let (x, y) = shares(frame, $0); return x >= 0 && y >= 0 }) { return frame }
        let last = others.max { $0.maxX < $1.maxX }!
        var best = CGRect(origin: CGPoint(x: last.maxX, y: last.minY), size: frame.size), way = CGFloat.infinity
        for other in others {
            let x = min(max(frame.minX, other.minX - frame.width), other.maxX), y = min(max(frame.minY, other.minY - frame.height), other.maxY)
            for (x, y) in [(other.minX - frame.width, y), (other.maxX, y), (x, other.minY - frame.height), (x, other.maxY)] {
                let place = CGRect(origin: CGPoint(x: x, y: y), size: frame.size), distance = hypot(x - frame.minX, y - frame.minY)
                if distance < way, isFree(place) { (best, way) = (place, distance) }
            }
        }
        return best
    }

    /// Each beside one of those before it: in line with an edge or with the middle, anywhere along the side, or only at a corner.
    static func desk(_ count: Int, _ random: inout BenchRandom, dock: BenchDisplay.Dock, hasSeparateSpaces: Bool) -> [FakeMac.Display] {
        var displays: [FakeMac.Display] = []
        for number in 1 ... count {
            let size = random.pick(sizes)
            var frame = CGRect(origin: .zero, size: size)
            if !displays.isEmpty {
                let other = random.pick(displays).frame, isSideways = random.number(0 ... 2) > 0, isAfter = random.number(0 ... 1) == 1
                let (from, to, length) = isSideways ? (other.minY, other.maxY, size.height) : (other.minX, other.maxX, size.width)
                let along: CGFloat = switch random.number(0 ... 9) {
                    case ..<2: from
                    case ..<4: to - length
                    case ..<6: ((from + to - length) / 2).rounded()
                    case 6: random.pick([from - length, to])
                    default: CGFloat(random.number(Int(from - length) ... Int(to)))
                }
                frame.origin = isSideways ? CGPoint(x: isAfter ? other.maxX : other.minX - size.width, y: along) : CGPoint(x: along, y: isAfter ? other.maxY : other.minY - size.height)
            }
            // Without separate Spaces only the main one has a menu bar
            displays.append(FakeMac.Display(UInt32(number), frame, menuBar: number == 1 || hasSeparateSpaces ? random.pick([25, 30, 33]) : 0, dock: number == 1 ? dock : .none))
        }
        return settled(displays)
    }
}

extension MacWorld {
    /// The habits and apps are as everywhere. The displays, workspaces and layouts are new.
    static func desk(_ seed: UInt64) -> MacWorld {
        var old = BenchRandom(seed: seed), random = BenchRandom(seed: ~(seed &* 122_949_823))
        var world = MacWorld.random(&old, seed: seed)
        let count = random.pick([1, 2, 2, 3, 3, 4]), hasSeparateSpaces = random.number(0 ... 2) > 0
        world.habits.hasSeparateSpaces = hasSeparateSpaces
        world.displays = FakeMac.Display.desk(count, &random, dock: random.pick([.bottom, .bottom, .left, .right, .none]), hasSeparateSpaces: hasSeparateSpaces)
        // Beside another display each of these leaves a strip over there (33). Nothing else would be seen on such a desk
        // Every display has at least one, and the first one is on the main display
        let workspaces = max(4, 2 * count)
        world.places = (0 ..< workspaces).map { $0 < count ? $0 : random.number(0 ... count - 1) }
        // Some workspaces are empty, some have four
        world.windows = (0 ..< random.number(7 ... 11)).map { index in
            Window(app: index % 5, workspace: random.number(0 ... 9) < 4 ? random.number(1 ... count) : random.number(1 ... workspaces), isFree: random.number(0 ... 11) == 0, tabs: random.pick([1, 1, 1, 1, 2, 3]))
        }
        if !world.windows.contains(where: { $0.workspace == 1 }) { world.windows[0].workspace = 1 }
        let layouts: [WorkspaceMenuTilingLayout?] = [nil, nil, .shaped(.followScreen), .shaped(.evenSplit), .shaped(.grid(stacked: nil)), .shaped(.centered(stacked: nil)), .shaped(.maximize), .scrolling, .scrolling, .scrolling]
        world.layouts = [:]
        for number in 1 ... workspaces { if let layout = random.pick(layouts) { world.layouts[number] = layout } }
        return world
    }
}

extension MacWorld {
    /// The habits as everywhere. The displays are where most people have them, and nearly all apps answer within some milliseconds.
    static func ordinary(_ seed: UInt64) -> MacWorld {
        var old = BenchRandom(seed: seed), random = BenchRandom(seed: ~(seed &* 122_949_829))
        var world = MacWorld.random(&old, seed: seed)
        let own = CGRect(x: 0, y: 0, width: 1512, height: 982), big = random.pick([CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 2560, height: 1440)])
        let isLeft = random.number(0 ... 1) == 0
        let frames: [CGRect] = switch random.number(0 ... 9) {
            case 0: [own]
            case ..<3: [big]
            case ..<6: [own, big.offsetBy(dx: isLeft ? -big.width : own.width, dy: own.height - big.height)]
            case ..<8: [big, own.offsetBy(dx: isLeft ? -own.width : big.width, dy: big.height - own.height)]
            case 8: [own, big.offsetBy(dx: (own.width - big.width) / 2, dy: -big.height)]
            default: [big, big.offsetBy(dx: big.width, dy: 0), own.offsetBy(dx: -own.width, dy: big.height - own.height)]
        }
        let hasSeparateSpaces = random.number(0 ... 9) > 0, dock = random.pick([BenchDisplay.Dock.bottom, .bottom, .left, .none])
        world.habits.hasSeparateSpaces = hasSeparateSpaces
        world.habits.glides = world.habits.covers == .none
        world.habits.reducesMotion = false
        world.habits.focusFollowsPointer = random.number(0 ... 7) == 0
        world.habits.allowsPictures = random.number(0 ... 1) == 0
        world.habits.pointerFollows = random.pick([.nothing, .display, .display, .window])
        world.habits.drawsFrames = random.number(0 ... 11) == 0
        world.displays = FakeMac.Display.settled(frames.enumerated().map { index, frame in
            FakeMac.Display(UInt32(index + 1), frame, menuBar: index == 0 || hasSeparateSpaces ? (frame.width == own.width ? 33 : 25) : 0, dock: index == 0 ? dock : .none)
        })
        for index in world.apps.indices {
            world.apps[index].traits.cost = .steady(random.pick([300, 300, 1.ms, 1.ms, 1.ms, 2.ms, 4.ms, 8.ms, 15.ms]))
            world.apps[index].traits.showsAfter = random.pick([0 ... 0, 0 ... 8.ms, 0 ... 8.ms, 5.ms ... 30.ms])
            world.apps[index].traits.comesAfter = random.pick([1.ms ... 5.ms, 5.ms ... 20.ms, 5.ms ... 20.ms, 30.ms ... 80.ms])
            world.apps[index].traits.tellsAfter = random.pick([0 ... 3.ms, 0 ... 3.ms, 5.ms ... 40.ms])
        }
        let workspaces = 6
        world.places = (0 ..< workspaces).map { $0 % frames.count }
        // Some have all workspaces that they use on the first display, and the others show one more. Many have bound them to their displays
        if frames.count == 2, random.number(0 ... 3) == 0 { world.places = [0, 0, 0, 0, 0, 1] }
        if frames.count > 1, random.number(0 ... 2) > 0 {
            let isFirstOnly = random.number(0 ... 1) == 0
            for (index, place) in world.places!.enumerated() where place == 0 || !isFirstOnly { world.habits.binds["\(index + 1)"] = UInt32(place + 1) }
        }
        // Apps that always open on the same workspace, also some that don't run yet
        for app in 0 ..< 8 where random.number(0 ... 7) == 0 { world.habits.sends["app\(app)"] = "\(random.number(1 ... workspaces))" }
        world.windows = (0 ..< random.number(8 ... 13)).map { index in
            Window(app: index % 5, workspace: random.number(1 ... workspaces), isFree: random.number(0 ... 11) == 0, tabs: random.pick([1, 1, 1, 1, 2, 3]))
        }
        world.windows[0].workspace = 1
        world.layouts = [:]
        for number in 1 ... workspaces { if let layout = random.pick([nil, .shaped(.followScreen), .shaped(.evenSplit), .shaped(.grid(stacked: nil)), .scrolling, .scrolling] as [WorkspaceMenuTilingLayout?]) { world.layouts[number] = layout } }
        return world
    }
}

extension MacSequence {
    /// The seeds above this have a desk.
    static let desks: UInt64 = 30_000

    /// The seeds above this have the same desks, only that everything there happens at once, and nothing but direction keys.
    static let quietDesks: UInt64 = 40_000

    private static func quietDesk(_ number: UInt64) -> MacSequence {
        var world = MacWorld.desk(desks + number), random = BenchRandom(seed: number), steps: [MacStep] = []
        world.makePerfect()
        for _ in 0 ..< 60 {
            let command = random.pick(["focus --boundaries all-monitors-outer-frame", "focus --boundaries all-monitors-outer-frame", "focus --boundaries all-monitors-outer-frame",
                                       "move --boundaries all-monitors-outer-frame", "swap", "focus-monitor", "move-node-to-monitor --focus-follows-window"])
            steps += [.key("\(command) \(random.pick(["left", "down", "up", "right"]))"), .wait(random.pick([100, 400, 400, 400, 11_000]))]
        }
        return MacSequence(world: world, steps: steps)
    }

    /// The seeds above this have them too, and somebody who gives the tiles sizes and chooses other layouts.
    static let arrangedDesks: UInt64 = 50_000

    private static func arrangedDesk(_ number: UInt64) -> MacSequence {
        var world = MacWorld.desk(desks + number), random = BenchRandom(seed: ~(number &* 15_485_863)), steps: [MacStep] = []
        world.makePerfect()
        func direction() -> String { random.pick(["left", "down", "up", "right"]) }
        while steps.count < 160 {
            let step: MacStep = switch random.number(0 ... 29) {
                case ..<9: .key("workspace \(random.number(1 ... world.workspaces))")
                case ..<13: .key("focus --boundaries all-monitors-outer-frame \(direction())")
                case ..<18: .key(random.pick(["resize width +150", "resize width -150", "resize height +100", "resize height -100", "resize smart +80"]))
                case 18: .key("\(random.pick(["move", "join-with"])) \(direction())")
                case 19: .key("move --boundaries all-monitors-outer-frame \(direction())")
                case 20, 21: .key("\(random.pick(["swap", "swap --swap-focus"])) --boundaries all-monitors-outer-frame \(direction())")
                case 22, 23: .panel(random.pick(["loose", "keep", "keep", "free", "main", "even", "grid", "centered", "maximize", "scrolling"]))
                case 24: random.pick([.minimise(MacStep.front), .minimise(random.number(0 ... 11)), .hide(app: random.number(0 ... 4)), .fullscreen])
                case 25: random.pick([.restore(random.number(0 ... 11)), .unhide(app: random.number(0 ... 4)), .leaveFullscreen])
                case 26: random.pick([.open(app: random.number(0 ... 4)), .key("close")])
                case 27: world.displays.count > 1 ? displays(&random) : .key("move-node-to-workspace \(random.number(1 ... world.workspaces))")
                case 28: .tab(random.pick([MacStep.front, MacStep.next]))
                default: random.pick([.key("move-workspace-to-monitor \(direction())"), .key("balance-sizes"), .key("fullscreen"), .pan(random.pick([-1, 1]) * random.number(80 ... 700), ms: 100, rest: 0)])
            }
            steps += [step, .wait(500)]
        }
        return MacSequence(world: world, steps: steps + (1 ... world.workspaces).flatMap { [.key("workspace \($0)"), .wait(500)] })
    }

    /// The seeds above this have the desks and the slow apps, and everything that people do there: direction keys, sizes, layouts from the panel,
    /// fingers, tabs, native fullscreen, windows that they close, and displays that come and go.
    static let fullDesks: UInt64 = 60_000

    private static func fullDesk(_ number: UInt64) -> MacSequence {
        var world = MacWorld.desk(fullDesks + number), random = BenchRandom(seed: ~(number &* 67_867_967)), steps: [MacStep] = []
        for index in world.apps.indices where random.number(0 ... 3) == 0 { world.apps[index].traits.hasHiddenWindow = true }
        world.habits.glides = world.habits.covers == .none && number % 10 != 3
        world.habits.reducesMotion = number % 10 == 7
        world.habits.pointerFollows = [.nothing, .display, .display, .window][Int(number / 7 % 4)]
        // Every third of these people takes their time. What goes wrong then stays to be seen
        let isCalm = random.number(0 ... 2) == 0
        func pause() -> MacStep { .wait(random.pick(isCalm ? [700, 1500, 2500] : [5, 40, 120, 300, 600, 1500])) }
        func workspace() -> MacStep { .key("workspace \(random.number(1 ... world.workspaces))") }
        func direction(_ command: String) -> MacStep { .key("\(command) \(random.pick(["left", "down", "up", "right"]))") }
        func goes() -> [MacStep] {
            switch random.number(0 ... 6) {
                case 0: []
                case 1: [.click(random.number(0 ... 11)), pause()]
                case 2: [.pick(app: random.number(0 ... 4), isDock: random.number(0 ... 1) == 1), pause()]
                default: [workspace(), pause()]
            }
        }
        func sideways(_ least: Int, _ most: Int) -> Int { random.pick([-1, 1]) * random.number(least ... most) }
        while steps.count < 60 {
            switch random.number(0 ... 28) {
                case ..<6: steps += directions(world, &random) + [pause()]
                case ..<9: steps += fingers(world, &random)
                // Something happens to the row while it is under their fingers
                case 9:
                    let commands = ["move-workspace-to-monitor --wrap-around next", "fullscreen", "layout floating tiling", "close", "resize width +150", "move-node-to-workspace \(random.number(1 ... world.workspaces))"]
                    steps += goes() + [.point(random.number(0 ... 3)), .panAndHold(sideways(60, 900), ms: random.pick([100, 400])), .key(random.pick(commands)), pause()]
                    steps += [.panAndHold(sideways(60, 900), ms: random.pick([100, 400])), .lift, pause()]
                case ..<12:
                    steps += goes()
                    for _ in 0 ..< random.number(1 ... 3) { steps += [.key(random.pick(["resize width +150", "resize width -150", "resize height +100", "resize height -100", "resize smart +80", "balance-sizes"])), pause()] }
                case ..<15: steps += goes() + [.panel(random.pick(["loose", "keep", "keep", "free", "main", "even", "grid", "centered", "maximize", "scrolling", "scrolling"])), pause()]
                case 15: steps += goes() + [.key("layout floating tiling"), pause(), .drag(MacStep.front, x: sideways(20, 900), y: sideways(0, 500)), pause()]
                // By a few points, as a hand does that only wanted to click
                case 16: steps += goes() + [.drag(MacStep.front, x: random.number(-9 ... 9), y: random.number(-9 ... 9)), pause()]
                case 17, 18: steps += goes() + [direction("\(random.pick(["swap", "swap --swap-focus"]))\(swapsOverDisplays ? random.pick([" --boundaries all-monitors-outer-frame", ""]) : "")"), pause()]
                case 19:
                    steps += goes() + [.fullscreen, pause()]
                    steps += random.pick([[direction("focus --boundaries all-monitors-outer-frame"), pause(), .leaveFullscreen], [workspace()], [.leaveFullscreen], [direction("focus-monitor")]]) + [pause()]
                case 20, 21: steps += goes() + [.key(random.pick(["close", "close --quit-if-last-window", "close --quit-if-last-window"])), pause()]
                case 22: steps += [.open(app: random.number(0 ... 4)), pause()]
                case 23: steps += [.tab(random.pick([MacStep.front, MacStep.next, random.number(0 ... 11)])), pause()]
                case 24: steps += [.changesTab(random.number(0 ... 11)), pause()]
                case 25: if world.displays.count > 1 { steps += [displays(&random), .wait(random.pick([20, 600, 1500]))] }
                case 26: if random.number(0 ... 1) == 0 { steps += [.restart(isCrash: random.number(0 ... 2) == 0, after: random.pick([300, 1500, 6000])), pause()] }
                default: steps += [usual(world, &random), pause()]
            }
        }
        switch random.number(0 ... 9) {
            case ..<5: steps += [.wait(1500)] + (1 ... world.workspaces).flatMap { [.key("workspace \($0)"), .wait(1500)] }
            case ..<7: steps.append(.quit)
            case 7: steps += [.pause, .wait(1500)]
            default: break
        }
        return MacSequence(world: world, steps: steps)
    }

    /// The seeds above this have them too, and people who scroll: nearly every workspace has a row, with columns as wide as they want them, from a
    /// few hundred points to more than the display.
    static let rowDesks: UInt64 = 70_000

    private static func rowDesk(_ number: UInt64) -> MacSequence {
        var world = MacWorld.desk(rowDesks + number), random = BenchRandom(seed: ~(number &* 32_452_843)), steps: [MacStep] = []
        world.habits.glides = world.habits.covers == .none && number % 10 != 3
        world.habits.reducesMotion = number % 10 == 7
        for workspace in 1 ... world.workspaces where random.number(0 ... 5) > 0 { world.layouts[workspace] = .scrolling }
        // Every other of these people takes their time. What is wrong then stays to be seen
        let isCalm = random.number(0 ... 1) == 0
        func pause() -> MacStep { .wait(random.pick(isCalm ? [700, 1500, 2500] : [5, 40, 120, 300, 600, 1500])) }
        func workspace() -> MacStep { .key("workspace \(random.number(1 ... world.workspaces))") }
        func side() -> String { random.pick(["left", "right"]) }
        func widens() -> [MacStep] { [.key("resize width \(random.pick(["+", "+", "-"]))\(random.pick([100, 250, 400, 600, 900]))"), pause()] }
        for number in 1 ... world.displays.count {
            steps += [.key("workspace \(number)"), .wait(600)]
            for _ in 0 ..< 4 { steps += widens() + [.key("focus right"), .wait(300)] }
        }
        while steps.count < 110 {
            switch random.number(0 ... 23) {
                case ..<6:
                    let way = side()
                    for _ in 0 ..< random.number(1 ... 4) { steps += [.key("focus \(way)"), pause()] }
                case 6, 7: steps += widens()
                case ..<11: steps += fingers(world, &random)
                case 11, 12: steps += [workspace(), pause()]
                case 13: steps += [.open(app: random.number(0 ... 4)), pause()]
                case 14: steps += [random.pick([.key("close"), .close(MacStep.front), .minimise(MacStep.front), .hide(app: random.number(0 ... 4))]), pause()]
                case 15: steps += [random.pick([.restore(random.number(0 ... 11)), .unhide(app: random.number(0 ... 4))]), pause()]
                case 16: steps += [random.pick([.tab(MacStep.front), .tab(MacStep.next), .changesTab(random.number(0 ... 11))]), pause()]
                case 17: if world.displays.count > 1 { steps += [displays(&random), .wait(random.pick([600, 1500]))] }
                case 18: if random.number(0 ... 1) == 0 { steps += [.restart(isCrash: random.number(0 ... 2) == 0, after: random.pick([300, 1500, 6000])), pause()] }
                case 19: steps += [.key("move \(side())"), pause()]
                case 20: steps += [.click(random.number(0 ... 11)), pause()]
                case 21: steps += [.key(random.pick(["join-with \(side())", "move-node-to-workspace \(random.number(1 ... world.workspaces))", "fullscreen", "balance-sizes", "layout floating tiling"])), pause()]
                case 22: steps += directions(world, &random) + [pause()]
                default: steps += [usual(world, &random), pause()]
            }
        }
        return MacSequence(world: world, steps: steps + [.wait(1500)] + (1 ... world.workspaces).flatMap { [.key("workspace \($0)"), .wait(1500)] })
    }

    /// The seeds above this have the desks and the people of the last two kinds, and their focus follows the pointer.
    static let pointerDesks: UInt64 = 80_000

    private static func pointerDesk(_ number: UInt64) -> MacSequence {
        var sequence = number % 2 == 0 ? fullDesk(5000 + number) : rowDesk(5000 + number), random = BenchRandom(seed: ~(number &* 15_485_863))
        sequence.world.habits.focusFollowsPointer = true
        sequence.steps = sequence.steps.flatMap { step -> [MacStep] in
            guard case .wait = step, random.number(0 ... 4) == 0 else { return [step] }
            let hand: MacStep = switch random.number(0 ... 9) {
                case ..<6: .hover(random.number(0 ... 11))
                case ..<9: .nudge
                default: .wallpaper(random.number(0 ... 3))
            }
            return [step, hand, .wait(random.pick([5, 40, 300, 1500]))]
        }
        return sequence
    }

    /// The seeds above this have the desks and the people of the last kinds but one, and what else hands do all day: ⌘`, clicks on windows and on
    /// the wallpaper, and edges that they drag.
    static let handDesks: UInt64 = 90_000

    private static func handDesk(_ number: UInt64) -> MacSequence {
        var sequence = number % 2 == 0 ? fullDesk(6000 + number) : rowDesk(6000 + number), random = BenchRandom(seed: ~(number &* 15_487_469))
        sequence.steps = sequence.steps.flatMap { step -> [MacStep] in
            guard case .wait = step, random.number(0 ... 4) == 0 else { return [step] }
            let hand: MacStep = switch random.number(0 ... 9) {
                case ..<4: .cycle
                case ..<6: .wallpaper(random.number(0 ... 3))
                case ..<8: random.number(0 ... 2) > 0 ? .edge(random.number(0 ... 11), x: random.number(-8 ... 8) * 50 + 25, y: 0) : .edge(random.number(0 ... 11), x: 0, y: random.number(-6 ... 6) * 50 + 25)
                default: .click(random.number(0 ... 11))
            }
            return [step, hand, .wait(random.pick([5, 40, 300, 1500]))]
        }
        return sequence
    }

    /// The seeds above this scroll on desks with several displays beside each other, and the program may take pictures of the windows that macOS
    /// doesn't show there. People click them, and the pointer rests on them.
    static let pictureDesks: UInt64 = 100_000

    private static func pictureDesk(_ number: UInt64) -> MacSequence {
        var sequence = rowDesk(8000 + number), random = BenchRandom(seed: ~(number &* 15_485_867))
        sequence.world.habits.allowsPictures = true
        sequence.world.habits.focusFollowsPointer = number % 4 == 1
        if number % 7 == 3 { sequence.world.apps[1].traits.refusesPictures = true }
        sequence.steps = sequence.steps.flatMap { step -> [MacStep] in
            guard case .wait = step, random.number(0 ... 4) == 0 else { return [step] }
            return [step, random.number(0 ... 3) > 0 ? .clickPicture(random.number(0 ... 3)) : .hoverPicture(random.number(0 ... 3)), .wait(random.pick([5, 40, 300, 1500]))]
        }
        return sequence
    }

    /// The seeds above this are ordinary days: one to three displays where most people have them, apps that answer as quickly as nearly all do, and
    /// somebody who looks at what they have done before they go on. What is red here, anybody can meet.
    static let ordinaryDays: UInt64 = 110_000

    private static func ordinaryDay(_ number: UInt64) -> MacSequence {
        let world = MacWorld.ordinary(ordinaryDays + number)
        var random = BenchRandom(seed: ~(number &* 49_979_687)), steps: [MacStep] = []
        func pause() -> MacStep { .wait(random.pick([300, 400, 600, 900, 1400, 2500, 4000])) }
        func side() -> String { random.pick(["left", "right", "left", "right", "up", "down"]) }
        func workspace() -> String { "\(random.number(1 ... world.workspaces))" }
        let rows = world.layouts.filter { $0.value == .scrolling }.keys.sorted(), front = MacStep.front
        while steps.count < 140 {
            switch random.number(0 ... 99) {
                case ..<26: steps += [.key(random.number(0 ... 7) == 0 ? "workspace-back-and-forth" : "workspace \(workspace())"), pause()]
                // Looking for something: one after the other
                case ..<30: for _ in 0 ..< random.number(2 ... 4) { steps += [.key("workspace \(workspace())"), .wait(random.pick([150, 250]))] }; steps.append(pause())
                case ..<44:
                    let side = side()
                    for _ in 0 ..< random.number(1 ... 3) { steps += [.key("focus --boundaries all-monitors-outer-frame \(side)"), .wait(random.pick([150, 250, 400, 900]))] }
                    steps.append(pause())
                case ..<52: steps += [.click(random.number(0 ... 11)), pause()]
                case ..<54:
                    // They do something in it, or go on and come back to it later
                    steps += [.dialog, pause(), random.pick([.close(front), .close(front), .key("close"), .click(random.number(0 ... 11)), .key("workspace \(workspace())")]), pause()]
                case ..<60:
                    // Some apps stay without a window
                    let app = random.number(0 ... 4)
                    steps += [.pick(app: app, isDock: random.number(0 ... 2) == 0), .pickEmpty(app: app), pause()]
                // There and back
                case 60:
                    let one = random.number(0 ... 4), other = random.number(0 ... 4)
                    for app in [one, other, one].prefix(random.number(2 ... 3)) { steps += [.pick(app: app, isDock: false), .wait(random.pick([300, 600, 1200]))] }
                case ..<64: steps += [.cycle, pause()]
                case ..<70: if !rows.isEmpty { steps += fingers(world, &random) + [pause()] }
                case ..<74: steps += [.key("move --boundaries all-monitors-outer-frame \(side())"), pause()]
                case ..<77:
                    let isNext = world.displays.count > 1 && random.number(0 ... 3) == 0
                    steps += [.key(isNext ? random.pick(["move-node-to-monitor --focus-follows-window --wrap-around next", "focus-monitor --wrap-around next"])
                            : "move-node-to-workspace \(random.pick(["", "--focus-follows-window "]))\(workspace())"), pause()]
                case ..<79:
                    steps += [.key(random.pick(["resize width +150", "resize width -150", "balance-sizes", "fullscreen", "fullscreen", "layout floating tiling", "layout horizontal vertical",
                                                "join-with \(side())", "swap \(side())"])), pause()]
                case ..<80: steps += [.open(app: random.number(0 ... 4)), pause()]
                case ..<82:
                    // From the Dock or by its name. Some wait for it, others go on
                    let busy = random.pick([150, 300, 600, 1200])
                    steps += [.launch(app: random.number(0 ... 4), ms: busy, shows: max(20, busy + random.pick([-100, -20, 30, 300, 900]))), pause()]
                case ..<84: steps += [random.pick([.key("close"), .key("close"), .close(front)]), pause()]
                case 84: steps += [.bubble(random.pick([1500, 5000])), .wait(random.pick([300, 900])), random.pick([.key("close"), .key("workspace \(workspace())"), .key("focus --boundaries all-monitors-outer-frame \(side())")]), pause()]
                // They clear up
                case 85: for _ in 0 ..< random.number(2 ... 3) { steps += [random.pick([.key("close"), .key("close"), .close(front)]), .wait(random.pick([300, 500, 900, 1500]))] }
                // One goes, and with a launcher they open another one
                case 86: steps += [random.pick([.key("close"), .close(front)]), .wait(random.pick([400, 700])), .open(app: random.number(0 ... 4)), pause()]
                case ..<90: steps += [.tab(random.pick([front, MacStep.next])), pause()]
                case 90: steps += [.changesTab(random.number(0 ... 11)), pause()]
                case 91: steps += [random.pick([.minimise(front), .hide(app: front)]), pause()]
                case 92: steps += [random.pick([.restore(random.number(0 ... 11)), .unhide(app: random.number(0 ... 4))]), pause()]
                case 93: steps += [.drag(random.number(0 ... 11), x: random.pick([-1500, -300, 60, 400, 1500]), y: random.pick([-60, 0, 120])), pause()]
                case 94: steps += [.edge(random.number(0 ... 11), x: random.number(-6 ... 6) * 50 + 25, y: 0), pause()]
                case 95:
                    steps += [.fullscreen, .wait(random.pick([1500, 3000]))]
                    steps += [random.pick([.leaveFullscreen, .key("workspace \(workspace())"), .key("focus-monitor \(side())"), .pick(app: random.number(0 ... 4), isDock: false)]), pause()]
                case 96:
                    let isCard = random.number(0 ... 1) == 0
                    steps += [isCard ? .card(random.number(0 ... 11), to: random.number(1 ... world.workspaces)) : .panel(random.pick(["loose", "keep", "free", "main", "even", "grid", "centered", "scrolling", "scrolling"])), pause()]
                case 97: steps += [random.pick([.lock(3000), .sleeps(display: random.number(0 ... 2), ms: 3000), .missionControl(1500), .wallpaper(random.number(0 ... 2)), .restart(isCrash: false, after: 1500)]), .wait(2000)]
                case 98: if world.displays.count > 1 { steps += [random.number(0 ... 1) == 0 ? .dockGoes(random.number(0 ... 2)) : displays(&random), .wait(2500)] }
                default: steps += [random.pick([.comes(app: random.number(0 ... 4)), .movesItself(random.number(0 ... 11)), .quits(app: front)]), pause()]
            }
        }
        return MacSequence(world: world, steps: steps + [.wait(1500)] + (1 ... world.workspaces).flatMap { [.key("workspace \($0)"), .wait(900)] })
    }

    /// `swap` goes to the next display only if the key says so, as `move` and `focus` do.
    private static let swapsOverDisplays = parseCommand("swap --boundaries all-monitors-outer-frame left").cmdOrNil != nil

    /// The seeds above this have the same people and Macs. They look at something and close it, one after the other, and often go on before
    /// the app has answered. Some apps are slow, some ask first, dialogs and bubbles come up, some windows are kept on top, and a program may
    /// draw a frame around each window. Nothing that they didn't have in front may ever close.
    static let closingDays: UInt64 = 120_000

    private static func closingDay(_ number: UInt64) -> MacSequence {
        var world = MacWorld.ordinary(closingDays + number)
        var random = BenchRandom(seed: ~(number &* 67_867_979)), steps: [MacStep] = []
        world.habits.drawsFrames = random.number(0 ... 4) == 0
        for index in world.apps.indices {
            if random.number(0 ... 2) == 0 { world.apps[index].traits.cost = .steady(random.pick([15.ms, 40.ms, 70.ms, 120.ms])) }
            world.apps[index].traits.asksBeforeClosing = random.number(0 ... 7) == 0
        }
        for index in world.windows.indices where random.number(0 ... 5) == 0 { world.windows[index].level = 3 }
        func pause() -> MacStep { .wait(random.pick([10, 30, 60, 120, 200, 300, 500, 800, 1500])) }
        func looks() -> MacStep {
            switch random.number(0 ... 16) {
                case ..<3: .dialog
                case 3: .bubble(random.pick([800, 2500]))
                case ..<6: .click(random.number(0 ... 11))
                case ..<8: .pick(app: random.number(0 ... 4), isDock: random.number(0 ... 3) == 0)
                case ..<10: .open(app: random.number(0 ... 4))
                case 10: .tab(random.pick([MacStep.front, MacStep.next]))
                case 11: .changesTab(random.number(0 ... 11))
                case ..<14: .key("workspace \(random.number(1 ... world.workspaces))")
                case 14: .key("focus \(random.pick(["left", "right"]))")
                case 15: .cycle
                default: .close(MacStep.front)
            }
        }
        while steps.count < 120 {
            for _ in 0 ..< random.pick([0, 1, 1, 1, 2]) { steps += [looks(), pause()] }
            steps += [.key("close"), pause()]
            // So that something is left to close
            if random.number(0 ... 2) > 0 { steps += [.open(app: random.number(0 ... 4)), .wait(random.pick([300, 900, 1500]))] }
            if random.number(0 ... 5) == 0 { steps.append(.wait(4000)) }
        }
        return MacSequence(world: world, steps: steps + [.wait(3000)] + (1 ... world.workspaces).flatMap { [.key("workspace \($0)"), .wait(900)] })
    }

    /// The seeds above this scroll too, with pictures of the row under the fingers. While these hold it, something else happens: with the other hand, or by
    /// itself. Then they go on, or are lifted.
    static let holdDesks: UInt64 = 130_000

    private static func holdDesk(_ number: UInt64) -> MacSequence {
        var sequence = rowDesk(9000 + number), random = BenchRandom(seed: ~(number &* 15_486_277))
        let workspaces = sequence.world.workspaces
        (sequence.world.habits.allowsPictures, sequence.world.habits.keepsFingers) = (true, true)
        func meanwhile() -> MacStep {
            switch random.number(0 ... 19) {
                case 0: .key("workspace \(random.number(1 ... workspaces))")
                case 1: .key("focus \(random.pick(["left", "right"]))")
                case 2: .key(random.pick(["move left", "move right", "resize width +250", "move-node-to-workspace \(random.number(1 ... workspaces))"]))
                case 3: .key("close")
                case 4, 5: .click(random.number(0 ... 11))
                case 6, 7: .pick(app: random.number(0 ... 4), isDock: false)
                case 8: .pick(app: random.number(0 ... 4), isDock: true)
                case 9: .cycle
                case 10, 11: .open(app: random.number(0 ... 4))
                case 12, 13: .close(random.pick([MacStep.front, random.number(0 ... 11)]))
                case 14: random.number(0 ... 1) == 0 ? .minimise(MacStep.front) : .hide(app: random.pick([MacStep.front, 0, 1, 2]))
                case 15: .changesTab(random.number(0 ... 11))
                case 16: random.number(0 ... 1) == 0 ? .unplugs(random.number(0 ... 2)) : .resizes(random.number(0 ... 2))
                case 17: .plugs(random.number(0 ... 2))
                case 18: random.number(0 ... 2) == 0 ? .quits(app: random.number(0 ... 4)) : .lock(random.pick([200, 1500]))
                default: .movesItself(random.number(0 ... 11))
            }
        }
        sequence.steps = sequence.steps.flatMap { step -> [MacStep] in
            guard case .pan(let x, let time, _) = step else { return [step] }
            var steps = [MacStep.panAndHold(x, ms: time)]
            for _ in 0 ..< random.pick([1, 1, 2]) {
                if random.number(0 ... 2) == 0 { steps.append(.wait(random.pick([5, 40, 300]))) }
                steps.append(meanwhile())
            }
            if random.number(0 ... 2) == 0 { steps += [.wait(random.pick([5, 40, 300])), .panAndHold(random.number(-8 ... 8) * 70 + 20, ms: random.pick([120, 400]))] }
            return steps + [.lift]
        }
        return sequence
    }

    static func desk(_ seed: UInt64) -> MacSequence {
        if seed > holdDesks { return holdDesk(seed - holdDesks) }
        if seed > closingDays { return closingDay(seed - closingDays) }
        if seed > ordinaryDays { return ordinaryDay(seed - ordinaryDays) }
        if seed > pictureDesks { return pictureDesk(seed - pictureDesks) }
        if seed > handDesks { return handDesk(seed - handDesks) }
        if seed > pointerDesks { return pointerDesk(seed - pointerDesks) }
        if seed > rowDesks { return rowDesk(seed - rowDesks) }
        if seed > fullDesks { return fullDesk(seed - fullDesks) }
        if seed > arrangedDesks { return arrangedDesk(seed - arrangedDesks) }
        if seed > quietDesks { return quietDesk(seed - quietDesks) }
        let world = MacWorld.desk(seed)
        var random = BenchRandom(seed: ~(seed &* 141_650_939)), steps: [MacStep] = []
        while steps.count < 26 {
            switch random.number(0 ... 11) {
                case ..<5: steps += directions(world, &random)
                case 5: steps += [.changesTab(random.number(0 ... 11)), .wait(random.pick([5, 60, 600]))]
                case 6: if world.displays.count > 1 { steps += [displays(&random), .wait(random.pick([20, 600, 1500]))] }
                case 7, 8: steps += fingers(world, &random)
                default: steps.append(usual(world, &random))
            }
        }
        // Then a look at every workspace, or the end
        switch random.number(0 ... 9) {
            case ..<3: steps += [.wait(1500)] + (1 ... world.workspaces).flatMap { [.key("workspace \($0)"), .wait(1500)] }
            case ..<5: steps.append(.quit)
            default: break
        }
        return MacSequence(world: world, steps: steps)
    }

    /// Several keys in a row, as people press them, and sometimes the way back.
    private static func directions(_ world: MacWorld, _ random: inout BenchRandom) -> [MacStep] {
        let key = random.pick([CardinalDirection.left, .right, .left, .right, .up, .down]), pause = random.pick([5, 40, 120, 300, 600, 1500]), isMouse = random.number(0 ... 5) == 0
        func presses(_ command: String) -> MacStep { isMouse ? .mouse(command) : .key(command) }
        let there: [String] = switch random.number(0 ... 19) {
            case ..<11: Array(repeating: "focus --boundaries all-monitors-outer-frame", count: random.number(1 ... 4))
            case ..<14: Array(repeating: "move --boundaries all-monitors-outer-frame", count: random.number(1 ... 2))
            case 14: [random.pick(["swap --boundaries all-monitors-outer-frame", "swap --swap-focus --boundaries all-monitors-outer-frame"])]
            case 15: [random.pick(["focus-monitor", "focus-monitor --wrap-around"])]
            case 16: [random.pick(["move-node-to-monitor --focus-follows-window", "move-node-to-monitor"])]
            case 17: ["move-workspace-to-monitor"]
            case 18: ["focus"]
            default: []
        }
        if there.isEmpty { return [presses(random.pick(["move-node-to-monitor --focus-follows-window --wrap-around next", "focus-monitor --wrap-around next"])), .wait(pause)] }
        var steps = there.flatMap { [presses("\($0) \(key.rawValue)"), .wait(pause)] }
        if random.number(0 ... 2) == 0 {
            steps.append(.wait(random.pick([0, 0, 600, 2500, 11_000])))
            steps += there.prefix(random.number(1 ... there.count)).flatMap { [presses("\($0) \(key.opposite.rawValue)"), .wait(pause)] }
        }
        return steps + [.wait(random.pick([0, 60, 600, 1500]))]
    }

    /// People move the row of a scrolling workspace with their fingers: slowly with rests, or with quick swipes.
    private static func fingers(_ world: MacWorld, _ random: inout BenchRandom) -> [MacStep] {
        let rows = world.layouts.filter { $0.value == .scrolling }.keys.sorted()
        if rows.isEmpty { return [] }
        let number = random.pick(rows), side = random.pick([-1, 1])
        let there: [MacStep] = (random.number(0 ... 2) > 0 ? [.key("workspace \(number)"), .wait(random.pick([60, 600, 1500]))] : []) + [.point(world.place(of: number))]
        func pause() -> MacStep { .wait(random.pick([5, 60, 250, 600, 1500])) }
        switch random.number(0 ... 9) {
            case ..<4: return there + (0 ..< random.number(1 ... 3)).flatMap { _ in [.pan(side * random.number(80 ... 700), ms: random.number(6 ... 18) * 10, rest: 0), pause()] }
            case ..<7: return there + [.pan(side * random.number(20 ... 2500), ms: random.number(30 ... 120) * 10, rest: random.pick([0, 150, 600])), pause()]
            case 7: return there + [.panAndHold(side * random.number(100 ... 900), ms: 400), .wait(random.pick([200, 600])), .panAndHold(-side * random.number(100 ... 1500), ms: random.pick([200, 700])), .wait(random.pick([0, 300])), .lift, pause()]
            // Meanwhile something else
            case 8: return there + [.panAndHold(side * random.number(100 ... 900), ms: 300), .key(random.pick(["focus left", "focus right", "workspace \(random.number(1 ... world.workspaces))", "close", "move left"])), .wait(random.pick([5, 100])), .panAndHold(side * 200, ms: 100), .lift, pause()]
            default: return there + [.pan(side * random.number(80 ... 700), ms: 100, rest: 0), .wait(random.pick([5, 40, 120])), .key("focus \(random.pick(["left", "right"]))"), pause()]
        }
    }

    private static func displays(_ random: inout BenchRandom) -> MacStep {
        let number = random.number(0 ... 11)
        return switch random.number(0 ... 9) {
            case ..<3: .unplugs(number)
            case ..<7: .plugs(number)
            case ..<9: .arranges(number)
            default: .resizes(number)
        }
    }

    /// What happens on the other Macs too, with the workspaces of this one.
    private static func usual(_ world: MacWorld, _ random: inout BenchRandom) -> MacStep {
        let step = MacStep.random(&random)
        switch step {
            case .unplug, .plug, .resolution: return displays(&random)
            case .pause, .resume: return .wait(600) // Then nothing else would be seen for a while
            case .key(let raw):
                var words = raw.split(separator: " ").map(String.init)
                guard let last = words.last, Int(last) != nil, raw.hasPrefix("workspace ") || raw.hasPrefix("move-node-to-workspace") else { return step }
                words[words.count - 1] = "\(random.number(1 ... world.workspaces))"
                return .key(words.joined(separator: " "))
            default: return step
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
