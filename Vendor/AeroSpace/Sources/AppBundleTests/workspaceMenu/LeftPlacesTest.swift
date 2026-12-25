@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// A window that comes back from native fullscreen, from the Dock or with its hidden app goes back to its own place.
@MainActor
@Suite(.serializedGlobally)
struct LeftPlacesTest {
    nonisolated static let ways: [BenchWindow.Away] = [.nativeFullscreen, .minimized, .hiddenApp]

    private func frames(_ bench: PassBench) -> [String: Rect] {
        Dictionary(uniqueKeysWithValues: bench.windows.filter { !$0.isClosed && $0.nodeWorkspace?.isVisible == true }.map { ($0.label, $0.frame) })
    }

    /// The engine leaves a size alone that is off by a point.
    private func expectSame(_ now: [String: Rect], _ before: [String: Rect], _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(now.keys == before.keys, comment, sourceLocation: sourceLocation)
        for (label, frame) in now {
            guard let old = before[label] else { continue }
            let distance = max(abs(frame.minX - old.minX), abs(frame.minY - old.minY), abs(frame.width - old.width), abs(frame.height - old.height))
            #expect(distance <= 1, "\(comment?.description ?? "") \(label): \(frame) instead of \(old)", sourceLocation: sourceLocation)
        }
    }

    /// The labels from left to right and top to bottom.
    private func order(_ name: String) -> [String] {
        Workspace.get(byName: name).rootTilingContainer.allLeafWindowsRecursive.compactMap { ($0 as? BenchWindow)?.label }
    }

    private func tiles(_ layout: WorkspaceMenuTilingLayout) { workspaceMenuSetTilingLayouts(default: layout, workspaces: [:]) }

    private func three() async throws -> PassBench {
        let bench = try await PassBench()
        for label in ["a", "b", "c"] { bench.window(label, on: "1") }
        try await bench.show("1")
        return bench
    }

    /// As the keys do it: the next window has the focus then.
    private func leave(_ bench: PassBench, _ window: BenchWindow, _ way: BenchWindow.Away) async throws {
        switch way {
            case .nativeFullscreen: return try await bench.away(window, way)
            case .minimized: bench.minimize(window)
            case .hiddenApp: bench.hide(window.benchApp)
        }
        try await bench.onePass()
    }

    /// From the Dock or with its app it comes to the front.
    private func comeBack(_ bench: PassBench, _ window: BenchWindow) async throws {
        window.nativeState = .normal
        bench.mac.bringToFrontForTests(window)
        try await bench.onePass()
    }

    // MARK: Nothing else changes

    /// The other tabs are no windows of their own when it comes back, not even for a moment.
    @Test(arguments: [WorkspaceMenuTilingLayout.free, .shaped(.main)]) func aWindowWithTabs(_ layout: WorkspaceMenuTilingLayout) async throws {
        let bench = try await three()
        tiles(layout); try await bench.onePass()
        for (new, old) in [("b2", "b"), ("b3", "b2")] { bench.selectTab(new, insteadOf: bench[old]); try await bench.onePass() }
        bench.command("resize width +150"); try await bench.settle()
        let before = frames(bench)
        for _ in 1 ... 2 {
            try await leave(bench, bench["b3"], .hiddenApp)
            #expect(bench["a"].frame.width + bench["c"].frame.width == 1920)
            try await bench.onePass()
            try await comeBack(bench, bench["b3"])
            expectSame(frames(bench), before)
            #expect(["b", "b2"].allSatisfy { NativeTabs.shared.isBackgroundTab(bench[$0].windowId) })
        }
        try await bench.finish()
    }

    /// As seen on the Mac: the one on the left was on the right afterwards.
    @Test(arguments: ways) func leftStaysLeft(_ way: BenchWindow.Away) async throws {
        let bench = try await PassBench()
        bench.window("plain", on: "1"); bench.window("slider", on: "1")
        try await bench.show("1")
        bench.command("resize width +200"); try await bench.settle()
        let before = frames(bench)
        for label in ["plain", "slider", "plain"] {
            try await leave(bench, bench[label], way)
            let other = bench[label == "plain" ? "slider" : "plain"]
            #expect(other.frame.width == 1920 && !(bench[label].parent is TilingContainer))
            try await comeBack(bench, bench[label])
            expectSame(frames(bench), before)
        }
        try await bench.finish()
    }

    @Test(arguments: RestartTest.layouts, ways) func everyWindowOfEveryLayout(_ layout: WorkspaceMenuTilingLayout, _ way: BenchWindow.Away) async throws {
        for displays in [[BenchDisplay].one, .portrait] {
            let bench = try await PassBench(displays)
            tiles(layout)
            for i in 1 ... 5 { bench.window("w\(i)", on: "1") }
            try await bench.show("1")
            if layout == .free {
                bench.command("join-with left"); try await bench.settle()
                bench.command("focus left"); try await bench.settle()
            }
            for command in ["resize width +90", "resize height -60"] { bench.command(command); try await bench.settle() }
            let before = frames(bench), focused = globalFocus.windowOrNil as! BenchWindow
            /// A scrolling workspace shows the column with the focus.
            func focusAsBefore() async throws {
                bench.command("focus --window-id \(focused.windowId.rawId)"); try await bench.settle()
            }
            for i in 1 ... 5 {
                try await leave(bench, bench["w\(i)"], way)
                try await comeBack(bench, bench["w\(i)"])
                try await focusAsBefore()
                expectSame(frames(bench), before, "w\(i)")
            }
            // Two at once, back in either order
            for (first, second) in [(1, 4), (4, 1), (2, 3), (5, 4)] {
                for i in [first, second] { try await leave(bench, bench["w\(i)"], way) }
                for i in [first, second] { try await comeBack(bench, bench["w\(i)"]) }
                try await focusAsBefore()
                expectSame(frames(bench), before, "w\(first) and w\(second)")
            }
            try await bench.finish()
        }
    }

    /// Cmd-H on an app with three windows, one of them maximized.
    @Test(arguments: [WorkspaceMenuTilingLayout.free, .shaped(.main)]) func anAppWithThreeWindows(_ layout: WorkspaceMenuTilingLayout) async throws {
        let bench = try await PassBench()
        tiles(layout)
        for (label, app) in [("a1", "a"), ("b", "b"), ("a2", "a"), ("a3", "a"), ("c", "c")] { bench.window(label, on: "1", app: app) }
        bench.window("a4", on: "2", app: "a")
        for name in ["2", "1"] { try await bench.show(name) }
        bench.click(bench["a2"]); try await bench.onePass()
        bench.command("resize width +150"); try await bench.settle()
        for isMaximized in [false, true] {
            #expect(globalFocus.windowOrNil == bench["a2"])
            if isMaximized { bench.command("fullscreen"); try await bench.settle() }
            let before = frames(bench)
            #expect((before["a2"]?.width == 1920) == isMaximized)
            try await leave(bench, bench["a2"], .hiddenApp)
            #expect(Set(order("1")) == ["b", "c"])
            try await comeBack(bench, bench["a2"])
            expectSame(frames(bench), before, isMaximized ? "maximized" : nil)
            #expect(bench["a4"].nodeWorkspace?.name == "2")
        }
        try await bench.finish()
    }

    /// Another window has the focus as soon as it is gone. The rest of its workspace must not see that first.
    @Test(arguments: [WorkspaceMenuTilingLayout.free, .shaped(.main)], [BenchWindow.Away.minimized, .hiddenApp])
    func aMaximizedWindowStaysMaximized(_ layout: WorkspaceMenuTilingLayout, _ way: BenchWindow.Away) async throws {
        let bench = try await three()
        tiles(layout); try await bench.onePass()
        bench.click(bench["b"]); try await bench.onePass()
        bench.command("fullscreen"); try await bench.settle()
        let before = frames(bench)
        #expect(before["b"]?.width == 1920)
        try await leave(bench, bench["b"], way)
        #expect(globalFocus.windowOrNil != bench["b"] && bench["a"].frame.width + bench["c"].frame.width == 1920)
        try await comeBack(bench, bench["b"])
        expectSame(frames(bench), before)
        try await bench.finish()
    }

    /// Where it was stands another window of its app now, as large as it. It is no tab of that.
    @Test(arguments: [WorkspaceMenuTilingLayout.free, .shaped(.main)]) func onTopOfAnotherWindowOfItsApp(_ layout: WorkspaceMenuTilingLayout) async throws {
        let bench = try await PassBench()
        tiles(layout)
        for label in ["a", "b"] { bench.window(label, on: "1", app: "same") }
        try await bench.show("1")
        bench.command("resize width +90"); try await bench.settle()
        let before = frames(bench)
        for label in ["a", "b"] { try await bench.away(bench[label], .minimized) }
        for label in ["a", "b"] { try await bench.away(bench[label], nil) }
        expectSame(frames(bench), before)
        // One takes over from the other as a tab while both are away
        for label in ["a", "b"] { try await bench.away(bench[label], .nativeFullscreen) }
        LeftPlaces.replace(bench["a"].windowId, by: bench["b"].windowId)
        for label in ["a", "b"] { try await bench.away(bench[label], nil) }
        #expect(order("1") == ["b", "a"])
        try await bench.finish()
    }

    @Test(arguments: ways) func aFloatingWindowStaysFloating(_ way: BenchWindow.Away) async throws {
        let bench = try await three()
        tiles(.shaped(.columns)); try await bench.onePass()
        bench.click(bench["b"]); try await bench.onePass()
        bench.command("layout floating"); try await bench.settle()
        bench["b"].movesItself(to: Point(x: 333, y: 222)); try await bench.onePass()
        let before = frames(bench)
        try await bench.away(bench["b"], way)
        try await bench.away(bench["b"], nil)
        #expect(bench["b"].isFloating)
        expectSame(frames(bench), before)
        // Tiled again it is the second one, as before it floated
        bench.command("layout tiling --window-id \(bench["b"].windowId.rawId)"); try await bench.settle()
        #expect(order("1") == ["a", "b", "c"])
        // Over a restart too, also when its app is hidden besides
        for label in ["a", "c"] {
            bench.click(bench[label]); try await bench.onePass()
            bench.command("layout floating"); try await bench.settle()
        }
        for label in ["a", "c"] { try await bench.away(bench[label], way) }
        for label in ["a", "c"] { bench.hide(bench[label].benchApp); try await bench.onePass() }
        for crash in [false, true] { try await bench.restart(crash: crash, { tiles(.shaped(.columns)) }) }
        for label in ["a", "c"] {
            bench.hide(bench[label].benchApp, false)
            try await bench.away(bench[label], nil)
        }
        #expect(bench["a"].isFloating && bench["c"].isFloating && order("1") == ["b"])
        try await bench.finish()
    }

    // MARK: The others have changed

    /// One closed, one opened. What was on the right is on the right.
    @Test(arguments: [WorkspaceMenuTilingLayout.free, .shaped(.columns)], ways)
    func theOthersAreNotTheSame(_ layout: WorkspaceMenuTilingLayout, _ way: BenchWindow.Away) async throws {
        let bench = try await PassBench()
        tiles(layout)
        for label in ["a", "b", "c"] { bench.window(label, on: "1") }
        try await bench.show("1")
        try await bench.away(bench["b"], way)
        bench.close(bench["a"]); try await bench.onePass()
        bench.click(bench["c"]); try await bench.onePass()
        bench.open("d"); try await bench.onePass()
        #expect(order("1") == ["c", "d"])
        try await bench.away(bench["b"], nil)
        #expect(order("1") == ["b", "c", "d"])
        // Everybody else is gone, and there is somebody new
        try await bench.away(bench["d"], way)
        bench.close(bench["b"]); bench.close(bench["c"]); try await bench.onePass()
        bench.open("e"); try await bench.onePass()
        try await bench.away(bench["d"], nil)
        #expect(order("1") == ["e", "d"])
        try await bench.finish()
    }

    @Test(arguments: ways) func theUserHasRearrangedThem(_ way: BenchWindow.Away) async throws {
        // a | b over c
        let bench = try await three()
        bench.command("join-with left"); try await bench.settle()
        #expect(bench["b"].frame.minX == bench["c"].frame.minX && bench["a"].frame.maxX <= bench["b"].frame.minX)
        try await bench.away(bench["b"], way)
        bench.click(bench["c"]); try await bench.onePass()
        bench.command("move left"); try await bench.settle()
        #expect(order("1") == ["c", "a"])
        try await bench.away(bench["b"], nil)
        // Again over c, wherever that is
        #expect(bench["b"].frame.minX == bench["c"].frame.minX && bench["b"].frame.maxY <= bench["c"].frame.minY && bench["c"].frame.maxX <= bench["a"].frame.minX)
        try await bench.finish()
    }

    @Test(arguments: ways) func anotherLayoutMeanwhile(_ way: BenchWindow.Away) async throws {
        let bench = try await three()
        for (before, after) in [(LayoutRecipe.main, LayoutRecipe.columns), (.columns, .main)] {
            tiles(.shaped(before)); try await bench.onePass()
            try await bench.away(bench["a"], way)
            tiles(.shaped(after)); try await bench.onePass()
            try await bench.away(bench["a"], nil)
            #expect(order("1") == ["a", "b", "c"])
            #expect(abs(bench["a"].frame.width - 1920 * (after == .main ? 0.6 : 1 / 3.0)) <= 1)
        }
        // From a kept layout to a free tree and back
        try await bench.away(bench["b"], way)
        tiles(.free); try await bench.onePass()
        try await bench.away(bench["b"], nil)
        #expect(order("1") == ["a", "b", "c"])
        try await bench.away(bench["a"], way)
        tiles(.shaped(.main)); try await bench.onePass()
        try await bench.away(bench["a"], nil)
        #expect(order("1") == ["a", "b", "c"] && abs(bench["a"].frame.width - 1920 * 0.6) <= 1)
        try await bench.finish()
    }

    /// From a wide display to a tall one. The columns are rows there, and the shares stay.
    @Test(arguments: ways) func itsWorkspaceHasMoved(_ way: BenchWindow.Away) async throws {
        let bench = try await PassBench(.wideAndTall)
        for label in ["a", "b", "c"] { bench.window(label, on: "1") }
        try await bench.show("1")
        bench.click(bench["a"]); try await bench.onePass()
        bench.command("resize width +300"); try await bench.settle()
        let share = bench["a"].frame.width / globalFocus.workspace.workspaceMonitorInfo.width
        try await bench.away(bench["a"], way)
        bench.command("move-workspace-to-monitor --workspace 1 next"); try await bench.settle()
        #expect(bench["b"].frame.minX == bench["c"].frame.minX)
        try await bench.away(bench["a"], nil)
        #expect(order("1") == ["a", "b", "c"] && bench["a"].frame.minX == bench["b"].frame.minX)
        let monitor = Workspace.get(byName: "1").workspaceMonitorInfo.visibleRect
        #expect(abs(bench["a"].frame.height / monitor.height - share) < 0.01)
        try await bench.finish()
    }

    /// From the Dock a window comes to the workspace in front, like everywhere on the Mac. A hidden app's stays where it was.
    @Test func whileTheUserIsElsewhere() async throws {
        let bench = try await three()
        bench.window("d", on: "2"); try await bench.onePass()
        try await bench.away(bench["b"], .minimized)
        try await bench.away(bench["a"], .hiddenApp)
        try await bench.show("2")
        try await bench.away(bench["a"], nil)
        try await bench.away(bench["b"], nil)
        #expect(bench["b"].nodeWorkspace?.name == "2" && order("1") == ["a", "c"])
        // Its old place is no longer its own
        bench.command("move-node-to-workspace --window-id \(bench["b"].windowId.rawId) 1"); try await bench.settle()
        #expect(bench["b"].nodeWorkspace?.name == "1")
        let now = order("1")
        try await bench.show("1")
        try await bench.away(bench["b"], .minimized)
        try await bench.away(bench["b"], nil)
        #expect(order("1") == now)
        try await bench.finish()
    }

    // MARK: A restart in between

    @Test(arguments: RestartTest.layouts, ways) func aRestartInBetween(_ layout: WorkspaceMenuTilingLayout, _ way: BenchWindow.Away) async throws {
        for crash in [false, true] {
            let bench = try await PassBench()
            tiles(layout)
            for i in 1 ... 4 { bench.window("w\(i)", on: "1") }
            try await bench.show("1")
            bench.command("resize width +90"); try await bench.settle()
            let before = frames(bench)
            for label in ["w1", "w3"] { try await bench.away(bench[label], way) }
            let without = frames(bench).filter { ["w2", "w4"].contains($0.key) }
            for _ in 0 ..< 2 { try await bench.restart(crash: crash, { tiles(layout) }) }
            expectSame(frames(bench).filter { ["w2", "w4"].contains($0.key) }, without, "Those that stayed")
            try await bench.away(bench["w3"], nil)
            try await bench.restart(crash: crash, { tiles(layout) })
            try await bench.away(bench["w1"], nil)
            expectSame(frames(bench), before)
            // It came back while nobody looked
            for label in ["w1", "w2"] { try await bench.away(bench[label], way) }
            try await bench.restart(crash: crash, meanwhile: { bench in
                bench["w1"].nativeState = .normal
                bench.hide(bench["w1"].benchApp, false)
            }, { tiles(layout) })
            try await bench.away(bench["w2"], nil)
            expectSame(frames(bench), before, "w1 came back meanwhile")
            try await bench.finish()
        }
    }

    // MARK: Many

    nonisolated private static let seeds: Range<Int> = {
        if let seed = RandomSequencesTest.setting("WM_BENCH_SEED") { return seed ..< seed + 1 }
        let first = RandomSequencesTest.setting("WM_BENCH_FIRST") ?? 0
        return first ..< first + (RandomSequencesTest.setting("WM_BENCH_SEQUENCES") ?? 40)
    }()

    /// Whatever the user has made, and in whatever order windows leave and come back, with restarts in between.
    @Test(arguments: seeds) func whateverOrder(_ seed: Int) async throws {
        var random = BenchRandom(seed: UInt64(seed))
        let bench = try await PassBench(random.pick([.one, .portrait]))
        let layout = random.pick(RestartTest.layouts)
        let isTraced = RandomSequencesTest.setting("WM_BENCH_SEED") != nil
        func trace(_ what: String) {
            guard isTraced else { return }
            func text(_ node: TreeNode) -> String {
                if let window = node as? BenchWindow { return window.label + (window.isFullscreen ? "!" : "") }
                guard let container = node as? TilingContainer else { return "?" }
                return "\(container.orientation == .h ? "h" : "v")\(container.layout == .accordion ? "a" : "")[" + container.children.map { "\(text($0)) \(Int($0.getWeight(container.orientation)))" }.joined(separator: " ") + "]"
            }
            let others = bench.windows.filter { !($0.parent is TilingContainer) }.map { ", \($0.label) \($0.isFloating ? "floats" : $0.floatsWhenShown ? "will float" : "away")" }.joined()
            print("\(what): \(text(Workspace.get(byName: "1").rootTilingContainer)) focus \((globalFocus.windowOrNil as? BenchWindow)?.label ?? "-")\(others)")
        }
        tiles(layout)
        for i in 0 ..< random.number(2 ... 7) { bench.window("w\(i)", on: "1", app: "app\(random.number(0 ... 4))") }
        try await bench.show("1")
        for round in 0 ..< 3 {
            for _ in 0 ..< random.number(0 ... 6) {
                let direction = random.pick(["left", "right", "up", "down"])
                bench.command(random.pick(["focus \(direction)", "swap \(direction)", "move \(direction)", "join-with \(direction)", "resize width +70", "resize height -40",
                                           "layout tiles accordion", "layout floating tiling"]))
                try await bench.settle()
            }
            try await bench.onePass()
            trace("Round \(round) \(layout)")
            guard workspaceMenuArrangement().workspaces.allSatisfy({ $0.tree?.leavesRoom ?? true }) else { continue } // A restart puts that right
            // In an accordion and for a maximized window it counts which one was used last, and that is one that has come back
            func tree() -> LayoutShape? { workspaceMenuArrangement().workspaces.first { $0.name == "1" }?.tree }
            let before = tree()
            var away: [BenchWindow] = []
            for _ in 0 ..< random.number(1 ... 8) {
                switch random.number(0 ... 4) {
                    case 0 ... 1:
                        guard let window = bench.windows.filter({ $0.nativeState == .normal && !$0.benchApp.isHidden }).randomElement(using: &random) else { continue }
                        window.nativeState = random.pick([.nativeFullscreen, .nativeMinimized])
                        trace("\(window.label) goes \(window.nativeState)")
                    case 2:
                        let app = bench.apps.randomElement(using: &random)!
                        bench.hide(app, !app.isHidden)
                        trace("hidden \(app.isHidden): \(bench.windows.filter { $0.benchApp === app }.map(\.label))")
                    case 3:
                        let window = bench.windows.randomElement(using: &random)!
                        trace("\(window.label) comes back")
                        window.nativeState = .normal
                    default:
                        away = bench.windows.filter { $0.nativeState != .normal || $0.benchApp.isHidden }
                        let current = tilingLayout(of: "1") // Commands have changed it. The host saves that by itself
                        try await bench.restart(crash: random.number(0 ... 1) == 0, { workspaceMenuSetTilingLayouts(default: layout, workspaces: ["1": current]) })
                        #expect(bench.windows.filter { $0.nativeState != .normal || $0.benchApp.isHidden }.count == away.count)
                }
                try await bench.onePass()
                trace("  so")
            }
            for window in bench.windows.shuffled(using: &random) {
                trace("\(window.label) comes back")
                window.nativeState = .normal
                bench.hide(window.benchApp, false)
                try await bench.onePass()
            }
            trace("All are back")
            let now = tree()
            #expect(before.map { now?.isAbout($0) == true } ?? (now == nil), "round \(round): \(now as Any) instead of \(before as Any)")
        }
        try await bench.finish()
    }
}
