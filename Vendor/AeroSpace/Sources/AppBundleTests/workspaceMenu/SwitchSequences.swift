@testable import AppBundle
import CoreGraphics
import Foundation

/// A random sequence of what a user, apps and macOS do, from its seed. The same seed gives the same run on every machine.
struct SwitchSequence {
    enum Step: Equatable {
        case switchTo(String), burst([String]), back, focusNext, swap, move(String, follow: Bool)
        case click(Int), cmdTab(Int, isKnown: Bool)
        case wait(Int)
        case delay(Int, Int), hangs(Int), answers(Int), fails(Int, Int), slides(Int, Int), comesLate(Int, Int), queuesFocus(Int)
        case opens(Int, String, free: Bool, isFrontFirst: Bool), closes(Int), leaves(Int), comesBack(Int), tab(Int)
        case drags(Int, Int), pulled(Int), movesItself(Int), missionControl, blind
        case arranges(Int, Int), activatesItself(Int)
        case pause, resume, lock, wake, unplug, plug, losesCover, quit
        case holds(UInt32), letsGo(String?, UInt32), isLost, space
    }

    let seed: UInt64
    var steps: [Step] = []

    /// `swipes`: in between, fingers take what a display shows, and whatever comes next happens under them.
    init(seed: UInt64, length: Int = 24, swipes: Bool = false) {
        self.seed = seed
        var random = BenchRandom(seed: seed)
        while steps.count < length {
            if swipes, random.number(0 ... 2) == 0 {
                let display = UInt32(random.number(1 ... 2))
                steps.append(random.pick([.holds(display), .holds(display), .letsGo(nil, display), .letsGo("\(random.number(1 ... 4))", display), .isLost, .space]))
            }
            steps.append(Self.step(&random))
        }
        if random.number(0 ... 4) == 0 { steps.append(.quit) }
    }

    private static func step(_ random: inout BenchRandom) -> Step {
        let app = random.number(0 ... 5), window = random.number(0 ... 11), workspace = "\(random.number(1 ... 4))"
        switch random.number(0 ... 99) {
            case ..<20: return .switchTo(workspace)
            case ..<24: return .burst((0 ..< random.number(3 ... 5)).map { _ in "\(random.number(1 ... 4))" })
            case ..<27: return .back
            case ..<30: return .focusNext
            case ..<32: return .swap
            case ..<36: return .move(workspace, follow: random.number(0 ... 1) == 1)
            case ..<39: return .click(window)
            case ..<42: return .cmdTab(window, isKnown: random.number(0 ... 1) == 1)
            case ..<43: return .arranges(window, random.number(0 ... 600))
            case ..<44: return .activatesItself(window)
            case ..<58: return .wait(random.pick([0, 1, 5, 20, 40, 90, 150, 400, 700, 2500]))
            case ..<62: return .delay(app, random.pick([0, 2, 5, 10, 30, 80, 150, 600]))
            case ..<64: return .hangs(app)
            case ..<66: return .answers(app)
            case ..<67: return .fails(app, random.number(1 ... 2))
            case ..<69: return .slides(app, random.pick([0, 230, 250]))
            case ..<71: return .comesLate(app, random.number(0 ... 900))
            case ..<72: return .queuesFocus(app)
            case ..<74: return .opens(app, workspace, free: random.number(0 ... 2) == 0, isFrontFirst: random.number(0 ... 1) == 0)
            case ..<76: return .closes(window)
            case ..<78: return .leaves(window)
            case ..<80: return .comesBack(window)
            case ..<82: return .tab(window)
            case ..<84: return .drags(window, random.number(-300 ... 300))
            case ..<86: return .pulled(window)
            case ..<87: return .movesItself(window)
            case ..<88: return .missionControl
            case ..<89: return .blind
            case ..<90: return .pause
            case ..<92: return .resume
            case ..<93: return .lock
            case ..<95: return .wake
            case ..<96: return .unplug
            case ..<98: return .plug
            default: return .losesCover
        }
    }

    func run() -> SwitchWorld {
        var random = BenchRandom(seed: seed ^ 0xFEED)
        let world = SwitchWorld(displays: random.number(0 ... 1) == 0 ? [SwitchWorld.main] : [SwitchWorld.main, SwitchWorld.second])
        for index in 0 ..< 6 {
            let app = world.newApp()
            app.comesToFrontAfter = random.pick([0, 1, 10, 40])
            app.parkedHeight = random.pick([1, 31, 51])
            if index == 4 { app.smallestWidth = 820 }
            if index % 2 == 1 { (app.cutsFor, app.showsAfter) = (15 * index, 15 * index) }
            app.claimsItsSize = index < 3
        }
        for index in 0 ..< 9 { world.window(on: "\(index % 4 + 1)", app: world.apps[index % 6], free: index == 5 || index == 7) }
        if random.number(0 ... 2) == 0 { world.strips = ["1", "4"] }
        world.pictures = random.pick([.none, .none, .covers(after: 4), .covers(after: 11), .covers(after: 60), .plain, .hang])
        for name in ["1", "2", "3", "4", "1"] { world.start(name) }
        for step in steps { play(step, world) }
        // Every app answers again, and nobody does anything more
        for app in world.apps { (app.failures, app.hangs) = (0, false) }
        (world.isBlind, world.isScaled) = (false, false)
        if world.isLocked { world.wake() }
        world.settle()
        return world
    }

    private func play(_ step: Step, _ world: SwitchWorld) {
        let present = world.windows.keys.sorted()
        func window(_ number: Int) -> SwitchWorld.WindowId { present[number % present.count] }
        switch step {
            case .switchTo(let name): world.switchTo(name)
            case .burst(let names): for name in names { world.switchTo(name); world.pass(40) }
            case .back: world.switchBack()
            case .focusNext: world.focusNext()
            case .swap: world.swap()
            case .move(let name, let follow): world.moveWindow(to: name, follow: follow)
            case .click(let number): world.click(window(number))
            case .cmdTab(let number, let isKnown): world.bringsToFront(window(number), isKnown: isKnown)
            case .wait(let time): world.pass(time)
            case .delay(let app, let time): world.apps[app].delay = time
            case .hangs(let app): world.apps[app].hangs = true
            case .answers(let app): world.apps[app].hangs = false
            case .fails(let app, let count): world.apps[app].failures = count
            case .slides(let app, let time): world.apps[app].slide = time
            case .comesLate(let app, let time): world.apps[app].comesToFrontAfter = time
            case .queuesFocus(let app): world.apps[app].queuesFocus.toggle()
            case .opens(let app, let name, let free, let isFrontFirst): _ = world.open(on: name, app: world.apps[app], free: free, isFrontFirst: isFrontFirst)
            case .closes(let number): if present.count > 4 { world.close(window(number)) }
            case .leaves(let number): world.leave(window(number))
            case .comesBack(let number): world.comesBack(window(number))
            case .tab(let number): _ = world.changesTab(window(number))
            case .drags(let number, let offset): world.drag(window(number), by: CGFloat(offset))
            case .arranges(let number, let x): world.arrange(window(number), x: CGFloat(x))
            case .activatesItself(let number): world.activatesItself(window(number))
            case .pulled(let number): if world.isHidden(window(number)) { world.movesItself(window(number), to: CGRect(origin: CGPoint(x: 400, y: 300), size: world.frame(window(number)).size)) }
            case .movesItself(let number): if world.windows[window(number)]?.isFree == false { world.movesItself(window(number), to: world.frame(window(number)).offsetBy(dx: 50, dy: 40)) }
            case .missionControl: world.isScaled = true; world.pass(300); world.isScaled = false
            case .blind: world.isBlind.toggle()
            case .pause: world.pause()
            case .resume: world.resume()
            case .lock: world.lock()
            case .wake: world.wake()
            case .unplug: world.setDisplays([SwitchWorld.main])
            case .plug: world.setDisplays([SwitchWorld.main, SwitchWorld.second])
            case .losesCover: world.losesCover(1)
            case .quit: world.quit()
            case .holds(let display): if world.displays.contains(where: { $0.id == display }) { world.hold(display) }
            case .letsGo(let name, let display): if name.map({ world.display(of: $0) == display }) ?? world.displays.contains(where: { $0.id == display }) { world.letGo(at: name, on: display) }
            case .space: if !world.hasQuit { world.feed(.spaceChanged) }
            case .isLost: if !world.hasQuit { world.feed(.release(nil)) }
        }
    }

    /// Without the steps that aren't needed for the finding.
    func shortened(_ isFound: ([String]) -> Bool) -> SwitchSequence {
        var best = self, size = max(1, steps.count / 2)
        while true {
            var index = 0
            while index < best.steps.count {
                var shorter = best
                shorter.steps.removeSubrange(index ..< min(index + size, best.steps.count))
                if isFound(shorter.run().check()) { best = shorter } else { index += size }
            }
            if size == 1 { return best }
            size /= 2
        }
    }

    /// Plays these seeds on threads of its own with two cores to spare: other tests measure time.
    /// Returns what went wrong, by seed.
    static func failures(_ seeds: ClosedRange<UInt64>, length: Int = 24, swipes: Bool = false) -> [UInt64: [String]] {
        let found = Found(), done = DispatchSemaphore(value: 0)
        let count = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
        for index in 0 ..< count {
            let thread = Thread {
                for seed in stride(from: seeds.lowerBound + UInt64(index), through: seeds.upperBound, by: count) {
                    let faults = SwitchSequence(seed: seed, length: length, swipes: swipes).run().check()
                    if !faults.isEmpty { found.add(seed, faults) }
                }
                done.signal()
            }
            thread.stackSize = 4 << 20
            thread.start()
        }
        for _ in 0 ..< count { done.wait() }
        return found.all
    }

    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var all: [UInt64: [String]] = [:]
        func add(_ seed: UInt64, _ faults: [String]) { lock.withLock { all[seed] = faults } }
    }
}
