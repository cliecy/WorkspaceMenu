@testable import AppBundle
import AppKit
import Common
import Strip
import Testing

// WorkspaceMenu: scrolling workspaces, state and mirror (workspaceMenu/StripWorkspace.swift).
@MainActor
@Suite(.serializedGlobally)
struct StripWorkspaceTest {
    init() async throws {
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true // The default
        resetClosedWindowsCache()
        try await enforceWorkspaceWindowModes() // Forgets which windows float by hand: other tests use the same ids
    }

    private func set(_ layout: WorkspaceMenuTilingLayout, _ ws: Workspace) {
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [ws.name: layout])
    }

    private func workspace(_ count: Int, focused: Int? = nil) -> Workspace {
        let ws = Workspace.get(byName: name)
        set(.scrolling, ws)
        for id in 0 ..< count { TestWindow.new(id: OpaqueWindowId(UInt64(id + 1)), parent: ws.rootTilingContainer) }
        if let focused { window(focused).markAsMostRecentChild() }
        ws.conformToLayout()
        return ws
    }

    private func window(_ id: Int) -> Window { Window.get(byId: OpaqueWindowId(UInt64(id))).orDie() }
    private func strip(_ ws: Workspace) -> ColumnStrip { strips[ws.name]!.strip }
    private func stacks(_ ws: Workspace) -> [[UInt64]] { strip(ws).columns.map(\.windows) }
    private func edit(_ ws: Workspace, _ body: (inout ColumnStrip) -> Void) {
        body(&strips[ws.name]!.strip)
        ws.conformToLayout()
    }

    /// Opens a window as AeroSpace does: next to the focused one, wherever that is.
    @discardableResult
    private func open(_ id: Int, _ ws: Workspace) -> Window {
        let near = ws.mostRecentWindowRecursive?.nearestAliveTilingParent()
        let new = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer)
        if let near { new.bind(to: near.parent, adaptiveWeight: WEIGHT_AUTO, index: near.index + 1) }
        return new
    }

    @Test func columnsStandSideBySideAndStacksInContainers() {
        let ws = workspace(4, focused: 2)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2), .window(3), .window(4)]))
        edit(ws) { $0.join(.right) }
        assertEquals(stacks(ws), [[1], [3, 2], [4]])
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(3), .window(2)]), .window(4)]))
        assertEquals(ws.mostRecentWindowRecursive?.windowId, 2)
    }

    @Test func aLoneStackIsTheRootItselfAndIsNotRebuiltEveryTime() {
        let ws = workspace(2, focused: 2)
        edit(ws) { $0.join(.left) }
        assertEquals(ws.rootTilingContainer.layoutDescription, .v_tiles([.window(1), .window(2)]))
        let before = ws.rootTilingContainer.nodesInOrder
        ws.normalizeContainers()
        ws.conformToLayout()
        #expect(ws.rootTilingContainer.nodesInOrder.elementsEqual(before, by: ===))
        open(3, ws)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)]))
    }

    @Test func aNewWindowIsAColumnRightOfTheFocusedOneAlsoBesideAStack() {
        let ws = workspace(3, focused: 2)
        edit(ws) { $0.join(.left) }
        window(1).markAsMostRecentChild()
        ws.conformToLayout()
        open(9, ws) // AeroSpace puts it into the stack
        ws.conformToLayout()
        assertEquals(stacks(ws), [[1, 2], [9], [3]])
        assertEquals(strip(ws).focusedWindow, 9)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.v_tiles([.window(1), .window(2)]), .window(9), .window(3)]))
    }

    @Test func aPortraitDisplayHasColumnsSideBySideToo() {
        config.defaultRootContainerOrientation = .auto
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: "Tall", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1080, height: 1920))]
        rearrangeMonitorsForTests()
        let ws = workspace(3)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        assertEquals(strip(ws).columns.map(\.width), [1, 1, 1])
        ws.normalizeContainers()
        assertEquals(ws.rootTilingContainer.orientation, .h)
    }

    @Test func aWindowThatFloatsOrGoesToFullscreenComesBackToItsPlace() {
        for id in 1 ... 4 {
            setUpWorkspacesForTests()
            config.enableNormalizationFlattenContainers = true
            let ws = workspace(4, focused: 3)
            edit(ws) { $0.join(.left); $0.resizeHeight(by: 0.1); $0.resize(by: 0.2) }
            window(id).markAsMostRecentChild()
            ws.conformToLayout()
            let before = strip(ws), tree = ws.rootTilingContainer.layoutDescription
            for leave in [{ $0.bindAsFloatingWindow(to: ws) }, { _ = $0.bind(to: ws.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST) }] as [(Window) -> Void] {
                leave(window(id))
                ws.conformToLayout()
                #expect(!strip(ws).contains(UInt64(id)) && strip(ws).away == [UInt64(id)])
                assertEquals(workspaceMenuSlotOrder(ws.name), before.order)
                window(id).bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                ws.conformToLayout()
                assertEquals(strip(ws).columns, before.columns)
                assertEquals(ws.rootTilingContainer.layoutDescription, tree)
            }
        }
    }

    @Test func aWindowMovedToAnotherWorkspaceTakesNoPlaceAlong() {
        let ws = workspace(3)
        let other = Workspace.get(byName: name + "2")
        window(2).bind(to: other.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        ws.conformToLayout()
        assertEquals(stacks(ws), [[1], [3]])
        #expect(strip(ws).away.isEmpty)
    }

    @Test func aFloatingWindowWithTheFocusLeavesTheStripAlone() {
        let ws = workspace(3, focused: 1)
        let floating = TestWindow.new(id: 9, parent: ws.floatingWindowsContainer)
        floating.markAsMostRecentChild()
        let before = strip(ws)
        ws.conformToLayout()
        assertEquals(strip(ws), before)
    }

    /// An app is slow, and its window comes while the user types elsewhere: the tree has it as its most recent window
    @Test func aWindowThatOpensInTheBackgroundDoesNotTakeTheFocus() {
        let ws = workspace(3)
        #expect(window(1).focusWindow())
        ws.conformToLayout()
        open(8, ws).markAsMostRecentChild()
        ws.conformToLayout()
        assertEquals(currentFocus.live.windowOrNil?.windowId, 1)
        assertEquals(strip(ws).focusedWindow, 1)
        assertEquals(stacks(ws), [[1], [8], [2], [3]])
    }

    /// Cmd+H and back: both windows of the app are tiled again one after the other, the focused one first
    @Test func anAppThatWasHiddenGetsItsColumnsAndTheFocusBack() {
        let ws = workspace(3)
        #expect(window(1).focusWindow())
        ws.conformToLayout()
        edit(ws) { $0.resize(by: 0.2) }
        let before = strip(ws)
        for id in [1, 2] { window(id).bind(to: ws.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST) }
        ws.conformToLayout()
        assertEquals(stacks(ws), [[3]])
        #expect(window(1).focusWindow())
        for id in [1, 2] { window(id).bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST) }
        ws.conformToLayout()
        assertEquals(strip(ws).columns, before.columns)
        assertEquals(strip(ws).focusedWindow, 1)
    }

    @Test func aMinimizedWindowKeepsColumnWidthAndStack() {
        for id in 1 ... 4 {
            setUpWorkspacesForTests()
            config.enableNormalizationFlattenContainers = true
            let ws = workspace(4, focused: 3)
            edit(ws) { $0.join(.left); $0.resizeHeight(by: 0.1); $0.resize(by: 0.2) }
            window(id).markAsMostRecentChild()
            ws.conformToLayout()
            let before = strip(ws).columns
            window(id).bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            ws.conformToLayout()
            #expect(!strip(ws).contains(UInt64(id)) && strip(ws).away == [UInt64(id)])
            Window.get(byId: OpaqueWindowId(UInt64(id)))?.bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            macosMinimizedWindowsContainer.children.first?.bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            ws.conformToLayout()
            assertEquals(strip(ws).columns, before)
        }
    }

    /// A pass over a hidden workspace, also one that rebuilds its tree, is no use of it
    @Test func aPassDoesNotChangeWhichWorkspaceWasUsedLast() {
        let hidden = workspace(3), used = Workspace.get(byName: name + "2")
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [hidden.name: .scrolling, used.name: .scrolling])
        TestWindow.new(id: 7, parent: used.rootTilingContainer)
        for (last, other) in [(used, hidden), (hidden, used)] {
            last.markAsMostRecentChild()
            conformWorkspaceLayouts()
            #expect(last.parent === other.parent && last.parent?.mostRecentChild === last)
            open(20 + other.rootTilingContainer.allLeafWindowsRecursive.count, other)
            last.markAsMostRecentChild()
            edit(other) { $0.join(.left) }
            conformWorkspaceLayouts()
            #expect(last.parent?.mostRecentChild === last)
        }
    }

    // MARK: Other layouts and back

    /// The place counts that the floating window had in the layout before, not the one in the strip of long ago
    @Test func aFloatingWindowComesBackWhereTheLastLayoutHadIt() {
        let ws = workspace(4)
        window(2).bindAsFloatingWindow(to: ws)
        ws.conformToLayout()
        set(.shaped(.columns), ws)
        ws.conformToLayout()
        swapWindows(mruDominant: window(1), window(4))
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [4, 2, 3, 1])
        set(.scrolling, ws)
        ws.conformToLayout()
        window(2).bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        ws.conformToLayout()
        assertEquals(stacks(ws), [[4], [2], [3], [1]])
    }

    @Test func theNextLayoutStartsFromTheOrderOfTheStripAndBackKeepsWidthsAndStacks() {
        let ws = workspace(4, focused: 3)
        edit(ws) { $0.join(.left); $0.resize(by: 0.1); $0.focus(4); $0.moveColumn(.left) }
        assertEquals(stacks(ws), [[1], [4], [2, 3]])
        let before = strip(ws)
        for layout in [.shaped(.columns), .shaped(.main), .free] as [WorkspaceMenuTilingLayout] {
            set(layout, ws)
            ws.conformToLayout()
            ws.conformToLayout()
            assertEquals(ws.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [1, 4, 2, 3])
            if layout != .free { assertEquals(workspaceMenuSlotOrder(ws.name), [1, 4, 2, 3]) }
            set(.scrolling, ws)
            ws.conformToLayout()
            assertEquals(strip(ws), before)
        }
    }

    @Test func whatChangedInAnotherLayoutCounts() {
        let ws = workspace(4, focused: 3)
        edit(ws) { $0.join(.left); $0.focus(1); $0.resize(by: 0.2) }
        set(.shaped(.columns), ws)
        ws.conformToLayout()
        swapWindows(mruDominant: window(1), window(4))
        window(2).unbindFromParent()
        open(8, ws)
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [4, 3, 1, 8])
        set(.scrolling, ws)
        ws.conformToLayout()
        assertEquals(stacks(ws), [[4], [3], [1], [8]])
        #expect(abs(strip(ws).columns[2].width - 0.7) < 1e-9 && strip(ws).away.isEmpty)
    }

    @Test func whatWasTiledByHandInBetweenCounts() {
        let ws = workspace(3, focused: 1)
        edit(ws) { $0.resize(by: 0.2) }
        let width = strip(ws).columns[0].width
        set(.free, ws)
        ws.conformToLayout()
        swapWindows(mruDominant: window(1), window(3))
        ws.conformToLayout()
        set(.scrolling, ws)
        ws.conformToLayout()
        assertEquals(stacks(ws), [[3], [2], [1]])
        assertEquals(strip(ws).columns[2].width, width)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(2), .window(1)]))
    }

    @Test func aWindowThatFloatsKeepsItsPlaceAcrossLayouts() {
        let ws = workspace(4)
        window(2).bindAsFloatingWindow(to: ws)
        ws.conformToLayout()
        set(.shaped(.columns), ws)
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [1, 2, 3, 4])
        set(.scrolling, ws)
        ws.conformToLayout()
        window(2).bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        ws.conformToLayout()
        assertEquals(stacks(ws), [[1], [2], [3], [4]])
    }

    @Test func keepLayoutOffAndOnGivesTheSameStrip() async throws {
        let ws = workspace(4, focused: 3)
        edit(ws) { $0.join(.left); $0.resize(by: 0.1) }
        let before = strip(ws)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [ws.name: .onDemand], tiling: [:])
        try await enforceWorkspaceWindowModes()
        conformWorkspaceLayouts()
        assertEquals(ws.floatingWindows.count, 4)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        cacheClosedWindowIfNeeded() // Test windows are known to the modes only through this cache
        try await enforceWorkspaceWindowModes()
        conformWorkspaceLayouts()
        assertEquals(strip(ws).columns, before.columns)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)]), .window(4)]))
    }

    @Test func floatingWindowsBecomeColumnsFromLeftToRight() async throws {
        let ws = Workspace.get(byName: name)
        set(.scrolling, ws)
        for (id, x) in [(1, 800), (2, 0), (3, 400)] {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.floatingWindowsContainer, rect: Rect(topLeftX: CGFloat(x), topLeftY: 0, width: 100, height: 100))
            recordNewWindowOrigin(OpaqueWindowId(UInt64(id)), .modeFloat)
        }
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        conformWorkspaceLayouts()
        assertEquals(stacks(ws), [[2], [3], [1]])
    }

    @Test func aCollectedWorkspaceStartsAfresh() {
        let ws = workspace(2)
        edit(ws) { $0.resize(by: 0.3) }
        window(1).unbindFromParent(); window(2).unbindFromParent()
        Workspace.garbageCollectUnusedWorkspaces()
        conformWorkspaceLayouts()
        #expect(strips.isEmpty)
    }

    // MARK: Random

    /// A command can name a tab that is behind another one, and right after a change of the tab it may still have the focus. Then `join-with` and
    /// `move` stopped a debug build and `split` the app. Seed 270918746.
    @Test(arguments: ["join-with left", "join-with right", "move left", "split vertical", "split opposite"]) func aTabBehindAnotherOneHasNoPlaceToChange(_ command: String) async throws {
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = false
        let root = Workspace.get(byName: "a").rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        let tab = TestWindow.new(id: 2, parent: stack)
        tab.lifeStatus = .invisible
        TestWindow.new(id: 3, parent: root)
        Workspace.get(byName: "a").normalizeContainers()
        #expect(tab.focusWindow())
        let before = root.layoutDescription
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue != 0 && result.stderr.joined().contains("tab behind"))
        #expect(root.layoutDescription == before)
    }

    /// 500 workspaces with 20 changes each: windows come and go, float, go to fullscreen, become background tabs and
    /// change workspace, commands bend the tree, the strip is edited and the layout changes. After every pass the tree
    /// and the strip hold the same windows in the same order, and a second pass changes nothing.
    /// WM_STRIP_SEED=<number> repeats a run, and WM_STRIP_LIVE=1 shows each change before its pass, for a crash.
    @Test func afterRandomChangesTreeAndStripAgree() async throws {
        let seed = ProcessInfo.processInfo.environment["WM_STRIP_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 0 ... 999_999_999)
        print("StripWorkspaceTest: WM_STRIP_SEED=\(seed)")
        let isLive = ProcessInfo.processInfo.environment["WM_STRIP_LIVE"] != nil
        var ranCommands = 0, compared = 0, stacked = 0, away = 0
        for sequence in 0 ..< UInt64(500) {
            setUpWorkspacesForTests()
            config.enableNormalizationFlattenContainers = sequence % 4 != 0
            config.enableNormalizationOppositeOrientationForNestedContainers = sequence % 3 != 0
            var random = BenchRandom(seed: seed &+ sequence)
            let names = ["a", "b"], commands = [
                "join-with left", "join-with down", "split vertical", "split horizontal", "layout tiles accordion", "layout horizontal vertical",
                "move left", "move right", "move up", "swap right", "flatten-workspace-tree", "balance-sizes", "focus left", "focus right", "focus down",
                "layout floating tiling", "move down", "move --boundaries all-monitors-outer-frame left", "move --boundaries all-monitors-outer-frame right",
                "join-with right", "resize smart +50", "resize smart -50", "resize height +80", "resize height -80", "resize width 700",
                "fullscreen", "fullscreen off", "swap left", "swap dfs-next --wrap-around", "swap --swap-focus down",
                "move-node-to-workspace a", "move-node-to-workspace --focus-follows-window b", "move-node-to-monitor right",
                "move-node-to-monitor --wrap-around next", "focus right && move left && join-with left", "layout accordion", "layout tiling vertical",
            ]
            if sequence % 2 == 1 {
                unsafe testMonitorInfos = [
                    makeTestMonitorInfo(id: 1, name: "Left", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)),
                    makeTestMonitorInfo(id: 2, name: "Right", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1080, height: 1920)),
                ]
                rearrangeMonitorsForTests()
            }
            var next = 1
            var layouts: [String: WorkspaceMenuTilingLayout] = ["a": .scrolling, "b": .scrolling]
            workspaceMenuSetTilingLayouts(default: .free, workspaces: layouts)
            for name in names { _ = Workspace.get(byName: name) }
            config.persistentWorkspaces = ["a", "b"]
            if sequence % 2 == 1 { _ = globalSortedMonitorInfos[1].setVisibleWorkspace(Workspace.get(byName: "b")) }
            _ = Workspace.get(byName: "a").focusWorkspace()
            var log: [String] = []
            for id in 1 ... 5 { open(id, Workspace.get(byName: "a")); next += 1 }
            conformWorkspaceLayouts()
            func fail(_ problem: String) { Issue.record("seed \(seed), sequence \(sequence): \(problem)\nafter \(log.joined(separator: ", "))") }
            for _ in 0 ..< 20 {
                let ws = Workspace.get(byName: random.pick(names)), other = Workspace.get(byName: random.pick(names))
                let windows = Workspace.all.flatMap(\.allLeafWindowsRecursive).sorted { $0.windowId.rawId < $1.windowId.rawId }
                let any = windows.isEmpty ? nil : random.pick(windows)
                switch random.number(0 ... 23) {
                    case 23: log.append("minimize \(any as Any)"); any?.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    case 0 ... 3: log.append("open \(next) on \(ws.name)"); open(next, ws); next += 1
                    case 4: log.append("close \(any as Any)"); any?.unbindFromParent()
                    case 5: log.append("float \(any as Any)"); if let any, let ws = any.nodeWorkspace { any.bindAsFloatingWindow(to: ws) }
                    case 6, 7: log.append("tile \(any as Any) on \(ws.name)"); any?.bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                    case 8: log.append("fullscreen \(any as Any)"); if let any, let ws = any.nodeWorkspace { any.bind(to: ws.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST) }
                    case 9: log.append("focus \(any as Any)"); _ = any?.focusWindow()
                    case 10: // A tab in the background, or back
                        if let any, any.parent is TilingContainer {
                            any.lifeStatus = any.lifeStatus.isInhabited ? .invisible : .alive
                            log.append("\(any) is \(any.lifeStatus)")
                        }
                    case 11, 12, 17...:
                        let raw = random.pick(commands)
                        log.append(raw)
                        // As every session does first
                        for name in names where layouts[name] != .scrolling { Workspace.get(byName: name).normalizeContainers() }
                        await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin)
                        layouts = layouts.reduce(into: layouts) { $0[$1.key] = tilingLayout(of: $1.key) }
                        ranCommands += 1
                        // Right after the command, before any layout pass
                        for name in names where layouts[name] == .scrolling && strips[name]?.isCurrent == true {
                            if let problem = disagreement(Workspace.get(byName: name)) { fail("right after the command, \(problem)"); return }
                        }
                    case 13, 14:
                        let number = random.number(0 ... 5)
                        log.append("strip edit \(number) on \(ws.name)")
                        switch number {
                            case 0, 1: strips[ws.name]?.strip.join(.left)
                            case 2: strips[ws.name]?.strip.move(.right)
                            case 3: strips[ws.name]?.strip.join(.right)
                            case 4: strips[ws.name]?.strip.flatten()
                            default: strips[ws.name]?.strip.move(.up)
                        }
                    case 15:
                        layouts[ws.name] = random.pick([.scrolling, .scrolling, .free, .shaped(.main), .shaped(.grid(stacked: nil)), .shaped(.maximize)])
                        log.append("\(ws.name) is \(layouts[ws.name]!)")
                        workspaceMenuSetTilingLayouts(default: .free, workspaces: layouts)
                    default: // Swapping trees as a command for windows of two workspaces does
                        log.append("swap \(any as Any)")
                        if let any, let second = other.rootTilingContainer.allLeafWindowsRecursive.first, any.parent is TilingContainer, any.lifeStatus.isInhabited, second.lifeStatus.isInhabited { swapWindows(mruDominant: any, second) }
                }
                if isLive { print("\(sequence): \(log.last ?? "") | \(names.map { Workspace.get(byName: $0).rootTilingContainer.layoutDescription })") }
                let focused = currentFocus.live // What has the focus is not always the most recent window of the tree
                let recent = names.map { name in
                    let ws = Workspace.get(byName: name)
                    return focused.workspace === ws && focused.windowOrNil?.nodeWorkspace === ws ? focused.windowOrNil : ws.mostRecentWindowRecursive
                }
                conformWorkspaceLayouts()
                for (index, name) in names.enumerated() where layouts[name] == .scrolling {
                    let ws = Workspace.get(byName: name), kept = strip(ws)
                    let tiled = ws.rootTilingContainer.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited }
                    if tiled.map(\.windowId.rawId) != kept.order { fail("the tree has \(tiled), the strip \(kept.order)"); return }
                    if let shape = kept.shape, !ws.rootTilingContainer.matches(shape, tiled) { fail("the tree is \(ws.rootTilingContainer.layoutDescription), the strip \(stacks(ws))"); return }
                    if ws.mostRecentWindowRecursive !== recent[index] { fail("the focus moved from \(recent[index] as Any) to \(ws.mostRecentWindowRecursive as Any)"); return }
                    if let recent = recent[index], kept.contains(recent.windowId.rawId), kept.focusedWindow != recent.windowId.rawId { fail("the strip has focus on \(kept.focusedWindow as Any), not \(recent)"); return }
                    if !Set(kept.away).isSubset(of: Set((ws.allLeafWindowsRecursive + macosMinimizedWindowsContainer.allLeafWindowsRecursive).map(\.windowId.rawId)).subtracting(kept.order)) { fail("a place for \(kept.away)"); return }
                    let nodes = ws.rootTilingContainer.nodesInOrder
                    conformWorkspaceLayouts()
                    if strip(ws) != kept { fail("a second pass changed the strip"); return }
                    if !ws.rootTilingContainer.nodesInOrder.elementsEqual(nodes, by: ===) { fail("a second pass rebuilt \(name)"); return }
                    compared += 1
                    stacked += kept.columns.contains { $0.windows.count > 1 } ? 1 : 0
                    away += kept.away.isEmpty ? 0 : 1
                }
            }
        }
        #expect(compared > 5000 && stacked > 500 && away > 500 && ranCommands > 2000, "\(compared) \(stacked) \(away) \(ranCommands)")
    }
}
