@testable import AppBundle
import CoreGraphics
@testable import DefiMacOS
import Foundation
import Testing

/// Stands in for the motion host. Its plans go through the real planner, so what would slide where is known.
@MainActor
final class FakeHost: MotionHosting {
    enum Mood { case agrees, refuses, waits }
    var mood = Mood.agrees
    var enabled = true
    var standstill: String?
    let areas: [CGDirectDisplayID: CGRect]
    /// Each call of `begin` with the displays it was for.
    private(set) var begun: [[MotionPlan]] = []
    private(set) var scenes: [MotionScene] = []
    private(set) var outcomes: [CGDirectDisplayID: [MotionPlanner.Outcome]] = [:]
    private(set) var runs: [CGDirectDisplayID: MotionPlanner.Run] = [:]
    private(set) var landed: [CGDirectDisplayID] = []
    /// Of the pictures, front to back.
    private var order: [CGWindowID] = []
    private(set) var cancelled: [CGDirectDisplayID?] = []
    private(set) var fullscreen: [Set<CGDirectDisplayID>] = []
    var noted: [[MotionWindow]] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var onStill: (@MainActor () -> Void)?
    var onLifted: (@MainActor (CGDirectDisplayID) -> Void)?
    var overlayWindows: Set<CGWindowID> { [] }
    nonisolated(unsafe) var moves = false
    nonisolated(unsafe) var covered: Set<CGDirectDisplayID> = []
    nonisolated var isMoving: Bool { unsafe moves }
    nonisolated func isCovered(_ display: CGDirectDisplayID) -> Bool { unsafe covered.contains(display) }

    init(_ areas: [CGDirectDisplayID: CGRect]) { self.areas = areas }

    var isAsked: Bool { !waiting.isEmpty }
    func goOn() {
        let all = waiting
        waiting = []
        for it in all { it.resume() }
    }

    func begin(_ plans: [MotionPlan], in scene: MotionScene, deadline _: ContinuousClock.Instant) async -> [CGDirectDisplayID: MotionAnswer] {
        begun.append(plans)
        scenes.append(scene)
        if mood == .waits { await withCheckedContinuation { waiting.append($0) } }
        var answers: [CGDirectDisplayID: MotionAnswer] = [:]
        for plan in plans {
            held[plan.display] = nil
            let planner = MotionPlanner(area: areas[plan.display]!, areas: Array(areas.values), ownPid: 99, ownBundleId: "own", hasPicture: { _ in true }, settled: { $1 })
            let outcome: MotionPlanner.Outcome = mood == .refuses ? .plain("no") : planner.plan(plan, in: scene, running: isCovered(plan.display) ? runs[plan.display] : nil)
            outcomes[plan.display, default: []].append(outcome)
            switch outcome {
                case .slide(let slide):
                    runs[plan.display] = slide.run
                    order = slide.order
                    unsafe covered.insert(plan.display)
                    answers[plan.display] = .covered
                case .running:
                    order = scene.order
                    answers[plan.display] = .covered
                case .plain(let reason):
                    lift(plan.display)
                    answers[plan.display] = .plain(reason)
            }
        }
        return answers
    }

    /// The row is in the hand, and what was asked of it since.
    private(set) var held: [CGDirectDisplayID: Set<CGWindowID>] = [:]
    private(set) var travels: [CGFloat] = []
    private(set) var throwing: [CGFloat] = []
    private(set) var freshened: [[MotionWindow]] = []
    private(set) var holds: [MotionPlan] = []
    func hold(_ plan: MotionPlan, in scene: MotionScene, deadline _: ContinuousClock.Instant) async -> CGFloat? {
        holds.append(plan)
        if mood == .waits { await withCheckedContinuation { waiting.append($0) } }
        let planner = MotionPlanner(area: areas[plan.display]!, areas: Array(areas.values), ownPid: 99, ownBundleId: "own", hasPicture: { _ in true }, settled: { $1 })
        guard mood != .refuses, let (slide, row) = planner.hold(plan, in: scene, running: isCovered(plan.display) ? runs[plan.display] : nil) else { return nil }
        (runs[plan.display], held[plan.display], travels, throwing) = (slide.run, row, [], [])
        unsafe covered.insert(plan.display)
        return shift
    }
    func travel(_ points: CGFloat, on display: CGDirectDisplayID, at _: TimeInterval) { if held[display] != nil { travels.append(points) } }
    func letGo(_ display: CGDirectDisplayID, velocity: CGFloat) { if held[display] != nil { throwing.append(velocity) } }
    func freshen(_ windows: [MotionWindow]) { freshened.append(windows) }

    var shift: CGFloat = 0
    func shift(on display: CGDirectDisplayID) async -> CGFloat? { isCovered(display) ? shift : nil }

    func lift(_ display: CGDirectDisplayID) {
        held[display] = nil
        guard unsafe covered.remove(display) != nil else { return }
        DispatchQueue.main.async { self.onLifted?(display) }
    }

    func cancel(_: String, on display: CGDirectDisplayID?, fading _: Bool) {
        cancelled.append(display)
        for display in display.map({ [$0] }) ?? Array(areas.keys) { lift(display) }
    }

    /// The pictures go as soon as the engine says so.
    var liftsAtOnce = false
    func land(_ display: CGDirectDisplayID) { landed.append(display); if liftsAtOnce { lift(display) } }
    private(set) var notesAll = true
    func noteWindows(_ windows: [MotionWindow], isAll: Bool) { noted.append(windows); notesAll = isAll }
    func restack(_ scene: MotionScene) { order = scene.order }
    func displaysChanged() {}
    func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) { fullscreen.append(displays) }
    func health() -> MotionHealth { .init(state: "", covered: 0, plain: [:], watchdog: 0, missingCalls: [], pictureBytes: 0) }

    /// The pictures of the last motion on this display, front to back.
    func pictures(_ display: CGDirectDisplayID) -> [CGWindowID] {
        let ways = ways(display)
        return order.filter { ways[$0] != nil }
    }

    /// The way of each window in the last motion on this display.
    func ways(_ display: CGDirectDisplayID) -> [CGWindowID: (from: CGRect, to: CGRect)] {
        guard case .slide(let slide)? = outcomes[display]?.last else { return [:] }
        return Dictionary(uniqueKeysWithValues: slide.windows.map { (CGWindowID($0.id.rawValue), ($0.from.motionFrame, $0.to.motionFrame)) })
    }
}

/// The real owner, the piece under test, and apps that do as they are told at once. Ten milliseconds pass with each look.
@MainActor
private final class SlidingMac {
    static let one = SwitchOwner.Display(id: 1, area: CGRect(x: 0, y: 40, width: 1600, height: 960))
    static let two = SwitchOwner.Display(id: 2, area: CGRect(x: 1600, y: 0, width: 900, height: 1600))
    static let corner = CGPoint(x: -799, y: 999)

    let host: FakeHost
    let displays: [SwitchOwner.Display]
    let blur = FakeBlur()
    private(set) var motion: SwitchMotion!
    private(set) var state: SwitchOwner.State
    var world = SwitchCover.World()
    var layout: [String: [SwitchOwner.WindowId: CGRect]] = [:]
    var visible: [SwitchOwner.DisplayId: String] = [:]
    /// The strips of scrolling workspaces. `scroll` keeps `layout` in step.
    var strips: [String: [SwitchOwner.WindowId: CGRect]] = [:]
    var free: Set<SwitchOwner.WindowId> = []
    var pinned: Set<SwitchOwner.WindowId> = []
    var frames: [SwitchOwner.WindowId: CGRect] = [:]
    var isListBroken = false
    var isAppStuck = false
    var layers: [SwitchOwner.WindowId: Int] = [:]
    /// Front to back. The others lie below, by their numbers.
    var order: [SwitchOwner.WindowId] = []
    /// What gets the keys comes to the front, but the list doesn't show it yet.
    var isRaising = false
    /// Where these stay although they were asked into the corner.
    var slivers: [SwitchOwner.WindowId: CGPoint] = [:]
    /// Their apps don't make them narrower.
    var widths: [SwitchOwner.WindowId: CGFloat] = [:]
    var isDragging = false
    var outOfSight: Set<SwitchOwner.DisplayId> = []
    private(set) var log: [String] = []
    private var number = 0
    private var queue: [SwitchOwner.Event] = []
    private(set) var now = 10_000

    init(_ displays: [SwitchOwner.Display] = [SlidingMac.one, SlidingMac.two]) {
        self.displays = displays
        host = FakeHost(Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.area) }))
        state = SwitchOwner.State(displays: displays, now: now)
        motion = SwitchMotion(host: host, blur: blur, world: { [weak self] in self?.current ?? .init() }, isDragging: { [weak self] in self?.isDragging ?? false },
                              tell: { [weak self] in self?.feed($0) })
        for number in 1 ... 9 { world.workspaces.append("\(number)") }
    }

    var current: SwitchCover.World {
        var world = world
        func depth(_ id: SwitchOwner.WindowId) -> Int { order.firstIndex(of: id) ?? order.count + Int(id) }
        if isRaising { world.raised = world.focused }
        for (id, frame) in frames.sorted(by: { depth($0.key) < depth($1.key) }) where !isListBroken && world.windows[id]?.isClosed != true {
            world.onScreen.append(.init(id: id, pid: 1, layer: layers[id] ?? 0, frame: frame))
        }
        for id in free { world.windows[id]?.isFree = true }
        return world
    }

    func add(_ id: SwitchOwner.WindowId, _ workspace: String, _ frame: CGRect) {
        layout[workspace, default: [:]][id] = frame
        world.windows[id] = .init(pid: 1, bundleId: "app", parking: Self.corner)
        if frames[id] == nil { frames[id] = CGRect(origin: Self.corner, size: frame.size) }
    }

    /// One window over the whole display for each workspace from 1 to 9. Its number is ten times that.
    func addNine() { for number in 1 ... 9 { add(UInt32(number) * 10, "\(number)", Self.one.area) } }

    func feed(_ event: SwitchOwner.Event) {
        if case .cover(let display, _, let isUp) = event { log.append("\(display) \(isUp ? "up" : "plain")") }
        if case .lifted(let display) = event { log.append("\(display) lifted") }
        let before = state
        let (after, actions) = SwitchOwner.step(state, event, now: now)
        state = after
        motion.carryOut(actions, from: before, to: after)
        for action in actions {
            switch action {
                case .ask(let id, let frame, _, let number):
                    log.append("show \(id)")
                    if isAppStuck { break }
                    frames[id] = CGRect(origin: frame.origin, size: CGSize(width: max(frame.width, widths[id] ?? 0), height: frame.height))
                    queue.append(.answered(number, .done))
                case .park(let id, _, let number):
                    log.append("hide \(id)")
                    if isAppStuck { break }
                    let old = frames[id]
                    frames[id] = CGRect(origin: slivers[id] ?? Self.corner, size: old?.size ?? .zero)
                    queue.append(.answered(number, .parked(from: old)))
                case .look: queue.append(.looked(frames.mapValues { $0 }))
                case .cover(let display, _): log.append("\(display) cover?")
                case .cancelCover(let display): log.append("\(display) cancel")
                case .land(let display): log.append("\(display) land")
                default: break
            }
        }
    }

    func wish(_ target: SwitchOwner.Focus? = nil) {
        number += 1
        var scenes: [SwitchOwner.DisplayId: SwitchOwner.Scene] = [:], hidden: [SwitchOwner.WindowId: SwitchOwner.AppId] = [:]
        for windows in Array(layout.values) + Array(strips.values) { for id in windows.keys { hidden[id] = 1 } }
        for (display, workspace) in visible {
            let windows = (layout[workspace] ?? [:]).sorted { $0.key < $1.key }
            scenes[display] = .init(workspace: workspace, windows: windows.map { .init(window: $0.key, app: 1, place: free.contains($0.key) ? .ownPlace : .frame($0.value)) },
                                    isOutOfSight: outOfSight.contains(display))
            scenes[display]!.strip = strips[workspace]
            for id in windows.map(\.key) { hidden[id] = nil }
        }
        world.focused = if case .window(let id) = target { id } else { nil }
        feed(.wish(.init(number: number, scenes: scenes, hidden: hidden, focus: target ?? .desktop, slides: motion.slides)))
    }

    /// Columns as wide as this, beside each other, from the first one that is in view. Display 1 is 1600 wide.
    func scroll(_ workspace: String, _ columns: [SwitchOwner.WindowId], width: CGFloat = 800, to first: Int) {
        let area = Self.one.area
        var strip: [SwitchOwner.WindowId: CGRect] = [:]
        for (index, id) in columns.enumerated() {
            strip[id] = CGRect(x: area.minX + CGFloat(index - first) * width, y: area.minY, width: width, height: area.height)
            if world.windows[id] == nil { add(id, workspace, strip[id]!) }
        }
        strips[workspace] = strip
        layout[workspace] = strip.filter { $0.value.intersection(area).width > 40 }
    }

    func show(_ workspace: String, on display: SwitchOwner.DisplayId = 1) {
        visible[display] = workspace
        wish(layout[workspace]?.keys.min().map { .window($0) })
    }

    /// Runs whatever is due: answers, looks and the turns of the main thread between them.
    func pass(_ milliseconds: Int) async {
        let end = now + milliseconds
        while now < end {
            await turns()
            for event in queue { queue.removeFirst(); feed(event) }
            now += 10
            if let timer = state.timer, timer <= now { feed(.timer) }
        }
        await turns()
    }

    func turns() async { for _ in 0 ..< 4 { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } } }

    /// In view, at rest, without a cover or a blur and with an empty log.
    func start(_ workspaces: [SwitchOwner.DisplayId: String]) async {
        let wasEnabled = host.enabled
        host.enabled = false
        visible = workspaces
        wish()
        await pass(1000)
        host.enabled = wasEnabled
        blur.log = []
        forget()
    }

    func forget() { log = [] }
    func index(_ entry: String) -> Int { log.firstIndex(of: entry) ?? Int.max }
    func role(_ id: UInt32) -> MotionWindow.Role? { host.begun.last?.flatMap(\.windows).first { $0.id == id }?.role }
}

/// Only notes what is asked of it.
@MainActor
final class FakeBlur: SoftBlurring {
    var log: [String] = []
    var isPossible = true
    /// Each display counts for itself, as in `SoftBlur`.
    private var number: [CGDirectDisplayID: Int] = [:]
    func prepare() { log.append("prepare") }
    func dismantle() { log.append("dismantle") }
    /// Whether its window is on screen, or waits for `show`.
    private(set) var isShown = false
    var onShow: () -> Void = {}
    func show(_ display: CGDirectDisplayID) { isShown = true; onShow() }
    func press(_ display: CGDirectDisplayID, waits: Bool) -> Int? {
        guard isPossible else { return nil }
        isShown = !waits
        if !waits { onShow() }
        number[display, default: 0] += 1
        log.append("press \(display)")
        return number[display]
    }
    func lift(_ display: CGDirectDisplayID, _ press: Int) { log.append(press == number[display] ? "lift \(display)" : "lift \(display) too early") }
    func liftAll() { log.append("lift all") }
    var overlayWindows: Set<CGWindowID> { [] }
}

/// One after the other, also with other suites: the style is the app's.
@MainActor @Suite(.serializedGlobally)
struct SwitchCoverTest {
    init() { SwitchMotion.style = .slide }

    private let left = CGRect(x: 0, y: 40, width: 800, height: 960), right = CGRect(x: 800, y: 40, width: 800, height: 960)
    private let height = SlidingMac.one.area.height

    private func nine(_ start: String) async -> SlidingMac {
        let mac = SlidingMac()
        mac.addNine()
        await mac.start([1: start])
        return mac
    }

    @Test func theCoverIsUpBeforeTheFirstRequest() async {
        let mac = await nine("1")
        mac.host.mood = .waits
        mac.show("2")
        await mac.pass(50)
        #expect(mac.host.isAsked && mac.log == ["1 cover?"])
        mac.host.goOn()
        await mac.pass(400)
        #expect(mac.log.prefix(2) == ["1 cover?", "1 up"])
        #expect(mac.index("1 up") < mac.index("show 20") && mac.index("1 up") < mac.index("hide 10"))
        #expect(mac.host.landed == [1])
        #expect(mac.role(10) == .leaves && mac.role(20) == .arrives)
    }

    @Test(arguments: [("1", "2", CGFloat(-1)), ("2", "1", 1), ("9", "10", -1), ("10", "2", 1)])
    func theOrderOfTheWorkspacesGivesTheDirection(_ old: String, _ new: String, _ way: CGFloat) async throws {
        let mac = await nine(old)
        mac.add(100, "10", SlidingMac.one.area)
        await mac.start([1: old]) // 10 is not in the list, like an empty one that was left
        mac.show(new)
        await mac.pass(30)
        let ways = mac.host.ways(1), old = UInt32(old)! * 10, new = UInt32(new)! * 10
        #expect(try #require(ways[old]).to == SlidingMac.one.area.offsetBy(dx: 0, dy: way * height))
        #expect(try #require(ways[new]).from == SlidingMac.one.area.offsetBy(dx: 0, dy: -way * height))
    }

    @Test func namesGoByTheListAndNotByTheAlphabet() async throws {
        let mac = SlidingMac()
        mac.world.workspaces = ["Web", "Code"]
        mac.add(1, "Web", left)
        mac.add(2, "Code", left)
        await mac.start([1: "Web"])
        mac.show("Code")
        await mac.pass(30)
        #expect(try #require(mac.host.ways(1)[2]).from.minY > 40)
    }

    @Test func aWindowOnBothWorkspacesStandsStill() async throws {
        let mac = SlidingMac()
        mac.add(1, "1", left)
        mac.add(2, "2", left)
        for workspace in ["1", "2"] { mac.add(3, workspace, right) }
        await mac.start([1: "1"])
        mac.show("2")
        await mac.pass(30)
        let way = try #require(mac.host.ways(1)[3])
        #expect(way.from == right && way.to == right)
        #expect(mac.role(1) == .leaves && mac.role(2) == .arrives && mac.role(3) == .moves)
        // It never left, so nobody asked it for anything
        #expect(!mac.log.contains("show 3") && !mac.log.contains("hide 3"))
    }

    /// The main window of the Claude app is on layer -1. From layer 2 on a window lies above the pictures and gets none.
    @Test(arguments: [-20, -1, 1]) func aWindowBelowThePicturesSlidesWhateverItsLayer(_ layer: Int) async {
        let mac = await nine("1")
        mac.layers = [10: layer, 20: layer]
        mac.show("2")
        await mac.pass(30)
        #expect(mac.role(10) == .leaves && mac.role(20) == .arrives)
        #expect(Set(mac.host.ways(1).keys) == [10, 20])
        mac.show("1")
        await mac.pass(30)
        #expect(mac.role(10) == .arrives && mac.role(20) == .leaves && Set(mac.host.ways(1).keys) == [10, 20])
    }

    @Test func aFreeWindowThatGoesAlongStandsStill() async throws {
        let mac = SlidingMac()
        mac.free = [3]
        mac.add(1, "1", left)
        mac.add(3, "1", right)
        mac.add(2, "2", left)
        mac.frames[3] = right
        await mac.start([1: "1"])
        #expect(mac.frames[3] == right)
        // Taken along: in one step it is on the new workspace and that one is shown
        mac.layout["1"]![3] = nil
        mac.add(3, "2", right)
        mac.show("2")
        await mac.pass(30)
        let way = try #require(mac.host.ways(1)[3])
        #expect(way.from == right && way.to == right)
        #expect(mac.host.scenes.last?.floating == [3])
    }

    // MARK: - Plain

    @Test(arguments: ["refuses", "dragging", "broken list"])
    func aPlainAnswerComesOnceAndThePlainOrderFollows(_ why: String) async {
        let mac = await nine("1")
        switch why {
            case "refuses": mac.host.mood = .refuses
            case "dragging": mac.isDragging = true
            default: mac.isListBroken = true
        }
        mac.show("2")
        await mac.pass(200)
        #expect(mac.log.filter { $0.hasPrefix("1 ") } == ["1 cover?", "1 plain"])
        #expect(mac.index("1 plain") < mac.index("show 20") && mac.index("show 20") < mac.index("hide 10"))
        #expect(mac.host.begun.isEmpty == (why != "refuses"))
    }

    @Test func aHostThatHangsCostsTheOwnersLimitAndItsLateCoverGoes() async {
        let mac = await nine("1")
        mac.host.mood = .waits
        mac.show("2")
        await mac.pass(200)
        #expect(mac.log.prefix(3) == ["1 cover?", "1 cancel", "show 20"])
        #expect(mac.frames[20] == SlidingMac.one.area && mac.frames[10]?.origin == SlidingMac.corner)
        mac.host.goOn()
        await mac.pass(50)
        #expect(mac.log.suffix(3) == ["1 up", "1 cancel", "1 lifted"])
        #expect(!mac.host.isCovered(1))
    }

    @Test func nobodyAsksAHostThatCannot() async {
        let mac = await nine("1")
        mac.host.standstill = MotionReason.permission
        mac.show("2")
        await mac.pass(100)
        #expect(!mac.log.contains("1 cover?") && mac.host.begun.isEmpty && mac.frames[20] == SlidingMac.one.area)
    }

    // MARK: - Keys during a slide

    @Test func aBurstIsOneMotion() async throws {
        let mac = await nine("4")
        for workspace in ["3", "2", "1", "9"] {
            mac.show(workspace)
            await mac.pass(40)
        }
        await mac.pass(300)
        #expect(mac.host.cancelled.isEmpty && !mac.log.contains("1 lifted") && !mac.log.contains("1 plain"))
        #expect(mac.host.begun.count == 4)
        // Every window that was ever drawn is still in the plan: none disappears in the middle
        let last = try #require(mac.host.begun.last?.first)
        #expect(Set(last.windows.map(\.id)) == [40, 30, 20, 10, 90])
        #expect(last.kind == .workspace(travel: CGVector(dx: 0, dy: -1)))
        let ways = mac.host.ways(1)
        #expect(ways[90]?.to == SlidingMac.one.area)
        for id: UInt32 in [40, 30, 20, 10] { #expect(ways[id]?.to.intersection(SlidingMac.one.area).height ?? 0 == 0) }
        #expect(mac.host.landed.last == 1)
        #expect(mac.frames.filter { $0.value == SlidingMac.one.area }.keys.sorted() == [90])
    }

    @Test func keysWhileTheHostIsAskedMakeOnlyOneMoreStart() async {
        let mac = await nine("4")
        mac.host.mood = .waits
        for workspace in ["3", "2", "1", "9"] { mac.show(workspace); await mac.turns() }
        #expect(mac.host.begun.count == 1)
        mac.host.mood = .agrees
        mac.host.goOn()
        await mac.pass(200)
        #expect(mac.host.begun.count == 2)
        // From 3, where the pictures were going, down the list to 9
        #expect(mac.role(40) == .leaves && mac.role(30) == .leaves && mac.role(90) == .arrives && mac.role(20) == nil)
        #expect(mac.host.ways(1)[30]?.to.minY ?? 0 < 0)
        #expect(mac.frames[90] == SlidingMac.one.area)
    }

    @Test func turningBackBringsTheSamePicturesBack() async throws {
        let mac = await nine("1")
        mac.show("2")
        await mac.pass(40)
        mac.show("1")
        await mac.pass(40)
        let ways = mac.host.ways(1)
        #expect(mac.role(10) == .arrives && mac.role(20) == .leaves)
        #expect(ways[10]?.to == SlidingMac.one.area)
        // Out at the side it came from
        #expect(try #require(ways[20]).to.minY >= SlidingMac.one.area.maxY)
        #expect(mac.host.cancelled.isEmpty)
    }

    @Test func aWindowThatOpensDuringASlideDoesNotTurnTheOthers() async {
        let mac = await nine("2")
        mac.show("1")
        await mac.pass(10) // Before the windows below are ready
        mac.layout["1"]![10] = left
        mac.add(11, "1", right)
        mac.frames[11] = CGRect(x: 300, y: 300, width: 800, height: 960)
        mac.wish(.window(11))
        await mac.pass(40)
        #expect(mac.host.begun.last?.first?.kind == .workspace(travel: CGVector(dx: 0, dy: 1)))
        #expect(mac.role(10) == .arrives && mac.role(11) == .opens && mac.role(20) == .leaves)
        #expect(mac.host.begun.last?.first?.focused == 11)
    }

    @Test func aWindowThatClosesDuringASlideIsGone() async {
        let mac = await nine("1")
        mac.show("2")
        await mac.pass(40)
        (mac.world.windows[10], mac.frames[10], mac.layout["1"]) = (nil, nil, nil)
        mac.feed(.closed(10))
        mac.show("3")
        await mac.pass(40)
        #expect(mac.role(10) == nil && mac.role(20) == .leaves && mac.role(30) == .arrives)
        #expect(mac.host.scenes.last?.managed.contains(10) == false)
    }

    // MARK: - Two displays

    private func pair() async -> SlidingMac {
        let mac = SlidingMac()
        for (id, workspace) in [(UInt32(1), "1"), (2, "2")] { mac.add(id, workspace, SlidingMac.one.area) }
        for (id, workspace) in [(UInt32(6), "6"), (7, "7"), (8, "8")] { mac.add(id, workspace, SlidingMac.two.area) }
        await mac.start([1: "1", 2: "7"])
        return mac
    }

    @Test func twoDisplaysSlideIndependently() async throws {
        let mac = await pair()
        mac.show("2")
        await mac.pass(40)
        mac.show("6", on: 2)
        await mac.pass(40)
        #expect(mac.host.begun.map { $0.map(\.display) } == [[1], [2]])
        #expect(try #require(mac.host.ways(1)[1]).to.minY < 0)
        #expect(try #require(mac.host.ways(2)[7]).to.minY > 0)
        // One ends, and the other goes on from where it is
        mac.host.lift(1)
        await mac.pass(20)
        mac.show("8", on: 2)
        await mac.pass(40)
        #expect(!mac.host.isCovered(1) && mac.host.isCovered(2) && mac.host.cancelled.isEmpty)
        #expect(Set(mac.host.begun.last!.first!.windows.map(\.id)) == [6, 7, 8])
    }

    @Test func twoDisplaysInOneCommandShareOneStart() async {
        let mac = await pair()
        mac.visible[2] = "8"
        mac.show("2")
        await mac.pass(40)
        #expect(mac.host.begun.map { $0.map(\.display) } == [[1, 2]])
        #expect(mac.log.count { $0.hasSuffix(" up") } == 2)
    }

    @Test func aWindowThatChangesTheDisplayLeavesOneAndArrivesOnTheOther() async {
        let mac = await pair()
        mac.layout["1"] = nil
        mac.layout["2"] = nil
        mac.add(1, "8", SlidingMac.two.area)
        mac.add(2, "2", SlidingMac.one.area)
        mac.visible = [1: "2", 2: "8"]
        mac.wish(.window(2))
        await mac.pass(40)
        let plans = Dictionary(uniqueKeysWithValues: mac.host.begun.last!.map { ($0.display, $0.windows.first { $0.id == 1 }) })
        #expect(plans[1]??.role == .leaves && plans[1]??.asked == SlidingMac.two.area)
        #expect(plans[2]??.role == .arrives && plans[2]??.asked == SlidingMac.two.area)
    }

    // MARK: - Empty workspaces

    @Test func anEmptyWorkspaceSlidesOutAndInAgain() async {
        let mac = await nine("1")
        mac.layout["2"] = nil
        mac.world.windows[20] = nil
        mac.frames[20] = nil
        mac.feed(.closed(20))
        mac.show("2")
        await mac.pass(60)
        #expect(mac.role(10) == .leaves && mac.host.begun.last?.first?.focused == nil)
        #expect(mac.log.contains("1 up") && mac.host.landed == [1])
        mac.host.lift(1)
        await mac.pass(500)
        mac.show("1")
        await mac.pass(60)
        #expect(mac.role(10) == .arrives && mac.host.begun.last?.first?.windows.count == 1)
        #expect(mac.host.ways(1)[10]?.from.minY ?? 0 < 0)
        #expect(mac.log.count { $0 == "1 up" } == 2)
    }

    @Test func fromEmptyToEmptyIsPlain() async {
        let mac = SlidingMac()
        await mac.start([1: "1"])
        mac.add(90, "9", left) // The list of windows is never empty: something is parked
        mac.show("2")
        await mac.pass(60)
        #expect(mac.log.filter { $0.hasPrefix("1 ") } == ["1 cover?", "1 plain"])
    }

    // MARK: - The end

    @Test func theEndOfAnOlderCoverIsNotTheEndOfTheNewOne() async {
        let mac = await nine("1")
        mac.show("2")
        await mac.pass(40)
        // The old one goes and the next one comes before the main thread hears of the first
        mac.host.lift(1)
        unsafe mac.host.covered.insert(1)
        await mac.turns()
        #expect(!mac.log.contains("1 lifted") && mac.state.stages[0].cover != nil)
        mac.host.lift(1)
        await mac.turns()
        #expect(mac.log.count { $0 == "1 lifted" } == 1 && mac.state.stages[0].cover == nil)
    }

    @Test func anAppThatNeverAnswersStillLetsTheCoverLand() async {
        let mac = await nine("1")
        mac.isAppStuck = true
        mac.show("2")
        await mac.pass(400)
        #expect(mac.host.landed.isEmpty)
        await mac.pass(150)
        #expect(mac.host.landed == [1])
    }

    @Test func pauseLockAndDragTakeEveryCoverAway() async {
        for event in ["pause", "lock", "drag"] {
            let mac = await nine("1")
            mac.show("2")
            await mac.pass(30)
            #expect(mac.host.isCovered(1))
            switch event {
                case "pause": mac.feed(.pause)
                case "lock": mac.feed(.lock)
                default: mac.motion.dragBegan()
            }
            #expect(!mac.host.isCovered(1))
            await mac.pass(30)
            #expect(mac.state.stages[0].cover == nil, "\(event)")
        }
    }

    // MARK: - What the host is told

    @Test func fullscreenDisplaysAreToldOnceEach() async {
        let mac = await pair()
        mac.outOfSight = [2]
        mac.show("2")
        await mac.pass(30)
        mac.show("1")
        await mac.pass(30)
        mac.outOfSight = []
        mac.wish()
        #expect(mac.host.fullscreen == [[2], []])
    }

    @Test func theWindowsAreNotedOnceTheirPicturesStandStill() async {
        let mac = await nine("1")
        mac.world.windows[90]?.isClosed = true
        let onItsWayToTheDock = SwitchCover.World.Row(id: 90, pid: 1, layer: 0, frame: SlidingMac.one.area)
        let world = { var world = mac.current; world.onScreen.append(onItsWayToTheDock); return world }
        let noted = SwitchCover(host: mac.host, world: world, isDragging: { false }, tell: { _ in }, sleep: { _ in await Task.yield() })
        unsafe mac.host.moves = true
        noted.noteWindows()
        noted.noteWindows()
        await mac.turns()
        #expect(mac.host.noted.isEmpty)
        unsafe mac.host.moves = false
        for _ in 0 ..< 1000 where mac.host.noted.isEmpty { await mac.turns() } // Its turn comes when Swift likes
        await mac.turns()
        #expect(mac.host.noted.count == 1)
        #expect(mac.host.noted.first?.map(\.id) == [10, 20, 30, 40, 50, 60, 70, 80])
    }

    // MARK: - A strip that scrolls

    private func strip(_ columns: [UInt32] = [1, 2, 3, 4, 5]) async -> SlidingMac {
        let mac = await nine("2")
        mac.scroll("1", columns, to: 0)
        await mac.start([1: "1"])
        return mac
    }

    @Test func aStripSlidesByWhatItScrolls() async throws {
        let mac = await strip()
        mac.scroll("1", [1, 2, 3, 4, 5], to: 1)
        mac.wish(.window(3))
        await mac.pass(30)
        #expect(mac.log.prefix(2) == ["1 cover?", "1 up"] && mac.index("1 up") < mac.index("show 3"))
        let ways = mac.host.ways(1)
        #expect(Set(ways.keys) == [1, 2, 3])
        #expect(ways[1]?.from == left && ways[1]?.to == left.offsetBy(dx: -800, dy: 0))
        #expect(ways[2]?.from == right && ways[2]?.to == left)
        #expect(ways[3]?.from == right.offsetBy(dx: 800, dy: 0) && ways[3]?.to == right)
        await mac.pass(200)
        #expect(mac.host.landed == [1] && mac.frames[1]?.origin == SlidingMac.corner && mac.frames[3] == right)
        #expect(mac.blur.log.isEmpty)
    }

    /// Each key bends the slide that runs. What was on its way in goes on from there, and out again if need be.
    @Test func severalKeysScrollInOneMotion() async throws {
        let mac = await strip()
        for first in [1, 2, 3, 2] {
            mac.scroll("1", [1, 2, 3, 4, 5], to: first)
            mac.wish(.window(UInt32(first + 1)))
            await mac.pass(20)
        }
        let ways = mac.host.ways(1)
        #expect(mac.log.count { $0 == "1 cover?" } == 4 && mac.host.cancelled.isEmpty)
        #expect(ways[3]?.to == left && ways[4]?.to == right)
        #expect(try #require(ways[5]).to.minX >= 1600)
        #expect(ways[1].map { $0.to.maxX <= 0 } ?? true)
    }

    @Test func aStripThatStandsStillHasNoCover() async {
        let mac = await strip()
        // A column gets wider, and two trade places
        mac.strips["1"]![2]!.size.width = 760
        mac.layout["1"]![2]!.size.width = 760
        mac.wish(.window(2))
        await mac.pass(200)
        mac.scroll("1", [2, 1, 3, 4, 5], to: 0)
        mac.wish(.window(2))
        await mac.pass(200)
        #expect(!mac.log.contains("1 cover?") && mac.frames[2] == left)
    }

    /// Without pictures the columns just stand at their place.
    @Test(arguments: ["refuses", "no pictures", "off"]) func withoutPicturesAStripJumpsWithoutABlur(_ why: String) async {
        if why == "off" { SwitchMotion.style = .soft }
        let mac = await strip()
        switch why {
            case "refuses": mac.host.mood = .refuses
            case "no pictures": mac.host.standstill = MotionReason.permission
            default: mac.host.enabled = false
        }
        mac.scroll("1", [1, 2, 3, 4, 5], to: 2)
        mac.wish(.window(4))
        await mac.pass(200)
        #expect(mac.blur.log.isEmpty && mac.frames[3] == left && mac.frames[1]?.origin == SlidingMac.corner)
    }

    /// It opens while the pictures are asked for, on their way, or landing. They go, and nothing waits for them.
    @Test(arguments: ["asked", "up", "changing", "landing"]) func aWindowThatOpensEndsTheSlide(_ phase: String) async throws {
        let mac = await strip()
        if phase == "asked" { mac.host.mood = .waits }
        mac.scroll("1", [1, 2, 3, 4, 5], to: 1)
        mac.wish(.window(3))
        if phase == "landing" { await mac.pass(200) } else if phase != "asked" { await mac.pass(10) }
        if phase == "changing" {
            mac.host.mood = .waits
            mac.scroll("1", [1, 2, 3, 4, 5], to: 2)
            mac.wish(.window(4))
            await mac.turns()
        }
        mac.forget()
        mac.frames[6] = CGRect(x: 160, y: 390, width: 420, height: 392)
        mac.scroll("1", [1, 2, 3, 6, 4, 5], to: 2)
        mac.wish()
        #expect(mac.log.contains("1 cancel") && mac.log.contains("show 6") && mac.frames[6] == right, "\(mac.log)")
        mac.host.goOn() // The answer comes too late
        await mac.pass(300)
        #expect(!mac.log.contains("hide 6") && !mac.log.contains("1 cover?") && mac.frames[3] == left)
        #expect(!mac.host.isCovered(1) && mac.state.stages[0].cover == nil)
        // The next step slides again
        mac.host.mood = .agrees
        mac.scroll("1", [1, 2, 3, 6, 4, 5], to: 3)
        mac.wish(.window(4))
        await mac.pass(30)
        #expect(mac.log.contains("1 up") && mac.host.ways(1)[6]?.to == left)
    }

    @Test func aSwitchWhileItScrollsIsASwitch() async throws {
        let mac = await strip()
        mac.scroll("1", [1, 2, 3, 4, 5], to: 1)
        mac.wish(.window(3))
        await mac.pass(20)
        mac.show("2")
        await mac.pass(20)
        var ways = mac.host.ways(1)
        #expect(try #require(ways[20]).from.minY > 40 && #require(ways[3]).to.maxY <= 40)
        // And back, further along the strip
        mac.scroll("1", [1, 2, 3, 4, 5], to: 3)
        mac.show("1")
        await mac.pass(20)
        ways = mac.host.ways(1)
        #expect(ways[4]?.to == left && ways[5]?.to == right)
        await mac.pass(300)
        #expect(mac.host.landed.last == 1 && mac.frames[4] == left)
    }

    // MARK: - Any order

    /// Keys on two displays, slow and refusing hosts, covers that end at any moment, pauses, locks and drags.
    @Test(arguments: 1 ... 60)
    func inAnyOrderEveryQuestionGetsOneAnswerAndNothingIsLeft(_ seed: UInt64) async {
        let mac = await nine("1")
        for number in 6 ... 9 { mac.add(UInt32(number) * 10, "\(number)", SlidingMac.two.area) }
        mac.visible[2] = "6"
        mac.wish()
        await mac.pass(1000)
        mac.forget()
        mac.blur.log = []
        var random = BenchRandom(seed: seed)
        var steps: [String] = [], columns: [SwitchOwner.WindowId] = [10, 11, 12, 13, 14]
        for _ in 0 ..< 25 {
            let step = random.pick(["open", "open", "show", "show", "show", "scroll", "scroll", "scroll", "show 2", "show 2", "wait", "go", "refuse", "lift", "pause", "lock", "drag", "standstill"])
            steps.append(step)
            switch step {
                case "show": mac.show("\(random.number(1 ... 5))")
                case "scroll":
                    mac.scroll("1", columns, to: random.number(0 ... 3))
                    mac.show(random.number(0 ... 3) == 0 ? mac.visible[1]! : "1")
                case "open": // In view or not, and with or without the focus
                    let new = SwitchOwner.WindowId(200 + columns.count)
                    mac.frames[new] = CGRect(x: 160, y: 390, width: 420, height: 392)
                    columns.insert(new, at: random.number(0 ... 4))
                    mac.scroll("1", columns, to: random.number(0 ... 3))
                    mac.wish(random.number(0 ... 1) == 0 ? mac.layout[mac.visible[1]!]?.keys.min().map { .window($0) } : nil)
                case "show 2": mac.show("\(random.number(6 ... 9))", on: 2)
                case "wait": mac.host.mood = .waits
                case "go": mac.host.mood = .agrees; mac.host.goOn()
                case "refuse": mac.host.mood = .refuses; mac.host.goOn()
                case "lift": mac.host.lift(CGDirectDisplayID(random.number(1 ... 2)))
                case "pause": mac.feed(.pause); mac.feed(.resume); mac.wish()
                case "lock": mac.feed(.lock); mac.feed(.wake); mac.wish()
                case "drag": mac.motion.dragBegan(); mac.isDragging.toggle()
                default: mac.host.standstill = mac.host.standstill == nil ? MotionReason.lowPower : nil
            }
            await mac.pass(random.pick([10, 40, 150]))
        }
        mac.host.mood = .agrees
        mac.host.goOn()
        mac.wish()
        await mac.pass(1500)
        for display: CGDirectDisplayID in [1, 2] {
            // Defi ends every cover, at the latest after `land`
            if mac.host.isCovered(display) { #expect(mac.host.landed.contains(display), "\(steps)") }
            mac.host.lift(display)
        }
        await mac.pass(1500)
        for display in [1, 2] {
            #expect(mac.log.count { $0 == "\(display) cover?" } == mac.log.count { $0 == "\(display) up" || $0 == "\(display) plain" }, "\(steps)")
        }
        #expect(mac.state.stages.allSatisfy { $0.cover == nil } && !mac.host.isCovered(1) && !mac.host.isCovered(2), "\(steps)")
        let shown = Set(mac.visible.values.flatMap { mac.layout[$0]!.keys })
        for (id, frame) in mac.frames { #expect((frame.origin != SlidingMac.corner) == shown.contains(id), "\(id) \(steps)") }
        // The newest press of each display was lifted, or all were
        for display in [1, 2] {
            let last = mac.blur.log.last { $0.hasSuffix(" \(display)") || $0 == "lift all" }
            #expect(last == nil || last!.hasPrefix("lift"), "\(steps) \(mac.blur.log)")
        }
    }

    // MARK: - The blur

    private func soft(_ start: String) async -> SlidingMac {
        SwitchMotion.style = .soft
        let mac = await nine(start)
        mac.host.enabled = false
        return mac
    }

    @Test func theBlurLiesOnThePlainOrderAndChangesNothingInIt() async {
        let mac = await soft("1"), off = await nine("1")
        mac.show("2")
        // Up with the command, and nothing has waited for it
        #expect(mac.blur.log == ["press 1"] && mac.log == ["show 20"])
        await mac.pass(200)
        #expect(mac.blur.log == ["press 1", "lift 1"])
        off.host.enabled = false
        off.show("2")
        await off.pass(200)
        #expect(mac.log == off.log && !mac.log.contains("1 cover?") && mac.index("show 20") < mac.index("hide 10"))
    }

    @Test func theBlurStaysUntilTheNewWindowIsSeen() async {
        let mac = await soft("1")
        mac.isAppStuck = true
        mac.show("2")
        await mac.pass(300)
        #expect(mac.blur.log == ["press 1"])
    }

    @Test func aSecondKeyKeepsTheBlurAndOnlyTheLastWorkspaceLiftsIt() async {
        let mac = await soft("1")
        for workspace in ["2", "3", "4"] { mac.show(workspace) }
        await mac.pass(200)
        #expect(mac.blur.log == ["press 1", "press 1", "press 1", "lift 1"])
    }

    @Test func theBlurComesOnlyWhereAWorkspaceChanges() async {
        SwitchMotion.style = .soft
        let mac = await pair()
        mac.host.enabled = false
        mac.show("8", on: 2)
        await mac.pass(100)
        #expect(mac.blur.log == ["press 2", "lift 2"])
        // Another window on the same workspace is no change of it
        mac.blur.log = []
        mac.add(9, "8", SlidingMac.two.area)
        mac.wish()
        await mac.pass(100)
        #expect(mac.blur.log.isEmpty)
    }

    @Test func onAnEmptyWorkspaceTheBlurWaitsForTheOldWindows() async {
        let mac = await soft("1")
        mac.layout["2"] = nil
        mac.show("2")
        #expect(mac.blur.log == ["press 1"])
        await mac.pass(100)
        #expect(mac.blur.log == ["press 1", "lift 1"] && mac.log.contains("hide 10"))
        // And from there to another one there is nothing to blur
        mac.layout["3"] = nil
        mac.show("3")
        await mac.pass(100)
        #expect(mac.blur.log.count == 2)
    }

    @Test func withoutPicturesTheBlurTakesOver() async {
        // Known before
        let mac = await nine("1")
        mac.host.standstill = MotionReason.reduceMotion
        mac.show("2")
        await mac.pass(200)
        #expect(mac.blur.log == ["press 1", "lift 1"] && mac.host.begun.isEmpty)
        // Said only when asked
        let late = await nine("1")
        late.host.mood = .refuses
        late.show("2")
        #expect(late.blur.log.isEmpty)
        await late.pass(200)
        #expect(late.blur.log == ["press 1", "lift 1"])
        // And never on top of pictures
        let slides = await nine("1")
        slides.show("2")
        await slides.pass(200)
        #expect(slides.host.isCovered(1) && slides.blur.log.isEmpty)
    }

    // MARK: Which picture lies on top

    /// 1 and 2 are tiles and reach into each other, 3 floats. The same with 4, 5 and 6 on the other workspace.
    private func piled(_ order: [UInt32]) async -> SlidingMac {
        let mac = SlidingMac(), small = CGRect(x: 100, y: 300, width: 200, height: 400)
        for (first, workspace) in [(UInt32(1), "1"), (4, "2")] {
            mac.add(first, workspace, CGRect(x: 0, y: 40, width: 1000, height: 960))
            mac.add(first + 1, workspace, right)
            mac.add(first + 2, workspace, small)
            mac.free.insert(first + 2)
            mac.frames[first + 2] = small // Its own place
        }
        await mac.start([1: "1"])
        mac.order = order
        return mac
    }

    /// Floating windows behind a tile, in front of one and between two, and either tile above the other.
    @Test(arguments: [[1, 2, 3, 4, 5, 6], [3, 2, 1, 6, 5, 4], [2, 3, 1, 5, 6, 4], [6, 1, 5, 3, 4, 2]] as [[UInt32]])
    func thePicturesLieLikeTheWindows(_ order: [UInt32]) async {
        let mac = await piled(order)
        mac.visible[1] = "2"
        mac.wish()
        await mac.pass(30)
        #expect(mac.host.pictures(1) == order && mac.role(3) == .leaves && mac.role(6) == .arrives)
    }

    /// The list is read before macOS has raised it.
    @Test(arguments: [4, 5, 6] as [UInt32]) func whatGetsTheKeysArrivesOnTop(_ id: UInt32) async {
        let mac = await piled([3, 1, 2, 6, 4, 5])
        mac.isRaising = true
        mac.visible[1] = "2"
        mac.wish(.window(id))
        await mac.pass(30)
        #expect(mac.host.pictures(1) == [id, 3, 1, 2] + [6, 4, 5].filter { $0 != id })
    }

    /// It has the keys already, so nothing raises it: a window that floats above it stays there.
    @Test func whatHasTheKeysAlreadyStaysWhereItIs() async {
        let mac = await piled([6, 4, 5, 1, 2, 3])
        mac.visible[1] = "2"
        mac.wish(.window(4))
        await mac.pass(30)
        #expect(mac.host.pictures(1) == [6, 4, 5, 1, 2, 3])
    }

    /// A second key or a click on the same workspace: no window moves, so there is no new motion.
    @Test(arguments: [true, false]) func anotherOrderDuringTheSlideShowsAtOnce(_ isKey: Bool) async {
        let mac = await piled([4, 5, 6, 1, 2, 3])
        mac.visible[1] = "2"
        mac.wish(.window(4))
        await mac.pass(100)
        let begun = mac.host.begun.count
        #expect(mac.host.pictures(1).first == 4 && mac.host.isCovered(1))
        if isKey {
            mac.isRaising = true
            mac.wish(.window(6))
        } else {
            mac.order = [6, 4, 5, 1, 2, 3]
            mac.feed(.front(6))
        }
        #expect(mac.host.pictures(1) == [6, 4, 5, 1, 2, 3] && mac.host.begun.count == begun)
    }

    /// Whatever has changed the order meanwhile: what the pictures show at the end is what is there.
    @Test func thePicturesEndInTheOrderOfTheWindows() async {
        let mac = await piled([4, 5, 6, 1, 2, 3])
        mac.host.mood = .waits
        mac.visible[1] = "2"
        mac.wish()
        await mac.pass(20)
        mac.order = [5, 6, 4, 1, 2, 3]
        mac.host.goOn()
        await mac.pass(400)
        #expect(mac.host.landed == [1] && mac.host.pictures(1) == [5, 6, 4, 1, 2, 3])
    }

    @Test func aStripThatScrollsKeepsTheOrder() async {
        let mac = SlidingMac()
        mac.scroll("1", [1, 2, 3], to: 0)
        await mac.start([1: "1"])
        mac.order = [2, 3, 1]
        mac.scroll("1", [1, 2, 3], to: 1)
        mac.wish(.window(3))
        await mac.pass(30)
        #expect(mac.host.pictures(1) == [2, 3, 1])
    }

    /// iPhone Mirroring keeps a piece of its window in view. It came flying out of its corner over everything.
    /// Also after a second key, and if that comes before the pictures for the first one are up.
    @Test(arguments: [(["2"], false), (["3", "2"], false), (["3", "2"], true)])
    func aWindowOfWhichAPieceStaysInViewArrivesWithTheOthers(_ way: [String], _ isQuick: Bool) async throws {
        let mac = await piled([4, 5, 6, 1, 2, 3]), place = CGRect(x: 100, y: 300, width: 200, height: 400)
        mac.add(7, "3", right)
        mac.slivers[6] = CGPoint(x: 1580, y: 920)
        mac.show("2")
        await mac.pass(1500)
        mac.host.lift(1)
        await mac.pass(1500)
        mac.show("1")
        await mac.pass(1500)
        mac.host.lift(1)
        await mac.pass(1500)
        #expect(mac.frames[6]?.origin == mac.slivers[6] && !mac.host.isCovered(1))
        if isQuick { mac.host.mood = .waits }
        for workspace in way {
            mac.show(workspace)
            await mac.pass(isQuick ? 10 : 30)
        }
        if isQuick {
            #expect(mac.host.isAsked && mac.host.begun.last?.first?.windows.contains { $0.id == 7 } == true)
            mac.host.mood = .agrees
            mac.host.goOn()
            await mac.pass(30)
        }
        #expect(mac.role(6) == .arrives && mac.host.isCovered(1))
        let path = try #require(mac.host.ways(1)[6])
        #expect(path.from == place.offsetBy(dx: 0, dy: way.count == 1 ? height : -height) && path.to == place)
        #expect(mac.host.pictures(1).prefix(3) == [4, 5, 6])
    }

    /// 1 is on the first display, and its app keeps it so wide that it reaches into the second one.
    private func reaching() async -> SlidingMac {
        let mac = await pair()
        mac.add(1, "1", right)
        mac.widths[1] = 950
        mac.add(3, "2", right)
        mac.wish()
        await mac.pass(1500)
        mac.order = [1, 6, 7, 8]
        mac.forget()
        return mac
    }

    /// It lay behind the pages until the pictures got the order of the windows, and slid away with the old one.
    @Test func aWindowOfAnotherDisplayStandsStillWhereItReachesIn() async throws {
        let mac = await reaching(), place = CGRect(x: 800, y: 40, width: 950, height: 960)
        #expect(mac.frames[1] == place)
        mac.show("8", on: 2)
        await mac.pass(30)
        for workspace in ["6", "8"] { // Also after a second key
            let way = try #require(mac.host.ways(2)[1])
            #expect(way.from == place && way.to == place && mac.role(1) == .still && mac.host.pictures(2).first == 1)
            #expect(mac.role(7) == .leaves)
            mac.show(workspace, on: 2)
            await mac.pass(30)
        }
        #expect(mac.host.ways(2)[8]?.to == SlidingMac.two.area)
        #expect(!mac.host.isCovered(1) && mac.frames[1] == place)
    }

    /// With separate Spaces macOS cuts it off at the edge. A picture of it would show what is not there.
    @Test func aWindowThatMacOSCutsOffIsNotDrawnOnTheOtherDisplay() async throws {
        let mac = await reaching()
        mac.world.clipsWindows = true
        // More than half of it is on its own display
        mac.widths[1] = 850
        mac.layout["1"]![1] = CGRect(x: 900, y: 40, width: 850, height: 960)
        mac.wish()
        await mac.pass(1500)
        #expect(mac.frames[1] == CGRect(x: 900, y: 40, width: 850, height: 960))
        for workspace in ["8", "6"] {
            mac.show(workspace, on: 2)
            await mac.pass(30)
            #expect(mac.host.ways(2)[1] == nil && mac.role(1) == nil && mac.role(7) == .leaves)
        }
        await mac.pass(1500)
        // On its own display it goes like any other
        mac.show("2", on: 1)
        await mac.pass(30)
        #expect(mac.role(1) == .leaves && mac.host.ways(1)[1] != nil)
    }

    /// The page that comes and the one that goes are the same without it.
    @Test func whatReachesInChangesNothingForTheOthers() async throws {
        let with = await reaching(), without = await pair()
        for mac in [with, without] {
            for workspace in ["8", "6"] { mac.show(workspace, on: 2); await mac.pass(30) }
        }
        let others = with.host.ways(2).filter { $0.key != 1 }, all = without.host.ways(2)
        #expect(Set(others.keys) == Set(all.keys) && Set(all.keys) == [6, 7, 8])
        for (id, way) in all { #expect(try #require(others[id]) == way) }
    }

    /// Both displays change at once: the piece of the old window goes with its own page, not with this one.
    @Test func whatReachesInAndGoesHasNoPictureOnThisDisplay() async {
        let mac = await reaching()
        mac.visible = [1: "2", 2: "8"]
        mac.wish()
        await mac.pass(30)
        #expect(mac.host.ways(1)[1]?.to.maxY == 40 && mac.host.ways(2)[1] == nil && mac.host.ways(2)[8] != nil)
    }

    /// A window of a third workspace whose app keeps a piece of it in view. With one display and with two.
    @Test(arguments: [true, false], [CGPoint(x: 1500, y: 920), CGPoint(x: 1100, y: 500)])
    func aPieceOfAHiddenWindowDoesNotSlideWithThePages(_ isAlone: Bool, _ piece: CGPoint) async {
        let mac = SlidingMac(isAlone ? [SlidingMac.one] : [SlidingMac.one, SlidingMac.two])
        mac.add(1, "1", left)
        mac.add(4, "2", left)
        await mac.start([1: "1"])
        mac.add(7, "3", right)
        mac.slivers[7] = piece
        for workspace in ["3", "1"] {
            mac.show(workspace)
            await mac.pass(1500)
            mac.host.lift(1)
            await mac.pass(1500)
        }
        #expect(mac.frames[7]?.origin == mac.slivers[7])
        mac.show("2")
        await mac.pass(30)
        #expect(mac.host.ways(1)[7] == nil && mac.host.ways(1)[4] != nil)
        mac.show("3") // From where the others come, and not from its corner
        await mac.pass(30)
        #expect(mac.role(7) == .arrives)
    }

    /// Known, and on no workspace.
    @Test func aWindowWithoutAWorkspaceStandsStill() async throws {
        let mac = await nine("1"), place = CGRect(x: 300, y: 300, width: 400, height: 300)
        mac.world.windows[99] = .init(pid: 1, bundleId: "app", parking: SlidingMac.corner)
        mac.frames[99] = place
        await mac.pass(100)
        mac.show("2")
        await mac.pass(30)
        let way = mac.host.ways(1)[99]
        let isStill = way.map { $0.from == place && $0.to == place } ?? !mac.host.scenes.last!.managed.contains(99)
        #expect(isStill, "Defi draws it if we don't")
    }

    @Test func offShowsNothing() async {
        SwitchMotion.style = .off
        let mac = await nine("1")
        mac.host.enabled = false
        mac.show("2")
        await mac.pass(200)
        #expect(mac.blur.log.isEmpty && mac.host.begun.isEmpty && mac.frames[20] == SlidingMac.one.area)
    }

    /// Also with the permission, which may be there for the pictures in the panel.
    @Test func beforeAnybodyChoosesNoPictureIsTaken() async {
        SwitchMotion.style = nil
        let mac = await nine("1")
        #expect(!mac.host.enabled && mac.host.noted.isEmpty && mac.blur.log == [])
        mac.show("2")
        await mac.pass(200)
        #expect(mac.host.begun.isEmpty && mac.blur.log == ["press 1", "lift 1"])
    }

    @Test func aChoiceTakesEffectAtOnce() {
        let mac = SlidingMac()
        #expect(mac.host.enabled && mac.motion.slides && mac.blur.log == ["dismantle"], "With pictures there is no blur window")
        SwitchMotion.style = .soft
        #expect(!mac.host.enabled && !mac.motion.slides && mac.blur.log.last == "prepare")
        SwitchMotion.style = .off
        #expect(!mac.host.enabled && mac.blur.log.last == "dismantle")
        SwitchMotion.style = .slide
        #expect(mac.host.enabled && mac.blur.log.last == "dismantle")
    }

    @Test func noBlurWhileDraggingOrBehindAFullscreenSpaceAndNoneIsLeft() async {
        let mac = await soft("1")
        mac.isDragging = true
        mac.show("2")
        mac.isDragging = false
        mac.outOfSight = [1]
        mac.show("3")
        mac.outOfSight = []
        #expect(mac.blur.log.isEmpty)
        await mac.pass(200)
        mac.show("4")
        mac.feed(.pause)
        #expect(mac.blur.log == ["press 1", "lift all"])
        await mac.pass(200)
        #expect(mac.blur.log == ["press 1", "lift all"])
    }

    /// "Reduce transparency", for example.
    @Test func whereThereIsNoBlurTheSwitchIsPlain() async {
        let mac = await soft("1")
        mac.blur.isPossible = false
        mac.show("2")
        await mac.pass(200)
        #expect(mac.blur.log.isEmpty && mac.frames[20] == SlidingMac.one.area)
    }
}
