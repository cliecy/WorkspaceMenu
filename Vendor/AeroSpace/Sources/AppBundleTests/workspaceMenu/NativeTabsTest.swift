@testable import AppBundle
import AppKit
import Common
import Strip
import Testing

// WorkspaceMenu: a native macOS tab group counts as one window (workspaceMenu/NativeTabs.swift).
@MainActor
@Suite(.serializedGlobally)
final class NativeTabsTest {
    /// The window server: windows on some Space, and the frame of every window.
    private var shown: Set<UInt64>? = []
    private var frames: [OpaqueWindowId: CGRect] = [:]
    private var clock: TimeInterval = 100
    private var queries = 0
    private var frameQueries = 0
    private var focus: OpaqueWindowId = 0
    /// A window of a program the engine does not manage. The window server lists those too.
    private static let foreign: UInt64 = 99

    init() async throws {
        setUpWorkspacesForTests()
        nativeTabsServerForTests = NativeTabsServer(
            shown: { self.queries += 1; return self.shown },
            frames: { ids in self.frameQueries += 1; return self.frames.filter { ids.contains($0.key) } },
            now: { self.clock },
        )
    }

    private func window(_ id: OpaqueWindowId) -> Window? { Window.get(byId: id) }
    private func frame(_ x: CGFloat, _ width: CGFloat = 400) -> CGRect { CGRect(x: x, y: 30, width: width, height: 1000) }

    /// One engine refresh with `experimental-native-tabs` off, in the order of `runRefreshPass`: the
    /// focused window registers first, the model refreshes, closed windows leave the tree, windows seen for the first
    /// time join next to the focused one, every window is alive again, then the layout pass.
    private func refresh(shown now: Set<UInt64>?, closed: Set<OpaqueWindowId> = [], focus: OpaqueWindowId, after: TimeInterval = 0.05) async throws {
        clock += after
        shown = now
        if now?.contains(focus.rawId) == true { register(focus) }
        await refreshModel_nonCancellable()
        for id in closed { window(id)?.unbindFromParent() }
        for id in (now ?? []).sorted() where id != Self.foreign { register(OpaqueWindowId(id)) }
        for w in Workspace.all.flatMap(\.allLeafWindowsRecursive) { w.lifeStatus = .alive }
        try await layout()
    }

    private func layout() async throws {
        try await enforceWorkspaceWindowModes()
        conformWorkspaceLayouts()
        for workspace in Workspace.all { try await layOut(workspace) }
    }

    private func register(_ id: OpaqueWindowId) {
        if window(id) == nil {
            let ws = globalFocus.workspace
            if ws.floatsByMode {
                TabTestWindow.new(id: id, parent: ws.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO)
                recordNewWindowOrigin(id, .modeFloat)
            } else {
                let near = ws.mostRecentWindowRecursive?.nearestAliveTilingParent()
                let new = TabTestWindow.new(id: id, parent: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO)
                if let near { new.bind(to: near.parent, adaptiveWeight: WEIGHT_AUTO, index: near.index + 1) }
            }
        }
        if id != focus, shown?.contains(id.rawId) == true, id == pendingFocus { _ = window(id)?.focusWindow(); focus = id }
    }
    private var pendingFocus: OpaqueWindowId = 0

    private func go(_ now: Set<UInt64>?, closed: Set<OpaqueWindowId> = [], focus: OpaqueWindowId, after: TimeInterval = 0.05) async throws {
        pendingFocus = focus
        try await refresh(shown: now, closed: closed, focus: focus, after: after)
    }

    private func tiled(_ ws: Workspace) -> [OpaqueWindowId] {
        ws.rootTilingContainer.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited }.map(\.windowId)
    }

    private func floating(_ ws: Workspace) -> [OpaqueWindowId] {
        ws.floatingWindows.filter { $0.lifeStatus.isInhabited }.map(\.windowId)
    }

    private func widths(_ ws: Workspace) -> [Int] {
        ws.rootTilingContainer.inhabitedChildren.map { Int($0.getWeight(.h).rounded()) }
    }

    /// Chrome (1), a Ghostty tab group showing tab 2, and another window (3), with sizes the user chose.
    private func start(kept: Bool) async throws -> Workspace {
        let ws = Workspace.get(byName: name)
        _ = ws.focusWorkspace()
        workspaceMenuSetTilingLayouts(default: .free, workspaces: kept ? [ws.name: .shaped(.columns)] : [:])
        for id in 1 ... 3 { TabTestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer) }
        frames = [1: frame(0), 2: frame(400), 3: frame(800)]
        try await go([1, 2, 3], focus: 2)
        let total = widths(ws).reduce(0, +)
        for (id, width) in [1: 300, 2: 900, 3: total - 1200] { window(OpaqueWindowId(UInt64(id)))!.setWeight(.h, CGFloat(width)) }
        try await go([1, 2, 3], focus: 2)
        sizes = [300, 900, total - 1200]
        assertEquals(widths(ws), sizes)
        return ws
    }
    private var sizes: [Int] = []

    private func assertPlaces(_ ws: Workspace, _ ids: [OpaqueWindowId], sourceLocation: SourceLocation = #_sourceLocation) {
        assertEquals(tiled(ws), ids, sourceLocation: sourceLocation)
        assertEquals(widths(ws), sizes, sourceLocation: sourceLocation)
        // What the windows were really given
        assertEquals(ids.map { Int((window($0) as! TabTestWindow).lastFrame!.width.rounded()) }, sizes, sourceLocation: sourceLocation)
    }

    // MARK: Switching, opening and closing tabs

    @Test(arguments: [false, true]) func switchingTabsKeepsThePlaceAndSizes(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        var changed = 0
        workspaceMenuWorkspaceWindowsChanged = { _ in changed += 1 }
        frames[4] = frames[2]
        for _ in 0 ..< 3 {
            try await go([1, 4, 3], focus: 4) // First time: also what opening a tab looks like
            assertPlaces(ws, [1, 4, 3])
            assertEquals(globalFocus.windowOrNil?.windowId, 4)
            try await go([1, 2, 3], focus: 2)
            assertPlaces(ws, [1, 2, 3])
        }
        if kept { assertEquals(workspaceMenuSlotOrder(ws.name).prefix(3), [1, 2, 3]) }
        assertEquals(changed, 0) // Still the same windows for the host
    }

    @Test(arguments: [false, true]) func switchingInANestedContainerKeepsTheTree(kept: Bool) async throws {
        config.enableNormalizationFlattenContainers = true
        let ws = try await start(kept: false)
        if kept { workspaceMenuSetTilingLayouts(default: .free, workspaces: [ws.name: .shaped(.main)]) } else {
            let stack = TilingContainer(parent: ws.rootTilingContainer, adaptiveWeight: 900, .v, .tiles, index: INDEX_BIND_LAST)
            for id in [2, 3] as [OpaqueWindowId] { window(id)!.bind(to: stack, adaptiveWeight: 500, index: INDEX_BIND_LAST) }
        }
        try await go([1, 2, 3], focus: 2)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        assertEquals(tiled(ws), [1, 4, 3])
        let stack = ws.rootTilingContainer.inhabitedChildren.last as? TilingContainer
        assertEquals(stack?.inhabitedChildren.compactMap { ($0 as? Window)?.windowId }, [4, 3])
        assertEquals(stack?.orientation, .v)
    }

    @Test(arguments: [false, true]) func closingTheVisibleTabKeepsThePlace(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        // The window server has forgotten the closed tab. Its tile is a little larger than the terminal in it.
        let tile = window(2)!.lastAppliedLayoutPhysicalRect!.cgRect
        frames[2] = nil
        frames[4] = CGRect(x: tile.minX, y: tile.minY, width: tile.width - 9, height: tile.height - 12)
        try await go([1, 4, 3], closed: [2], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    /// The `close` command: the engine drops the tab and lays out without it before the next tab shows.
    @Test(arguments: [false, true]) func theNextTabComesBackToThePlaceAfterCloseCommand(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        await refreshModel_nonCancellable()
        window(2)!.unbindFromParent()
        await refreshModel_nonCancellable()
        shown = [1, 3]
        try await layout()
        assertEquals(tiled(ws), [1, 3])
        frames[4] = frames[2] // The window server may still know the closed tab
        try await go([1, 4, 3], focus: 4, after: 0.2)
        assertPlaces(ws, [1, 4, 3])
    }

    // MARK: In a scrolling workspace

    /// [1] [2 3], with sizes of their own.
    private func startScrolling() async throws -> Workspace {
        config.enableNormalizationFlattenContainers = true
        let ws = try await start(kept: false)
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [ws.name: .scrolling])
        try await go([1, 2, 3], focus: 2)
        strips[ws.name]!.strip.focus(3)
        strips[ws.name]!.strip.join(.left)
        strips[ws.name]!.strip.resizeHeight(by: 0.1)
        strips[ws.name]!.strip.resize(by: 0.2)
        try await go([1, 2, 3], focus: 2)
        return ws
    }

    private func assertStrip(_ ws: Workspace, _ expected: ColumnStrip, tab: OpaqueWindowId, sourceLocation: SourceLocation = #_sourceLocation) {
        var strip = strips[ws.name]!.strip
        #expect(strip.away.isEmpty, sourceLocation: sourceLocation)
        strip.renumber { $0 == tab.rawId ? 2 : $0 }
        assertEquals(strip.columns, expected.columns, sourceLocation: sourceLocation)
        assertEquals(tiled(ws), [1, tab, 3], sourceLocation: sourceLocation)
    }

    @Test func tabsKeepTheirPlaceInAStrip() async throws {
        let ws = try await startScrolling()
        let before = strips[ws.name]!.strip
        frames[4] = frames[2]
        for _ in 0 ..< 2 {
            try await go([1, 4, 3], focus: 4)
            assertStrip(ws, before, tab: 4)
            try await go([1, 2, 3], focus: 2)
            assertStrip(ws, before, tab: 2)
        }
        frames[2] = nil
        frames[4] = window(2)!.lastAppliedLayoutPhysicalRect!.cgRect
        try await go([1, 4, 3], closed: [2], focus: 4)
        assertStrip(ws, before, tab: 4)
    }

    @Test func theNextTabComesBackToThePlaceInAStripAfterCloseCommand() async throws {
        let ws = try await startScrolling()
        let before = strips[ws.name]!.strip
        await refreshModel_nonCancellable()
        window(2)!.unbindFromParent()
        await refreshModel_nonCancellable()
        shown = [1, 3]
        try await layout()
        assertEquals(strips[ws.name]!.strip.order, [1, 3])
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4, after: 0.2)
        assertStrip(ws, before, tab: 4)
    }

    @Test func theNewTabSeenBeforeTheOldOneLeavesDrawsNoColumnInAStrip() async throws {
        let ws = try await startScrolling()
        let before = strips[ws.name]!.strip
        frames[4] = frames[2]
        try await go([1, 2, 4, 3], focus: 4)
        assertEquals(strips[ws.name]!.strip.order, [1, 2, 3])
        try await go([1, 4, 3], focus: 4)
        assertStrip(ws, before, tab: 4)
    }

    // MARK: Tabs that arrive slightly apart

    @Test(arguments: [false, true]) func theNewTabSeenBeforeTheOldOneLeavesDrawsNoColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[4] = frames[2]
        try await go([1, 2, 4, 3], focus: 4)
        assertPlaces(ws, [1, 2, 3]) // As it was
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    @Test(arguments: [false, true]) func theOldTabLeavingBeforeTheNewOneShowsKeepsThePlace(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        try await go([1, 3], focus: 1)
        assertPlaces(ws, [1, 2, 3]) // As it was
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4, after: 0.4)
        assertPlaces(ws, [1, 4, 3])
    }

    /// The engine registers no new window while the mouse button is down.
    @Test(arguments: [false, true]) func aSlowClickOnATabKeepsThePlace(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        for _ in 0 ..< 4 { try await go([1, 3], focus: 2, after: 0.8) }
        assertPlaces(ws, [1, 2, 3])
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    @Test func aNewWindowOnTopOfAnotherJoinsAfterAMoment() async throws {
        let ws = try await start(kept: false)
        frames[4] = frames[2]
        try await go([1, 2, 4, 3], focus: 4)
        assertEquals(tiled(ws), [1, 2, 3])
        try await go([1, 2, 4, 3], focus: 4, after: 0.3)
        assertEquals(tiled(ws).count, 4)
    }

    @Test func anOrdinaryNewWindowJoinsAtOnce() async throws {
        let ws = try await start(kept: true)
        frames[4] = frame(420)
        try await go([1, 2, 4, 3], focus: 4)
        assertEquals(tiled(ws), [1, 2, 3, 4])
    }

    // MARK: Two tabs one right after the other

    /// The window server has the windows of the app, also those that nobody knows.
    private func hasAll() {
        nativeTabsServerForTests!.windows = { _ in Dictionary(uniqueKeysWithValues: self.frames.map { ($0, ($1, self.shown!.contains($0.rawId))) }) }
    }

    /// The first one is behind the second before any pass has seen it.
    @Test(arguments: [false, true]) func aTabThatNoPassHasSeenLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        (frames[4], frames[5]) = (frames[2], frames[2])
        TabTestWindow.new(id: 4, parent: kept ? ws.rootTilingContainer : window(2)!.parent!)
        try await go([1, 5, 3], focus: 5)
        assertPlaces(ws, [1, 5, 3])
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
        try await go([1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
    }

    /// The first one was seen on top of the old one, and both are behind the second when the next pass comes.
    @Test(arguments: [false, true]) func aTabThatWasHeldBackLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        (frames[4], frames[5]) = (frames[2], frames[2])
        try await go([1, 2, 4, 3], focus: 4)
        assertPlaces(ws, [1, 2, 3])
        try await go([1, 5, 3], focus: 5)
        assertPlaces(ws, [1, 5, 3])
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    @Test(arguments: [false, true]) func threeTabsAtOnceLeaveNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        for id in 4 ... 6 as ClosedRange<UInt64> { frames[OpaqueWindowId(id)] = frames[2] }
        try await go([1, 2, 4, 5, 3], focus: 5)
        assertPlaces(ws, [1, 2, 3])
        try await go([1, 6, 3], focus: 6)
        assertPlaces(ws, [1, 6, 3])
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    /// A new tab, and back to the one before it before any pass has seen the new one.
    @Test(arguments: [false, true]) func aNewTabThatIsLeftAtOnceLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        frames[4] = frames[2]
        TabTestWindow.new(id: 4, parent: kept ? ws.rootTilingContainer : window(2)!.parent!)
        try await go([1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    /// The same, and a pass has seen the new one on top of the old one.
    @Test(arguments: [false, true]) func aTabThatWasHeldBackAndIsLeftLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        frames[4] = frames[2]
        try await go([1, 2, 4, 3], focus: 4)
        assertPlaces(ws, [1, 2, 3])
        try await go([1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
    }

    /// An ordinary window, exactly on top of another one of its app, and not on a Space yet. It has its tile as soon as it is there.
    @Test(arguments: [false, true]) func aNewWindowOnTopOfAnotherThatIsNotOnASpaceYetJoins(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        frames[4] = frames[2]
        TabTestWindow.new(id: 4, parent: window(2)!.parent!, adaptiveWeight: WEIGHT_AUTO)
        try await go([1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
        try await go([1, 2, 4, 3], focus: 4)
        assertEquals(Set(tiled(ws)), [1, 2, 3, 4])
    }

    /// A window has just closed, and the one that is in its place now gets a new tab. That isn't the next tab of the closed one.
    @Test(arguments: [false, true]) func aNewTabWhereAWindowHasJustClosedLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        try await go([2, 3], closed: [1], focus: 2)
        assertEquals(tiled(ws), [2, 3])
        (frames[2], frames[4]) = (frames[1], frames[1])
        try await go([4, 3], focus: 4)
        assertEquals(tiled(ws), [4, 3])
        try await go([2, 3], focus: 2)
        assertEquals(tiled(ws), [2, 3])
    }

    /// A new window gets another tab at once, and its app is so slow that the first tab becomes known when the second one is in its tile.
    @Test(arguments: [false, true]) func aTabThatBecomesKnownLateLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[5] = CGRect(x: 100, y: 100, width: 700, height: 500)
        frames[4] = frames[5]
        try await go([1, 2, 3, 5], focus: 5)
        assertEquals(Set(tiled(ws)), [1, 2, 3, 5])
        frames[5] = CGRect(x: 1440, y: 0, width: 480, height: 1080)
        TabTestWindow.new(id: 4, parent: ws.rootTilingContainer)
        try await go([1, 2, 3, 5], focus: 5)
        assertEquals(Set(tiled(ws)), [1, 2, 3, 5])
    }

    /// The second one isn't known yet when the pass comes. Only the window server has it.
    @Test(arguments: [false, true]) func aTabBehindOneThatNobodyKnowsYetLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        hasAll()
        (frames[4], frames[OpaqueWindowId(Self.foreign)]) = (frames[2], frames[2])
        TabTestWindow.new(id: 4, parent: kept ? ws.rootTilingContainer : window(2)!.parent!)
        try await go([1, 3, Self.foreign], focus: 4)
        assertPlaces(ws, [1, 4, 3])
        (frames[OpaqueWindowId(Self.foreign)], frames[5]) = (nil, frames[2])
        try await go([1, 5, 3], focus: 5)
        assertPlaces(ws, [1, 5, 3])
        try await go([1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
    }

    /// There was no window on this workspace before the first one. It has the place, and the second one takes it.
    @Test func aTabBehindOneThatNobodyKnowsYetKeepsTheOnlyPlace() async throws {
        frames = [9: frame(0)]
        TabTestWindow.new(id: 9, parent: Workspace.get(byName: "other").rootTilingContainer)
        try await go([9], focus: 9)
        hasAll()
        let ws = Workspace.get(byName: name)
        _ = ws.focusWorkspace()
        (frames[4], frames[OpaqueWindowId(Self.foreign)]) = (frame(400), frame(400))
        TabTestWindow.new(id: 4, parent: ws.rootTilingContainer)
        try await go([9, Self.foreign], focus: 4)
        assertEquals(tiled(ws), [4])
        (frames[OpaqueWindowId(Self.foreign)], frames[5]) = (nil, frame(400))
        try await go([9, 5], focus: 5)
        assertEquals(tiled(ws), [5])
    }

    // MARK: Merging and dragging out

    @Test(arguments: [false, true]) func mergingWindowsLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[3] = frames[2]
        try await go([1, 2], focus: 2)
        assertPlaces(ws, [1, 2, 3]) // Not sure yet
        try await go([1, 2], focus: 2, after: 0.3)
        assertEquals(tiled(ws), [1, 2])
        assertEquals(Set(workspaceMenuWindowPlacements().map(\.id)), [1, 2])
        // Selecting the merged tab
        try await go([1, 3], focus: 3)
        assertEquals(tiled(ws), [1, 3])
    }

    /// Its app is slow or refuses us. It is most likely a tab all the same, and an empty column would stay until it answers.
    @Test(arguments: [false, true]) func aTabWhoseAppSaysNothingLeavesNoEmptyColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        (window(3) as! TabTestWindow).saysNothing = true
        frames[3] = frames[2]
        try await go([1, 2], focus: 2)
        try await go([1, 2], focus: 2, after: 0.3)
        assertEquals(tiled(ws), [1, 2])
    }

    /// The window went behind another tab before a pass had seen it, or was merged into another one. It can't have the keyboard.
    @Test(arguments: [false, true]) func theFocusLeavesAWindowThatBecameABackgroundTab(kept: Bool) async throws {
        _ = try await start(kept: kept)
        #expect(globalFocus.windowOrNil === window(2))
        frames[3] = frames[2]
        pendingFocus = 0 // macOS has said nothing yet
        for _ in 0 ..< 3 { try await refresh(shown: [1, 3], focus: 0, after: 0.2) }
        #expect(NativeTabs.shared.isBackgroundTab(2) && globalFocus.windowOrNil === window(3))
    }

    @Test(arguments: [false, true]) func draggingATabOutAddsOneWindow(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        frames[4] = frame(500)
        try await go([1, 2, 4, 3], focus: 4)
        assertEquals(Set(tiled(ws)), [1, 2, 3, 4])
        assertEquals(tiled(ws).count, 4)
        // The two are separate now: closing one does not touch the other.
        try await go([1, 4, 3], closed: [2], focus: 4, after: 2)
        assertEquals(Set(tiled(ws)), [1, 3, 4])
    }

    /// A tab that was behind is in front again, and the window server still has the other one, too.
    @Test(arguments: [false, true]) func aTabSelectedAgainBeforeTheOtherOneLeavesDrawsNoColumn(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        assertPlaces(ws, [1, 4, 3])
        try await go([1, 2, 4, 3], focus: 2)
        assertPlaces(ws, [1, 4, 3]) // As it was
        try await go([1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
    }

    /// Its app was late with a request for the tab in the background, and moves it when it is in front again.
    @Test(arguments: [false, true]) func aTabThatIsSelectedAgainTakesThePlaceWhereverItIs(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        for corner in [1919, 1500] as [CGFloat] {
            frames[2] = CGRect(x: corner, y: 1079, width: 400, height: 1000)
            try await go([1, 2, 3], focus: 2)
            assertPlaces(ws, [1, 2, 3])
            try await go([1, 4, 3], focus: 4)
            assertPlaces(ws, [1, 4, 3])
        }
    }

    @Test func twoGroupsOfOneAppSwitchingAtOnceKeepTheirPlaces() async throws {
        let ws = try await start(kept: true)
        frames[4] = frames[2]
        frames[5] = frames[3]
        try await go([1, 5, 4], focus: 4)
        assertPlaces(ws, [1, 4, 5])
    }

    // MARK: Floating, on-demand, other workspaces, undo, saved places

    @Test func aFloatingTabGroupStaysFloating() async throws {
        let ws = try await start(kept: false)
        window(2)!.bindAsFloatingWindow(to: ws)
        recordExplicitFloating(2)
        window(2)!.lastFloatingSize = CGSize(width: 400, height: 1000)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        assertEquals(tiled(ws), [1, 3])
        assertEquals(floating(ws), [4])
        assertEquals(window(4)!.lastFloatingSize, CGSize(width: 400, height: 1000))
        assertEquals(globalFocus.windowOrNil?.windowId, 4)
    }

    private func onDemand() async throws -> Workspace {
        let ws = Workspace.get(byName: name)
        _ = ws.focusWorkspace()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [ws.name: .onDemand])
        for id in 1 ... 2 {
            TabTestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.floatingWindowsContainer)
        }
        frames = [1: frame(0), 2: frame(400)]
        try await go([1, 2], focus: 2)
        return ws
    }

    @Test func aTabSwitchIsNotANewWindowOnDemand() async throws {
        let ws = try await onDemand()
        var added = 0
        workspaceMenuOnDemandWindowAdded = { _ in added += 1 }
        frames[4] = frames[2]
        try await go([1, 4], focus: 4)
        try await go([1, 2], focus: 2)
        assertEquals(added, 0)
        assertEquals(floating(ws).count, 2)
        frames[5] = frame(50)
        try await go([1, 2, 5], focus: 5)
        assertEquals(added, 1) // A real one still counts
    }

    @Test func undoFramesMoveTheTabGroupWhicheverTabShows() async throws {
        let ws = try await onDemand()
        frames[4] = frames[2]
        try await go([1, 4], focus: 4)
        assertEquals(NativeTabs.shared.showing(2), 4)
        assertEquals(NativeTabs.shared.showing(1), 1)
        let undo = CGRect(x: 7, y: 40, width: 300, height: 200)
        assertEquals(workspaceMenuSetFrames([2: undo], workspace: ws.name), 1)
        assertEquals((window(4) as! TabTestWindow).lastFrame, undo)
        assertNil((window(2) as! TabTestWindow).lastFrame)
        assertFalse(workspaceMenuFramesHidden([2], workspace: ws.name))
        // Tab 2 closed while in the background: its frames still mean this window.
        try await go([1, 4], closed: [2], focus: 4)
        assertEquals(NativeTabs.shared.showing(2), 4)
    }

    @Test func aTabGroupMovedToAnotherWorkspaceTakesItsTabsAlong() async throws {
        let ws = try await start(kept: false)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        let other = Workspace.get(byName: name + "-other")
        window(4)!.bind(to: other.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        _ = other.focusWorkspace()
        try await go([1, 4, 3], focus: 4)
        assertTrue(window(2)!.nodeWorkspace === other) // No forgotten tab keeps a workspace alive
        try await go([1, 2, 3], focus: 2)
        assertEquals(tiled(ws), [1, 3])
        assertEquals(tiled(other), [2])
    }

    @Test func backgroundTabsAreNotWindowsToSaveOrRestore() async throws {
        _ = try await start(kept: true)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        assertEquals(Set(workspaceMenuWindowPlacements().map(\.id)), [1, 3, 4])
    }

    // MARK: Never a background tab

    @Test(arguments: [false, true]) func windowsOnAnotherSpaceOrInFullscreenKeepTheirPlace(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        // 2 and 3 have the same frame, and 3 is on another Space: the window server still lists it.
        frames[3] = frames[2]
        for _ in 0 ..< 4 { try await go([1, 2, 3], focus: 2, after: 0.3) }
        assertPlaces(ws, [1, 2, 3])
        // 3 is entering native fullscreen and for a moment on no Space.
        (window(3) as! TabTestWindow).isMacosFullscreenForTest = true
        for _ in 0 ..< 4 { try await go([1, 2], focus: 2, after: 0.3) }
        assertPlaces(ws, [1, 2, 3])
    }

    @Test func onlyTheVisibleTabOfAFullscreenWindowIsListed() async throws {
        let ws = try await start(kept: false)
        window(2)!.enterNativeSpace(on: ws)
        try await go([1, 2, 3], focus: 2)
        TabTestWindow.new(id: 4, parent: ws.macOsNativeFullscreenWindowsContainer)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        assertTrue(NativeTabs.shared.isBackgroundTab(2))
        assertFalse(NativeTabs.shared.isBackgroundTab(4))
        assertEquals(tiled(ws), [1, 3])
        // The window leaves fullscreen: both tabs are back on the desktop, one of them showing.
        for id in [2, 4] as [OpaqueWindowId] { window(id)!.bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST) }
        try await go([1, 4, 3], focus: 4)
        assertEquals(tiled(ws), [1, 3, 4])
    }

    // MARK: Recovering

    @Test(arguments: [false, true]) func aWindowMarkedByMistakeIsBackInItsPlace(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[3] = frames[2]
        try await go([1, 3], focus: 1)
        try await go([1, 3], focus: 1, after: 0.3)
        assertEquals(tiled(ws), [1, 3])
        try await go([1, 2, 3], focus: 1, after: 3)
        assertPlaces(ws, [1, 2, 3])
    }

    @Test(arguments: [false, true]) func everyWindowBrieflyOnNoSpaceChangesNothing(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        // Waking or reconnecting a display: the window server lists none of our windows for a while.
        for _ in 0 ..< 5 { try await go([99], focus: 2, after: 0.4) }
        assertPlaces(ws, [1, 2, 3])
        // They come back one by one, in any order.
        try await go([99, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
        try await go([99, 1, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
        try await go([99, 1, 2, 3], focus: 2)
        assertPlaces(ws, [1, 2, 3])
    }

    /// As with "Maximize all". The first one that is back must not count as a tab that took the place of the other one.
    @Test(arguments: [false, true]) func windowsInTheSamePlaceComeBackOneByOne(kept: Bool) async throws {
        let ws = try await start(kept: kept)
        frames[3] = frames[1]
        try await go([1, 2, 3], focus: 1)
        for _ in 0 ..< 2 { try await go([99], focus: 1, after: 0.4) }
        try await go([99, 3], focus: 1)
        assertPlaces(ws, [1, 2, 3])
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        try await go([99, 1, 2, 3], focus: 1)
        assertPlaces(ws, [1, 2, 3])
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func aStartingAppsWindowNotYetOnASpaceKeepsItsPlace() async throws {
        let ws = try await start(kept: true)
        TabTestWindow.new(id: 4, parent: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO)
        frames[4] = frame(100)
        try await go([1, 2, 3], focus: 2)
        try await go([1, 2, 3], focus: 2, after: 0.4)
        assertEquals(tiled(ws), [1, 2, 3, 4])
        try await go([1, 2, 3, 4], focus: 4)
        assertEquals(tiled(ws), [1, 2, 3, 4])
    }

    @Test(arguments: [false, true]) func aFailedQueryBehavesAsBefore(empty: Bool) async throws {
        let ws = try await start(kept: false)
        frames[4] = frames[2]
        try await go([1, 4, 3], focus: 4)
        shown = empty ? [] : nil
        pendingFocus = 4
        try await refresh(shown: shown, focus: 4)
        assertEquals(Set(tiled(ws)), [1, 2, 3, 4]) // Every window counts, as without this
        try await go([1, 4, 3], focus: 4)
        assertEquals(Set(tiled(ws)), [1, 3, 4]) // The group is remembered
    }

    @Test func oneQueryPerPassAndFramesOnlyWhenNeeded() async throws {
        _ = try await start(kept: true)
        queries = 0
        frameQueries = 0
        for _ in 0 ..< 5 { try await go([1, 2, 3], focus: 2) }
        assertEquals(queries, 5)
        assertEquals(frameQueries, 0)
    }
}

private final class TabTestWindow: Window {
    var isMacosFullscreenForTest = false
    /// About whether it is in full screen or in the Dock.
    var saysNothing = false
    private(set) var lastFrame: CGRect?

    @discardableResult
    @MainActor static func new(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat = 1) -> TabTestWindow {
        let window = TabTestWindow(id: id, TestApp.shared, lastFloatingSize: nil, parent: parent, adaptiveWeight: adaptiveWeight, index: INDEX_BIND_LAST)
        TestApp.shared._windows.append(window)
        return window
    }

    override func nativeFocus() {}
    override func getTitle(_ cm: CancellationMode) async throws -> String { "\(windowId)" }
    override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { Rect(topLeftX: 0, topLeftY: 0, width: 100, height: 100) }
    override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { CGSize(width: 100, height: 100) }
    override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { isMacosFullscreenForTest }
    override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        saysNothing ? nil : try await super.getMacosWindowNativeState(cm)
    }
    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        guard let topLeft, let size else { return }
        lastFrame = CGRect(x: topLeft.x, y: topLeft.y, width: size.width, height: size.height)
    }
}

@Suite struct AppNoticesTest {
    private func all(_ result: ResOrTimeout<[Int]>) -> [Int]? { if case .succ(let all) = result { all } else { nil } }

    /// An app that refuses the notice about its main window, or answers late, keeps the others. Without them it would not be managed.
    @Test func theExtraNoticeCostsNothing() {
        #expect(all(MacApp.withExtra(.succ([1, 2])) { .succ([3]) }) == [1, 2, 3])
        #expect(all(MacApp.withExtra(.succ([1, 2])) { .succ([]) }) == [1, 2])
        #expect(all(MacApp.withExtra(.succ([1, 2])) { .timeout }) == [1, 2])
    }

    @Test func nobodyAsksForMoreWithoutTheOthers() {
        #expect(all(MacApp.withExtra(.succ([])) { Issue.record("asked"); return .succ([3]) }) == [])
        #expect(all(MacApp.withExtra(.timeout) { Issue.record("asked"); return .succ([3]) }) == nil)
    }
}
