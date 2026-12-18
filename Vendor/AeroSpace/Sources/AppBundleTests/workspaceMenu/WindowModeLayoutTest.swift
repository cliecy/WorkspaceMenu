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

    override var isHiddenInCorner: Bool { hidden }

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
        assertEquals(calls.count, 3)
        assertEquals(calls[0].0, "arrange")
        assertEquals(calls[0].1, "next")
        assertEquals(calls[1].0, "arrange")
        assertEquals(calls[1].1, "prev")
        assertEquals(calls[2].0, "window-mode")
        assertEquals(calls[2].1, "toggle-floating")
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
}
