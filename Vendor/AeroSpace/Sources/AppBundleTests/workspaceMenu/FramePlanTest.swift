@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FramePlanTest {
    // MARK: Against today's pass

    @Test func thePlanHasTheRecordedFramesAndStoresWhatThePassStores() async throws {
        var differences: [String] = []
        for golden in GoldenCase.all {
            // The plan
            let bench = try await golden.makeBench()
            try await golden.prepare(bench)
            try await beforeThePlan(bench)
            let places = Self.places(bench)
            let before = TreePicture(), logged = bench.log.events.count
            let plan = FramePlan.make(places), again = FramePlan.make(places)
            differences += TreePicture().differences(from: before).map { "\(golden.name): planning changed \($0)" }
            if bench.log.events.count != logged { differences.append("\(golden.name): planning asked an app") }
            if text(plan) != text(again) { differences.append("\(golden.name): the second plan is another one") }
            differences += GoldenFrames.differences(golden.name, Self.asked(plan, bench))
            differences += faults(plan).map { "\(golden.name): \($0)" }
            plan.store()
            let stored = layoutState()
            // Stored, the plan is still the same, apart from windows that were fullscreen until now
            if plan.endFullscreen.isEmpty { differences += frameDifferences(FramePlan.make(places), plan).map { "\(golden.name): \($0)" } }
            try await bench.finish()

            // Today's pass, from the same start
            let other = try await golden.makeBench()
            try await golden.prepare(other)
            try await other.onePass()
            let passed = layoutState()
            if stored != passed {
                differences += zip(stored, passed).filter { $0 != $1 }.map { "\(golden.name): stored \($0), the pass \($1)" }
                if stored.count != passed.count { differences.append("\(golden.name): other nodes") }
            }
            try await other.finish()
        }
        #expect(differences.isEmpty, "\(differences.prefix(40).joined(separator: "\n"))")
    }

    // MARK: Single rules

    @Test func windowsNobodyKnowsThePlaceOf() async throws {
        let bench = try await PassBench()
        let free = bench.window("free", on: "1", floating: true)
        bench.window("tiled", on: "2")
        bench.window("hiddenFree", on: "2", floating: true)
        let plan = FramePlan.make(.init())
        #expect(plan.displays[0].stays.map(\.window) == [free] && plan.displays[0].stays[0].frame == nil)
        #expect(plan.hidden.map { "\($0.window)" } == ["tiled"] && plan.hidden[0].home == nil)
        #expect(reasons(plan) == ["hiddenFree": .placeUnknown])
        try await bench.finish()
    }

    @Test func aWindowInItsCornerOrAsCloseAsItGoesIsLeftAlone() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "2")
        let corner = Point(x: 1919, y: 1079)
        func plan(at x: CGFloat, _ y: CGFloat, asked: Point?) -> FramePlan {
            FramePlan.make(.init(
                frames: [window.windowId: Rect(topLeftX: x, topLeftY: y, width: 600, height: 400)],
                parked: [window.windowId: .init(home: Point(x: 0.25, y: 0.5), topLeft: asked)],
            ))
        }
        #expect(reasons(plan(at: 1919, 1079, asked: corner)) == ["w": .parked])
        #expect(reasons(plan(at: 1870, 1040, asked: corner)) == ["w": .parked]) // iPhone Mirroring
        for wandered in [plan(at: 800, 1079, asked: corner), plan(at: 1870, 1040, asked: nil), plan(at: 1870, 1040, asked: Point(x: 1839, y: 1079))] {
            #expect(wandered.hidden.map(\.topLeft) == [corner])
            #expect(wandered.hidden.map(\.home) == [Point(x: 0.25, y: 0.5)]) // Its old home, not where it is now
        }
        try await bench.finish()
    }

    @Test func theCornerIsNoHome() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "2", floating: true)
        func home(_ x: CGFloat, _ y: CGFloat) -> Point? {
            FramePlan.make(.init(frames: [window.windowId: Rect(topLeftX: x, topLeftY: y, width: 600, height: 400)])).hidden.first?.home
        }
        #expect(home(480, 270) == Point(x: 0.25, y: 0.25))
        #expect(home(1918, 500) == nil)
        #expect(home(300, 1079) == nil)
        try await bench.finish()
    }

    @Test func aFreeWindowComesBackHomeAlthoughItWasLastSeenElsewhere() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        window.lastFloatingSize = CGSize(width: 600, height: 400)
        let plan = FramePlan.make(.init(
            frames: [window.windowId: Rect(topLeftX: 1880, topLeftY: 1050, width: 600, height: 400)],
            parked: [window.windowId: .init(home: Point(x: 0.25, y: 0.5), topLeft: nil)],
        ))
        #expect(plan.displays[0].windows.map { benchText($0.wanted.topLeftCorner, $0.wanted.size) } == ["480,540 600x400"])
        #expect(plan.displays[0].windows.map(\.writesSize) == [false])
        try await bench.finish()
    }

    @Test func aDraggedWindowIsNotPlaced() async throws {
        let bench = try await PassBench()
        let tiled = bench.window("tiled", on: "1"), other = bench.window("other", on: "1"), free = bench.window("free", on: "1", floating: true)
        for window in [tiled, free] {
            currentlyManipulatedWithMouseWindowId = window.windowId
            let plan = FramePlan.make(Self.places(bench))
            #expect(reasons(plan) == [window.label: .heldByMouse])
            #expect(plan.displays[0].windows.contains { $0.window === other })
        }
        currentlyManipulatedWithMouseWindowId = nil
        try await bench.finish()
    }

    @Test func planningCreatesNoWorkspace() async throws {
        let bench = try await PassBench(.sideBySide)
        let shown = bench.displays[1].visibleWorkspace
        let window = bench.window("w", on: shown.name)
        #expect(bench.displays[0].bindWorkspace(shown)) // The second display shows nothing now
        bench.window("there", on: "3")
        Workspace.get(byName: "3").bind(to: bench.displays[1].toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate(), adaptiveWeight: 1, index: 0)
        let before = TreePicture()
        let plan = FramePlan.make(Self.places(bench))
        #expect(TreePicture().differences(from: before) == [])
        #expect(plan.displays[1].workspace == nil)
        #expect(reasons(plan) == ["there": .displayShowsNothing])
        #expect(plan.hidden.map(\.window) == [window])
        FramePlan.prepareDisplays()
        #expect(FramePlan.make(Self.places(bench)).displays.allSatisfy { $0.workspace != nil })
        try await bench.finish()
    }

    @Test func zoomWaitsWithoutTheOnePoint() {
        let area = Rect(topLeftX: 0, topLeftY: 25, width: 1920, height: 1055), size = CGSize(width: 600, height: 400)
        func place(_ corner: OptimalHideCorner, _ size: CGSize?, zoom: Bool) -> Point { FramePlan.parkingPlace(corner, area, size: size, isZoom: zoom) }
        #expect(place(.bottomRightCorner, size, zoom: false) == Point(x: 1919, y: 1079))
        #expect(place(.bottomRightCorner, size, zoom: true) == Point(x: 1920, y: 1080))
        #expect(place(.bottomLeftCorner, size, zoom: false) == Point(x: -599, y: 1079))
        #expect(place(.bottomLeftCorner, size, zoom: true) == Point(x: -600, y: 1080))
        #expect(place(.bottomLeftCorner, nil, zoom: false) == Point(x: 1919, y: 1079)) // Without its width only the right one works
    }

    @Test func aDisplayBehindTheCornerCountsMoreThanOneBesideIt() async throws {
        let bench = try await PassBench(Self.displayBehindTheCorner)
        let window = bench.window("w", on: "2", at: Rect(topLeftX: 100, topLeftY: 100, width: 600, height: 400))
        #expect(FramePlan.make(Self.places(bench)).hidden.map(\.topLeft) == [Point(x: -599, y: 1079)])
        #expect(window.nodeMonitorInfo?.isMain == true)
        try await bench.finish()
    }

    /// One on the left, and one that touches the main display only at its bottom right corner.
    fileprivate static let displayBehindTheCorner: [BenchDisplay] = [
        .wide, BenchDisplay(2, "Left", x: -1512, y: 98, 1512, 982), BenchDisplay(3, "Diagonal", x: 1920, y: 1080, 1600, 900),
    ]

    // MARK: Random trees

    /// Each tree is planned as it is, then the window modes are applied and the plan is compared with today's pass.
    ///
    /// Before changing FramePlan.swift for good, run ten thousand: WM_PLAN_TREES sets the number of trees, WM_PLAN_SEED
    /// the first seed, so several runs can share them.
    @Test func everyWindowOfARandomTreeHasOnePlace() async throws {
        let environment = ProcessInfo.processInfo.environment
        let count = environment["WM_PLAN_TREES"].flatMap(Int.init) ?? 1000
        let first = environment["WM_PLAN_SEED"].flatMap(UInt64.init) ?? 1
        let bench = try await PassBench()
        bench.server.fails = true // Else native tabs would take these windows, which are not the bench's, for closed tabs
        let trees = RandomTrees()
        var found: [String] = []
        var seen: [String: Int] = [:]
        for seed in first ..< first + UInt64(count) {
            let places = trees.arrange(seed: seed, bench)
            let paused = seed % 10 == 0
            let before = TreePicture()
            let plan = FramePlan.make(places, paused: paused)
            var wrong = faults(plan)
            wrong += TreePicture().differences(from: before).map { "planning changed \($0)" }
            if text(FramePlan.make(places, paused: paused)) != text(plan) { wrong.append("the second plan is another one") }
            if paused, !plan.hidden.isEmpty { wrong.append("hides while paused") }
            wrong += asksAgain(after: plan, places, paused: paused)
            wrong += try await trees.differencesFromTodaysPass(paused: paused)
            for display in plan.displays { seen["shown", default: 0] += display.windows.count; seen["stays", default: 0] += display.stays.count }
            seen["hidden", default: 0] += plan.hidden.count
            for one in plan.leftAlone { seen[one.reason.rawValue, default: 0] += 1 }
            found += wrong.map { "seed \(seed): \($0)" }
            if found.count > 20 { break }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        // The trees reach every outcome
        let missing = Set(FramePlan.Reason.allCases.map(\.rawValue) + ["shown", "stays", "hidden"]).subtracting(seen.keys)
        #expect(count < 1000 || missing.isEmpty, "Never happened: \(missing.sorted())")
        trees.clear()
        try await bench.finish()
    }

    // MARK: Time

    /// Prints numbers and checks none: they depend on the machine and on the build.
    @Test func theTimeForSixtyWindowsOnNineWorkspaces() async throws {
        let bench = try await PassBench(.sideBySide, gaps: Gaps(inner: .init(vertical: 10, horizontal: 10), outer: .init(left: 8, bottom: 8, top: 8, right: 8)))
        workspaceMenuSetTilingLayouts(default: .free, workspaces: Dictionary(uniqueKeysWithValues: (1 ... 9).map {
            ("\($0)", .shaped([.followScreen, .grid(stacked: nil), .centered(stacked: nil)][$0 % 3]))
        }))
        for i in 0 ..< 60 { bench.window("w\(i)", on: "\(i % 9 + 1)", app: "app\(i % 12)", floating: i % 10 == 9) }
        conformWorkspaceLayouts()
        let places = Self.places(bench)
        var times: [Double] = []
        for _ in 0 ..< 1000 {
            let start = ContinuousClock.now
            let plan = FramePlan.make(places)
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            #expect(plan.hidden.count + plan.displays.map { $0.windows.count + $0.stays.count }.reduce(0, +) == 60)
        }
        times.sort()
        print(String(format: "A plan for 60 windows on 9 workspaces (%@ build): median %.3f ms, p95 %.3f ms, longest %.3f ms",
                     isDebug ? "debug" : "release", times[500], times[950], times[999]))
        try await bench.finish()
    }
}

// MARK: - Helpers

extension FramePlanTest {
    /// What a pass does before it computes frames.
    private func beforeThePlan(_ bench: PassBench) async throws {
        FramePlan.prepareDisplays()
        await refreshModel_nonCancellable()
        guard TrayMenuModel.shared.isEnabled else { return }
        var result: Result<Void, any Error>?
        let task = Task { @MainActor in
            do { try await enforceWorkspaceWindowModes(); result = .success(()) } catch { result = .failure(error) }
        }
        try await bench.until("the modes are applied") { result != nil }
        await task.value
        try result?.get()
        conformWorkspaceLayouts()
    }

    private static func places(_ bench: PassBench) -> FramePlan.Places {
        var places = FramePlan.Places()
        for window in bench.windows where !window.isClosed {
            places.frames[window.windowId] = window.place.end
            if let home = window.hiddenProportionalPosition {
                places.parked[window.windowId] = .init(home: home, topLeft: window.place.end.topLeftCorner)
            }
        }
        return places
    }

    /// As `GoldenFrames.asked`: what each window of the bench would be asked for.
    private static func asked(_ plan: FramePlan, _ bench: PassBench) -> [String: GoldenFrame] {
        var frames = Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.label, GoldenFrame()) })
        for shown in plan.displays.flatMap(\.windows) {
            frames["\(shown.window)"] = GoldenFrame(topLeft: shown.wanted.topLeftCorner, size: shown.writesSize ? shown.wanted.size : nil)
        }
        for hidden in plan.hidden { frames["\(hidden.window)"] = GoldenFrame(topLeft: hidden.topLeft) }
        return frames
    }

    private func reasons(_ plan: FramePlan) -> [String: FramePlan.Reason] {
        Dictionary(uniqueKeysWithValues: plan.leftAlone.map { ("\($0.window)", $0.reason) })
    }

    /// Every number of the plan, unrounded.
    private func text(_ plan: FramePlan) -> String {
        func id(_ node: TreeNode) -> String { "\(ObjectIdentifier(node))" }
        var lines: [String] = []
        for display in plan.displays {
            lines.append("display \(display.screen) \(display.rect) \(display.visibleRect) \(display.workspace?.name ?? "-")")
            lines += display.windows.map { "shown \(id($0.window)) \($0.workspace.name) \($0.wanted) \($0.writesSize)" }
            lines += display.stays.map { "stays \(id($0.window)) \($0.workspace.name) \(String(describing: $0.frame))" }
        }
        lines += plan.hidden.map { "hidden \(id($0.window)) \($0.topLeft) \(String(describing: $0.home))" }
        lines += plan.leftAlone.map { "left \(id($0.window)) \($0.reason)" }
        lines += plan.weights.map { "weight \(id($0.node)) \($0.orientation) \($0.value)" }
        lines += plan.rects.map { "rect \(id($0.node)) \(String(describing: $0.physical)) \(String(describing: $0.virtual))" }
        lines += plan.endFullscreen.map { "ends \(id($0))" }
        return lines.joined(separator: "\n")
    }

    private func frameDifferences(_ new: FramePlan, _ old: FramePlan) -> [String] {
        let new = new.displays.flatMap(\.windows), old = old.displays.flatMap(\.windows)
        guard new.map(\.window) == old.map(\.window) else { return ["other windows after storing"] }
        return zip(new, old).filter { !isSame($0.wanted, $1.wanted) }.map { "\($0.window) moves from \($1.wanted) to \($0.wanted) after storing" }
    }

    private func isSame(_ a: Rect, _ b: Rect) -> Bool {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height)) < 0.01
    }

    /// What a second plan still asks for once every window is where the first one wants it.
    private func asksAgain(after plan: FramePlan, _ places: FramePlan.Places, paused: Bool) -> [String] {
        var places = places
        for shown in plan.displays.flatMap(\.windows) {
            places.frames[shown.window.windowId] = shown.wanted
            places.parked[shown.window.windowId] = nil
        }
        for hidden in plan.hidden {
            places.frames[hidden.window.windowId]?.topLeftX = hidden.topLeft.x
            places.frames[hidden.window.windowId]?.topLeftY = hidden.topLeft.y
            places.parked[hidden.window.windowId] = .init(home: hidden.home ?? .zero, topLeft: hidden.topLeft)
        }
        let next = FramePlan.make(places, paused: paused)
        var asked = next.hidden.filter { places.frames[$0.window.windowId] != nil }.map { "\($0.window) is hidden again" }
        for shown in next.displays.flatMap(\.windows) where !shown.window.isFullscreen {
            if let frame = places.frames[shown.window.windowId], !isSame(frame, shown.wanted) {
                asked.append("\(shown.window) is moved again from \(frame) to \(shown.wanted)")
            }
        }
        return asked
    }

    /// What is wrong with a plan whatever the tree: a window without a place or with two, a hidden window in sight on
    /// its own display.
    private func faults(_ plan: FramePlan) -> [String] {
        var places: [ObjectIdentifier: Int] = [:]
        let shown = plan.displays.flatMap(\.windows).map(\.window) + plan.displays.flatMap(\.stays).map(\.window)
        for window in shown + plan.hidden.map(\.window) + plan.leftAlone.map(\.window) { places[ObjectIdentifier(window), default: 0] += 1 }
        let windows = TreePicture.roots.flatMap(\.allLeafWindowsRecursive)
        var found = windows.filter { places[ObjectIdentifier($0)] != 1 }.map { "\($0) has \(places[ObjectIdentifier($0)] ?? 0) places" }
        if places.count != windows.count { found.append("\(places.count) windows are planned, \(windows.count) are in the tree") }
        for hidden in plan.hidden {
            guard let home = hidden.window.nodeMonitorInfo?.visibleRect else { found.append("\(hidden.window) hides on no display"); continue }
            // The left corner puts its right edge there, by the width it was told
            if hidden.topLeft.y < home.maxY - 1.5 || hidden.topLeft.x > home.minX + 1.5 && hidden.topLeft.x < home.maxX - 1.5 {
                found.append("\(hidden.window) hides in sight")
            }
        }
        return found
    }
}

/// The sizes and rects in the tree, rounded, by place in the tree. With a plan: as they will be once it is stored.
@MainActor
private func layoutState(storing plan: FramePlan? = nil) -> [String] {
    let weights = Dictionary(uniqueKeysWithValues: (plan?.weights ?? []).map { (ObjectIdentifier($0.node), $0.value) })
    let rects = Dictionary(uniqueKeysWithValues: (plan?.rects ?? []).map { (ObjectIdentifier($0.node), $0) })
    let ended = Set((plan?.endFullscreen ?? []).map { ObjectIdentifier($0) })
    func text(_ rect: Rect?) -> String { rect.map { benchText($0.topLeftCorner, $0.size) } ?? "-" }
    func visit(_ node: TreeNode, _ path: String) -> [String] {
        let id = ObjectIdentifier(node), rect = rects[id]
        var line = "\(path) \(node is Window ? "\(node)" : "\(type(of: node))") "
        line += text(rect == nil ? node.lastAppliedLayoutPhysicalRect : rect?.physical) + " | " + text(rect == nil ? node.lastAppliedLayoutVirtualRect : rect?.virtual)
        if let parent = node.parent as? TilingContainer { line += " weight \(benchText(nil, CGSize(width: weights[id] ?? node.getWeight(parent.orientation), height: 0)))" }
        if let window = node as? Window, window.isFullscreen, !ended.contains(id) { line += " fullscreen" }
        return [line] + node.children.enumerated().flatMap { visit($1, "\(path).\($0)") }
    }
    // Without empty containers: which of them exist already depends on who asked for them
    return Workspace.all.flatMap { visit($0, $0.name) }.filter { !$0.contains("Container -") }
}

// MARK: - The tree in one picture

/// Every stored property of every node, private ones and new ones included, read by reflection.
@MainActor
struct TreePicture {
    private var fields: [String: String] = [:]

    static var roots: [TreeNode] {
        Monitor.all.sorted { $0.info.monitorAppKitNsScreenScreensId < $1.info.monitorAppKitNsScreenScreensId } + [macosMinimizedWindowsContainer, macosPopupWindowsContainer]
    }

    init() {
        fields["workspaces"] = Workspace.all.map(\.name).joined(separator: ", ")
        fields["focus"] = "\(globalFocus.workspace.name) \(globalFocus.windowOrNil.map(Self.text) ?? "-")"
        for root in Self.roots { add(root) }
    }

    /// The fields that are not the same, with their values.
    func differences(from old: TreePicture) -> [String] {
        Set(fields.keys).union(old.fields.keys).filter { fields[$0] != old.fields[$0] }.sorted()
            .map { "\($0) from \(old.fields[$0] ?? "nothing") to \(fields[$0] ?? "nothing")" }
    }

    private mutating func add(_ node: TreeNode) {
        var mirror: Mirror? = Mirror(reflecting: node)
        while let current = mirror {
            for (label, value) in current.children { fields["\(Self.text(node)).\(label ?? "?")"] = Self.text(value) }
            mirror = current.superclassMirror
        }
        for child in node.children { add(child) }
    }

    private static func text(_ value: Any) -> String {
        switch value {
            case let node as TreeNode: "\(type(of: node)) \(ObjectIdentifier(node).hashValue)"
            case let nodes as [TreeNode]: nodes.map(text).joined(separator: ", ")
            case let stack as MruStack<TreeNode>: stack.map(text).joined(separator: ", ")
            default: String(describing: value)
        }
    }
}

// MARK: - Random trees

/// Takes every frame at once and remembers what it was asked for.
private final class PlanWindow: Window, CustomStringConvertible, @unchecked Sendable {
    @MainActor var frame = Rect(topLeftX: 0, topLeftY: 0, width: 1, height: 1)
    @MainActor var asked = GoldenFrame()

    @MainActor init(_ id: UInt64) {
        super.init(id: OpaqueWindowId(id), TestApp.shared, lastFloatingSize: nil, parent: macosPopupWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    nonisolated var description: String { "window \(windowId.rawId)" }

    @MainActor override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        asked = GoldenFrame(topLeft: topLeft ?? asked.topLeft, size: size ?? asked.size)
        frame = Rect(topLeftX: topLeft?.x ?? frame.minX, topLeftY: topLeft?.y ?? frame.minY, width: size?.width ?? frame.width, height: size?.height ?? frame.height)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { frame }
    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { frame.size }

    /// Where today's engine parked it. Private there, and only this test needs it.
    @MainActor var parked: FramePlan.Parked? {
        guard let home = hiddenProportionalPosition else { return nil }
        var mirror: Mirror? = Mirror(reflecting: self)
        while let current = mirror {
            if let corner = current.children.first(where: { $0.label == "hiddenCornerOrigin" }) { return .init(home: home, topLeft: corner.value as? Point) }
            mirror = current.superclassMirror
        }
        Issue.record("Window has no hiddenCornerOrigin any more")
        return nil
    }
}

/// Arrangements a real session may never reach, but the types allow. The windows are made once and then moved around.
@MainActor
private final class RandomTrees {
    private static let displays: [[BenchDisplay]] = [
        .one, .portrait, .dock(.left), .dock(.right), .dock(.bottom), .sideBySide, .wideAndTall,
        [.wide, BenchDisplay(2, "Below", x: 200, y: 1080, 1512, 982)],
        [.wide, BenchDisplay(2, "Left", x: -1512, y: 0, 1512, 982), BenchDisplay(3, "Right", x: 1920, y: 100, 1080, 1920)],
        FramePlanTest.displayBehindTheCorner,
    ]
    private static let names = (1 ... 5).map(String.init)
    private var windows: [PlanWindow] = []
    private var used: ArraySlice<PlanWindow> = []

    func arrange(seed: UInt64, _ bench: PassBench) -> FramePlan.Places {
        var random = BenchRandom(seed: seed)
        func chance(_ percent: Int) -> Bool { random.number(0 ... 99) < percent }
        clear()
        // New displays every few trees, as in life: most trees meet the ones that are there
        if seed % 8 == 1 {
            bench.setDisplays(random.pick(Self.displays))
            FramePlan.prepareDisplays()
        }
        config.gaps = random.pick([.zero, Gaps(inner: .init(vertical: 10, horizontal: 14), outer: .init(left: 8, bottom: 6, top: 12, right: 20))])
        workspaceMenuSetWindowModes(default: .automatic, workspaces: Dictionary(uniqueKeysWithValues: Self.names.filter { _ in chance(12) }.map { ($0, .native) }))

        for name in Self.names { check(random.pick(bench.displays).bindWorkspace(Workspace.get(byName: name))) }
        for display in bench.displays {
            let own = display.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().children.filterIsInstance(of: Workspace.self)
            if !own.isEmpty, chance(90) { check(display.setVisibleWorkspace(random.pick(own))) }
            // Else it keeps what it showed, which may be on another display now
        }
        var next = 0
        func window(in parent: NonLeafTreeNodeObject) {
            guard next < 24 else { return }
            if next == windows.count { windows.append(PlanWindow(UInt64(next + 1000))) }
            let window = windows[next]
            next += 1
            window.bind(to: parent, adaptiveWeight: CGFloat(random.number(1 ... 900)), index: INDEX_BIND_LAST)
            window.lifeStatus = chance(85) ? .alive : random.pick([.dead, .invisible])
            window.isFullscreen = chance(8)
            window.noOuterGapsInFullscreen = chance(50)
            window.lastFloatingSize = chance(70) ? CGSize(width: random.number(200 ... 2500), height: random.number(100 ... 1500)) : nil
        }
        func fill(_ container: TilingContainer, _ depth: Int) {
            for _ in 0 ..< random.number(depth == 0 ? 0 ... 4 : 1 ... 3) {
                if depth < 3, chance(30) {
                    fill(TilingContainer(parent: container, adaptiveWeight: CGFloat(random.number(1 ... 900)), random.pick([.h, .v]),
                                         random.pick([.tiles, .tiles, .accordion]), index: INDEX_BIND_LAST), depth + 1)
                } else {
                    window(in: container)
                }
            }
            if depth == 0 { return }
            let alive = container.inhabitedChildren.count
            container.lifeStatus = alive == 0 ? .deadOrInvisible : alive == 1 ? .mustBeFlattened : .alive
        }
        for workspace in Self.names.map({ Workspace.get(byName: $0) }) where chance(85) {
            fill(TilingContainer(parent: workspace, adaptiveWeight: 1, random.pick([.h, .v]), random.pick([.tiles, .accordion]), index: INDEX_BIND_LAST), 0)
            for _ in 0 ..< random.number(0 ... 2) { window(in: workspace.floatingWindowsContainer) }
            if chance(15) { window(in: workspace.macOsNativeFullscreenWindowsContainer) }
            if chance(15) { window(in: workspace.macOsNativeHiddenAppsWindowsContainer) }
        }
        if chance(20) { window(in: macosMinimizedWindowsContainer) }
        if chance(20) { window(in: macosPopupWindowsContainer) }
        used = windows[..<next]
        for _ in 0 ..< 3 where !used.isEmpty { random.pick(Array(used)).markAsMostRecentChild() }
        currentlyManipulatedWithMouseWindowId = chance(15) ? used.randomElement(using: &random)?.windowId : nil

        var places = FramePlan.Places()
        for window in used {
            if chance(85) {
                places.frames[window.windowId] = Rect(topLeftX: CGFloat(random.number(-2000 ... 3500)), topLeftY: CGFloat(random.number(-400 ... 2000)),
                                                      width: CGFloat(random.number(100 ... 2500)), height: CGFloat(random.number(100 ... 1500)))
            }
            guard chance(40) else { continue }
            var topLeft: Point?
            if chance(70), let area = window.nodeMonitorInfo?.visibleRect { // In its corner, as after an earlier plan
                let corner = Point(x: area.maxX - 1, y: area.maxY - 1)
                topLeft = corner
                places.frames[window.windowId] = Rect(topLeftX: corner.x - CGFloat(random.number(0 ... 120)), topLeftY: corner.y, width: 700, height: 500)
            }
            places.parked[window.windowId] = .init(home: Point(x: CGFloat(random.number(-10 ... 110)) / 100, y: CGFloat(random.number(0 ... 100)) / 100), topLeft: topLeft)
        }
        if bench.displays.count > 1, chance(5) { bench.setDisplays(.one) } // Gone, and the tree has not heard of it
        return places
    }

    /// Today's whole pass and the plan, on the same tree with the same windows. The windows stay hidden from one tree
    /// to the next, so many come back or wait in a corner that is no longer the right one.
    func differencesFromTodaysPass(paused: Bool) async throws -> [String] {
        TrayMenuModel.shared.isEnabled = !paused
        defer { TrayMenuModel.shared.isEnabled = true }
        FramePlan.prepareDisplays()
        if !paused {
            try await enforceWorkspaceWindowModes()
            conformWorkspaceLayouts()
        }
        // Today a free window under the mouse is still placed. The plan leaves it alone on purpose
        if used.contains(where: { $0.windowId == currentlyManipulatedWithMouseWindowId && $0.isFloating }) { currentlyManipulatedWithMouseWindowId = nil }
        for window in used {
            window.asked = GoldenFrame()
            // For half a second today's code doubts a frame in the corner a window has just left. Here frames are taken at once
            window.clearCornerRestore()
        }
        var places = FramePlan.Places()
        for window in used {
            places.frames[window.windowId] = window.frame
            places.parked[window.windowId] = window.parked
        }
        let plan = FramePlan.make(places)
        var wanted: [ObjectIdentifier: GoldenFrame] = [:]
        for shown in plan.displays.flatMap(\.windows) {
            wanted[ObjectIdentifier(shown.window)] = GoldenFrame(topLeft: shown.wanted.topLeftCorner, size: shown.writesSize ? shown.wanted.size : nil)
        }
        for hidden in plan.hidden { wanted[ObjectIdentifier(hidden.window)] = GoldenFrame(topLeft: hidden.topLeft) }
        let state = layoutState(storing: plan)

        try await layoutWorkspaces()

        func far(_ a: CGFloat?, _ b: CGFloat?) -> Bool { if let a, let b { abs(a - b) > 0.01 } else { (a == nil) != (b == nil) } }
        var found = used.compactMap { window -> String? in
            let old = window.asked, new = wanted[ObjectIdentifier(window)] ?? GoldenFrame()
            // A size below zero is asked for as it is today, and as zero by the plan
            let isSame = !far(old.topLeft?.x, new.topLeft?.x) && !far(old.topLeft?.y, new.topLeft?.y)
                && !far(old.size.map { max($0.width, 0) }, new.size?.width) && !far(old.size.map { max($0.height, 0) }, new.size?.height)
            return isSame ? nil : "\(window): today \(GoldenFrames.text(old)), planned \(GoldenFrames.text(new))"
        }
        for hidden in plan.hidden {
            let old = hidden.window.hiddenProportionalPosition
            if let home = hidden.home, far(home.x, old?.x) || far(home.y, old?.y) { found.append("\(hidden.window): home \(home), today \(String(describing: old))") }
        }
        found += zip(state, layoutState()).filter { $0 != $1 }.map { "planned \($0), today \($1)" }
        return found
    }

    /// Whole trees go at once: unbinding a window looks up the names in its call stack.
    func clear() {
        currentlyManipulatedWithMouseWindowId = nil
        for node in Workspace.all.flatMap(\.children) + macosMinimizedWindowsContainer.children + macosPopupWindowsContainer.children { node.unbindFromParent() }
    }
}
