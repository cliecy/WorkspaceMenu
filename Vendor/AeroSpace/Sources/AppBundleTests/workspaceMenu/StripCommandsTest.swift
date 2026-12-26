@testable import AppBundle
import AppKit
import Common
import Strip
import Testing

// WorkspaceMenu: commands in a scrolling workspace (workspaceMenu/StripCommands.swift). What the same commands do in
// the other layouts is in LayoutCommandsUnchangedTest.
@MainActor
@Suite(.serializedGlobally)
final class StripCommandsTest {
    private var refused: [WorkspaceMenuStripRefusal] = []

    init() async throws {
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true // The default
        resetClosedWindowsCache()
        try await enforceWorkspaceWindowModes()
        workspaceMenuActionHandler = nil
        workspaceMenuStripRefused = { [unowned self] in refused.append($0) }
    }

    isolated deinit {
        workspaceMenuStripRefused = nil
        workspaceMenuActionHandler = nil
    }

    private func id(_ id: Int) -> OpaqueWindowId { OpaqueWindowId(UInt64(id)) }
    private func window(_ id: Int) -> Window { Window.get(byId: self.id(id)).orDie() }
    private func strip(_ ws: Workspace) -> ColumnStrip { strips[ws.name]!.strip }
    private func stacks(_ ws: Workspace) -> [[UInt64]] { strip(ws).columns.map(\.windows) }
    private func widths(_ ws: Workspace) -> [Double] { strip(ws).columns.map { ($0.width * 1000).rounded() / 1000 } }

    /// The columns as given, with the focus on one window. The first window opened is 1.
    private func workspace(_ columns: [[Int]], focused: Int, _ name: String = #function) -> Workspace {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetTilingLayouts(default: .scrolling, workspaces: [:])
        for id in columns.joined() { TestWindow.new(id: self.id(id), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        for stack in columns {
            for id in stack.dropFirst() {
                ws.editStrip { $0.act(on: UInt64(id)) { $0.join(.left) } }
            }
        }
        _ = window(focused).focusWindow()
        ws.conformToLayout()
        assertEquals(stacks(ws), columns.map { $0.map(UInt64.init) })
        return ws
    }

    /// Runs a command the way a key does, and checks that tree, strip and focus agree at once.
    @discardableResult
    private func run(_ raw: String, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        let result = await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin)
        for ws in Workspace.all where ws.scrolls {
            if let problem = disagreement(ws) { Issue.record("\(raw): \(problem)", sourceLocation: sourceLocation) }
        }
        return result.exitCode.rawValue == 0
    }

    private func twoDisplays(rightIsUpright: Bool = false) {
        unsafe testMonitorInfos = [
            makeTestMonitorInfo(id: 1, name: "Left", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)),
            makeTestMonitorInfo(id: 2, name: "Right", rect: Rect(topLeftX: 1920, topLeftY: 0, width: rightIsUpright ? 1080 : 1920, height: rightIsUpright ? 1920 : 1080)),
        ]
        rearrangeMonitorsForTests()
    }

    // MARK: Focus

    @Test func focusGoesThroughColumnsAndStacks() async {
        let ws = workspace([[1], [2, 3], [4]], focused: 1)
        for (command, expected) in [("focus right", 3), ("focus up", 2), ("focus right", 4), ("focus left", 2), ("focus down", 3), ("focus left", 1)] {
            #expect(await run(command))
            assertEquals(globalFocus.windowOrNil?.windowId, id(expected))
            assertEquals(strip(ws).focusedWindow, UInt64(expected))
        }
        #expect(await run("focus --boundaries-action fail left") == false)
        assertEquals(refused, [])
    }

    @Test func focusScrollsTheView() async {
        let ws = workspace([[1], [2], [3], [4]], focused: 1)
        assertEquals(strip(ws).offset, 0)
        await run("focus --boundaries-action wrap-around-the-workspace left")
        assertEquals(strip(ws).focusedWindow, 4)
        assertEquals(strip(ws).offset, 1)
    }

    // MARK: Move, join, swap

    @Test func moveGoesThroughTheStripAndOutOfAStackFirst() async {
        let ws = workspace([[1], [2, 3], [4]], focused: 3)
        await run("move up")
        assertEquals(stacks(ws), [[1], [3, 2], [4]])
        await run("move left")
        assertEquals(stacks(ws), [[1], [3], [2], [4]])
        await run("move left")
        assertEquals(stacks(ws), [[3], [1], [2], [4]])
        #expect(await run("move left")) // The end: like `stop`, and no container of its own
        assertEquals(stacks(ws), [[3], [1], [2], [4]])
        #expect(await run("move --boundaries-action fail left") == false)
        await run("move right")
        assertEquals(stacks(ws), [[1], [3], [2], [4]])
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
        assertEquals(tilingLayout(of: ws.name), .scrolling)
    }

    @Test func moveCrossesToTheNextDisplayAtTheEndAndStraightBack() async {
        twoDisplays()
        let left = workspace([[1], [2, 3]], focused: 3), right = Workspace.get(byName: "right")
        TestWindow.new(id: 7, parent: right.rootTilingContainer)
        TestWindow.new(id: 8, parent: right.rootTilingContainer)
        #expect(right.focusWorkspace() && globalSortedMonitorInfos[1].setVisibleWorkspace(right))
        right.conformToLayout()
        window(8).markAsMostRecentChild()
        #expect(left.focusWorkspace())
        await run("resize width +192")
        let width = widths(left)[1]
        let key = "move --boundaries all-monitors-outer-frame"
        await run("\(key) right") // Out of the stack first
        assertEquals(stacks(left), [[1], [2], [3]])
        assertEquals(stacks(right), [[7], [8]])
        await run("\(key) right")
        assertEquals(stacks(left), [[1], [2]])
        assertEquals(stacks(right), [[3], [7], [8]]) // At the side it comes from, though 8 had the focus
        assertEquals(widths(right), [width, 0.5, 0.5])
        #expect(globalFocus.windowOrNil?.windowId == 3 && globalFocus.workspace === right)
        await run("\(key) left")
        assertEquals(stacks(left), [[1], [2], [3]])
        assertEquals(widths(left)[2], width)
        assertEquals(stacks(right), [[7], [8]])
    }

    @Test func aWindowBesideTheFocusMovesWithoutTakingTheFocus() async {
        let ws = workspace([[1], [2], [3]], focused: 1)
        #expect(await run("move --window-id 3 left"))
        assertEquals(stacks(ws), [[1], [3], [2]])
        #expect(globalFocus.windowOrNil?.windowId == 1 && strip(ws).focusedWindow == 1)
        await run("join-with --window-id 2 left")
        assertEquals(stacks(ws), [[1], [3, 2]])
        #expect(globalFocus.windowOrNil?.windowId == 1)
    }

    @Test func joinPutsAWindowIntoTheNextColumnAndNeverLeavesScrolling() async {
        let ws = workspace([[1], [2], [3]], focused: 2)
        await run("join-with left")
        assertEquals(stacks(ws), [[1, 2], [3]])
        await run("join-with right")
        assertEquals(stacks(ws), [[1], [3, 2]])
        #expect(await run("join-with right") == false) // The end: plain to see
        assertEquals(refused, [])
        #expect(await run("join-with up") == false)
        assertEquals(refused, [.joinsSideways])
        assertEquals(stacks(ws), [[1], [3, 2]])
        assertEquals(tilingLayout(of: ws.name), .scrolling)
    }

    @Test func joinSaysWhenTheWindowsAreTooTall() async {
        let ws = workspace([[1], [2]], focused: 2)
        smallestSizes = [1: CGSize(width: 100, height: 700), 2: CGSize(width: 100, height: 700)]
        defer { smallestSizes = [:] }
        #expect(await run("join-with left") == false)
        assertEquals(refused, [.tooTall])
        assertEquals(stacks(ws), [[1], [2]])
    }

    @Test func swapTradesPlacesAndSizes() async {
        let ws = workspace([[1], [2, 3], [4]], focused: 1)
        await run("resize width +192")
        let before = widths(ws)
        await run("swap right")
        assertEquals(stacks(ws), [[3], [2, 1], [4]]) // 3 was the last one used in its stack
        assertEquals(widths(ws), before)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        await run("swap --swap-focus dfs-next")
        assertEquals(stacks(ws), [[3], [2, 4], [1]])
        assertEquals(globalFocus.windowOrNil?.windowId, 4)
    }

    @Test func droppingAWindowOnAnotherOneTradesPlaces() async {
        let ws = workspace([[1], [2, 3]], focused: 1)
        swapWindows(mruDominant: window(1), window(2)) // What the mouse calls
        #expect(disagreement(ws, focusToo: false) == nil)
        assertEquals(stacks(ws), [[2], [1, 3]])
        await refreshModel_nonCancellable()
        #expect(disagreement(ws) == nil)
    }

    /// On another display it goes to the side of that column the mouse is on, with its own width.
    @Test func droppingAWindowBesideAColumnOfTheOtherDisplay() async {
        for before in [true, false] {
            let ws = workspace([[1], [2]], focused: 2, "from \(before)"), other = workspace([[7], [8], [9]], focused: 9, "to \(before)")
            _ = window(2).focusWindow()
            await run("resize width +192")
            let width = widths(ws)[1], brings = prepareStrip(of: other, for: window(2))
            window(2).bind(to: other.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: 0)
            enterStrip(window(2), width: brings, moving: nil, beside: window(8), before: before)
            assertEquals(stacks(other), before ? [[7], [2], [8], [9]] : [[7], [8], [2], [9]])
            assertEquals(widths(other).filter { $0 != 0.5 }, [width])
            #expect(disagreement(other, focusToo: false) == nil)
            for id in [1, 2, 7, 8, 9] { window(id).unbindFromParent() }
        }
    }

    // MARK: Sizes

    /// Two windows that are too tall for one column stand side by side. Asking one for less height must not make a stack of
    /// them again until it answers.
    @Test func askingForLessHeightDoesNotStackWhatIsTooTall() async {
        let ws = workspace([[1, 2], [3]], focused: 2)
        smallestSizes = [1: CGSize(width: 100, height: 700), 2: CGSize(width: 100, height: 700)]
        defer { smallestSizes = [:] }
        ws.conformToLayout()
        assertEquals(stacks(ws), [[1], [2], [3]])
        await run("resize height -100")
        await run("balance-sizes")
        assertEquals(stacks(ws), [[1], [2], [3]])
        assertEquals(smallestSizes[2]?.height, 700)
    }

    /// The mouse reports the window again and again while it is dragged, a bit further each time.
    @Test func draggingAnEdgeChangesOneColumn() async {
        let ws = workspace([[1], [2], [3], [4]], focused: 2), screen = ws.stripScreen
        func frame(_ id: Int) -> CGRect { strip(ws).placements(on: screen).first { $0.window == UInt64(id) }!.stripFrame }
        let start = [1, 2, 3].map(frame)
        currentlyManipulatedWithMouseWindowId = window(2).windowId
        defer { currentlyManipulatedWithMouseWindowId = nil }
        var held = frame(2)
        for _ in 0 ..< 20 { // The right edge, inwards
            held.size.width -= 13
            dragEdge(of: window(2), to: held, in: ws)
            #expect(abs(frame(2).width - held.width) <= 1 && abs(frame(2).minX - held.minX) <= 1 && disagreement(ws) == nil, "\(held) \(frame(2)) \(disagreement(ws) ?? "")")
        }
        releaseEdge()
        #expect(abs(frame(2).width - start[1].width + 260) <= 1 && frame(1) == start[0] && frame(3).width == start[2].width)
        held = frame(2)
        for step in 0 ..< 20 { // The left one, inwards and back again. The right one stays
            let by: CGFloat = step < 10 ? -10 : 10
            held = CGRect(x: held.minX - by, y: held.minY, width: held.width + by, height: held.height)
            dragEdge(of: window(2), to: held, in: ws)
            #expect(abs(frame(2).width - held.width) <= 1 && abs(frame(2).maxX - held.maxX) <= 1 && abs(frame(1).maxX - held.minX) <= 1)
        }
        releaseEdge()
        #expect(frame(1).width == start[0].width && frame(3).width == start[2].width)
        assertEquals(refused, [])
    }

    /// The window is wider than the display: the strip scrolls under the mouse, and the width still follows the hand.
    @Test func draggingAnEdgePastTheScreenIsNoTugOfWar() async {
        let ws = workspace([[1], [2], [3]], focused: 2), screen = ws.stripScreen
        func frame(_ id: Int) -> CGRect { strip(ws).placements(on: screen).first { $0.window == UInt64(id) }!.stripFrame }
        var held = frame(2)
        for _ in 0 ..< 60 {
            held.size.width += 20
            dragEdge(of: window(2), to: held, in: ws)
            dragEdge(of: window(2), to: held, in: ws) // The same again changes nothing
            #expect(abs(frame(2).width - min(held.width, screen.area.width)) <= 1)
        }
        releaseEdge()
        #expect(strip(ws).isFullWidth(2) && disagreement(ws) == nil)
    }

    @Test func draggingAnEdgeInAStackTakesTheHeightFromTheNeighbour() async {
        let ws = workspace([[1], [2, 3, 4]], focused: 3), screen = ws.stripScreen
        func frame(_ id: Int) -> CGRect { strip(ws).placements(on: screen).first { $0.window == UInt64(id) }!.stripFrame }
        let start = [1, 2, 3, 4].map(frame)
        var held = start[2]
        for _ in 0 ..< 10 {
            held = CGRect(x: held.minX, y: held.minY - 8, width: held.width, height: held.height + 8)
            dragEdge(of: window(3), to: held, in: ws)
        }
        releaseEdge()
        #expect(abs(frame(3).height - start[2].height - 80) <= 1 && abs(frame(2).height - start[1].height + 80) <= 1 && abs(frame(4).minY - start[3].minY) <= 1)
        #expect(frame(3).width == start[2].width && frame(1) == start[0])
        // A terminal that is a few points off its slot in height, dragged sideways: the heights stay
        let before = frame(3).height
        held = frame(3).insetBy(dx: 0, dy: 4)
        held.size.width -= 100
        dragEdge(of: window(3), to: held, in: ws)
        releaseEdge()
        #expect(frame(3).height == before && abs(frame(3).width - start[2].width + 100) <= 1)
    }

    @Test func resizeChangesTheColumnAndNoOther() async {
        let ws = workspace([[1], [2], [3]], focused: 2)
        let screen = ws.stripScreen
        func frame(_ id: Int) -> CGRect { strip(ws).placements(on: screen).first { $0.window == UInt64(id) }!.stripFrame }
        let before = frame(2).width
        await run("resize smart +50") // ⌥=
        #expect(abs(frame(2).width - before - 50) < 1)
        await run("resize smart -50") // ⌥-
        #expect(abs(frame(2).width - before) < 1)
        await run("resize width 700")
        #expect(abs(frame(2).width - 700) < 1)
        await run("resize --window-id 3 width 600")
        #expect(abs(frame(3).width - 600) < 1 && abs(frame(2).width - 700) < 1)
        assertEquals(widths(ws)[0], 0.5)
        assertEquals(refused, [])
        #expect(await run("resize width 9999"))
        #expect(await run("resize width +50") == false)
        #expect(await run("resize width 1"))
        #expect(await run("resize width -50") == false)
        assertEquals(refused, [.largest, .smallest])
    }

    @Test func resizeInAStackChangesWidthOrHeightByName() async {
        let ws = workspace([[1], [2, 3]], focused: 3)
        let screen = ws.stripScreen
        func frame(_ id: Int) -> CGRect { strip(ws).placements(on: screen).first { $0.window == UInt64(id) }!.stripFrame }
        let before = frame(3)
        await run("resize smart +50")
        #expect(abs(frame(3).width - before.width - 50) < 1 && abs(frame(3).height - before.height) < 1)
        await run("resize smart-opposite +50")
        #expect(abs(frame(3).height - before.height - 50) < 1)
        await run("resize height 300")
        #expect(abs(frame(3).height - 300) < 1 && abs(frame(2).height + frame(3).height - before.height * 2) < 1)
        await run("focus left")
        #expect(await run("resize height +50") == false)
        assertEquals(refused, [.onlyStacksHaveHeights])
    }

    @Test func fullscreenIsTheFullWidthAndBack() async {
        let ws = workspace([[1], [2], [3]], focused: 2)
        await run("resize width 700")
        let before = widths(ws)
        await run("fullscreen")
        assertEquals(widths(ws)[1], 1)
        #expect(!window(2).isFullscreen)
        #expect(await run("fullscreen on"))
        #expect(await run("fullscreen on --fail-if-noop") == false)
        await run("move right")
        await run("fullscreen off")
        assertEquals(widths(ws), [before[0], before[2], before[1]])
        assertEquals(refused, [])
    }

    @Test func fullscreenSaysWhenAColumnCannotGetNarrower() async {
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: "Tall", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1080, height: 1920))]
        rearrangeMonitorsForTests()
        _ = workspace([[1], [2]], focused: 2)
        #expect(await run("fullscreen") == false) // New columns fill an upright display
        assertEquals(refused, [.smallest])
    }

    @Test func aWindowMaximizedInAnotherLayoutIsAFullColumn() async {
        let ws = workspace([[1], [2], [3]], focused: 2)
        workspaceMenuSetTilingLayouts(default: .shaped(.main), workspaces: [:])
        ws.conformToLayout()
        await run("fullscreen")
        #expect(window(2).isFullscreen)
        workspaceMenuSetTilingLayouts(default: .scrolling, workspaces: [:])
        ws.conformToLayout()
        #expect(!window(2).isFullscreen)
        assertEquals(widths(ws), [0.5, 1, 0.5])
        await run("fullscreen")
        assertEquals(widths(ws), [0.5, 0.5, 0.5])
    }

    @Test func balanceAndFlatten() async {
        let ws = workspace([[1], [2, 3], [4]], focused: 3)
        await run("resize width +200")
        await run("resize height +100")
        await run("balance-sizes")
        assertEquals(widths(ws), [0.5, 0.5, 0.5])
        assertEquals(stacks(ws), [[1], [2, 3], [4]])
        let frames = strip(ws).placements(on: ws.stripScreen)
        #expect(abs(frames[1].stripFrame.height - frames[2].stripFrame.height) < 1)
        await run("flatten-workspace-tree")
        assertEquals(stacks(ws), [[1], [2], [3], [4]])
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    // MARK: Layout

    @Test func floatingAndBackKeepsThePlace() async {
        let ws = workspace([[1], [2, 3], [4]], focused: 2)
        let before = strip(ws).columns
        await run("layout floating tiling")
        assertEquals(stacks(ws), [[1], [3], [4]])
        await run("layout floating tiling")
        assertEquals(strip(ws).columns, before)
    }

    @Test func layoutKeysGoThroughTheLayouts() async {
        let ws = workspace([[1], [2]], focused: 1)
        var calls: [String] = []
        workspaceMenuActionHandler = { calls.append("\($0) \($1) \($2 == ws.name)"); return (true, "") }
        for command in ["layout tiles accordion", "layout tiles horizontal vertical", "layout accordion horizontal vertical"] { await run(command) }
        assertEquals(calls, ["arrange next true", "arrange next true", "arrange prev true"])
        #expect(await run("layout horizontal vertical") == false) // ⌥\
        #expect(await run("layout v_tiles") == false)
        assertEquals(refused, [.noDirection, .noDirection])
        #expect(await run("layout h_tiles"))
        #expect(await run("layout --fail-if-noop tiles") == false)
        assertEquals(tilingLayout(of: ws.name), .scrolling)
        await run("layout accordion")
        assertEquals(tilingLayout(of: ws.name), .shaped(.maximize))
    }

    @Test func mixedLayoutNamesDoNotBendTheTree() async {
        let ws = workspace([[1], [2, 3]], focused: 3)
        let before = strip(ws)
        #expect(await run("layout tiling horizontal")) // The stack in the tree is vertical, but the strip is not
        assertEquals(refused, [])
        await run("focus left")
        #expect(await run("layout tiling vertical") == false)
        assertEquals(refused, [.noDirection])
        assertEquals(strip(ws).columns, before.columns)
    }

    @Test func splitSaysThatThereIsNoDirection() async {
        config.enableNormalizationFlattenContainers = false
        let ws = workspace([[1], [2]], focused: 1)
        #expect(await run("split vertical") == false)
        assertEquals(refused, [.noDirection])
        #expect(stacks(ws) == [[1], [2]] && tilingLayout(of: ws.name) == .scrolling)
    }

    // MARK: Other workspaces

    @Test func aWindowTakesItsWidthToAnotherStrip() async {
        let ws = workspace([[1], [2]], focused: 2), other = Workspace.get(byName: "other")
        TestWindow.new(id: 7, parent: other.rootTilingContainer)
        TestWindow.new(id: 8, parent: other.rootTilingContainer)
        window(7).markAsMostRecentChild()
        await run("resize width +192")
        let width = widths(ws)[1]
        #expect(width > 0.55)
        await run("move-node-to-workspace other")
        assertEquals(stacks(other), [[7], [2], [8]]) // Beside the one used last there
        assertEquals(widths(other), [0.5, width, 0.5])
        #expect(stacks(ws) == [[1]] && strip(ws).away.isEmpty)
    }

    @Test func anUprightDisplayGivesItsOwnWidth() async {
        twoDisplays(rightIsUpright: true)
        let ws = workspace([[1], [2]], focused: 2)
        await run("move-node-to-monitor right")
        let other = window(2).nodeWorkspace!
        #expect(other !== ws)
        assertEquals(widths(other), [1])
    }

    @Test func commandsInARowSeeEachOther() async {
        let ws = workspace([[1], [2], [3]], focused: 1)
        await run("focus right && join-with left && move up && focus right && swap left")
        assertEquals(stacks(ws), [[3, 1], [2]])
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    // MARK: Words of `arrange`

    @Test func theWordsOfArrange() async {
        let ws = workspace([[1], [2, 3], [4]], focused: 1)
        func act(_ action: WorkspaceMenuStripAction) -> Bool {
            let done = workspaceMenuRunStripAction(action, workspace: ws.name)
            #expect(disagreement(ws) == nil)
            return done
        }
        #expect(act(.nextWidth) && widths(ws)[0] == 0.667)
        #expect(act(.nextWidth) && widths(ws)[0] == 1)
        #expect(act(.nextWidth) && widths(ws)[0] == 0.333)
        #expect(act(.lastColumn) && globalFocus.windowOrNil?.windowId == 4)
        #expect(act(.firstColumn) && globalFocus.windowOrNil?.windowId == 1)
        await run("focus right")
        #expect(act(.centerColumn))
        let area = ws.stripScreen.area, frame = strip(ws).placements(on: ws.stripScreen)[1].frame
        #expect(abs(frame.midX - area.midX) < 1)
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [:])
        #expect(!workspaceMenuScrolls(ws.name) && !workspaceMenuRunStripAction(.nextWidth, workspace: ws.name))
    }

    // MARK: Order of events

    /// Keep layout comes back on: the session refreshes the model before the windows tile again. The strip must not
    /// learn in between that all its windows are gone.
    @Test func aRefreshBeforeTheWindowsTileAgainKeepsTheStrip() async throws {
        let ws = workspace([[1], [2, 3], [4]], focused: 4)
        await run("resize width +100")
        let before = strip(ws)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [ws.name: .onDemand], tiling: [:])
        try await enforceWorkspaceWindowModes()
        conformWorkspaceLayouts()
        await refreshModel_nonCancellable()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        await refreshModel_nonCancellable()
        assertEquals(strip(ws), before)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        conformWorkspaceLayouts()
        assertEquals(strip(ws), before)
    }
}

/// How the tree or the focus of a scrolling workspace differs from its strip.
@MainActor func disagreement(_ ws: Workspace, focusToo: Bool = true) -> String? {
    guard let strip = strips[ws.name]?.strip else { return nil } // No layout pass has seen it yet
    let tiled = ws.rootTilingContainer.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited }
    if tiled.map(\.windowId.rawId) != strip.order { return "the tree has \(tiled), the strip \(strip.order)" }
    if let shape = strip.shape, !ws.rootTilingContainer.matches(shape, tiled) {
        return "the tree is \(ws.rootTilingContainer.layoutDescription), the strip \(strip.columns.map(\.windows))"
    }
    if focusToo, let recent = ws.mostRecentWindowRecursive, strip.contains(recent.windowId.rawId), strip.focusedWindow != recent.windowId.rawId {
        return "the strip has focus on \(strip.focusedWindow as Any), not \(recent)"
    }
    return nil
}
