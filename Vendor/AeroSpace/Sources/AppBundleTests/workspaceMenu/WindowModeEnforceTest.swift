@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: enforceWorkspaceWindowModes, floatKeepingGeometry, relayoutWindow(forceTile:) and the
// focused-window floating toggle, exercised against TestWindow mocks.
//
// TestWindows are never in MacWindow.allWindowsMap, so enforceWorkspaceWindowModes drops their
// mode/pinned/dialog flags unless they are in the closed-windows cache. Tests that need flags to survive an
// enforce call run cacheClosedWindowIfNeeded() after the last mode-table change or command and before enforce.
@MainActor
@Suite(.serializedGlobally)
struct WindowModeEnforceTest {
    init() async throws {
        setUpWorkspacesForTests()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        resetClosedWindowsCache()
        config.onWindowDetected = []
        // Purge the private pinned/dialog/modeFloated sets. Window ids are reused across tests.
        try await enforceWorkspaceWindowModes()
    }

    private func setModes(_ modes: [String: WorkspaceMenuWindowMode], default mode: WorkspaceMenuWindowMode = .automatic) {
        workspaceMenuSetWindowModes(default: mode, workspaces: modes, tiling: [:])
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 100) -> Rect {
        Rect(topLeftX: x, topLeftY: y, width: w, height: h)
    }

    // MARK: - On-demand / native enforcement

    @Test func modeFloatsTiledWindowsKeepingOrder() async throws {
        let ws = Workspace.get(byName: name)
        let root = ws.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        setModes([ws.name: .onDemand])
        try await enforceWorkspaceWindowModes()
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertEquals(ws.floatingWindows.map(\.windowId), [1, 2, 3])
        assertTrue(keepsGeometryOnQuit(1))
        assertTrue(keepsGeometryOnQuit(2))
        assertTrue(keepsGeometryOnQuit(3))
    }

    @Test func modeFloatsNestedContainers() async throws {
        let ws = Workspace.get(byName: name)
        ws.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        setModes([ws.name: .native])
        try await enforceWorkspaceWindowModes()
        assertEquals(Set(ws.floatingWindows.map(\.windowId)), [1, 2, 3])
        assertEquals(ws.floatingWindows.count, 3)
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        for id: OpaqueWindowId in [1, 2, 3] { assertTrue(keepsGeometryOnQuit(id)) }
    }

    @Test func enforcePreservesMruFocus() async throws {
        let ws = Workspace.get(byName: name)
        var second: TestWindow!
        ws.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            second = TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }
        assertTrue(second.focusWindow())
        assertEquals(ws.mostRecentWindowRecursive?.windowId, 2)
        setModes([ws.name: .onDemand])
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.floatingWindows.map(\.windowId), [1, 2, 3])
        assertEquals(ws.mostRecentWindowRecursive?.windowId, 2)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func enforceDoesNotTouchMruWhenNothingTiled() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let first = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(first.focusWindow())
        TestWindow.new(id: 2, parent: ws.floatingWindowsContainer)
        let before = ws.mostRecentWindowRecursive?.windowId
        assertEquals(before, 2)
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.mostRecentWindowRecursive?.windowId, before)
        assertEquals(ws.floatingWindows.map(\.windowId), [1, 2])
        // Untagged floating windows in an on-demand workspace become mode-floated
        assertTrue(keepsGeometryOnQuit(1))
        assertTrue(keepsGeometryOnQuit(2))
    }

    // MARK: - floatKeepingGeometry

    @Test func floatKeepingGeometryRecordsLastAppliedSize() {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        w.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 10, topLeftY: 20, width: 300, height: 200)
        floatKeepingGeometry(w, in: ws, byMode: true)
        assertTrue(w.isFloating)
        assertEquals(w.lastFloatingSize, CGSize(width: 300, height: 200))
        assertTrue(keepsGeometryOnQuit(1))
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
    }

    @Test func floatKeepingGeometryByModeFalse() {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        w.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 10, topLeftY: 20, width: 300, height: 200)
        floatKeepingGeometry(w, in: ws, byMode: false)
        assertTrue(w.isFloating)
        assertEquals(w.lastFloatingSize, CGSize(width: 300, height: 200))
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func floatKeepingGeometryWithoutRect() {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        assertNil(w.lastAppliedLayoutPhysicalRect)
        floatKeepingGeometry(w, in: ws, byMode: true)
        assertTrue(w.isFloating)
        assertNil(w.lastFloatingSize)
        assertTrue(keepsGeometryOnQuit(1))
    }

    // MARK: - relayoutWindow(forceTile:)

    @Test func relayoutForceTileInFloatsByModeWorkspaceFloats() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        w.lastAppliedLayoutPhysicalRect = rect(0, 0, 400, 300)
        let result = try await w.relayoutWindow(on: ws, .cancellable, forceTile: true)
        switch result {
            case .succ: break
            case .timeout: Issue.record("Expected .succ, got .timeout")
        }
        assertTrue(w.isFloating)
        assertEquals(w.lastFloatingSize, CGSize(width: 400, height: 300))
        assertTrue(keepsGeometryOnQuit(1))
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
    }

    @Test func relayoutForceTileInAutomaticTilesAndClearsFlag() async throws {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        recordNewWindowOrigin(1, .modeFloat)
        assertTrue(keepsGeometryOnQuit(1))
        let result = try await w.relayoutWindow(on: ws, .cancellable, forceTile: true)
        switch result {
            case .succ: break
            case .timeout: Issue.record("Expected .succ, got .timeout")
        }
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(ws.floatingWindows.map(\.windowId), [])
        assertFalse(keepsGeometryOnQuit(1))
    }

    // MARK: - Switching back to automatic

    @Test func switchBackToAutomaticRetilesInReadingOrder() async throws {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: ws.floatingWindowsContainer, rect: rect(800, 0))
        TestWindow.new(id: 2, parent: ws.floatingWindowsContainer, rect: rect(0, 0))
        TestWindow.new(id: 3, parent: ws.floatingWindowsContainer, rect: nil)
        for id: OpaqueWindowId in [1, 2, 3] { recordNewWindowOrigin(id, .modeFloat) }
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        // A window without a rect sorts last
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1), .window(3)]))
        assertEquals(ws.floatingWindows.map(\.windowId), [])
        for id: OpaqueWindowId in [1, 2, 3] { assertFalse(keepsGeometryOnQuit(id)) }
    }

    @Test func retileTieBreaksByFloatingIndex() async throws {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 5, parent: ws.floatingWindowsContainer, rect: rect(300, 300))
        TestWindow.new(id: 4, parent: ws.floatingWindowsContainer, rect: rect(300, 300))
        recordNewWindowOrigin(5, .modeFloat)
        recordNewWindowOrigin(4, .modeFloat)
        assertEquals(ws.floatingWindows.map(\.windowId), [5, 4])
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(5), .window(4)]))
    }

    @Test func retileSortsByXThenY() async throws {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: ws.floatingWindowsContainer, rect: rect(100, 500))
        TestWindow.new(id: 2, parent: ws.floatingWindowsContainer, rect: rect(100, 50))
        recordNewWindowOrigin(1, .modeFloat)
        recordNewWindowOrigin(2, .modeFloat)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1)]))
    }

    @Test func retileRestoresMru() async throws {
        let ws = Workspace.get(byName: name)
        let w1 = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer, rect: rect(800, 0))
        TestWindow.new(id: 2, parent: ws.floatingWindowsContainer, rect: rect(0, 0))
        TestWindow.new(id: 3, parent: ws.floatingWindowsContainer, rect: rect(1500, 0))
        for id: OpaqueWindowId in [1, 2, 3] { recordNewWindowOrigin(id, .modeFloat) }
        assertTrue(w1.focusWindow())
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1), .window(3)]))
        assertEquals(ws.mostRecentWindowRecursive?.windowId, 1)
    }

    @Test func fullRoundTripOnDemandToAutomatic() async throws {
        let ws = Workspace.get(byName: name)
        ws.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        setModes([ws.name: .onDemand])
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.floatingWindows.map(\.windowId), [1, 2])
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)

        setModes([:])
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.allLeafWindowsRecursive.count, 2)
        assertEquals(Set(ws.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId)), [1, 2])
        assertEquals(ws.floatingWindows.map(\.windowId), [])
        assertFalse(keepsGeometryOnQuit(1))
        assertFalse(keepsGeometryOnQuit(2))
    }

    // MARK: - Flag lifetime

    @Test func flagsDroppedForDeadWindows() async throws {
        recordNewWindowOrigin(999, .modeFloat)
        assertTrue(keepsGeometryOnQuit(999))
        try await enforceWorkspaceWindowModes()
        assertFalse(keepsGeometryOnQuit(999))
    }

    @Test func flagsKeptForClosedWindowsCache() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        try await enforceWorkspaceWindowModes()
        assertTrue(w.isFloating)
        assertTrue(keepsGeometryOnQuit(1))
        cacheClosedWindowIfNeeded()
        w.unbindFromParent()
        try await enforceWorkspaceWindowModes()
        assertTrue(keepsGeometryOnQuit(1)) // Survives the lock screen
    }

    // MARK: - Pinned windows

    @Test func pinnedWindowStaysFloatingInAutomatic() async throws {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .floated)
        assertTrue(w.isFloating)
        assertTrue(keepsGeometryOnQuit(1))

        setModes([ws.name: .onDemand])
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        setModes([:])
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()

        assertTrue(w.isFloating)
        assertEquals(ws.floatingWindows.map(\.windowId), [1])
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertTrue(keepsGeometryOnQuit(1))
    }

    @Test func pinnedNotMarkedModeFloatedInOnDemand() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(w.focusWindow())
        let result = await parseCommand("layout floating").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertTrue(result.stderr.contains { $0.contains("Already in the requested floating mode") })
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .included) // It was pinned
        assertEquals(await workspaceMenuToggleFocusedFloating(), .excluded)
        assertTrue(w.isFloating)
    }

    // MARK: - Dialogs

    @Test func dialogNeverArrangedOrToggledInOnDemand() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        recordNewWindowOrigin(1, .dialog)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .unsupported)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertFalse(keepsGeometryOnQuit(1)) // Not added to modeFloated
        assertTrue(w.isFloating)
        // Still a dialog after enforce
        assertEquals(await workspaceMenuToggleFocusedFloating(), .unsupported)
    }

    @Test func dialogStaysFloatingInAutomatic() async throws {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer, rect: rect(10, 10))
        recordNewWindowOrigin(1, .dialog)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertTrue(w.isFloating)
        assertEquals(ws.floatingWindows.map(\.windowId), [1])
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
    }

    @Test func dialogInAutomaticToggleTiles() async throws {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        recordNewWindowOrigin(1, .dialog)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .tiled)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertFalse(w.isFloating)
        assertFalse(keepsGeometryOnQuit(1))
    }

    // MARK: - Flag recording

    @Test func recordNewWindowOriginTilingClearsFlags() {
        recordNewWindowOrigin(1, .modeFloat)
        assertTrue(keepsGeometryOnQuit(1))
        recordNewWindowOrigin(1, .tiling)
        assertFalse(keepsGeometryOnQuit(1))

        recordNewWindowOrigin(1, .modeFloat)
        assertTrue(keepsGeometryOnQuit(1))
        recordNewWindowOrigin(1, nil)
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func recordExplicitTilingClearsPinned() {
        recordExplicitFloating(1)
        assertTrue(keepsGeometryOnQuit(1))
        recordExplicitTiling(1)
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func onWindowDetectedLayoutFloatingPins() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        config.onWindowDetected = [
            WindowDetectedCallback(
                matcher: .command(.empty), // true
                rawRun: parseCommand("layout floating").cmdOrDie,
            ),
        ]
        let w = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        await runOnWindowDetected(ifConventional: w)
        assertTrue(w.isFloating)
        assertTrue(keepsGeometryOnQuit(2))
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .included) // Rule-floated window is pinned
    }

    // MARK: - Toggle floating

    @Test func toggleAutomaticTiledToFloating() async {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0, 640, 480))
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .floated)
        assertTrue(w.isFloating)
        assertEquals(w.lastFloatingSize, CGSize(width: 640, height: 480))
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertTrue(keepsGeometryOnQuit(1)) // Pinned
    }

    @Test func toggleAutomaticFloatingToTiled() async {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0, 640, 480))
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .floated)
        assertEquals(await workspaceMenuToggleFocusedFloating(), .tiled)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(ws.floatingWindows.map(\.windowId), [])
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func toggleNativeUnsupported() async {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .native])
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .unsupported)
        assertTrue(w.isFloating)
        assertEquals(ws.floatingWindows.map(\.windowId), [1])
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func toggleNoWindow() async {
        let ws = Workspace.get(byName: name)
        assertTrue(ws.focusWorkspace())
        assertNil(globalFocus.windowOrNil)
        assertEquals(await workspaceMenuToggleFocusedFloating(), .noWindow)
    }

    @Test func toggleOnDemandTiledWindowUnsupported() async {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .unsupported)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func toggleMacosFullscreenUnsupported() async {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.macOsNativeFullscreenWindowsContainer)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .unsupported)
        assertTrue(w.parent === ws.macOsNativeFullscreenWindowsContainer)
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func enforceLeavesMacosContainersAlone() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.macOsNativeFullscreenWindowsContainer)
        try await enforceWorkspaceWindowModes()
        assertTrue(w.parent === ws.macOsNativeFullscreenWindowsContainer)
        assertEquals(ws.floatingWindows.map(\.windowId), [])
        assertFalse(keepsGeometryOnQuit(1))
    }

    // MARK: - Mode table

    @Test func perWorkspaceOverridesAndDefault() async throws {
        let a = Workspace.get(byName: "wme_override_A")
        let b = Workspace.get(byName: "wme_override_B")
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        TestWindow.new(id: 2, parent: b.rootTilingContainer)
        setModes([a.name: .automatic], default: .onDemand)
        assertEquals(a.windowMode, .automatic)
        assertEquals(b.windowMode, .onDemand)
        try await enforceWorkspaceWindowModes()
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(a.floatingWindows.map(\.windowId), [])
        assertTrue(b.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertEquals(b.floatingWindows.map(\.windowId), [2])
        assertFalse(keepsGeometryOnQuit(1))
        assertTrue(keepsGeometryOnQuit(2))
    }

    @Test func enforceIsIdempotent() async throws {
        let ws = Workspace.get(byName: name)
        var second: TestWindow!
        ws.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            second = TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }
        assertTrue(second.focusWindow())
        setModes([ws.name: .onDemand])
        try await enforceWorkspaceWindowModes()
        let order = ws.floatingWindows.map(\.windowId)
        let mru = ws.mostRecentWindowRecursive?.windowId
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.floatingWindows.map(\.windowId), order)
        assertEquals(ws.mostRecentWindowRecursive?.windowId, mru)
        assertEquals(order, [1, 2, 3])
        assertEquals(mru, 2)
        for id: OpaqueWindowId in [1, 2, 3] { assertTrue(keepsGeometryOnQuit(id)) }
    }

    // MARK: - Moving windows between workspaces

    @Test func moveNodeIntoOnDemandWorkspaceFloats() async throws {
        let a = Workspace.get(byName: "wme_moveIn_A")
        let b = Workspace.get(byName: "wme_moveIn_B")
        setModes([b.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        assertTrue(w.focusWindow())
        let result = await parseCommand("move-node-to-workspace \(b.name)").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        try await enforceWorkspaceWindowModes()
        assertEquals(b.floatingWindows.map(\.windowId), [1])
        assertTrue(b.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertTrue(a.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertTrue(keepsGeometryOnQuit(1))
    }

    @Test func moveModeFloatedIntoAutomaticTiles() async throws {
        let a = Workspace.get(byName: "wme_moveOut_A")
        let b = Workspace.get(byName: "wme_moveOut_B")
        setModes([b.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: b.rootTilingContainer)
        try await enforceWorkspaceWindowModes()
        assertEquals(b.floatingWindows.map(\.windowId), [1])
        assertTrue(keepsGeometryOnQuit(1))
        assertTrue(w.focusWindow())
        let result = await parseCommand("move-node-to-workspace \(a.name)").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)])) // At once, so a direction key can put it at the edge
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(a.floatingWindows.map(\.windowId), [])
        assertFalse(keepsGeometryOnQuit(1))
    }
}
