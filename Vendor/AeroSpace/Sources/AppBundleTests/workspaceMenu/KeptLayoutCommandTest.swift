@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: tiling commands in a workspace that keeps a layout (workspaceMenu/LayoutCommands.swift).
@MainActor
@Suite(.serializedGlobally)
struct KeptLayoutCommandTest {
    init() async throws {
        setUpWorkspacesForTests()
    }

    private func keep(_ recipe: LayoutRecipe, _ ws: Workspace) {
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [ws.name: .shaped(recipe)])
    }

    @discardableResult
    private func run(_ raw: String) async -> CmdResult {
        await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    private func ok(_ result: CmdResult) -> Bool { result.exitCode.rawValue == BinaryExitCode.succ.rawValue }

    /// Main and stack with windows 1 (main), 2 and 3 (stack); `focused` has focus.
    private func mainAndStack(focused: OpaqueWindowId = 1) -> Workspace {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        assertTrue(windows.first { $0.windowId == focused }!.focusWindow())
        return ws
    }


    @Test func moveSwapsSlotsAndKeepsTheShape() async {
        let ws = mainAndStack(focused: 2)
        assertTrue(ok(await run("move left")))
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [2, 1, 3])
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .v_tiles([.window(1), .window(3)])]))
        assertEquals(globalFocus.windowOrNil?.windowId, 2) // The moved window keeps focus
        assertTrue(ok(await run("move right")))
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [1, 2, 3])
        // Inside the stack
        assertTrue(ok(await run("move down")))
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(3), .window(2)])]))
    }

    @Test func swapAndDroppingAWindowKeepTheOrderInStep() async {
        let ws = mainAndStack(focused: 3)
        assertTrue(ok(await run("swap left")))
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [3, 2, 1])
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .v_tiles([.window(2), .window(1)])]))
        // Dropping a window on another one with the mouse uses the same swap.
        let windows = ws.rootTilingContainer.allLeafWindowsRecursive
        swapWindows(mruDominant: windows.first { $0.windowId == 2 }!, windows.first { $0.windowId == 3 }!)
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [2, 3, 1])
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .v_tiles([.window(3), .window(1)])]))
    }

    @Test func layoutCommandsChooseLayouts() async {
        let ws = mainAndStack()
        var reported: [WorkspaceMenuTilingLayout] = []
        workspaceMenuTilingLayoutChosen = { _, layout in reported.append(layout) }
        // ⌥\ (layout horizontal vertical): the other direction
        assertTrue(ok(await run("layout horizontal vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.mainTop))
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .v_tiles([.window(1), .h_tiles([.window(2), .window(3)])]))
        // layout accordion: Maximize all; layout tiles: back to tiles
        assertTrue(ok(await run("layout accordion tiles")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.maximize))
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_accordion([.window(1), .window(2), .window(3)]))
        assertTrue(ok(await run("layout accordion tiles")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.columns))
        // h_tiles on Columns changes nothing; --fail-if-noop says so
        assertTrue(ok(await run("layout h_tiles")))
        assertTrue(!ok(await run("layout --fail-if-noop h_tiles")))
        assertTrue(ok(await run("layout v_tiles")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.rows))
        assertEquals(reported, [.shaped(.mainTop), .shaped(.maximize), .shaped(.columns), .shaped(.rows)])
    }

    @Test func layoutFloatingStillFloatsTheWindow() async {
        let ws = mainAndStack(focused: 2)
        assertTrue(ok(await run("layout floating")))
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(3)]))
        assertEquals(tilingLayout(of: ws.name), .shaped(.main))
    }

    @Test func joinWithHandsTheTreeToTheUser() async {
        let ws = mainAndStack(focused: 3)
        var reported: [WorkspaceMenuTilingLayout] = []
        workspaceMenuTilingLayoutChosen = { _, layout in reported.append(layout) }
        assertTrue(ok(await run("join-with left")))
        assertEquals(tilingLayout(of: ws.name), .free)
        assertEquals(reported, [.free])
        let tree = ws.rootTilingContainer.layoutDescription
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, tree) // Not rebuilt: the tree is the user's now
        assertTrue(workspaceMenuSlotOrder(ws.name).isEmpty)
    }

    @Test func splitHandsTheTreeToTheUser() async {
        config.enableNormalizationFlattenContainers = false // split needs it off
        let ws = mainAndStack(focused: 1)
        assertTrue(ok(await run("split vertical")))
        assertEquals(tilingLayout(of: ws.name), .free)
    }

    @Test func balanceSizesRestoresTheLayoutsProportions() async {
        let ws = mainAndStack()
        ws.rootTilingContainer.children[0].setWeight(.h, 1700)
        ws.rootTilingContainer.children[1].setWeight(.h, 220)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.children[0].getWeight(.h), 1700) // Resized by the user: kept
        assertTrue(ok(await run("balance-sizes")))
        ws.conformToLayout()
        let weights = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        #expect(abs(weights[0] / (weights[0] + weights[1]) - 0.6) < 0.001, "\(weights)")
    }

    @Test func promoteMakesTheFocusedWindowMain() {
        let ws = mainAndStack(focused: 3)
        assertTrue(workspaceMenuPromoteFocusedWindow())
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .v_tiles([.window(1), .window(2)])]))
        #expect(!workspaceMenuPromoteFocusedWindow(), "already main")
    }

    @Test func freeTreesKeepStockCommands() async {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        TestWindow.new(id: 3, parent: ws.rootTilingContainer)
        assertTrue(second.focusWindow())
        assertTrue(ok(await run("layout v_tiles")))
        assertEquals(ws.rootTilingContainer.layoutDescription, .v_tiles([.window(1), .window(2), .window(3)]))
        assertTrue(ok(await run("move up")))
        assertEquals(ws.rootTilingContainer.layoutDescription, .v_tiles([.window(2), .window(1), .window(3)]))
        assertEquals(tilingLayout(of: ws.name), .free)
    }

    @Test func floatingWindowsTileIntoTheNearestSlots() async throws {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [ws.name: .onDemand], tiling: [:])
        // Right, left and lower right, as they float.
        TestWindow.new(id: 1, parent: ws.floatingWindowsContainer, rect: Rect(topLeftX: 1300, topLeftY: 10, width: 500, height: 400))
        TestWindow.new(id: 2, parent: ws.floatingWindowsContainer, rect: Rect(topLeftX: 10, topLeftY: 10, width: 900, height: 1000))
        TestWindow.new(id: 3, parent: ws.floatingWindowsContainer, rect: Rect(topLeftX: 1300, topLeftY: 600, width: 500, height: 400))
        try await enforceWorkspaceWindowModes()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        keep(.main, ws)
        cacheClosedWindowIfNeeded() // TestWindows are not in allWindowsMap: keep their mode flags
        try await enforceWorkspaceWindowModes()
        ws.conformToLayout()
        assertEquals(workspaceMenuSlotOrder(ws.name), [2, 1, 3])
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .v_tiles([.window(1), .window(3)])]))
    }

    @Test func moveAtTheEdgeReachesTheBoundaryHandling() async {
        let ws = mainAndStack(focused: 2) // 2 is in the stack, nested in a vertical container
        let tree = ws.rootTilingContainer.layoutDescription
        assertTrue(!ok(await run("move --boundaries-action fail right")))
        assertEquals(ws.rootTilingContainer.layoutDescription, tree)
        assertTrue(ok(await run("move --boundaries-action stop right")))
        assertTrue(ok(await run("move right"))) // The default would create an implicit container: the layout stops
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, tree)
        assertEquals(workspaceMenuSlotOrder(ws.name), [1, 2, 3])
        assertTrue(!ok(await run("move --boundaries-action fail up"))) // Top of the stack: nothing above
    }

    @Test func promoteIgnoresAFloatingWindow() {
        let ws = mainAndStack(focused: 3)
        let third = ws.rootTilingContainer.allLeafWindowsRecursive.first { $0.windowId == 3 }!
        third.bindAsFloatingWindow(to: ws)
        assertTrue(third.focusWindow())
        #expect(!workspaceMenuPromoteFocusedWindow(), "A floating window has no tile to move")
    }

    @Test func workspacesThatAppearOrGoAwayAreReported() {
        var changed: [String] = []
        workspaceMenuWorkspaceWindowsChanged = { changed.append($0) }
        conformWorkspaceLayouts() // Seeds
        let fresh = Workspace.get(byName: "fresh")
        let window = TestWindow.new(id: 7, parent: fresh.rootTilingContainer)
        conformWorkspaceLayouts()
        assertEquals(changed, ["fresh"])
        window.unbindFromParent()
        Workspace.garbageCollectUnusedWorkspaces()
        conformWorkspaceLayouts()
        assertEquals(changed, ["fresh", "fresh"])
    }

    @Test func windowChangesAreReported() {
        let ws = Workspace.get(byName: name)
        var changed: [String] = []
        workspaceMenuWorkspaceWindowsChanged = { changed.append($0) }
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        conformWorkspaceLayouts()
        assertEquals(changed, []) // The very first pass only records
        let second = TestWindow.new(id: 2, parent: ws.floatingWindowsContainer)
        conformWorkspaceLayouts()
        assertEquals(changed, [ws.name])
        conformWorkspaceLayouts()
        assertEquals(changed, [ws.name]) // Nothing new
        second.unbindFromParent()
        conformWorkspaceLayouts()
        assertEquals(changed, [ws.name, ws.name])
    }

    @Test func recipeDirections() {
        assertEquals(LayoutRecipe.columns.flipped(portrait: false), .rows)
        assertEquals(LayoutRecipe.main.flipped(portrait: false), .mainTop)
        assertEquals(LayoutRecipe.grid(stacked: nil).flipped(portrait: true), .grid(stacked: false))
        assertEquals(LayoutRecipe.followScreen.flipped(portrait: false), .mainTop)
        assertEquals(LayoutRecipe.followScreen.flipped(portrait: true), .main)
        assertNil(LayoutRecipe.maximize.flipped(portrait: false))
        assertEquals(LayoutRecipe.centered(stacked: nil).isStacked(portrait: true), true)
        assertNil(LayoutRecipe.customColumns([1, 2]).isStacked(portrait: false))
        // Even split follows the display like Follow screen.
        assertEquals(LayoutRecipe.evenSplit.isStacked(portrait: false), false)
        assertEquals(LayoutRecipe.evenSplit.isStacked(portrait: true), true)
        assertEquals(LayoutRecipe.evenSplit.flipped(portrait: false), .rows)
        assertEquals(LayoutRecipe.evenSplit.flipped(portrait: true), .columns)
        for n in 1 ... 5 {
            assertEquals(LayoutRecipe.evenSplit.shape(n, portrait: false), LayoutRecipe.columns.shape(n))
            assertEquals(LayoutRecipe.evenSplit.shape(n, portrait: true), LayoutRecipe.rows.shape(n))
        }
    }

    /// `turned`: like `flipped`, but back in the display's own direction the layout follows the display again.
    @Test func turningBackFollowsTheDisplay() {
        assertEquals(LayoutRecipe.rows.turned(portrait: false), .evenSplit)
        assertEquals(LayoutRecipe.columns.turned(portrait: false), .rows)
        assertEquals(LayoutRecipe.columns.turned(portrait: true), .evenSplit)
        assertEquals(LayoutRecipe.mainTop.turned(portrait: false), .followScreen)
        assertEquals(LayoutRecipe.main.turned(portrait: false), .mainTop)
        assertEquals(LayoutRecipe.main.turned(portrait: true), .followScreen)
        assertEquals(LayoutRecipe.followScreen.turned(portrait: false), .mainTop)
        assertEquals(LayoutRecipe.evenSplit.turned(portrait: true), .columns)
        assertEquals(LayoutRecipe.grid(stacked: true).turned(portrait: false), .grid(stacked: nil))
        assertEquals(LayoutRecipe.centered(stacked: nil).turned(portrait: false), .centered(stacked: true))
        assertNil(LayoutRecipe.maximize.turned(portrait: false))
        assertNil(LayoutRecipe.customColumns([1, 2]).turned(portrait: false))
        // Nothing moves at the moment of turning: the shape is the flipped one.
        let all: [LayoutRecipe] = [.columns, .rows, .main, .mainTop, .followScreen, .evenSplit, .grid(stacked: nil),
                                   .grid(stacked: true), .centered(stacked: false)]
        for recipe in all {
            for portrait in [false, true] {
                assertEquals(recipe.turned(portrait: portrait)?.shape(4, portrait: portrait),
                             recipe.flipped(portrait: portrait)?.shape(4, portrait: portrait))
            }
        }
        assertEquals(LayoutRecipe.evenSplit.following, .evenSplit)
        assertEquals(LayoutRecipe.rows.followsDisplay, false)
        assertEquals(LayoutRecipe.grid(stacked: nil).followsDisplay, true)
        assertNil(LayoutRecipe.maximize.followsDisplay)
    }

    private func useDisplay(portrait: Bool) {
        let rect = portrait ? Rect(topLeftX: 0, topLeftY: 0, width: 1080, height: 1920) : Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: portrait ? "Portrait" : "Landscape", rect: rect)]
        rearrangeMonitorsForTests()
    }

    private func columns(_ ws: Workspace) -> LayoutDescription { .h_tiles([.window(1), .window(2), .window(3)]) }
    private func rows(_ ws: Workspace) -> LayoutDescription { .v_tiles([.window(1), .window(2), .window(3)]) }

    private func threeWindows(_ recipe: LayoutRecipe) -> Workspace {
        let ws = Workspace.get(byName: name)
        assertTrue(ws.focusWorkspace())
        keep(recipe, ws)
        for id in 1 ... 3 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        return ws
    }

    /// ⌥\ (a toggle) turns like ⇆ in the Panel: back in the display's direction it follows the display, and a
    /// later move to a display of the other shape turns the windows with it.
    @Test func aToggleBackFollowsTheDisplayOnLandscape() async {
        useDisplay(portrait: false)
        let ws = threeWindows(.evenSplit)
        assertEquals(ws.rootTilingContainer.layoutDescription, columns(ws))
        assertTrue(ok(await run("layout horizontal vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.rows))
        assertTrue(ok(await run("layout horizontal vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.evenSplit))
        useDisplay(portrait: true)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, rows(ws))
    }

    @Test func aToggleBackFollowsTheDisplayOnPortrait() async {
        useDisplay(portrait: true)
        let ws = threeWindows(.followScreen)
        assertTrue(ok(await run("layout horizontal vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.main))
        assertTrue(ok(await run("layout horizontal vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.followScreen))
        // A fixed Main and stack (as 1.3.8 stored it) on portrait: one toggle reaches the display's direction.
        keep(.main, ws)
        assertTrue(ok(await run("layout horizontal vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.followScreen))
        useDisplay(portrait: false)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    /// A command that names one direction keeps it fixed, as before: it doesn't turn when the display does.
    @Test func aNamedDirectionStaysFixed() async {
        useDisplay(portrait: false)
        let ws = threeWindows(.evenSplit)
        assertTrue(ok(await run("layout v_tiles")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.rows))
        assertTrue(ok(await run("layout h_tiles")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.columns))
        useDisplay(portrait: true)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, columns(ws))
        assertTrue(ok(await run("layout vertical")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.rows))
        assertTrue(ok(await run("layout horizontal")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.columns))
        // From following on portrait, a named direction fixes it too.
        keep(.followScreen, ws)
        assertTrue(ok(await run("layout horizontal")))
        assertEquals(tilingLayout(of: ws.name), .shaped(.main))
        useDisplay(portrait: false)
    }
}
