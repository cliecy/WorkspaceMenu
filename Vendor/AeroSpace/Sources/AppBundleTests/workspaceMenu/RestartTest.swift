@testable import AppBundle
import AppKit
import Common
import Testing

/// After a restart everything is as it was (issues #113 and #89). The windows, the displays and the apps are the bench's.
@MainActor
@Suite(.serializedGlobally)
struct RestartTest {
    // MARK: What stays

    /// What a user sees, and what they would see on the first visit to each workspace.
    private struct Picture: Equatable {
        var shown: [String]
        var workspace: String
        var focus: String?
        /// Where windows are. Of those in a corner only the size: that is what must not change in view.
        var frames: [String: CGRect]
        var places: [String: String]

        /// Without `hidden`, only those on screen have a frame. A window that was moved to a hidden workspace keeps its
        /// old size until the first visit; after a restart it has the new one at once.
        @MainActor init(_ bench: PassBench, hidden: Bool = true) {
            func round(_ frame: CGRect) -> CGRect { // To a hundredth of a point
                func round(_ number: CGFloat) -> CGFloat { (number * 100).rounded() / 100 }
                return CGRect(x: round(frame.minX), y: round(frame.minY), width: round(frame.width), height: round(frame.height))
            }
            shown = globalSortedMonitorInfos.map(\.visibleWorkspace.name)
            workspace = globalFocus.workspace.name
            focus = (globalFocus.windowOrNil as? BenchWindow)?.label
            let windows = bench.windows.filter { !$0.isClosed && !$0.isBackgroundTab }
            frames = Dictionary(uniqueKeysWithValues: windows.filter { hidden || !$0.isInCorner }.map {
                ($0.label, round($0.isInCorner ? CGRect(origin: .zero, size: $0.frame.size) : $0.frame.cgRect))
            })
            places = Dictionary(uniqueKeysWithValues: windows.compactMap { window in window.nodeWorkspace.map { (window.label, $0.name) } })
        }

        /// The engine leaves a size alone that is off by a point, so a point is no difference.
        static func == (a: Picture, b: Picture) -> Bool {
            a.shown == b.shown && a.workspace == b.workspace && a.focus == b.focus && a.places == b.places && a.frames.count == b.frames.count
                && a.frames.allSatisfy { label, old in b.frames[label].map { new in
                    abs(new.minX - old.minX) <= 1 && abs(new.minY - old.minY) <= 1 && abs(new.width - old.width) <= 1 && abs(new.height - old.height) <= 1
                } ?? false }
        }
    }

    /// Visits every workspace and returns where its windows are then. Nothing may be resized on the way.
    private func visit(_ bench: PassBench, sourceLocation: SourceLocation = #_sourceLocation) async throws -> [String: CGRect] {
        let before = Picture(bench)
        var frames: [String: CGRect] = [:]
        for name in Workspace.all.map(\.name).sorted() {
            try await bench.show(name)
            let now = Picture(bench)
            for (label, place) in now.places where place == name {
                frames[label] = now.frames[label]
                guard let size = now.frames[label]?.size, let parked = before.frames[label]?.size else { continue }
                // A floating window that is larger than its display gets smaller whenever it comes out, with or without a restart
                if let display = bench[label].nodeMonitorInfo?.rect.cgRect.size, parked.width > display.width || parked.height > display.height { continue }
                // Apps round sizes, so less than a point is left alone, also by the engine
                #expect(abs(size.width - parked.width) < 1 && abs(size.height - parked.height) < 1, "\(label) is resized in view", sourceLocation: sourceLocation)
            }
        }
        return frames
    }

    /// Sizes may differ by what rounding in the file makes.
    private func expectSame(_ now: SavedArrangement, _ before: SavedArrangement, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        func trees(_ arrangement: SavedArrangement) -> [String: LayoutShape] {
            Dictionary(uniqueKeysWithValues: arrangement.workspaces.flatMap { workspace in
                [(workspace.name, workspace.tree), ("\(workspace.name) with all", workspace.whole)].compactMap { name, tree in tree.map { (name, $0) } }
            })
        }
        func rest(_ arrangement: SavedArrangement) -> SavedArrangement {
            var rest = arrangement.lasting
            for index in rest.workspaces.indices { (rest.workspaces[index].tree, rest.workspaces[index].whole) = (nil, nil) }
            rest.workspaces.sort { $0.name < $1.name }
            rest.windows.sort { $0.id < $1.id }
            return rest
        }
        #expect(rest(now) == rest(before), comment, sourceLocation: sourceLocation)
        let (now, before) = (trees(now), trees(before))
        #expect(now.keys == before.keys, "\(comment?.description ?? "") \(now) instead of \(before)", sourceLocation: sourceLocation)
        for (name, tree) in now {
            guard let old = before[name] else { continue }
            #expect(tree.isAbout(old), "\(comment?.description ?? "") workspace \(name): \(tree) instead of \(old)", sourceLocation: sourceLocation)
        }
    }

    /// Everything is as it was: what is on screen, and every workspace when it is visited.
    private func expectSame(_ bench: PassBench, after restart: () async throws -> Void, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let before = Picture(bench)
        let frames = try await visit(bench)
        for name in before.shown where name != before.workspace { try await bench.show(name) }
        try await bench.show(before.workspace)
        if let focus = before.focus {
            bench.command("focus --window-id \(bench[focus].windowId.rawId)")
            try await bench.settle()
        }
        #expect(Picture(bench) == before, "Looking changes nothing", sourceLocation: sourceLocation)
        let saved = bench.save()
        try await restart()
        let after = Picture(bench)
        #expect(after == before, sourceLocation: sourceLocation)
        expectSame(bench.save(), saved, sourceLocation: sourceLocation)
        #expect(try await visit(bench, sourceLocation: sourceLocation) == frames, sourceLocation: sourceLocation)
    }

    private func keep(_ layout: WorkspaceMenuTilingLayout) -> @MainActor () -> Void {
        { workspaceMenuSetTilingLayouts(default: layout, workspaces: [:]) }
    }

    private let sideBySide: @MainActor () -> Void = { workspaceMenuSetTilingLayouts(default: .shaped(.columns), workspaces: [:]) }

    // MARK: Faults of 2.x

    @Test func windowsKeepTheirOrder() async throws {
        let bench = try await PassBench()
        sideBySide()
        bench.window("a", on: "1"); bench.window("b", on: "2"); bench.window("c", on: "2")
        try await bench.show("2")
        bench.command("move left"); try await bench.settle()
        #expect(bench["c"].frame.minX < bench["b"].frame.minX)
        try await bench.show("1")
        try await bench.restart(finding: ["c", "a", "b"], sideBySide)
        try await bench.show("2")
        #expect(bench["c"].frame.minX < bench["b"].frame.minX)
        try await bench.finish()
    }

    @Test func windowsWaitInTheSizeTheyWillHave() async throws {
        let bench = try await PassBench()
        for (label, workspace) in [("a", "1"), ("b", "2"), ("c", "3"), ("d", "4"), ("e", "5")] { bench.window(label, on: workspace) }
        for workspace in ["2", "3", "4", "5", "1"] { try await bench.show(workspace) }
        let size = bench["b"].frame.size
        try await bench.restart(finding: ["a", "b", "c", "d", "e"])
        // Parked in the size it will have, so nothing is resized in view on the first visit
        #expect(bench["b"].isInCorner && bench["b"].frame.size == size)
        try await bench.finish()
    }

    @Test func noAccordionStaysWhereTheyWereGathered() async throws {
        let bench = try await PassBench()
        for (label, workspace) in [("a", "1"), ("b", "2"), ("c", "3"), ("d", "4"), ("e", "5")] { bench.window(label, on: workspace) }
        try await bench.onePass()
        try await bench.restart(finding: ["a", "b", "c", "d", "e"])
        #expect(Workspace.get(byName: "1").rootTilingContainer.layout == .tiles)
        try await bench.finish()
    }

    @Test func splitsAndSizesStay() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("b", on: "1"); bench.window("c", on: "1")
        try await bench.onePass()
        bench.command("join-with left"); try await bench.settle()
        bench.command("resize width +200"); try await bench.settle()
        #expect(Set(["a", "b", "c"].map { bench[$0].frame.minX }).count == 2)
        try await expectSame(bench) { try await bench.restart(finding: ["a", "b", "c"]) }
        try await bench.finish()
    }

    @Test func displaysShowTheirWorkspacesAndTheFocusStays() async throws {
        let bench = try await PassBench(.sideBySide)
        bench.window("a", on: "1"); bench.window("b", on: "3")
        bench.command("workspace 5"); try await bench.settle()
        bench.command("move-workspace-to-monitor --workspace 5 next"); try await bench.settle()
        bench.window("c", on: "5")
        try await bench.show("3")
        #expect(globalSortedMonitorInfos.map(\.visibleWorkspace.name) == ["3", "5"])
        try await expectSame(bench) { try await bench.restart(finding: ["a", "b", "c"]) }
        try await bench.finish()
    }

    // MARK: The desk of issue #113: about twelve windows on nine workspaces

    private static let desk = ["1": ["a", "b", "c"], "2": ["d", "e"], "3": ["f"], "4": ["g"], "5": ["h"], "6": ["i"], "7": ["j"], "8": ["k"], "9": ["l", "m"]]

    /// Rearranged by hand, with stacks in the rows of the scrolling layout.
    private func layOut(_ bench: PassBench, _ layout: WorkspaceMenuTilingLayout) async throws {
        for (name, labels) in Self.desk.sorted(by: { $0.key < $1.key }) { for label in labels { bench.window(label, on: name, app: label) } }
        try await bench.onePass()
        for (name, commands) in [("9", ["move left"]), ("2", ["move left", "resize width +110"]),
                                 ("1", ["move left", layout == .scrolling || layout == .free ? "join-with left" : "swap left", "resize width -130", "focus right"])] {
            try await bench.show(name)
            for command in commands { bench.command(command); try await bench.settle() }
        }
    }

    /// Order, sizes and splits stay, however often it is started again and in whatever order the apps answer. Every window waits in
    /// the size it will have, and nothing is left behind where they were gathered. `expectSame` looks at all of that.
    @Test(arguments: layouts, [true, false]) func issue113ThreeRestartsInARow(_ layout: WorkspaceMenuTilingLayout, crash: Bool) async throws {
        for (seed, displays) in [[BenchDisplay].one, .sideBySide, .portrait].enumerated() {
            for clips in displays.count > 1 ? [true, false] : [true] {
                var random = BenchRandom(seed: UInt64(113 + seed))
                let bench = try await PassBench(displays, gaps: Gaps(inner: .init(vertical: 8, horizontal: 6), outer: .zero))
                displaysClipWindows = { clips }
                let settings: @MainActor () -> Void = { self.keep(layout)(); displaysClipWindows = { clips } }
                settings()
                bench.refreshesFollow = true
                try await layOut(bench, layout)
                for turn in 0 ..< 3 {
                    var order = Self.desk.values.flatMap { $0 }.sorted()
                    for index in order.indices { order.swapAt(index, random.number(index ... order.count - 1)) }
                    try await expectSame(bench) { try await bench.restart(crash: crash != (turn == 1), finding: order, settings) }
                    #expect(Workspace.all.allSatisfy { $0.isEffectivelyEmpty || Self.desk[$0.name] != nil })
                }
                try await bench.finish()
            }
        }
    }

    /// The Mac is started again and the apps come back one after the other.
    @Test(arguments: layouts) func issue113AppsComeBackOneByOne(_ layout: WorkspaceMenuTilingLayout) async throws {
        for seed in 0 ..< 3 {
            var random = BenchRandom(seed: UInt64(seed))
            let bench = try await PassBench()
            keep(layout)()
            bench.refreshesFollow = true
            try await layOut(bench, layout)
            let before = Picture(bench), frames = try await visit(bench)
            try await bench.show("1")
            try await bench.reboot(keep(layout))
            var order = Self.desk.values.flatMap { $0 }.sorted()
            for index in order.indices { order.swapAt(index, random.number(index ... order.count - 1)) }
            for label in order { bench.open(label, app: label); try await bench.onePass(); try await bench.settle() }
            #expect(Picture(bench).places == before.places, "\(order)")
            let after = try await visit(bench)
            for (label, frame) in frames {
                let now = after[label] ?? .zero
                #expect(abs(now.minX - frame.minX) <= 1 && abs(now.minY - frame.minY) <= 1 && abs(now.width - frame.width) <= 1 && abs(now.height - frame.height) <= 1,
                        "\(label): \(now), not \(frame), after \(order)")
            }
            try await bench.finish()
        }
    }

    // MARK: Layouts

    nonisolated static let layouts: [WorkspaceMenuTilingLayout] = [
        .scrolling, .free, .shaped(.main), .shaped(.evenSplit), .shaped(.grid(stacked: nil)), .shaped(.centered(stacked: nil)),
        .shaped(.customColumns([2, 1, 1])),
        .shaped(.customSlots([CGRect(x: 0, y: 0, width: 0.3, height: 1), CGRect(x: 0.3, y: 0, width: 0.7, height: 0.4),
                              CGRect(x: 0.3, y: 0.4, width: 0.7, height: 0.6)])),
    ]

    @Test(arguments: layouts, [true, false])
    func everyLayoutIsAsItWas(_ layout: WorkspaceMenuTilingLayout, crash: Bool) async throws {
        for displays in [[BenchDisplay].one, .portrait] {
            let bench = try await PassBench(displays, gaps: Gaps(inner: .init(vertical: 8, horizontal: 6), outer: .zero))
            let settings = keep(layout)
            settings()
            for i in 1 ... 5 { bench.window("a\(i)", on: "1"); bench.window("b\(i)", on: "2") }
            for i in 1 ... 2 { bench.window("c\(i)", on: "3") }
            // Rearranged and resized by hand
            for (workspace, commands) in [("2", ["swap left", "resize width +90"]), ("3", ["swap left", "resize height +70", "resize width -150"]),
                                          ("1", ["move up", "resize width +60", "focus left", "swap down"])] {
                try await bench.show(workspace)
                for command in commands { bench.command(command); try await bench.settle() }
            }
            try await expectSame(bench) {
                try await bench.restart(crash: crash, finding: ["b3", "a4", "b1", "c2", "a1", "a5", "b5", "a2", "b4", "c1", "a3", "b2"], settings)
            }
            try await bench.finish()
        }
    }

    /// Everything of a strip: widths, stacks, heights, the focus of each column and where it is scrolled to.
    @Test(arguments: [true, false], [[BenchDisplay].one, .sideBySide])
    func aStripIsAsItWas(crash: Bool, _ displays: [BenchDisplay]) async throws {
        let bench = try await PassBench(displays)
        bench.refreshesFollow = true
        let settings = keep(.scrolling)
        settings()
        for i in 1 ... 6 { bench.window("a\(i)", on: "1"); bench.window("b\(i)", on: "2") }
        for (workspace, commands) in [("2", ["focus left", "join-with left", "resize height +70", "resize width +90", "focus left", "focus left"]),
                                      ("1", ["resize width -200", "focus left", "join-with left", "focus up", "focus left", "fullscreen", "focus right"])] {
            try await bench.show(workspace)
            for command in commands { bench.command(command); try await bench.settle() }
        }
        bench.command("layout floating --window-id \(bench["a2"].windowId.rawId)"); try await bench.settle()
        let old = strips.mapValues(\.strip).filter { ["1", "2"].contains($0.key) }
        #expect(old["1"]!.offset != 0 && old["2"]!.offset != 0 && old["1"]!.away == [bench["a2"].windowId.rawId])
        #expect(old.values.allSatisfy { strip in strip.columns.contains { $0.windows.count > 1 } && strip.columns.contains { $0.hasOwnWidth } })
        try await expectSame(bench) { try await bench.restart(crash: crash, finding: ["b3", "a4", "b1", "a1", "a6", "a5", "b5", "a2", "b6", "b4", "a3", "b2"], settings) }
        #expect(strips.mapValues(\.strip).filter { ["1", "2"].contains($0.key) } == old)
        try await bench.finish()
    }

    /// `b` gets no narrower than 1100 of 1920 points and hangs over to the next display, or `a` does at the other side.
    @Test(arguments: [true, false], [0, 1, 2]) func aColumnCutOffBesideAnotherDisplayStaysInItsRow(crash: Bool, _ steps: Int) async throws {
        let bench = try await PassBench(.sideBySide)
        bench.refreshesFollow = true
        let settings = keep(.scrolling)
        settings()
        for label in ["a", "b", "c"] { bench.window(label, on: "1").smallest = CGSize(width: label == "b" ? 1100 : 0, height: 0) }
        try await bench.show("1")
        for _ in 0 ..< steps { bench.command("focus left"); try await bench.settle() }
        #expect(bench.windows.contains { !$0.isInCorner && $0.frame.width - $0.frame.cgRect.intersection(bench.displays[0].rect.cgRect).width > 100 })
        let old = strips["1"]!.strip
        try await expectSame(bench) { try await bench.restart(crash: crash, finding: ["c", "a", "b"], settings) }
        #expect(strips["1"]!.strip.order == old.order && strips["1"]!.strip.offset == old.offset)
        #expect(bench.windows.allSatisfy { $0.nodeWorkspace?.name == "1" })
        try await bench.finish()
    }

    /// The apps come back one after the other, and the user has gone on meanwhile.
    @Test func columnsWaitForTheirWindows() async throws {
        let bench = try await PassBench()
        bench.refreshesFollow = true
        let settings = keep(.scrolling)
        settings()
        let labels = (1 ... 5).map { "w\($0)" }
        for label in labels { bench.window(label, on: "2", app: label) }
        try await bench.show("2")
        for command in ["resize width +200", "focus left", "join-with left", "focus left", "resize width -300"] { bench.command(command); try await bench.settle() }
        func columns() -> [String] {
            strips["2"]!.strip.columns.map { column in
                column.windows.map { id in bench.windows.last { $0.windowId.rawId == id }?.label ?? "?" }.joined(separator: "+") + " \((column.width * 1000).rounded())"
            }
        }
        let before = columns()
        try await bench.reboot(settings)
        bench.open("new", app: "new"); try await bench.onePass()
        for (index, label) in ["w4", "w1", "w5", "w3", "w2"].enumerated() {
            bench.open(label, app: label); try await bench.onePass(); try await bench.settle()
            #expect(bench[label].nodeWorkspace?.name == "2")
            if index == 1 { bench.command("move left"); bench.command("focus right"); try await bench.settle() }
            if index == 2 { #expect(bench.save().workspaces.first { $0.name == "2" }?.scroll?.columns.flatMap(\.windows).count == 6) }
        }
        #expect(columns().filter { !$0.hasPrefix("new") }.sorted() == before.sorted())
        try await bench.finish()
    }

    /// While the screen is locked macOS shows no windows, and they come back one by one.
    @Test func aStripIsBackAfterTheScreenWasLocked() async throws {
        let bench = try await PassBench()
        bench.refreshesFollow = true
        keep(.scrolling)()
        for i in 1 ... 5 { bench.window("w\(i)", on: "1") }
        try await bench.onePass()
        for command in ["resize width +200", "focus left", "join-with left", "focus left", "resize width -300"] { bench.command(command); try await bench.settle() }
        let before = strips["1"]!.strip
        try await bench.lock()
        for label in ["w4", "w2", "w5", "w1", "w3"] { try await bench.unlock([label]) }
        bench.command("focus --window-id \(before.focusedWindow!)"); try await bench.settle()
        #expect(strips["1"]!.strip.columns.map(\.windows) == before.columns.map(\.windows))
        #expect(strips["1"]!.strip.columns.map(\.width) == before.columns.map(\.width))
        try await bench.finish()
    }

    @Test func eachWorkspaceHasItsOwn() async throws {
        let bench = try await PassBench()
        let settings: @MainActor () -> Void = {
            workspaceMenuSetWindowModes(default: .automatic, workspaces: ["3": .native, "4": .onDemand], tiling: ["5": "v_accordion"])
            workspaceMenuSetTilingLayouts(default: .free, workspaces: ["2": .shaped(.main), "6": .shaped(.maximize)])
        }
        settings()
        for workspace in 1 ... 6 { for i in 1 ... 3 { bench.window("w\(workspace)\(i)", on: "\(workspace)", app: "app\(i)") } }
        for workspace in [6, 5, 4, 3, 2, 1] { try await bench.show("\(workspace)") }
        bench.command("layout h_accordion"); try await bench.settle()
        bench.command("focus left"); try await bench.settle()
        for crash in [false, true] { try await expectSame(bench) { try await bench.restart(crash: crash, settings) } }
        try await bench.finish()
    }

    @Test func containersInContainersStay() async throws {
        let bench = try await PassBench()
        for i in 1 ... 6 { bench.window("w\(i)", on: "1"); bench.window("v\(i)", on: "2") }
        for workspace in ["2", "1"] {
            try await bench.show(workspace)
            for command in ["join-with left", "focus left", "join-with left", "layout accordion", "focus up", "resize height +40", "move right"] {
                bench.command(command)
                try await bench.settle()
            }
        }
        try await expectSame(bench) { try await bench.restart(finding: ["v6", "w5", "v4", "w3", "v2", "w1"]) }
        try await bench.finish()
    }

    // MARK: Free, floating and maximized windows, and those that are away

    @Test(arguments: [true, false]) func freeWindowsStayWhereTheyAre(crash: Bool) async throws {
        let bench = try await PassBench()
        let settings: @MainActor () -> Void = { workspaceMenuSetWindowModes(default: .native, workspaces: ["1": .automatic], tiling: [:]) }
        settings()
        for i in 1 ... 3 {
            bench.window("tile\(i)", on: "1")
            bench.window("free\(i)", on: "2", at: Rect(topLeftX: CGFloat(100 * i), topLeftY: CGFloat(60 * i), width: 500, height: CGFloat(300 + 50 * i)))
            bench.window("other\(i)", on: "3", at: Rect(topLeftX: CGFloat(150 * i), topLeftY: CGFloat(80 * i), width: 700, height: 420))
        }
        // One is floated by hand and moved
        try await bench.show("2"); try await bench.show("3"); try await bench.show("1")
        bench.command("layout floating --window-id \(bench["tile2"].windowId.rawId)"); try await bench.settle()
        bench["tile2"].movesItself(to: Point(x: 333, y: 222))
        try await bench.show("2")
        let place = bench["free2"].frame
        #expect(place.cgRect == CGRect(x: 200, y: 120, width: 500, height: 400))
        try await expectSame(bench) { try await bench.restart(crash: crash, settings) }
        try await bench.show("1")
        #expect(bench["tile2"].frame.topLeftCorner == Point(x: 333, y: 222) && bench["tile2"].isFloating)
        #expect(workspaceMenuHandFloatedWindows() == [bench["tile2"].windowId.rawId])
        try await bench.finish()
    }

    @Test func dialogsAndRulesStayWhatTheyAre() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "2"); bench.window("b", on: "2"); bench.window("c", on: "1")
        try await bench.show("2")
        bench.open("ask", app: "a", dialog: true); try await bench.onePass()
        bench.command("layout floating --window-id \(bench["b"].windowId.rawId)"); try await bench.settle()
        workspaceMenuNoteRuleFloated(bench["b"].windowId.rawId)
        try await bench.show("1")
        try await expectSame(bench) { try await bench.restart(crash: true) }
        #expect(isDialog(bench["ask"].windowId) && floatReason(bench["b"].windowId) == .rule && workspaceMenuHandFloatedWindows().isEmpty)
        try await bench.finish()
    }

    @Test func maximizedWindowsStayMaximized() async throws {
        let bench = try await PassBench(gaps: Gaps(inner: .zero, outer: .init(left: 10, bottom: 10, top: 10, right: 10)))
        for workspace in 1 ... 3 { for i in 1 ... 2 { bench.window("w\(workspace)\(i)", on: "\(workspace)") } }
        try await bench.show("2")
        bench.command("fullscreen"); try await bench.settle()
        try await bench.show("3")
        bench.command("fullscreen --no-outer-gaps"); try await bench.settle()
        #expect(bench["w32"].frame.cgRect == BenchDisplay.wide.visibleRect.cgRect)
        try await bench.show("1")
        for crash in [false, true] { try await expectSame(bench) { try await bench.restart(crash: crash) } }
        #expect(bench["w22"].isFullscreen && bench["w32"].isFullscreen && !bench["w21"].isFullscreen)
        try await bench.finish()
    }

    @Test(arguments: [BenchWindow.Away.nativeFullscreen, .minimized, .hiddenApp], [true, false])
    func windowsThatAreAwayComeBackWhereTheyWere(_ away: BenchWindow.Away, crash: Bool) async throws {
        let bench = try await PassBench()
        for label in ["a", "b", "c"] { bench.window(label, on: "2") }
        bench.window("d", on: "1")
        try await bench.show("2")
        bench.command("layout floating --window-id \(bench["b"].windowId.rawId)"); try await bench.settle()
        bench["b"].movesItself(to: Point(x: 333, y: 222))
        // Nobody can make a parked window fullscreen, but it can go to the Dock with its app
        if away != .nativeFullscreen { try await bench.show("1") }
        try await bench.away(bench["a"], away)
        try await bench.away(bench["b"], away)
        try await bench.show("1")
        try await bench.restart(crash: crash)
        #expect(bench["c"].nodeWorkspace?.name == "2" && globalFocus.windowOrNil === bench["d"])
        try await bench.show("2")
        try await bench.away(bench["b"], nil)
        try await bench.away(bench["a"], nil)
        #expect(bench["a"].parent is TilingContainer && bench["b"].isFloating && bench["b"].nodeWorkspace?.name == "2")
        #expect(bench["b"].frame.topLeftCorner == Point(x: 333, y: 222), "At its old place, not in the corner")
        #expect(!bench["a"].isInCorner && bench["a"].nodeWorkspace?.name == "2")
        try await bench.finish()
    }

    /// Nobody knows where it was, but it was in a corner.
    @Test func aStuckWindowNobodyKnowsComesOut() async throws {
        let bench = try await PassBench()
        let settings: @MainActor () -> Void = { workspaceMenuSetWindowModes(default: .native, workspaces: [:], tiling: [:]) }
        settings()
        bench.window("a", on: "1"); bench.window("stuck", on: "1", at: Rect(topLeftX: 1919, topLeftY: 1079, width: 600, height: 400))
        bench.window("pushed", on: "1", at: Rect(topLeftX: 1700, topLeftY: 900, width: 600, height: 400))
        bench.window("hidden", on: "1", at: Rect(topLeftX: 1919, topLeftY: 1079, width: 640, height: 480))
        try await bench.away(bench["hidden"], .hiddenApp)
        for file in [nil, SavedArrangement()] {
            try await bench.start(from: file, settings)
            #expect(bench["stuck"].frame.size == CGSize(width: 600, height: 400) && abs(bench["stuck"].frame.minX - 660) < 1 && abs(bench["stuck"].frame.minY - 353) < 1, "In the middle")
            #expect(bench["pushed"].frame.cgRect == CGRect(x: 1700, y: 900, width: 600, height: 400), "One the user pushed out stays")
            bench["stuck"].movesItself(to: Point(x: 1919, y: 1079))
        }
        // Minutes later its app is shown again
        await bench.pass(300_000)
        try await bench.away(bench["hidden"], nil)
        #expect(bench["hidden"].frame.cgRect == CGRect(x: 640, y: 313, width: 640, height: 480))
        try await bench.finish()
    }

    // MARK: Displays

    @Test func twoDisplaysAreAsTheyWere() async throws {
        for displays in [[BenchDisplay].sideBySide, .wideAndTall] {
            let bench = try await PassBench(displays)
            let settings = keep(.shaped(.evenSplit))
            settings()
            bench.command("workspace 7"); try await bench.settle()
            for name in ["7", "8"] {
                bench.command("workspace \(name)"); try await bench.settle()
                bench.command("move-workspace-to-monitor --workspace \(name) next"); try await bench.settle()
                for i in 1 ... 3 { bench.window("r\(name)\(i)", on: name) }
            }
            for name in ["1", "2"] { for i in 1 ... 2 { bench.window("l\(name)\(i)", on: name) } }
            for name in ["8", "7", "1", "2"] { try await bench.show(name) }
            #expect(globalSortedMonitorInfos.map(\.visibleWorkspace.name) == ["2", "7"])
            for crash in [false, true] { try await expectSame(bench) { try await bench.restart(crash: crash, settings) } }
            // A workspace that is not shown has not moved to the other display
            #expect(Workspace.get(byName: "8").workspaceMonitorInfo.name == displays[1].name)
            try await bench.finish()
        }
    }

    /// "Wide" shows 2 with a behind it on 1, "Right" shows 7 with 8 behind it. All have been visited.
    private func onTwoDisplays() async throws -> PassBench {
        let bench = try await PassBench(.sideBySide)
        for (label, name) in [("a", "1"), ("b", "2"), ("c", "7"), ("d", "7"), ("e", "8")] { bench.window(label, on: name) }
        for name in ["8", "7"] {
            bench.command("workspace \(name)"); try await bench.settle()
            bench.command("move-workspace-to-monitor --workspace \(name) next"); try await bench.settle()
        }
        for name in ["8", "7", "1", "2"] { try await bench.show(name) }
        #expect(shown == ["2", "7"])
        return bench
    }

    private var shown: [String] { globalSortedMonitorInfos.map(\.visibleWorkspace.name) }
    private func display(of workspace: String) -> String { Workspace.get(byName: workspace).workspaceMonitorInfo.name }
    nonisolated private static let onlyRight = [BenchDisplay(2, "Right", 1600, 900)]
    private static let projector = BenchDisplay(3, "Projector", x: 1920, y: 0, 1600, 900)

    /// No window had the focus there. When our app quits, macOS puts the next app in front, here on the other display.
    @Test(arguments: [true, false]) func theFocusStaysOnAnEmptyWorkspace(crash: Bool) async throws {
        let bench = try await PassBench(.sideBySide)
        bench.window("orca", on: "6"); bench.window("other", on: "6")
        try await bench.show("6")
        bench.command("move-workspace-to-monitor --workspace 6 next"); try await bench.settle()
        bench.command("focus-monitor left"); try await bench.settle()
        try await bench.show("5")
        #expect(shown == ["5", "6"] && globalFocus.workspace.name == "5" && bench.mac.isDesktop)
        for _ in 0 ..< 2 {
            try await bench.restart(crash: crash)
            await bench.pass(1000); try await bench.onePass()
            #expect(shown == ["5", "6"] && globalFocus.workspace.name == "5" && globalFocus.windowOrNil == nil && bench.mac.isDesktop)
        }
        bench.click(bench["orca"]); try await bench.onePass()
        try await bench.restart(crash: crash)
        #expect(globalFocus.windowOrNil === bench["orca"])
        try await bench.finish()
    }

    @Test func aDisplayThatIsGoneAndComesBack() async throws {
        let bench = try await onTwoDisplays()
        let before = Picture(bench)
        try await bench.restart(meanwhile: { $0.setDisplays(.one) })
        #expect(shown == ["2"] && globalFocus.windowOrNil === bench["b"])
        #expect(Picture(bench).places == before.places)
        // Saved while it is gone, and started once more
        try await bench.restart(crash: true)
        #expect(Picture(bench).places == before.places && globalFocus.workspace.name == "2")
        bench.setDisplays(.sideBySide)
        try await bench.onePass()
        for name in ["8", "7", "2"] { try await bench.show(name) } // Sizes on a display that has just come back are not this test's
        #expect(Picture(bench) == before, "The display is back, and everything on it")
        #expect(display(of: "8") == "Right")
        try await bench.finish()
    }

    /// Without a restart: the other one stays, whichever goes and wherever the focus is.
    @Test(arguments: [[BenchDisplay].one, onlyRight], ["2", "7"]) func unplugAndPlugIn(_ left: [BenchDisplay], focused: String) async throws {
        for isSeenInBetween in [true, false] {
            let bench = try await onTwoDisplays()
            try await bench.show(focused)
            let places = Picture(bench).places, focus = globalFocus.windowOrNil
            bench.setDisplays(left)
            gcMonitors()
            if isSeenInBetween {
                try await bench.onePass()
                #expect(shown == [focused], "Keys never go to a hidden window")
                try await bench.onePass()
            }
            bench.setDisplays(.sideBySide)
            try await bench.onePass()
            #expect(shown == ["2", "7"] && globalFocus.windowOrNil === focus && Picture(bench).places == places)
            #expect(["1", "2", "7", "8"].map(display) == ["Wide", "Wide", "Right", "Right"])
            try await bench.finish()
        }
    }

    /// Two of one model. The main one goes: the other one gets its place and nearly its name, and still shows what it showed.
    @Test(arguments: [true, false]) func oneOfTwoEqualDisplaysGoes(restarts: Bool) async throws {
        func display(_ uuid: String, _ name: String, x: CGFloat = 0) -> BenchDisplay {
            var display = BenchDisplay(1, name, x: x, 1920, 1080)
            display.uuid = uuid
            return display
        }
        let both = [display("A", "Twin (1)"), display("B", "Twin (2)", x: 1920)], bench = try await PassBench(both)
        for (label, name) in [("a", "1"), ("b", "2"), ("c", "7")] { bench.window(label, on: name) }
        try await bench.show("7")
        bench.command("move-workspace-to-monitor --workspace 7 next"); try await bench.settle()
        try await bench.show("1"); try await bench.show("7")
        #expect(shown == ["1", "7"])
        if restarts {
            try await bench.restart(meanwhile: { $0.setDisplays([display("B", "Twin")]) })
        } else {
            bench.setDisplays([display("B", "Twin")]); try await bench.onePass()
        }
        #expect(shown == ["7"])
        bench.setDisplays(both); try await bench.onePass()
        #expect(shown == ["1", "7"] && self.display(of: "2") == "Twin (1)" && globalFocus.workspace.name == "7")
        try await bench.finish()
    }

    @Test(arguments: [true, false]) func aWorkspaceInUseIsNotTakenAwayByADisplay(restarts: Bool) async throws {
        let bench = try await onTwoDisplays()
        if restarts { try await bench.restart(meanwhile: { $0.setDisplays(.one) }) } else { bench.setDisplays(.one); try await bench.onePass() }
        try await bench.show("7")
        bench.setDisplays(.sideBySide)
        try await bench.onePass()
        #expect(globalFocus.workspace.name == "7" && shown == ["7", "8"])
        // It belongs there now
        bench.setDisplays(.one); try await bench.onePass()
        try await bench.show("1")
        bench.setDisplays(.sideBySide); try await bench.onePass()
        #expect(shown == ["1", "8"] && display(of: "7") == "Wide")
        try await bench.finish()
    }

    /// Looked at in between, but not any more.
    @Test func aWorkspaceThatWasOnlyVisitedGoesBack() async throws {
        let bench = try await onTwoDisplays()
        bench.setDisplays(.one); try await bench.onePass()
        try await bench.show("7"); try await bench.show("1")
        bench.setDisplays(.sideBySide); try await bench.onePass()
        #expect(shown == ["1", "7"] && display(of: "8") == "Right" && globalFocus.workspace.name == "1")
        try await bench.finish()
    }

    @Test func aWorkspaceTheUserMovedMeanwhileStays() async throws {
        let bench = try await onTwoDisplays()
        let third = BenchDisplay(3, "Third", x: -1500, y: 0, 1500, 1000)
        bench.setDisplays(.sideBySide + [third]); try await bench.onePass()
        #expect(shown.dropFirst() == ["2", "7"])
        bench.setDisplays([.wide, third]); try await bench.onePass()
        #expect(["7", "8"].map(display) == ["Wide", "Wide"])
        bench.command("move-workspace-to-monitor --workspace 7 prev"); try await bench.settle()
        #expect(display(of: "7") == "Third")
        bench.setDisplays(.sideBySide + [third]); try await bench.onePass()
        #expect(display(of: "7") == "Third" && shown.last == "8")
        // In the very session that finds the display, and in the next ones
        bench.setDisplays([.wide, third]); try await bench.onePass()
        bench.setDisplays(.sideBySide + [third])
        bench.command("move-workspace-to-monitor --workspace 8 prev"); try await bench.settle()
        try await bench.onePass()
        #expect(display(of: "8") == "Wide" && ["1", "2"].map(display) == ["Wide", "Wide"])
        try await bench.finish()
    }

    /// Nobody wants to see on a projector what was on the display at home.
    @Test func anotherDisplayGetsNothing() async throws {
        let bench = try await onTwoDisplays()
        bench.setDisplays(.one); try await bench.onePass()
        for restarts in [false, true] {
            if restarts { try await bench.restart(meanwhile: { $0.setDisplays([.wide, Self.projector]) }) } else { bench.setDisplays([.wide, Self.projector]); try await bench.onePass() }
            #expect(shown.first == "2" && !["1", "7", "8"].contains(shown.last!) && ["7", "8"].map(display) == ["Wide", "Wide"])
            bench.setDisplays(.one); try await bench.onePass()
        }
        bench.setDisplays(.sideBySide); try await bench.onePass()
        #expect(shown == ["2", "7"] && ["7", "8"].map(display) == ["Right", "Right"])
        try await bench.finish()
    }

    // MARK: After an unlock

    /// All windows are gone while the screen is locked, and come back one by one.
    @Test func whatTheUserShowsBetweenTwoAppsStays() async throws {
        let bench = try await onTwoDisplays()
        let before = Picture(bench)
        try await bench.lock()
        #expect(shown == ["2", "7"])
        try await bench.unlock(["b"])
        #expect(shown == ["2", "7"])
        bench.command("workspace 1"); try await bench.settle()
        try await bench.unlock(["e", "a", "d", "c"])
        #expect(shown == ["1", "7"] && globalFocus.workspace.name == "1")
        #expect(Picture(bench).places == before.places && ["1", "2", "7", "8"].map(display) == ["Wide", "Wide", "Right", "Right"])
        try await bench.show("2")
        #expect(Picture(bench).frames == before.frames)
        try await bench.finish()
    }

    /// What the engine remembers for an unlock is from the time a window was closed. The others come back all the same,
    /// also those that stood behind it, in any order.
    @Test(arguments: ["a", "b", "e"], [["a", "b", "e", "c", "d"], ["d", "e", "c", "b", "a"]]) func aWindowClosedLongBeforeALockChangesNothing(_ closed: String, _ order: [String]) async throws {
        let bench = try await PassBench()
        for (label, name) in [("a", "1"), ("b", "1"), ("e", "1"), ("c", "3"), ("d", "2")] { bench.window(label, on: name) }
        try await bench.onePass()
        bench.close(bench[closed]); try await bench.onePass()
        let frames = Picture(bench).frames.filter { ["a", "b", "e"].contains($0.key) }
        bench.command("workspace 3"); try await bench.settle()
        let places = Picture(bench).places
        try await bench.lock()
        for label in order where label != closed { try await bench.unlock([label]) }
        #expect(shown == ["3"] && Picture(bench).places == places)
        try await bench.show("1")
        #expect(Picture(bench).frames.filter { frames.keys.contains($0.key) } == frames)
        try await bench.finish()
    }

    /// Parked in the corner when the screen is locked. The engine has new objects for the windows after the unlock.
    @Test(arguments: [true, false]) func aFloatingWindowStillKnowsItsPlaceAfterALock(closedBefore: Bool) async throws {
        let bench = try await onTwoDisplays()
        bench.command("layout floating --window-id \(bench["a"].windowId.rawId)"); try await bench.settle()
        try await bench.show("1")
        bench["a"].movesItself(to: Point(x: 333, y: 222))
        if closedBefore { bench.close(bench["d"]); try await bench.onePass() }
        try await bench.show("2")
        for _ in 0 ..< 2 {
            try await bench.lock()
            try await bench.unlock(["b", "a", "c", "e"] + (closedBefore ? [] : ["d"]))
        }
        try await bench.show("1")
        #expect(bench["a"].isFloating && bench["a"].frame.topLeftCorner == Point(x: 333, y: 222))
        try await bench.finish()
    }

    /// The lid was closed: another display after the unlock, and the old one later.
    @Test func displaysChangeWhileLocked() async throws {
        let bench = try await onTwoDisplays()
        let places = Picture(bench).places
        try await bench.lock()
        bench.setDisplays(Self.onlyRight); try await bench.onePass()
        try await bench.unlock(["c", "a", "b", "e", "d"])
        #expect(Picture(bench).places == places)
        try await bench.lock()
        bench.setDisplays(.sideBySide); try await bench.onePass()
        try await bench.unlock(["a", "b", "c", "d", "e"])
        #expect(shown == ["2", "7"] && ["1", "2", "7", "8"].map(display) == ["Wide", "Wide", "Right", "Right"])
        #expect(Picture(bench).places == places && globalFocus.workspace.name == "2")
        try await bench.finish()
    }

    // MARK: Meanwhile

    @Test func newWindowsAndClosedAppsDisturbNothing() async throws {
        let bench = try await PassBench()
        let settings = keep(.shaped(.columns))
        settings()
        for label in ["a", "b", "c", "d"] { bench.window(label, on: "2") }
        bench.window("e", on: "1"); bench.window("f", on: "3")
        try await bench.show("2")
        for command in ["swap left", "swap left"] { bench.command(command); try await bench.settle() }
        try await bench.show("1")
        let saved = bench.save().workspaces.first { $0.name == "2" }!.order
        try await bench.restart(finding: ["new1", "c", "new2", "a", "d", "e"], meanwhile: { bench in
            bench.end(bench["b"].benchApp); bench.end(bench["f"].benchApp)
            bench.open("new1"); bench.open("new2", app: "a")
        }, settings)
        let left = saved.filter { id in bench.windows.contains { $0.windowId.rawId == id && !$0.isClosed } }
        #expect(left.count == 3 && workspaceMenuSlotOrder("2") == left, "The others stay in order")
        #expect(bench["e"].nodeWorkspace?.name == "1" && bench["new1"].nodeWorkspace?.name == "1" && bench["new2"].nodeWorkspace?.name == "1")
        #expect(bench["e"].frame.minX < bench["new1"].frame.minX, "New windows go behind")
        #expect(bench["a"].isInCorner && bench["a"].frame.width == 640)
        try await bench.finish()
    }

    @Test func anAppWithOtherTabsNow() async throws {
        let bench = try await PassBench()
        for label in ["a", "b", "c"] { bench.window(label, on: "2") }
        bench.window("d", on: "1")
        try await bench.show("2")
        bench.command("swap left"); try await bench.settle()
        try await bench.show("1")
        for crash in [false, true] {
            let before = bench.save().workspaces.first { $0.name == "2" }!.tree!.slots
            let old = bench["b\(crash ? "2" : "")"]
            try await bench.restart(crash: crash, meanwhile: { $0.selectTab(crash ? "b3" : "b2", insteadOf: old) })
            let new = bench[crash ? "b3" : "b2"]
            #expect(new.nodeWorkspace?.name == "2" && bench["d"].nodeWorkspace?.name == "1")
            #expect(bench.save().workspaces.first { $0.name == "2" }!.tree!.slots == before.map { $0 == Int(old.windowId.rawId) ? Int(new.windowId.rawId) : $0 })
        }
        try await bench.finish()
    }

    // MARK: What closes is gone

    /// As it happened: a window is closed, and with it its app. WorkspaceMenu starts again, and the user opens the app on
    /// another workspace, or already has while WorkspaceMenu was not running.
    @Test(arguments: [true, false], [true, false]) func aClosedWindowIsGone(crash: Bool, quits: Bool) async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("b", on: "5")
        try await bench.show("5")
        for run in 1 ... 3 {
            try await bench.restart(crash: crash)
            #expect(!bench.save().windows.contains { $0.bundleId == "bench.plain" })
            try await bench.show("5")
            bench.open("plain\(run)", app: "plain"); try await bench.onePass()
            #expect(bench["plain\(run)"].nodeWorkspace?.name == "5")
            bench.close(bench["plain\(run)"])
            if quits { bench.quit(bench.app("plain")) }
            try await bench.onePass()
            #expect(bench.save().windows.count == 2 && Set(bench.save().windows.map(\.workspace)) == ["1", "5"], "Not in the file")
            #expect(bench.save().workspaces.allSatisfy { $0.recent.count == 1 && $0.tree?.slots.count == 1 })
        }
        try await bench.restart(crash: crash)
        try await bench.show("8")
        bench.open("again", app: "plain"); try await bench.onePass()
        #expect(bench["again"].nodeWorkspace?.name == "8" && globalFocus.workspace.name == "8")
        try await bench.finish()
    }

    /// It was closed after the last look, or by a crash: the file still has it.
    @Test func aWindowThatClosedWhileNobodyLookedIsGone() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("b", on: "5"); bench.window("other", on: "5", app: "b")
        try await bench.show("5"); try await bench.show("1")
        let saved = bench.save()
        bench.quit()
        bench.close(bench["b"]); bench.close(bench["other"], quits: true)
        try await bench.start(from: saved)
        #expect(bench.save().windows.count == 1)
        try await bench.show("8")
        // In the first second, by an app that still runs and by one that starts now
        bench.open("b2", app: "b"); try await bench.onePass()
        #expect(bench["b2"].nodeWorkspace?.name == "8")
        try await bench.finish()
    }

    /// Many apps only hide the window that the user closes, and show the same one again.
    @Test(arguments: [true, false]) func aWindowThatOpensAgainOpensWhereTheUserIs(restarts: Bool) async throws {
        let bench = try await PassBench()
        for (label, name) in [("a", "1"), ("chat", "5"), ("c", "5")] { bench.window(label, on: name) }
        try await bench.show("5")
        let chat = bench["chat"]
        bench.close(chat, keeps: true); try await bench.onePass()
        await bench.pass(1000); try await bench.onePass() // Gone only after a second look
        if restarts { try await bench.restart() }
        try await bench.show("8")
        _ = bench.reopen(chat); try await bench.onePass()
        #expect(bench["chat"].nodeWorkspace?.name == "8" && bench["c"].nodeWorkspace?.name == "5" && globalFocus.workspace.name == "8")
        try await bench.finish()
    }

    /// Closed windows from earlier versions are still in the file: some with the process they had, some with none.
    @Test func oldEntriesAreThrownAway() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("b", on: "2")
        try await bench.onePass()
        var saved = bench.save()
        for (index, pid) in [0, 77, 1000].enumerated() {
            let id = UInt64(500 + index)
            saved.windows.append(SavedWindow(id: pid == 0 ? 1 << 40 + id : id, pid: Int32(pid), bundleId: "bench.plain", workspace: "5"))
            saved.workspaces.append(SavedWorkspace(name: "\(5 + index)", tree: .slot(Int(id)), recent: [id]))
        }
        bench.quit()
        try await bench.start(from: saved)
        #expect(bench.save().windows.count == 2 && bench.save().workspaces.map(\.name).sorted() == ["1", "2"])
        try await bench.show("8")
        bench.open("plain"); try await bench.onePass()
        #expect(bench["plain"].nodeWorkspace?.name == "8")
        try await bench.finish()
    }

    /// The one that comes back with another number: its app was started again meanwhile, and its window is already there.
    @Test func anAppStartedAgainWhileNobodyLookedKeepsItsPlace() async throws {
        let bench = try await PassBench()
        for (label, name) in [("a", "1"), ("b", "5"), ("c", "5"), ("d", "1")] { bench.window(label, on: name) }
        try await bench.show("5"); try await bench.show("1")
        try await bench.restart(meanwhile: { bench in
            bench.end(bench["b"].benchApp); bench.end(bench["d"].benchApp)
            bench.open("b2", app: "b", title: "b")
        })
        #expect(bench["b2"].nodeWorkspace?.name == "5" && bench.save().workspaces.first { $0.name == "5" }?.tree?.slots == [bench["b2"], bench["c"]].map { Int($0.windowId.rawId) })
        // Another window of it is new, and so is the first one of the app that had no window yet
        try await bench.show("8")
        bench.open("b3", app: "b"); bench.open("d2", app: "d"); try await bench.onePass()
        #expect(bench["b3"].nodeWorkspace?.name == "8" && bench["d2"].nodeWorkspace?.name == "8" && bench.save().windows.count == 5)
        try await bench.finish()
    }

    /// All windows that exist come back in the first pass, but an app can hang then, and macOS lists no windows of
    /// other Spaces. They are the same windows, so they go home whenever they turn up.
    @Test func aWindowThatCannotBeReadAtFirstComesBackLater() async throws {
        let bench = try await PassBench()
        bench.refreshesFollow = true
        for (label, name) in [("a", "1"), ("hangs", "5"), ("elsewhere", "6"), ("c", "5")] { bench.window(label, on: name) }
        for name in ["5", "6", "1"] { try await bench.show(name) }
        let before = Picture(bench)
        try await bench.restart(meanwhile: { bench in
            bench["hangs"].benchApp.failures = .max
            bench["elsewhere"].benchApp.failures = .max
        })
        bench["elsewhere"].benchApp.failures = 0
        bench["elsewhere"].isLeftOut = .max
        for _ in 0 ..< 4 { await bench.pass(60_000); try await bench.onePass() }
        #expect(bench["hangs"].nodeWorkspace == nil && bench["elsewhere"].nodeWorkspace == nil && bench.save().windows.count == 4)
        try await bench.show("8")
        bench["hangs"].benchApp.failures = 0
        bench["elsewhere"].isLeftOut = 0
        try await bench.onePass()
        #expect(Picture(bench).places == before.places && globalFocus.workspace.name == "8")
        try await bench.finish()
    }

    // MARK: After a reboot

    /// Three apps, five windows on two workspaces; two of them look the same.
    private func manyWindows(_ settings: @MainActor () -> Void) async throws -> PassBench {
        let bench = try await PassBench()
        settings()
        for (label, app, workspace, title) in [("mail", "mail", "1", "Inbox"), ("code1", "code", "2", "A"), ("code2", "code", "2", "B"),
                                               ("term1", "term", "2", "zsh"), ("term2", "term", "3", "zsh")] {
            bench.window(label, on: workspace, app: app).title = title
        }
        for name in ["1", "3", "2"] { try await bench.show(name) }
        bench.command("swap left"); try await bench.settle()
        bench.command("resize width +130"); try await bench.settle()
        return bench
    }

    /// The apps open one by one, each window with another number and process than before.
    @Test(arguments: [["mail", "code1", "code2", "term1", "term2"], ["term2", "code2", "mail", "term1", "code1"], ["code2", "code1", "term1", "term2", "mail"]], layouts)
    func afterARebootWindowsFindTheirPlaceAsTheyAppear(_ order: [String], _ layout: WorkspaceMenuTilingLayout) async throws {
        let settings = keep(layout)
        let bench = try await manyWindows(settings)
        let before = Picture(bench)
        let known = Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.label, (app: $0.benchApp.name!, title: $0.title, frame: $0.frame)) })
        try await bench.reboot(settings)
        #expect(globalFocus.workspace.name == "2" && bench.windows.isEmpty)
        for label in order {
            let window = known[label]!
            bench.open(label, app: window.app, title: window.title, at: window.frame)
            await bench.pass(4000)
            try await bench.onePass()
            #expect(bench[label].nodeWorkspace?.name == before.places[label], "\(label) goes home at once")
            // What would be saved now is what was there before, with the missing windows
            #expect(bench.save().windows.count == 5)
        }
        let after = Picture(bench)
        #expect(after.places == before.places && after.shown == before.shown)
        // A strip shows what has the focus, so it doesn't stay scrolled as it was while there are only some of its windows
        #expect(layout == .scrolling ? after.frames.mapValues(\.size) == before.frames.mapValues(\.size) : after.frames == before.frames)
        try await bench.finish()
    }

    @Test func aWindowThatComesTooLateIsNew() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        try await bench.reboot(settings)
        bench.open("mail", title: "Inbox"); try await bench.onePass()
        #expect(bench["mail"].nodeWorkspace?.name == "1" && globalFocus.workspace.name == "2")
        bench.open("code2", app: "code", title: "B"); try await bench.onePass()
        await bench.pass(Int(SavedPlaces.appTime * 1000) + 1)
        // Its app has been there for a while: the user opened this one
        bench.open("code1", app: "code", title: "A"); try await bench.onePass()
        #expect(bench["code1"].nodeWorkspace?.name == "2" && bench["code1"].frame.minX > bench["code2"].frame.minX)
        workspaceMenuStopWaiting()
        bench.open("term2", app: "term", title: "zsh"); try await bench.onePass()
        #expect(bench["term2"].nodeWorkspace?.name == "2" && bench.save().windows.count == 4)
        try await bench.finish()
    }

    /// The first window of an app is only a picture that closes again. The real one gets its place.
    @Test func aSplashWindowKeepsNoPlace() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        try await bench.reboot(settings)
        bench.open("splash", app: "mail", title: "Welcome"); try await bench.onePass()
        #expect(bench["splash"].nodeWorkspace?.name == "1")
        bench.open("mail", title: "Inbox"); try await bench.onePass()
        #expect(bench["mail"].nodeWorkspace?.name == "2", "Its place is taken")
        bench.close(bench["splash"]); bench.close(bench["mail"]); try await bench.onePass()
        bench.open("again", app: "mail", title: "Inbox"); try await bench.onePass()
        #expect(bench["again"].nodeWorkspace?.name == "1")
        bench.open("another", app: "mail", title: "Draft"); try await bench.onePass()
        #expect(bench["another"].nodeWorkspace?.name == "2", "The place is taken again, also after the first one has closed")
        #expect(bench.save().windows.count { $0.bundleId == "bench.mail" } == 2)
        try await bench.finish()
    }

    @Test func numbersFromBeforeAReboot() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "3", app: "x"); bench.window("b", on: "4", app: "y")
        try await bench.onePass()
        try await bench.reboot()
        // The same numbers and processes, but other apps
        let c = bench.open("c", app: "z"), d = bench.open("d", app: "x")
        try await bench.onePass()
        #expect(c.windowId.rawId == 1 && c.app.pid == 1000 && c.nodeWorkspace?.name == "1")
        #expect(d.windowId.rawId == 2 && d.nodeWorkspace?.name == "3")
        try await bench.finish()
    }

    // MARK: The user is faster

    @Test func whatTheUserDoesMeanwhileCounts() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        try await bench.reboot(settings)
        bench.open("code1", app: "code", title: "A"); try await bench.onePass()
        // Moved away after it came home: it stays there, also when the next one arrives
        bench.command("move-node-to-workspace 5"); try await bench.settle()
        bench.open("code2", app: "code", title: "B"); bench.open("term1", app: "term", title: "zsh")
        try await bench.onePass()
        #expect(bench["code1"].nodeWorkspace?.name == "5" && globalFocus.workspace.name == "2")
        #expect(bench["code2"].nodeWorkspace?.name == "2" && bench["term1"].nodeWorkspace?.name == "2")
        #expect(bench.save().windows.first { $0.id == bench["code1"].windowId.rawId }?.workspace == "5")
        try await bench.finish()
    }

    /// Nothing has opened yet when the user goes to another workspace.
    @Test func theFirstWindowAfterARebootIsTheUsers() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        try await bench.reboot(settings)
        try await bench.show("8")
        for (label, app, title) in [("mail", "mail", "Inbox"), ("code1", "code", "A")] {
            bench.open(label, app: app, title: title); try await bench.onePass()
            #expect(bench[label].nodeWorkspace?.name == "8" && globalFocus.workspace.name == "8")
        }
        #expect(bench.save().windows.count == 2)
        try await bench.finish()
    }

    enum Way: CaseIterable { case shortcut, click, dock, panel }

    /// Once the user has gone to another workspace, what opens there is theirs. Only an app that was already starting then
    /// surely wasn't started there.
    @Test(arguments: Way.allCases) func whatOpensWhereTheUserHasGoneStaysThere(_ way: Way) async throws {
        let settings = keep(.free)
        let bench = try await PassBench(.sideBySide)
        settings()
        for (label, app, name) in [("mail", "mail", "1"), ("code1", "code", "2"), ("code2", "code", "2"), ("term", "term", "3"), ("chat", "chat", "3"), ("web", "web", "7")] {
            bench.window(label, on: name, app: app)
        }
        bench.command("workspace 7"); try await bench.settle()
        bench.command("move-workspace-to-monitor --workspace 7 next"); try await bench.settle()
        for name in ["3", "2", "7", "1"] { try await bench.show(name) }
        #expect(shown == ["1", "7"])
        try await bench.reboot(settings)
        for (label, app) in [("web", "web"), ("mail", "mail"), ("code1", "code")] { bench.open(label, app: app); try await bench.onePass() }
        #expect(["mail", "web", "code1"].map { bench[$0].nodeWorkspace?.name } == ["1", "7", "2"] && globalFocus.workspace.name == "1")
        _ = bench.app("term") // It runs and has no window yet
        await bench.pass(5000)

        switch way {
            case .shortcut: bench.command("workspace 8"); try await bench.settle()
            case .click: bench.click(bench["web"])
            case .dock: bench.chooseApp(of: bench["web"])
            case .panel: FocusOwner.shared.choose(bench["web"])
        }
        try await bench.onePass()
        let front = way == .shortcut ? "8" : "7"
        #expect(globalFocus.workspace.name == front)
        for (label, app) in [("term", "term"), ("chat", "chat"), ("code2", "code")] {
            bench.open(label, app: app); try await bench.onePass()
            #expect(globalFocus.workspace.name == front)
        }
        #expect(["term", "chat", "code2"].map { bench[$0].nodeWorkspace?.name } == ["3", front, front])
        #expect(bench.save().windows.count == 6)
        try await bench.finish()
    }

    /// It was there before the user went, but its app is slow, and the engine doesn't know yet which one it is.
    @Test(arguments: [false, true]) func aWindowThatOpenedJustBeforeStillGoesHome(_ hasAnother: Bool) async throws {
        let settings = keep(.free)
        let bench = try await PassBench()
        settings()
        for (label, app, name, title) in [("mail", "mail", "1", "Inbox"), ("draft", "mail", "3", "Draft"), ("note", "mail", "4", "Note"), ("web", "web", "2", "Web")] {
            bench.window(label, on: name, app: app).title = title
        }
        for name in ["1", "3", "4", "2"] { try await bench.show(name) }
        try await bench.reboot(settings)
        bench.refreshesFollow = true
        if hasAnother { bench.open("mail", app: "mail", title: "Inbox"); try await bench.settle() }
        await bench.pass(2000)
        let draft = bench.open("draft", app: "mail", title: "Draft")
        draft.titleTakes = 300
        await bench.pass(100)
        #expect(draft.nodeWorkspace?.name == "2" && globalFocus.workspace.name == "2")
        bench.command("workspace 8"); try await bench.settle()
        await bench.pass(1000)
        #expect(draft.nodeWorkspace?.name == "3" && globalFocus.workspace.name == "8", "\(bench.log.text)")
        #expect(!hasAnother || bench["mail"].nodeWorkspace?.name == "1")
        try await bench.finish()
    }

    /// An app that comes to the front by itself doesn't say anything about the user.
    @Test func anAppThatComesForwardDoesNotCount() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        try await bench.reboot(settings)
        for label in ["mail", "code1"] { bench.open(label, app: label == "mail" ? "mail" : "code", title: label == "mail" ? "Inbox" : "A"); try await bench.onePass() }
        await bench.pass(5000)
        bench.comesByItself(bench["mail"]); try await bench.onePass()
        #expect(globalFocus.workspace.name == "1")
        bench.open("term2", app: "term", title: "zsh"); try await bench.onePass()
        bench.open("code2", app: "code", title: "B"); try await bench.onePass()
        #expect(["term2", "code2"].map { bench[$0].nodeWorkspace?.name } == ["2", "2"])
        try await bench.finish()
    }

    /// The user moves a window in the very session in which the engine finds it.
    @Test func aWindowMovedBeforeItWasPutBackStays() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        try await bench.reboot(settings)
        bench.open("mail", title: "Inbox")
        bench.command("move-node-to-workspace 5"); try await bench.settle()
        #expect(bench["mail"].nodeWorkspace?.name == "5")
        try await bench.onePass()
        #expect(bench["mail"].nodeWorkspace?.name == "5" && bench.save().windows.count { $0.bundleId == "bench.mail" } == 1)
        try await bench.finish()
    }

    /// The screen is locked while windows are still missing. Those that were back vanish and return with the others.
    @Test func aLockWhileWindowsComeBack() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        let before = Picture(bench)
        let known = Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.label, (app: $0.benchApp.name!, title: $0.title, frame: $0.frame)) })
        try await bench.reboot(settings)
        func open(_ label: String) async throws {
            bench.open(label, app: known[label]!.app, title: known[label]!.title, at: known[label]!.frame)
            try await bench.onePass()
        }
        for label in ["code2", "mail"] { try await open(label) }
        try await bench.lock()
        try await bench.unlock(["mail"])
        try await open("term1")
        try await bench.unlock(["code2"])
        for label in ["term2", "code1"] { try await open(label) }
        #expect(Picture(bench).places == before.places && Picture(bench).shown == before.shown)
        #expect(Picture(bench).frames == before.frames)
        try await bench.finish()
    }

    /// A window that opens over another one of its app may be a tab of it and is held back for a moment. Meanwhile another
    /// window closes, and what waits is noted anew.
    @Test func aWindowIsHeldBackWhileAnotherOneCloses() async throws {
        let settings = keep(.free)
        let bench = try await manyWindows(settings)
        let before = Picture(bench)
        try await bench.reboot(settings)
        bench.open("mail", title: "Inbox"); try await bench.onePass()
        bench.open("code1", app: "code", title: "A"); try await bench.onePass()
        let held = bench.open("code2", app: "code", title: "B", at: bench["code1"].frame)
        try await bench.onePass()
        #expect(NativeTabs.shared.isLeftOut(held.windowId))
        bench.close(bench["mail"]); try await bench.onePass()
        #expect(NativeTabs.shared.isLeftOut(held.windowId))
        await bench.pass(300)
        try await bench.onePass()
        #expect(held.nodeWorkspace?.name == "2")
        let windows = bench.save().windows
        #expect(windows.count == 5 && Set(windows.map(\.id)).count == 5)
        for (label, app, title) in [("term1", "term", "zsh"), ("term2", "term", "zsh"), ("mail", "mail", "Inbox")] {
            bench.open(label, app: app, title: title); try await bench.onePass()
        }
        #expect(Picture(bench).places == before.places && Picture(bench).frames == before.frames)
        try await bench.finish()
    }

    /// Versions before 3.0 saved the workspace, the frame and whether the user had floated it.
    @Test func afterAnUpdateFromAVersionBefore3() async throws {
        let bench = try await PassBench()
        let settings: @MainActor () -> Void = { workspaceMenuSetTilingLayouts(default: .free, workspaces: ["2": .shaped(.main)]) }
        settings()
        for (label, name) in [("a", "2"), ("b", "2"), ("c", "2"), ("d", "1"), ("e", "3"), ("f", "3")] { bench.window(label, on: name) }
        try await bench.show("2")
        bench.command("swap left"); try await bench.settle()
        try await bench.show("3"); try await bench.show("1")
        bench.command("layout floating"); try await bench.settle()
        bench["d"].movesItself(to: Point(x: 333, y: 222))
        let before = Picture(bench)
        let windows = bench.save().windows.map { window in
            let frame = window.frame!
            return #"{"bundleId":"\#(window.bundleId!)","floating":\#(window.floating),"frame":[[\#(frame.minX),\#(frame.minY)],[\#(frame.width),\#(frame.height)]],"id":\#(window.id),"pid":\#(window.pid),"workspace":"\#(window.workspace)"}"#
        }
        let old = SavedArrangement.decode(Data(#"{"boot":5,"saved":700000000,"version":1,"windows":[\#(windows.joined(separator: ","))]}"#.utf8))!
        #expect(old.windows.count == 6 && old.workspaces.isEmpty)
        bench.quit()
        try await bench.start(finding: ["f", "c", "a", "e", "d", "b"], from: old, settings)
        #expect(Picture(bench).places == before.places && bench["d"].isFloating)
        for name in ["3", "2", "1"] { try await bench.show(name) }
        #expect(Picture(bench).frames == before.frames)
        try await bench.finish()
    }

    /// The app of the window in front always opens on another workspace, but the user has put this window here. While the engine finds it, its
    /// rule takes it there and brings that workspace into view. It wasn't the user, so each display shows again what it showed.
    @Test(arguments: [true, false], ["2", "3", "6"]) func aRuleForTheAppInFront(crash: Bool, target: String) async throws {
        for (label, name) in [("a", "1"), ("d", "4")] { // On the first display and on the second
            let bench = try await PassBench(.sideBySide)
            let settings: @MainActor () -> Void = {
                config.workspaceToMonitorForceAssignment = ["1": [.main], "3": [.main], "2": [.secondary], "4": [.secondary]]
                config.onWindowDetected = [WindowDetectedCallback(matcher: .legacy(LegacyWindowDetectedCallbackMatcher(appId: "bench.\(label)")),
                                                                   rawRun: parseCommand("move-node-to-workspace \(target)").cmdOrDie)]
            }
            for (label, name) in [("a", "1"), ("b", "1"), ("c", "3"), ("d", "4"), ("e", "4"), ("f", "2")] { bench.window(label, on: name) }
            for name in ["1", "2", "3", "4"] { try await bench.show(name) }
            settings()
            try await bench.show("1")
            try await bench.show(name)
            bench.click(bench[label])
            try await bench.settle()
            let before = Picture(bench)
            #expect(before.shown == ["1", "4"] && before.workspace == name)
            try await bench.restart(crash: crash, settings)
            #expect(Picture(bench).places == before.places)
            #expect(Picture(bench).shown == before.shown && globalFocus.windowOrNil == bench[label])
            try await bench.finish()
        }
    }

    /// A rule takes a window to the workspace where it is anyway. It still goes back to its own column. Seed 110118.
    @Test(arguments: ["a", "b", "c"], [true, false]) func aRuleForItsOwnWorkspace(app: String, isRow: Bool) async throws {
        for reboots in [false, true] {
            try await aRuleForItsOwnWorkspace(app, isRow, reboots)
        }
    }

    private func aRuleForItsOwnWorkspace(_ app: String, _ isRow: Bool, _ reboots: Bool) async throws {
        let bench = try await PassBench()
        let keeps = keep(isRow ? .scrolling : .shaped(.columns))
        let settings: @MainActor () -> Void = {
            keeps()
            config.onWindowDetected = [WindowDetectedCallback(matcher: .legacy(LegacyWindowDetectedCallbackMatcher(appId: "bench.\(app)")),
                                                              rawRun: parseCommand("move-node-to-workspace 1").cmdOrDie)]
        }
        keeps()
        for (label, name) in [("a", "1"), ("b", "1"), ("c", "1"), ("d", "3")] { bench.window(label, on: name) }
        try await bench.show("1")
        let inView = Picture(bench)
        try await bench.show("3")
        let before = Picture(bench)
        if reboots {
            try await bench.reboot(settings)
            for label in ["d", "c", "a", "b"] { bench.open(label, app: label); try await bench.onePass(); try await bench.settle() }
        } else {
            try await bench.restart(settings)
        }
        #expect(Picture(bench).places == before.places)
        try await bench.show("1")
        #expect(Workspace.get(byName: "1").rootTilingContainer.allLeafWindowsRecursive.map(\.windowId) == ["a", "b", "c"].map { bench[$0].windowId }, "\(reboots)")
        #expect(reboots || Picture(bench, hidden: false).frames == inView.frames.filter { inView.places[$0.key] == "1" && $0.value.minY > 0 })
        try await bench.finish()
    }

    /// Six apps that need 0.1 s for each answer, after a crash. They are asked at the same time, so that nobody waits for the sum.
    @Test func slowAppsAfterACrash() async throws {
        let bench = try await PassBench()
        for (label, name) in [("a", "1"), ("b", "1"), ("c", "2"), ("d", "3"), ("e", "3"), ("f", "4")] { bench.window(label, on: name) }
        for name in ["4", "3", "2", "1"] { try await bench.show(name) }
        let before = Picture(bench)
        for app in bench.apps { app.answers = .after(100) }
        let start = bench.clock.now
        try await bench.restart(crash: true)
        #expect(Picture(bench).places == before.places)
        let end = bench.log.all("ended").first { $0.mark.who == "start" && $0.at >= start }?.at
        // Its windows, its frame and its kind, and who has the keyboard before and after that
        #expect(end.map { $0 - start <= 900 } == true, "\(end.map { $0 - start } ?? -1) ms")
        try await bench.finish()
    }

    /// The file of 2.1.3 names no workspace in view and no order. Where the windows are says both, until 2.1.3 quits and puts those in view
    /// in the middle of their display.
    @Test(arguments: [true, false]) func theWorkspaceInViewAfterAnUpdateFrom2(quit: Bool) async throws {
        let bench = try await PassBench(.sideBySide)
        let settings = keep(.shaped(.grid(stacked: nil)))
        settings()
        config.workspaceToMonitorForceAssignment = ["1": [.main], "3": [.main], "2": [.secondary], "4": [.secondary]]
        for (label, name) in [("a", "3"), ("b", "3"), ("c", "3"), ("d", "3"), ("e", "1"), ("f", "2"), ("g", "4"), ("h", "4")] { bench.window(label, on: name) }
        for name in ["1", "2", "4", "3"] { try await bench.show(name) }
        let before = Picture(bench)
        #expect(before.shown == ["3", "4"] && before.workspace == "3")
        let windows = bench.save().windows.map { window in
            let isHidden = bench.windows.first { $0.windowId.rawId == window.id }!.isInCorner, frame = window.frame!
            let place = isHidden ? #""frame":[[\#(frame.minX),\#(frame.minY)],[\#(frame.width),\#(frame.height)]],"# : ""
            return #"{"bundleId":"\#(window.bundleId!)",\#(place)"id":\#(window.id),"pid":\#(window.pid),"workspace":"\#(window.workspace)"}"#
        }
        let old = SavedArrangement.decode(Data(#"{"boot":5,"saved":700000000,"version":1,"windows":[\#(windows.joined(separator: ","))]}"#.utf8))!
        if quit {
            bench.quit()
            for (index, window) in bench.windows.enumerated() where !window.isInCorner {
                let area = window.frame.cgRect.midX < 1920 ? bench.displays[0].visibleRect.cgRect : bench.displays[1].visibleRect.cgRect
                let size = CGSize(width: 900 - 60 * CGFloat(index % 3), height: 700 - 40 * CGFloat(index % 2))
                let place = WindowPlaces.centered(size, in: area)
                window.isPut(at: Rect(topLeftX: place.minX, topLeftY: place.minY, width: place.width, height: place.height))
            }
        }
        try await bench.start(finding: ["g", "e", "d", "f", "b", "h", "a", "c"], from: old, settings)
        #expect(Picture(bench).places == before.places)
        #expect(Picture(bench).shown == before.shown && globalFocus.workspace.name == "3")
        for name in ["1", "2", "4", "3"] { try await bench.show(name) }
        #expect(Picture(bench).frames == before.frames)
        try await bench.finish()
    }

    /// What is back stays back. What isn't back yet is new after that: it opens where the user is.
    @Test(arguments: [true, false]) func aRestartInTheMiddleOfComingBack(crash: Bool) async throws {
        let settings = keep(.shaped(.main))
        let bench = try await manyWindows(settings)
        let before = Picture(bench), frame = bench["term2"].frame // It looks like the other one, apart from where it is
        try await bench.reboot(settings)
        bench.open("term2", app: "term", title: "zsh", at: frame); try await bench.onePass()
        bench.open("code2", app: "code", title: "B"); try await bench.onePass()
        let places = Picture(bench).places
        #expect(places == before.places.filter { places.keys.contains($0.key) } && places.count == 2)
        for _ in 0 ..< 3 { try await bench.restart(crash: crash, settings) }
        #expect(Picture(bench).places == places && bench.save().windows.count == 2)
        try await bench.show("8")
        bench.open("mail", title: "Inbox"); try await bench.onePass()
        #expect(bench["mail"].nodeWorkspace?.name == "8" && Picture(bench).places.count == 3)
        try await bench.finish()
    }

    // MARK: Many

    /// After a crash the app no longer starts. Its mode without the engine finds windows in corners and brings them back.
    @Test func withoutTheEngine() async throws {
        let bench = try await onTwoDisplays()
        bench.command("layout floating --window-id \(bench["a"].windowId.rawId)"); try await bench.settle()
        let frames = try await visit(bench)
        try await bench.show("2")
        bench.window("dialog", on: "8", floating: true)
        try await bench.show("7"); try await bench.show("2")
        let saved = bench.save(), windows = bench.windows.map { LeftWindow($0.number, $0.frame) }
        let stuck = Set(bench.windows.filter(\.isInCorner).map(\.label))
        #expect(stuck == ["a", "e", "dialog"])

        // What it knows is from before the dialog opened. One app doesn't answer
        let recorded = Dictionary(uniqueKeysWithValues: saved.windows.compactMap { window in
            window.id == bench["dialog"].windowId.rawId ? nil : window.frame.map { (window.id, $0) }
        })
        let screens = bench.displays.map { ScreenArea(frame: $0.rect.cgRect, visible: $0.visibleRect.cgRect) }
        let silent = LeftWindow(99, nil)
        let apps: [@Sendable () -> LeftApp] = [{ LeftApp(app: silent, windows: []) }] + ([silent] + windows).map { window in { window.app } }
        let count = bringStuckWindowsBack(recorded: recorded, screens: screens, apps: apps)
        #expect(count == 3)
        for (window, now) in zip(bench.windows, windows) {
            switch window.label {
                case "dialog":
                    #expect(now.frame?.cgRect == WindowPlaces.centered(window.frame.size, in: screens[1].visible), "In the middle of its display")
                case _ where stuck.contains(window.label): #expect(now.frame?.cgRect == frames[window.label])
                default: #expect(now.writes == 0 && now.frame?.cgRect == window.frame.cgRect, "\(window.label) was in view")
            }
        }
        try await bench.finish()
    }

    @Test func sixtyWindows() async throws {
        let bench = try await PassBench(.sideBySide)
        let settings: @MainActor () -> Void = {
            workspaceMenuSetWindowModes(default: .automatic, workspaces: ["9": .native], tiling: [:])
            workspaceMenuSetTilingLayouts(default: .shaped(.evenSplit), workspaces: ["2": .shaped(.main), "3": .shaped(.grid(stacked: nil)), "4": .free,
                                                                                     "5": .shaped(.centered(stacked: nil))])
        }
        settings()
        for i in 0 ..< 60 {
            let window = bench.window("w\(i)", on: "\(i % 10 + 1)", app: "app\(i % 12)")
            window.title = i % 7 == 0 ? "Untitled" : "Document \(i)"
        }
        for name in ["10", "7"] {
            bench.command("workspace \(name)"); try await bench.settle()
            bench.command("move-workspace-to-monitor --workspace \(name) next"); try await bench.settle()
        }
        for name in 1 ... 9 { try await bench.show("\(name)") }
        for name in ["7", "4"] { try await bench.show(name) }
        for command in ["swap left", "join-with left", "resize width +120"] { bench.command(command); try await bench.settle() }
        try await expectSame(bench) { try await bench.restart(finding: (0 ..< 60).map { "w\($0 * 37 % 60)" }, settings) }

        // How large the file is, and how long saving takes
        let saved = bench.save(), size = saved.encoded().count
        func time(_ body: () -> Void) -> Duration {
            let clock = ContinuousClock()
            return (0 ..< 20).map { _ in clock.measure(body) }.sorted()[10]
        }
        let look = time { _ = workspaceMenuArrangement() }, write = time { _ = saved.encoded() }, read = time { _ = SavedArrangement.decode(saved.encoded()) }
        print("MEASURED 60 windows: \(size) bytes, \(look) to look, \(write) to encode, \(read) to encode and read")
        #expect(size < 30000 && saved.windows.count == 60)
        try await bench.finish()
    }

    nonisolated private static var seeds: Range<Int> {
        if let seed = RandomSequencesTest.setting("WM_BENCH_SEED") { return seed ..< seed + 1 }
        let first = RandomSequencesTest.setting("WM_BENCH_FIRST") ?? 0
        return first ..< first + (RandomSequencesTest.setting("WM_BENCH_SEQUENCES") ?? 40)
    }

    /// Any order of commands, windows, displays, locks and restarts. WM_BENCH_FIRST and WM_BENCH_SEQUENCES as in
    /// `RandomSequencesTest`; WM_BENCH_SEED runs one and prints its events.
    @Test(arguments: seeds) func whateverHappenedBefore(_ seed: Int) async throws {
        var random = BenchRandom(seed: UInt64(seed))
        let isTraced = RandomSequencesTest.setting("WM_BENCH_SEED") != nil
        let displays: [BenchDisplay] = random.pick([.one, .sideBySide, .wideAndTall])
        let bench = try await PassBench(displays)
        let first = random.pick(Self.layouts), second = random.pick(Self.layouts)
        let settings: @MainActor () -> Void = {
            workspaceMenuSetWindowModes(default: .automatic, workspaces: ["4": .native], tiling: [:])
            workspaceMenuSetTilingLayouts(default: first, workspaces: ["2": second])
        }
        settings()
        for i in 0 ..< random.number(3 ... 12) { bench.window("w\(i)", on: "\(random.number(1 ... 5))", app: "app\(i % 5)") }
        try await bench.onePass()
        var opened = 0
        for round in 0 ..< 3 {
            for _ in 0 ..< random.number(4 ... 12) {
                let workspace = random.number(1 ... 5), direction = random.pick(["left", "right", "up", "down"])
                switch random.number(0 ... 13) {
                    case 0 ... 2: bench.command("workspace \(workspace)")
                    case 3: bench.command("move-node-to-workspace \(workspace)")
                    case 4: bench.command("focus \(direction)")
                    case 5: bench.command("swap \(direction)")
                    case 6: bench.command("move \(direction)")
                    case 7: bench.command("resize \(random.pick(["width", "height"])) \(random.pick(["+80", "-50"]))")
                    case 8: bench.command(random.pick(["layout floating tiling", "fullscreen", "layout tiles accordion", "balance-sizes"]))
                    case 9: bench.command("join-with \(direction)")
                    case 10:
                        opened += 1
                        bench.open("n\(opened)", app: "app\(random.number(0 ... 4))", dialog: random.number(0 ... 4) == 0)
                        try await bench.onePass()
                    case 11: if let window = bench.windows.filter({ !$0.isClosed }).randomElement(using: &random) { bench.close(window); try await bench.onePass() }
                    case 12:
                        bench.setDisplays(bench.displays.count < displays.count ? displays : [random.pick(displays)])
                        try await bench.onePass()
                    default:
                        let places = Picture(bench).places
                        try await bench.lock()
                        for window in bench.windows.filter({ !$0.isClosed }).map(\.label).shuffled(using: &random) { try await bench.unlock([window]) }
                        #expect(Picture(bench).places == places)
                        await bench.pass(300) // Two windows of one app in the same corner look like tabs at first
                }
                try await bench.settle()
            }
            // A window that opened over another one of its app is held back for a moment: it may be a tab. And one that opened
            // right after a command has the keyboard for half a second before the model goes along
            await bench.pass(600)
            try await bench.onePass()
            let before = Picture(bench, hidden: false), saved = bench.save()
            // Two things a restart puts right. Upstream takes the same length off each window when a workspace gets
            // narrower, so a small one can end up with less than nothing. And a floating window stays off screen when its
            // display goes: macOS would move it, the bench doesn't
            let isBroken = !workspaceMenuArrangement().workspaces.allSatisfy { $0.tree?.leavesRoom ?? true }
                || bench.windows.contains { !$0.isClosed && $0.isFloating && $0.isInCorner && !$0.isHiddenInCorner && $0.nodeWorkspace?.isVisible == true }
            if isTraced { print("Round \(round):\n\(bench.log.text)\n\(before)\nRestart:") }
            // Commands have changed layouts. The host saves those by itself
            let layouts = Dictionary(uniqueKeysWithValues: (1 ... 9).map { ("\($0)", tilingLayout(of: "\($0)")) })
            var labels = bench.windows.filter { !$0.isClosed }.map(\.label)
            labels.shuffle(using: &random)
            try await bench.restart(crash: random.number(0 ... 1) == 0, finding: labels, {
                settings()
                workspaceMenuSetTilingLayouts(default: first, workspaces: layouts)
            })
            if isTraced { print("\(bench.log.text)\n\(Picture(bench, hidden: false))") }
            if isBroken {
                #expect(Picture(bench).places == before.places, "round \(round)")
            } else {
                #expect(Picture(bench, hidden: false) == before, "round \(round)")
                expectSame(bench.save(), saved, "round \(round)")
            }
            _ = try await visit(bench)
        }
        try await bench.finish()
    }
}

/// An app with one window, as a crash left it.
private final class LeftWindow: WriterApp, @unchecked Sendable { // One thread at a time: the one of its app
    let id: UInt32
    /// Nil when its app doesn't answer.
    var frame: Rect?
    var writes = 0
    init(_ id: UInt32, _ frame: Rect?) { (self.id, self.frame) = (id, frame) }

    var app: LeftApp { LeftApp(app: self, windows: [id]) }
    func readFlag(limit: Duration) -> AppReply<Bool> { frame == nil ? .silent : .answer(false) }
    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> { .answer(()) }
    func readFrame(_ window: UInt32, limit: Duration) -> AppReply<CGRect> { frame.map { .answer($0.cgRect) } ?? .silent }
    func raise(_ window: UInt32, limit: Duration) -> AppReply<Void> { .answer(()) }
    func setSize(_ window: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> {
        writes += 1
        frame?.width = size.width
        frame?.height = size.height
        return .answer(())
    }
    func setTopLeft(_ window: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        writes += 1
        frame?.topLeftX = topLeft.x
        frame?.topLeftY = topLeft.y
        return .answer(())
    }
}

extension LayoutShape {
    /// Every window has some width and height.
    var leavesRoom: Bool {
        switch self {
            case .slot: true
            case .tiles(_, let parts): parts.allSatisfy { $0.weight > 0 && $0.shape.leavesRoom }
            case .accordion(_, let children): children.allSatisfy(\.leavesRoom)
        }
    }
}
