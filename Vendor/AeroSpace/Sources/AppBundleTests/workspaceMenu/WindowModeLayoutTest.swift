@testable import AppBundle
import AppKit
import Common
import Testing

/// A test window that records every frame request, so tests can assert which frames the engine applied.
private final class LayoutTestFrameWindow: Window, CustomStringConvertible {
    var rect: Rect?
    var frames: [(Point?, CGSize?)] = []
    var hidden = false

    @MainActor
    init(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, rect: Rect?) {
        self.rect = rect
        super.init(id: id, TestApp.shared, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestApp.shared._windows.append(self)
    }

    nonisolated var description: String { "LayoutTestFrameWindow(\(windowId))" }

    override var isHiddenInCorner: Bool { hidden || super.isHiddenInCorner }

    @MainActor override func nativeFocus() {
        appForTests = TestApp.shared
        TestApp.shared.focusedWindow = self
    }

    override func closeAxWindow() { unbindFromParent() }

    override func getTitle(_ cm: CancellationMode) async throws -> String { description }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { rect }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        rect.map { CGSize(width: $0.width, height: $0.height) }
    }

    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        frames.append((topLeft, size))
        let old = rect ?? Rect(topLeftX: 0, topLeftY: 0, width: 0, height: 0)
        rect = Rect(
            topLeftX: topLeft?.x ?? old.topLeftX,
            topLeftY: topLeft?.y ?? old.topLeftY,
            width: size?.width ?? old.width,
            height: size?.height ?? old.height,
        )
    }
}

private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Rect {
    Rect(topLeftX: x, topLeftY: y, width: w, height: h)
}

@MainActor
@Suite(.serializedGlobally)
struct WindowModeLayoutTest {
    init() async throws {
        setUpWorkspacesForTests()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        resetClosedWindowsCache()
        // No MacWindow is alive in tests, so this purges flags left behind by other tests.
        try await enforceWorkspaceWindowModes()
    }

    @Test func nativeSpaceClearsRecentUnhideAndRestoresFloatingParent() async throws {
        let ws = Workspace.get(byName: "B")
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(20, 30, 600, 400))
        try await window.hideInCorner(.bottomLeftCorner)
        let parked = try #require(window.rect)
        window.unhideFromCorner(now: 1)
        window.enterNativeSpace(on: ws)
        #expect(window.cornerSafeRect(parked, now: 1.1)?.topLeftCorner == parked.topLeftCorner)
        guard case .macos(let kind) = window.layoutReason else {
            Issue.record("Missing original parent")
            return
        }
        try await exitMacOsNativeUnconventionalState(window: window, prevParentKind: kind, workspace: ws, .nonCancellable)
        #expect(window.nodeWorkspace === ws)
        #expect(window.isFloating)
    }

    @Test func collectionRequiresDesktopParentAndRespectsMode() {
        let origin = Workspace.get(byName: "origin")
        let target = Workspace.get(byName: "target")
        let window = TestWindow.new(id: 1, parent: origin.floatingWindowsContainer)
        let full = TestWindow.new(id: 2, parent: origin.floatingWindowsContainer)
        full.enterNativeSpace(on: origin)
        collectDesktopWindow(full, onto: target)
        #expect(full.nodeWorkspace === origin)
        #expect(full.inNativeSpace)
        for mode in [WorkspaceMenuWindowMode.automatic, .onDemand, .native] {
            setMode(mode, target.name)
            collectDesktopWindow(window, onto: target)
            #expect(window.nodeWorkspace === target)
            #expect(window.isFloating == (mode != .automatic))
        }
    }

    @Test func nativeSpaceIsNotADesktopTarget() async throws {
        let ws = Workspace.get(byName: "A")
        let full = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(100, 100, 640, 480))
        try await full.hideInCorner(.bottomRightCorner)
        #expect(full.isHiddenInCorner)
        full.enterNativeSpace(on: ws)
        #expect(!full.isHiddenInCorner)
        let writes = full.frames.count
        try await full.hideInCorner(.bottomLeftCorner)
        full.unhideFromCorner()
        #expect(full.frames.count == writes)
        #expect(ws.toLiveFocus().windowOrNil == nil)
        for flags in ["--fail-if-noop", "--auto-back-and-forth"] {
            #expect(full.focusWindow())
            #expect(globalFocus.windowOrNil == full)
            let result = await parseCommand("workspace \(flags) A").cmdOrDie.run(.defaultEnv, .emptyStdin)
            #expect(result.exitCode.rawValue == 0)
            #expect(globalFocus.workspace == ws)
            #expect(globalFocus.windowOrNil == nil)
        }
        let normal = LayoutTestFrameWindow(id: 2, parent: ws.rootTilingContainer, rect: rect(0, 0, 800, 600))
        #expect(full.focusWindow())
        #expect(ws.toLiveFocus().windowOrNil == normal)
        #expect(ws.allLeafWindowsRecursive.count == 2)
        normal.lifeStatus = .dead
        #expect(ws.toLiveFocus().windowOrNil == nil)
    }

    private func setMode(_ mode: WorkspaceMenuWindowMode, _ ws: String, tiling: [String: String] = [:]) {
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [ws: mode], tiling: tiling)
    }

    private func run(_ command: String) async -> CmdResult {
        await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    // MARK: - layout command

    @Test func layoutTilingFailsInOnDemand() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(window.focusWindow())

        let result = await run("layout tiling")
        assertEquals(result.exitCode.rawValue, BinaryExitCode.fail.rawValue) // AeroSpace command failures exit with 2
        assertEquals(result.stderr, ["Workspace '\(ws.name)' uses on-demand window management. Switch it to automatic tiling to tile windows"])
        assertTrue(window.isFloating)
        assertEquals(ws.floatingWindows.map(\.windowId), [1])
        assertEquals(ws.rootTilingContainer.children.count, 0)
    }

    @Test func layoutTilingFailsInNative() async {
        let ws = Workspace.get(byName: name)
        setMode(.native, ws.name)
        let window = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(window.focusWindow())

        let result = await run("layout tiling")
        assertEquals(result.exitCode.rawValue, BinaryExitCode.fail.rawValue) // AeroSpace command failures exit with 2
        assertEquals(result.stderr.count, 1)
        assertTrue(result.stderr.first?.contains("uses native window management") == true)
        assertTrue(result.stderr.first?.contains("'\(ws.name)'") == true)
        assertTrue(window.isFloating)
    }

    @Test func layoutFloatingTilingToggleExcludesAndIncludesInOnDemand() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(window.focusWindow())

        // First toggle excludes the focused window from Arrange-by-layout
        let first = await run("layout floating tiling")
        assertEquals(first.exitCode.rawValue, 0)
        assertTrue(window.isFloating)
        assertEquals(ws.rootTilingContainer.children.count, 0)
        assertEquals(await workspaceMenuFocusedWindowState().state, .excluded)

        // Second toggle includes it again
        let second = await run("layout floating tiling")
        assertEquals(second.exitCode.rawValue, 0)
        assertEquals(await workspaceMenuFocusedWindowState().state, .arranged)
    }

    @Test func layoutTilingKeysCycleLayoutsInOnDemand() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(window.focusWindow())

        var calls: [(String, String, String)] = []
        workspaceMenuActionHandler = { cmd, act, workspace in
            calls.append((cmd, act, workspace))
            return (true, "ok")
        }
        defer { workspaceMenuActionHandler = nil }

        assertEquals((await run("layout tiles accordion")).exitCode.rawValue, 0)
        assertEquals((await run("layout horizontal vertical")).exitCode.rawValue, 0)
        assertEquals((await run("layout floating tiling")).exitCode.rawValue, 0)
        assertEquals((await run("layout accordion")).exitCode.rawValue, 0)
        assertEquals(calls.count, 4)
        assertEquals(calls[0].0, "arrange")
        assertEquals(calls[0].1, "next")
        assertEquals(calls[1].0, "arrange")
        assertEquals(calls[1].1, "flip") // ⌥\ flips the direction, as in Auto-tile
        assertEquals(calls[2].0, "window-mode")
        assertEquals(calls[2].1, "toggle-floating")
        assertEquals(calls[3].1, "prev")
    }

    @Test func layoutTilingOnRootWindowInOnDemandIsNoop() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        // Not yet floated by an enforce pass
        let window = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        assertTrue(window.focusWindow())

        let result = await run("layout tiling")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertEquals(ws.floatingWindows.count, 0)
    }

    @Test func layoutFloatingNoopPins() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(window.focusWindow())

        let result = await run("layout floating")
        assertEquals(result.exitCode.rawValue, 0)
        assertTrue(result.stderr.first?.hasPrefix("Already in the requested floating mode") == true)
        assertTrue(window.isFloating)
        assertTrue(keepsGeometryOnQuit(1))
        // The no-op request still pinned the window, so the toggle includes it again
        assertTrue(window.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .included)
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func layoutFloatingWithWindowIdPinsTarget() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let w1 = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        let w2 = TestWindow.new(id: 2, parent: ws.floatingWindowsContainer)
        assertTrue(w1.focusWindow())

        let result = await run("layout --window-id 2 floating")
        assertEquals(result.exitCode.rawValue, 0)
        assertTrue(w2.isFloating)

        // Window 1 was not pinned: toggling excludes it
        assertEquals(await workspaceMenuToggleFocusedFloating(), .excluded)
        // Window 2 was pinned: toggling includes it again
        assertTrue(w2.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .included)
    }

    @Test func layoutFloatingInAutomaticAppliesLastSize() async throws {
        let ws = Workspace.get(byName: name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0, 960, 1080))
        window.lastFloatingSize = CGSize(width: 500, height: 400)
        assertTrue(window.focusWindow())

        let result = await run("layout floating")
        assertEquals(result.exitCode.rawValue, 0)
        assertTrue(window.isFloating)
        assertEquals(window.frames.count, 1)
        assertNil(window.frames.last?.0)
        assertEquals(window.frames.last?.1, CGSize(width: 500, height: 400))
        assertTrue(keepsGeometryOnQuit(1))

        // The pin survives an enforce pass, so automatic mode does not re-tile the window
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertTrue(window.isFloating)
        assertEquals(ws.rootTilingContainer.children.count, 0)
        assertTrue(keepsGeometryOnQuit(1))
    }

    @Test func layoutTilingInAutomaticClearsModeFlag() async {
        let ws = Workspace.get(byName: name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(100, 100, 640, 480))
        recordNewWindowOrigin(1, .modeFloat)
        assertTrue(keepsGeometryOnQuit(1))
        assertTrue(window.focusWindow())

        let result = await run("layout tiling")
        assertEquals(result.exitCode.rawValue, 0)
        assertFalse(window.isFloating)
        assertTrue(window.parent === ws.rootTilingContainer)
        assertEquals(window.lastFloatingSize, CGSize(width: 640, height: 480))
        assertFalse(keepsGeometryOnQuit(1))
    }

    @Test func layoutRootStillAllowedInOnDemand() async {
        let ws = Workspace.get(byName: "layout-root-on-demand")
        setMode(.onDemand, ws.name)
        TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)

        let result = await run("layout --root --workspace \(ws.name) v_accordion")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(ws.rootTilingContainer.layout, .accordion)
        assertEquals(ws.rootTilingContainer.orientation, .v)
    }

    // MARK: - layoutWorkspace

    @Test func layoutWorkspaceSkipsRootInFloatsByMode() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let w1 = LayoutTestFrameWindow(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0, 100, 100))
        let w2 = LayoutTestFrameWindow(id: 2, parent: ws.rootTilingContainer, rect: rect(100, 0, 100, 100))
        assertTrue(w1.focusWindow())
        assertTrue(ws.isVisible)

        try await ws.layoutWorkspace()
        assertEquals(w1.frames.count, 0)
        assertEquals(w2.frames.count, 0)
        assertNil(w1.lastAppliedLayoutPhysicalRect)
        assertNil(w2.lastAppliedLayoutPhysicalRect)
        assertNotNil(ws.lastAppliedLayoutPhysicalRect)
    }

    @Test func layoutWorkspaceTilesInAutomatic() async throws {
        let ws = Workspace.get(byName: name)
        let w1 = LayoutTestFrameWindow(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0, 100, 100))
        let w2 = LayoutTestFrameWindow(id: 2, parent: ws.rootTilingContainer, rect: rect(100, 0, 100, 100))
        assertTrue(w1.focusWindow())
        assertTrue(ws.isVisible)

        try await ws.layoutWorkspace()
        assertEquals(w1.frames.count, 1)
        assertEquals(w2.frames.count, 1)
        assertNotNil(w1.lastAppliedLayoutPhysicalRect)
        assertNotNil(w2.lastAppliedLayoutPhysicalRect)
    }

    @Test func layoutWorkspaceLeavesVisibleFloatingAlone() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(200, 150, 400, 300))
        assertTrue(window.focusWindow())
        assertTrue(ws.isVisible)

        try await ws.layoutWorkspace()
        assertEquals(window.frames.count, 0)
        assertEquals(window.rect?.topLeftCorner, Point(x: 200, y: 150))
        assertTrue(window.isFloating)
    }

    // MARK: - move-mouse during a workspace switch (without posting real mouse events)

    @Test func mouseUsesRestoredFloatingFrameOnBothSidesOfUnhide() async throws {
        let ws = Workspace.get(byName: name)
        let initial = rect(480, 270, 400, 300)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: initial)
        for corner in [OptimalHideCorner.bottomRightCorner, .bottomLeftCorner] {
            window.rect = initial
            try await window.hideInCorner(corner)
            let parked = try #require(window.rect)
            assertEquals(parked.minX, corner == .bottomRightCorner ? 1919 : -399)
            assertEquals(parked.minY, 1079)
            if corner == .bottomLeftCorner { window.lastFloatingSize = nil } // Exercise AX size fallback.
            let before = await mouseTargetRect(window)
            assertEquals(before?.center, initial.center)
            assertEquals(before?.size, initial.size)
            assertEquals(window.rect?.topLeftCorner, parked.topLeftCorner)

            window.unhideFromCorner()
            assertEquals(window.rect?.topLeftCorner, before?.topLeftCorner)
            window.rect = parked // Electron still reports the previous position after the AX write.
            assertEquals(await mouseTargetRect(window)?.center, initial.center)
            let dragged = rect(50, 80, 500, 250)
            window.rect = dragged
            assertEquals(await mouseTargetRect(window)?.center, dragged.center)
            window.rect = parked
            assertEquals(await mouseTargetRect(window)?.center, parked.center, additionalMsg: "Live read retired the guard")
        }
    }

    @Test func parkedWindowThatPushesBackIsNotReparked() async throws {
        let ws = Workspace.get(byName: name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(480, 270, 239, 531))
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(window.frames.count, 1)
        let parked = try #require(window.rect)

        // iPhone Mirroring moves itself back so a sliver stays visible: leave it there.
        let settled = rect(parked.minX + 17, parked.minY - 77, 239, 531)
        window.rect = settled
        try await window.hideInCorner(.bottomLeftCorner)
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(window.frames.count, 1, additionalMsg: "No flicker loop")
        assertEquals(window.rect?.topLeftCorner, settled.topLeftCorner)

        // A window that wandered back on screen is parked again.
        window.rect = rect(300, 200, 239, 531)
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(window.frames.count, 2)
        assertEquals(window.rect?.topLeftCorner, parked.topLeftCorner)

        // Restoring still uses the position from before the first park.
        window.unhideFromCorner()
        assertEquals(window.rect?.topLeftCorner, Point(x: 480, y: 270))
    }

    @Test func settledParkedWindowStillFollowsCornerSizeAndMonitorChanges() async throws {
        let ws = Workspace.get(byName: name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(480, 270, 239, 531))
        try await window.hideInCorner(.bottomLeftCorner)
        let parked = try #require(window.rect)
        window.rect = rect(parked.minX + 17, parked.minY - 77, 239, 531) // Settled next to the corner.

        // Another corner is a new target, so the window is parked there.
        try await window.hideInCorner(.bottomRightCorner)
        assertEquals(window.frames.count, 2)
        assertEquals(window.rect?.topLeftCorner, Point(x: 1919, y: 1079))

        // A bottom-left origin depends on the width: a resized window is parked again.
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(window.frames.count, 3)
        window.rect = rect(window.rect!.minX, window.rect!.minY, 400, 531)
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(window.frames.count, 4)
        assertEquals(window.rect?.topLeftCorner, Point(x: -399, y: 1079))

        // The display changed size (resolution or arrangement): the corner moved, so park again.
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 0, name: "Bigger", rect: rect(0, 0, 2560, 1440))]
        rearrangeMonitorsForTests()
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(window.frames.count, 5)
        assertEquals(window.rect?.topLeftCorner, Point(x: -399, y: 1439))
    }

    @Test func mouseRestoreClampsAndSurvivesAnImmediateSecondSwitch() async throws {
        let ws = Workspace.get(byName: name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(1750, -25, 400, 250))
        try await window.hideInCorner(.bottomRightCorner)
        let parked = window.rect
        let target = Point(x: 1520, y: 0)
        assertEquals(await mouseTargetRect(window)?.topLeftCorner, target)
        window.unhideFromCorner()
        assertEquals(window.rect?.topLeftCorner, target)
        window.rect = parked
        try await window.hideInCorner(.bottomLeftCorner)
        assertEquals(await mouseTargetRect(window)?.topLeftCorner, target)
    }

    @Test func mouseUsesLiveFrameAfterTimeoutOrExplicitArrangement() async throws {
        let ws = Workspace.get(byName: name)
        let initial = rect(480, 270, 400, 300)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: initial)
        assertEquals(await mouseTargetRect(window)?.center, initial.center)
        try await window.hideInCorner(.bottomRightCorner)
        let parked = try #require(window.rect)
        window.unhideFromCorner(now: ProcessInfo.processInfo.systemUptime - 1)
        window.rect = parked
        assertEquals(await mouseTargetRect(window)?.center, parked.center)
        window.rect = initial
        try await window.hideInCorner(.bottomRightCorner)
        window.unhideFromCorner()
        assertEquals(workspaceMenuSetFrames([1: CGRect(x: 20, y: 30, width: 500, height: 400)], workspace: name), 1)
        window.rect = parked
        assertEquals(await mouseTargetRect(window)?.center, parked.center)
    }

    @Test func mouseAvoidsParkedTileUntilLayoutIsKnown() async throws {
        let ws = Workspace.get(byName: name)
        let initial = rect(200, 150, 450, 350)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.rootTilingContainer, rect: initial)
        try await window.hideInCorner(.bottomLeftCorner)
        assertNil(await mouseTargetRect(window))
        window.unhideFromCorner()
        assertNil(await mouseTargetRect(window))
        window.lastAppliedLayoutPhysicalRect = initial
        assertEquals(await mouseTargetRect(window)?.center, initial.center)
    }

    // MARK: - workspaceMenuSetFrames

    @Test func setFramesAppliesOnlyFloatingInWorkspace() {
        let ws = Workspace.get(byName: name)
        let other = Workspace.get(byName: name + "-other")
        setMode(.onDemand, ws.name)
        let a = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 10, 10))
        let b = LayoutTestFrameWindow(id: 2, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 10, 10))
        b.hidden = true
        let c = LayoutTestFrameWindow(id: 3, parent: ws.rootTilingContainer, rect: rect(0, 0, 10, 10))
        let d = LayoutTestFrameWindow(id: 4, parent: other.floatingWindowsContainer, rect: rect(0, 0, 10, 10))
        let r1 = CGRect(x: 10, y: 20, width: 300, height: 200)
        let r2 = CGRect(x: 30, y: 40, width: 310, height: 210)
        let r3 = CGRect(x: 50, y: 60, width: 320, height: 220)
        let r4 = CGRect(x: 70, y: 80, width: 330, height: 230)

        let moved = workspaceMenuSetFrames([1: r1, 2: r2, 3: r3, 4: r4], workspace: ws.name)
        assertEquals(moved, 1)
        assertEquals(a.frames.count, 1)
        assertEquals(a.frames.first?.0, Point(x: r1.minX, y: r1.minY))
        assertEquals(a.frames.first?.1, r1.size)
        assertEquals(a.lastFloatingSize, r1.size)
        assertEquals(b.frames.count, 0)
        assertNil(b.lastFloatingSize)
        assertEquals(c.frames.count, 0)
        assertEquals(d.frames.count, 0)
        assertNil(d.lastFloatingSize)
    }

    @Test func hiddenFrameTargetsExcludeClosedAndRelocatedWindows() {
        let ws = Workspace.get(byName: name)
        let other = Workspace.get(byName: name + "-other")
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 10, 10))
        window.hidden = true
        assertTrue(workspaceMenuFramesHidden([1], workspace: ws.name))
        assertFalse(workspaceMenuFramesHidden([2], workspace: ws.name))
        assertFalse(workspaceMenuFramesHidden([1], workspace: other.name))
        window.hidden = false
        assertEquals(workspaceMenuFramesHidden([1], workspace: ws.name), !ws.isVisible)
        window.closeAxWindow()
        assertFalse(workspaceMenuFramesHidden([1], workspace: ws.name))
    }

    @Test func setFramesUnknownWorkspaceAndEmpty() {
        let ws = Workspace.get(byName: name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 10, 10))
        let r = CGRect(x: 1, y: 2, width: 3, height: 4)

        assertEquals(workspaceMenuSetFrames([1: r], workspace: "no-such"), 0)
        assertFalse(Workspace.all.contains(where: { $0.name == "no-such" }))
        assertEquals(workspaceMenuSetFrames([:], workspace: ws.name), 0)
        assertEquals(window.frames.count, 0)
    }

    // MARK: - workspaceMenuSetRootLayout

    @Test func setRootLayoutValidNames() {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        let root = ws.rootTilingContainer
        let cases: [(String, Layout, Orientation, LayoutDescription)] = [
            ("h_tiles", .tiles, .h, .h_tiles([.window(1), .window(2)])),
            ("v_tiles", .tiles, .v, .v_tiles([.window(1), .window(2)])),
            ("h_accordion", .accordion, .h, .h_accordion([.window(1), .window(2)])),
            ("v_accordion", .accordion, .v, .v_accordion([.window(1), .window(2)])),
            ("h_tiles", .tiles, .h, .h_tiles([.window(1), .window(2)])),
        ]
        for (layout, kind, orientation, description) in cases {
            assertTrue(workspaceMenuSetRootLayout(layout, workspace: ws.name))
            assertTrue(ws.rootTilingContainer === root)
            assertEquals(root.layout, kind)
            assertEquals(root.orientation, orientation)
            assertEquals(root.layoutDescription, description)
        }
    }

    @Test func setRootLayoutRejects() {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        assertTrue(workspaceMenuSetRootLayout("v_accordion", workspace: ws.name))
        for layout in ["", "h", "h_", "_tiles", "x_tiles", "v_grid", "h_tiles_x", "h__tiles", "v__accordion", "accordion", "H_tiles", "h_Tiles", " h_tiles"] {
            assertEquals(workspaceMenuSetRootLayout(layout, workspace: ws.name), false, additionalMsg: layout)
            assertEquals(ws.rootTilingContainer.layout, .accordion)
            assertEquals(ws.rootTilingContainer.orientation, .v)
        }
        assertFalse(workspaceMenuSetRootLayout("h_tiles", workspace: "no-such"))
        assertFalse(Workspace.all.contains(where: { $0.name == "no-such" }))
    }

    // MARK: - Preferred tiling layouts

    @Test func preferredTilingAppliedOnEnforce() async throws {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [ws.name: "v_accordion"])
        assertEquals(ws.rootTilingContainer.layout, .tiles)
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layout, .accordion)
        assertEquals(ws.rootTilingContainer.orientation, .v)
    }

    @Test func preferredTilingNotReappliedAfterManualChange() async throws {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [ws.name: "v_accordion"])
        try await enforceWorkspaceWindowModes()
        ws.rootTilingContainer.layout = .tiles
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layout, .tiles)
        assertEquals(ws.rootTilingContainer.orientation, .v)
    }

    @Test func preferredTilingReappliedWhenPreferenceChanges() async throws {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [ws.name: "v_accordion"])
        try await enforceWorkspaceWindowModes()
        ws.rootTilingContainer.layout = .tiles
        try await enforceWorkspaceWindowModes()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [ws.name: "h_accordion"])
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layout, .accordion)
        assertEquals(ws.rootTilingContainer.orientation, .h)
    }

    @Test func preferredTilingReappliedToRecreatedWorkspace() async throws {
        let wsName = name
        let old = Workspace.get(byName: wsName)
        assertFalse(old.isVisible)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [wsName: "v_accordion"])
        try await enforceWorkspaceWindowModes()
        assertEquals(old.rootTilingContainer.layout, .accordion)
        assertEquals(old.rootTilingContainer.orientation, .v)

        Workspace.garbageCollectUnusedWorkspaces()
        assertFalse(Workspace.all.contains(where: { $0.name == wsName }))
        let recreated = Workspace.get(byName: wsName)
        assertTrue(recreated !== old)
        assertEquals(recreated.rootTilingContainer.layout, .tiles)
        assertEquals(recreated.rootTilingContainer.orientation, .h)

        try await enforceWorkspaceWindowModes()
        assertEquals(recreated.rootTilingContainer.layout, .accordion)
        assertEquals(recreated.rootTilingContainer.orientation, .v)
    }

    @Test func preferredTilingAfterHostApplyIsNotRepeated() async throws {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [ws.name: "v_accordion"])
        assertTrue(workspaceMenuSetRootLayout("v_accordion", workspace: ws.name))
        ws.rootTilingContainer.layout = .tiles
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layout, .tiles)
        assertEquals(ws.rootTilingContainer.orientation, .v)
    }

    @Test func preferredTilingInvalidNameIgnored() async throws {
        let ws = Workspace.get(byName: name)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [ws.name: "diagonal"])
        try await enforceWorkspaceWindowModes()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layout, .tiles)
        assertEquals(ws.rootTilingContainer.orientation, .h)
    }

    @Test func preferredTilingSkippedInFloatsByMode() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name, tiling: [ws.name: "v_accordion"])
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layout, .tiles)
        assertEquals(ws.rootTilingContainer.orientation, .h)
    }

    // MARK: - workspaceMenuWorkspaceInfo

    @Test func workspaceInfoBasics() async throws {
        let ws = Workspace.get(byName: name)
        let info = try #require(await workspaceMenuWorkspaceInfo(ws.name))
        assertEquals(info.name, ws.name)
        assertEquals(info.mode, .automatic)
        assertEquals(info.rootLayout, "h_tiles")
        assertTrue(info.windows.isEmpty)
        let rect = ws.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        assertEquals(info.bounds, CGRect(x: rect.topLeftX, y: rect.topLeftY, width: rect.width, height: rect.height))
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: ws.workspaceMonitorInfo)
        assertEquals(info.innerGapHorizontal, CGFloat(gaps.inner.horizontal))
        assertEquals(info.innerGapVertical, CGFloat(gaps.inner.vertical))

        assertTrue(workspaceMenuSetRootLayout("v_accordion", workspace: ws.name))
        assertEquals(await workspaceMenuWorkspaceInfo(ws.name)?.rootLayout, "v_accordion")
        setMode(.native, ws.name)
        assertEquals(await workspaceMenuWorkspaceInfo(ws.name)?.mode, .native)

        assertNil(await workspaceMenuWorkspaceInfo("no-such"))
        assertFalse(Workspace.all.contains(where: { $0.name == "no-such" }))
    }

    @Test func workspaceInfoListsOnlyArrangeable() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let floating = ws.floatingWindowsContainer
        let plain = LayoutTestFrameWindow(id: 1, parent: floating, rect: rect(10, 20, 300, 200))
        LayoutTestFrameWindow(id: 2, parent: floating, rect: rect(0, 0, 100, 100)).hidden = true
        LayoutTestFrameWindow(id: 3, parent: floating, rect: rect(0, 0, 100, 100)).isFullscreen = true
        _ = LayoutTestFrameWindow(id: 4, parent: floating, rect: rect(0, 0, 100, 100))
        recordExplicitFloating(4)
        _ = LayoutTestFrameWindow(id: 5, parent: floating, rect: rect(0, 0, 100, 100))
        recordNewWindowOrigin(5, .dialog)
        _ = LayoutTestFrameWindow(id: 6, parent: floating, rect: nil)
        _ = LayoutTestFrameWindow(id: 7, parent: ws.rootTilingContainer, rect: rect(0, 0, 100, 100))
        assertTrue(plain.focusWindow())

        let info = try #require(await workspaceMenuWorkspaceInfo(ws.name))
        assertEquals(info.mode, .onDemand)
        assertEquals(info.windows.map(\.id), [1])
        let window = try #require(info.windows.first)
        assertEquals(window.frame, CGRect(x: 10, y: 20, width: 300, height: 200))
        assertTrue(window.isFocused)
        assertEquals(window.app, "bobko.AeroSpace.test-app")
    }

    @Test func workspaceInfoIsFocusedFalseForUnfocusedWindow() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let w1 = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 100, 100))
        _ = LayoutTestFrameWindow(id: 2, parent: ws.floatingWindowsContainer, rect: rect(200, 0, 100, 100))
        assertTrue(w1.focusWindow())

        let info = try #require(await workspaceMenuWorkspaceInfo(ws.name))
        assertEquals(info.windows.map(\.id), [1, 2])
        assertEquals(info.windows.map(\.isFocused), [true, false])
    }

    @Test func focusedWorkspaceName() {
        let ws = Workspace.get(byName: name)
        assertNotEquals(workspaceMenuFocusedWorkspace(), ws.name)
        assertTrue(ws.focusWorkspace())
        assertEquals(workspaceMenuFocusedWorkspace(), ws.name)
    }

    @Test func onDemandWindowAddedFiresOnlyForNewArrangeableWindows() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        assertTrue(ws.focusWorkspace())
        assertTrue(ws.isVisible)

        var notified: [String] = []
        workspaceMenuOnDemandWindowAdded = { notified.append($0) }
        defer { workspaceMenuOnDemandWindowAdded = nil }

        // First window already present on first pass seeds tracking without triggering auto-snap.
        _ = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 400, 300))
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // Same windows again: no notification.
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // A newly opened dialog or pinned window does not trigger auto-snap.
        _ = LayoutTestFrameWindow(id: 2, parent: ws.floatingWindowsContainer, rect: rect(50, 50, 200, 150))
        recordNewWindowOrigin(2, .dialog)
        _ = LayoutTestFrameWindow(id: 3, parent: ws.floatingWindowsContainer, rect: rect(80, 80, 200, 150))
        recordExplicitFloating(3)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // A new normal arrangeable window DOES trigger auto-snap.
        _ = LayoutTestFrameWindow(id: 4, parent: ws.floatingWindowsContainer, rect: rect(120, 120, 400, 300))
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [ws.name])
    }

    @Test func fullscreenTogglesMaximizeAndRestoreWithoutAutoSnapInOnDemand() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        assertTrue(ws.focusWorkspace())
        assertTrue(ws.isVisible)

        var notified: [String] = []
        workspaceMenuOnDemandWindowAdded = { notified.append($0) }
        defer { workspaceMenuOnDemandWindowAdded = nil }

        let initial = rect(100, 120, 600, 420)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: initial)
        assertTrue(window.focusWindow())
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // First fullscreen maximizes to workspace monitor bounds and NEVER triggers auto-snap.
        let maxResult = await run("fullscreen")
        assertEquals(maxResult.exitCode.rawValue, 0)
        let padded = ws.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        assertEquals(window.rect?.topLeftCorner, padded.topLeftCorner)
        assertEquals(window.rect?.size, padded.size)
        assertFalse(window.isFullscreen)

        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // `fullscreen on --fail-if-noop` reports noop while maximized.
        assertEquals((await run("fullscreen on --fail-if-noop")).exitCode.rawValue, 2)

        // Second fullscreen restores the exact prior frame without triggering auto-snap.
        let restoreResult = await run("fullscreen")
        assertEquals(restoreResult.exitCode.rawValue, 0)
        assertEquals(window.rect?.topLeftCorner, initial.topLeftCorner)
        assertEquals(window.rect?.size, initial.size)

        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // If user maximizes then drags/resizes window away manually, next toggle maximizes cleanly from new spot.
        assertEquals((await run("fullscreen")).exitCode.rawValue, 0)
        let dragged = rect(240, 200, 500, 360)
        window.rect = dragged
        assertEquals((await run("fullscreen")).exitCode.rawValue, 0)
        assertEquals(window.rect?.size, padded.size)
        assertEquals((await run("fullscreen")).exitCode.rawValue, 0)
        assertEquals(window.rect?.topLeftCorner, dragged.topLeftCorner)
        assertEquals(window.rect?.size, dragged.size)
    }

    @Test func onDemandKnownWindowsSurviveTemporaryFullscreenAndCornerHide() async throws {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        assertTrue(ws.focusWorkspace())

        var notified: [String] = []
        workspaceMenuOnDemandWindowAdded = { notified.append($0) }
        defer { workspaceMenuOnDemandWindowAdded = nil }

        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(40, 40, 500, 400))
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        // Simulate window entering macOS native fullscreen container (still owned by ws) and returning.
        window.bind(to: ws.macOsNativeFullscreenWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])

        window.bindAsFloatingWindow(to: ws)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(notified, [])
    }

    @Test func moveSwapBalanceAndFlattenForwardInOnDemand() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(window.focusWindow())

        var calls: [(String, String, String)] = []
        workspaceMenuActionHandler = { cmd, act, workspace in
            calls.append((cmd, act, workspace))
            return (true, "ok")
        }
        defer { workspaceMenuActionHandler = nil }

        assertEquals((await run("move left")).exitCode.rawValue, 0)
        assertEquals((await run("move down")).exitCode.rawValue, 0)
        assertEquals((await run("swap right")).exitCode.rawValue, 0)
        assertEquals((await run("balance-sizes")).exitCode.rawValue, 0)
        assertEquals((await run("flatten-workspace-tree")).exitCode.rawValue, 0)

        assertEquals(calls.count, 5)
        assertEquals(calls[0].0, "arrange")
        assertEquals(calls[0].1, "move-left")
        assertEquals(calls[1].1, "move-down")
        assertEquals(calls[2].1, "move-right")
        assertEquals(calls[3].1, "apply")
        assertEquals(calls[4].1, "apply")
    }

    @Test func resizeWorksOnFloatingWindowsInOnDemandAndNative() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let window = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(200, 150, 500, 400))
        assertTrue(window.focusWindow())

        assertEquals((await run("resize width +100")).exitCode.rawValue, 0)
        assertEquals(window.rect?.width, 600)
        assertEquals(window.rect?.height, 400)

        assertEquals((await run("resize height -50")).exitCode.rawValue, 0)
        assertEquals(window.rect?.width, 600)
        assertEquals(window.rect?.height, 350)

        // Works in Manual (native) mode too.
        setMode(.native, ws.name)
        assertEquals((await run("resize smart +40")).exitCode.rawValue, 0)
        assertEquals(window.rect?.width, 640)
    }

    @Test func spatial2DFocusWorksInOnDemandGrid() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let tl = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(0, 0, 400, 300))
        _ = LayoutTestFrameWindow(id: 2, parent: ws.floatingWindowsContainer, rect: rect(420, 0, 400, 300))
        _ = LayoutTestFrameWindow(id: 3, parent: ws.floatingWindowsContainer, rect: rect(0, 320, 400, 300))
        _ = LayoutTestFrameWindow(id: 4, parent: ws.floatingWindowsContainer, rect: rect(420, 320, 400, 300))
        assertTrue(tl.focusWindow())

        assertEquals((await run("focus right")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)

        assertEquals((await run("focus down")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 4)

        assertEquals((await run("focus left")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 3)

        assertEquals((await run("focus up")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)

        // Wrap-around across workspace boundary works cleanly in 2D too.
        assertEquals((await run("focus --boundaries workspace --boundaries-action wrap-around-the-workspace left")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func fullscreenUnmaximizesAlreadyMaximizedWindowAndSupportsNativeAndNoOuterGaps() async {
        let ws = Workspace.get(byName: name)
        setMode(.native, ws.name)
        let padded = ws.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        let fullVisible = ws.workspaceMonitorInfo.visibleRect

        // Window that ALREADY fills the screen (e.g. Maximize all or 1-window Columns) toggles down cleanly.
        let alreadyFull = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: padded)
        assertTrue(alreadyFull.focusWindow())
        assertEquals((await run("fullscreen")).exitCode.rawValue, 0)
        assertTrue((alreadyFull.rect?.width ?? 0) < padded.width - 50)
        assertTrue((alreadyFull.rect?.height ?? 0) < padded.height - 50)

        // Pressing fullscreen again maximizes back to padded bounds.
        let unmaxed = alreadyFull.rect
        assertEquals((await run("fullscreen")).exitCode.rawValue, 0)
        assertEquals(alreadyFull.rect?.size, padded.size)
        // Pressing fullscreen off restores the unmaxed frame.
        assertEquals((await run("fullscreen off")).exitCode.rawValue, 0)
        assertEquals(alreadyFull.rect?.size, unmaxed?.size)

        // `--no-outer-gaps` uses monitor.visibleRect cleanly.
        config.gaps.outer.left = .constant(20)
        config.gaps.outer.right = .constant(20)
        config.gaps.outer.top = .constant(20)
        config.gaps.outer.bottom = .constant(20)
        assertEquals((await run("fullscreen --no-outer-gaps on")).exitCode.rawValue, 0)
        assertEquals(alreadyFull.rect?.topLeftCorner, fullVisible.topLeftCorner)
        assertEquals(alreadyFull.rect?.size, fullVisible.size)
    }

    @Test func spatial2DFocusCyclesOverlappingMaximizedWindowsAndSkipsHidden() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let padded = ws.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        let w1 = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: padded)
        _ = LayoutTestFrameWindow(id: 2, parent: ws.floatingWindowsContainer, rect: padded)
        _ = LayoutTestFrameWindow(id: 3, parent: ws.floatingWindowsContainer, rect: padded)
        assertTrue(w1.focusWindow())

        // In Maximize-all (overlapping identical centers), right/left cycle cleanly across all windows.
        assertEquals((await run("focus right")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
        assertEquals((await run("focus right")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
        assertEquals((await run("focus right")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals((await run("focus left")).exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    @Test func resizeClampsToMinSizeMonitorBoundsAndSmartFlipsForFullWidthRows() async {
        let ws = Workspace.get(byName: name)
        setMode(.onDemand, ws.name)
        let bounds = ws.workspaceMonitorInfo.visibleRectPaddedByOuterGaps

        // Shrinking below minimum clamps at 240x180 and stays inside bounds.
        let small = LayoutTestFrameWindow(id: 1, parent: ws.floatingWindowsContainer, rect: rect(bounds.minX + 10, bounds.minY + 10, 300, 220))
        assertTrue(small.focusWindow())
        assertEquals((await run("resize width -500")).exitCode.rawValue, 0)
        assertEquals(small.rect?.width, min(240, bounds.width))
        assertEquals((await run("resize height -500")).exitCode.rawValue, 0)
        assertEquals(small.rect?.height, min(180, bounds.height))

        // Growing past monitor width clamps to bounds.width and keeps top-left inside bounds.
        assertEquals((await run("resize width +9999")).exitCode.rawValue, 0)
        assertEquals(small.rect?.width, bounds.width)
        assertEquals(small.rect?.topLeftX, bounds.minX)

        // A full-width Row window uses `smart` to resize HEIGHT instead of width!
        let rowWin = LayoutTestFrameWindow(id: 2, parent: ws.floatingWindowsContainer, rect: rect(bounds.minX, bounds.minY, bounds.width, 300))
        assertTrue(rowWin.focusWindow())
        assertEquals((await run("resize smart +80")).exitCode.rawValue, 0)
        assertEquals(rowWin.rect?.width, bounds.width)
        assertEquals(rowWin.rect?.height, 380)
    }
}
