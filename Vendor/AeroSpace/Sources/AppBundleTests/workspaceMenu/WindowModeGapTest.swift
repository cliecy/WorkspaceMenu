@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: window-mode behaviour that the other workspaceMenu suites leave unchecked. Each test pins a
// rule from docs/window-modes.md or a code comment in WindowModes.swift that a plausible regression would
// break without failing any other test.
//
// TestWindows are never in MacWindow.allWindowsMap, so enforceWorkspaceWindowModes drops their flags unless
// they are in the closed-windows cache. As in WindowModeEnforceTest, tests call cacheClosedWindowIfNeeded()
// after the last mode-table change or command and before enforce.

/// Records every frame request, so a test can tell whether a layout pass placed the window.
private final class GapFrameWindow: Window, CustomStringConvertible {
    var rect: Rect?
    var frames: [(Point?, CGSize?)] = []

    @MainActor
    init(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, rect: Rect?) {
        self.rect = rect
        super.init(id: id, TestApp.shared, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestApp.shared._windows.append(self)
    }

    nonisolated var description: String { "GapFrameWindow(\(windowId))" }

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
    }
}

@MainActor private final class GapRecorder {
    var calls: [(command: String, action: String, workspace: String)] = []
}

@MainActor
@Suite(.serializedGlobally)
struct WindowModeGapTest {
    init() async throws {
        setUpWorkspacesForTests()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        resetClosedWindowsCache()
        config.onWindowDetected = []
        workspaceMenuActionHandler = nil
        // Purge the private pinned/dialog/modeFloated sets. Window ids are reused across tests.
        try await enforceWorkspaceWindowModes()
    }

    private func setModes(_ modes: [String: WorkspaceMenuWindowMode]) {
        workspaceMenuSetWindowModes(default: .automatic, workspaces: modes, tiling: [:])
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 100) -> Rect {
        Rect(topLeftX: x, topLeftY: y, width: w, height: h)
    }

    private func run(_ raw: String) async -> CmdResult {
        await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    // MARK: - Retile order

    /// "Windows that floated only because of the mode join the tiling tree in left-to-right order."
    /// The window further left wins even when it sits lower on the screen.
    @Test func retileOrdersByXBeforeY() async throws {
        let ws = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: ws.floatingWindowsContainer, rect: rect(800, 0))
        TestWindow.new(id: 2, parent: ws.floatingWindowsContainer, rect: rect(0, 600))
        TestWindow.new(id: 3, parent: ws.floatingWindowsContainer, rect: rect(400, 300))
        for id: OpaqueWindowId in [1, 2, 3] { recordNewWindowOrigin(id, .modeFloat) }
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(3), .window(1)]))
    }

    // MARK: - Native workspaces never apply tiled frames

    /// layoutRecursive skips the root tiling container in every floating mode, native included.
    @Test func layoutWorkspaceSkipsRootInNative() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .native])
        let w1 = GapFrameWindow(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0))
        let w2 = GapFrameWindow(id: 2, parent: ws.rootTilingContainer, rect: rect(100, 0))
        assertTrue(w1.focusWindow())
        assertTrue(ws.isVisible)

        // Control: the same tree in an automatic workspace is laid out, so a zero count below means "skipped".
        setModes([:])
        try await ws.layoutWorkspace()
        assertTrue(w1.frames.count > 0)
        assertTrue(w2.frames.count > 0)
        w1.frames.removeAll()
        w2.frames.removeAll()

        setModes([ws.name: .native])
        try await ws.layoutWorkspace()
        assertEquals(w1.frames.count, 0)
        assertEquals(w2.frames.count, 0)
    }

    // MARK: - Pinned and mode-floated flags

    /// recordExplicitTiling "clears every reason to float", the mode flag included.
    @Test func recordExplicitTilingClearsModeFlag() {
        recordNewWindowOrigin(1, .modeFloat)
        assertTrue(keepsGeometryOnQuit(1))
        recordExplicitTiling(1)
        assertFalse(keepsGeometryOnQuit(1))
    }

    /// An explicit float request replaces the mode flag. Once the user lets the window join layouts again,
    /// no stale mode flag is left behind.
    @Test func explicitFloatingReplacesModeFlag() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        recordNewWindowOrigin(1, .modeFloat)
        assertTrue(w.focusWindow())
        let result = await run("layout floating")
        assertEquals(result.exitCode.rawValue, 0)
        assertTrue(keepsGeometryOnQuit(1)) // Pinned
        assertEquals(await workspaceMenuToggleFocusedFloating(), .included)
        assertFalse(keepsGeometryOnQuit(1))
        assertTrue(w.isFloating)
    }

    /// The on-demand pass marks only windows that float because of the mode, never windows kept out of
    /// layouts. Including such a window again leaves it with no flag until the next pass decides.
    @Test func onDemandPassDoesNotMarkPinnedWindows() async throws {
        let ws = Workspace.get(byName: name)
        setModes([ws.name: .onDemand])
        let w = TestWindow.new(id: 1, parent: ws.floatingWindowsContainer)
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .excluded)
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertTrue(keepsGeometryOnQuit(1)) // Still pinned
        assertEquals(await workspaceMenuToggleFocusedFloating(), .included)
        assertFalse(keepsGeometryOnQuit(1))
    }

    /// A pinned window stays floating in automatic mode even if it also carries the mode flag. A pinned
    /// MacWindow gets that flag when the engine re-detects it in an on-demand workspace
    /// (relayoutWindow records origin .modeFloat), which TestWindow cannot reach, so the flag is set directly.
    @Test func pinnedWindowWithModeFlagStaysFloatingInAutomatic() async throws {
        let ws = Workspace.get(byName: name)
        let w = TestWindow.new(id: 1, parent: ws.rootTilingContainer, rect: rect(0, 0, 640, 480))
        assertTrue(w.focusWindow())
        assertEquals(await workspaceMenuToggleFocusedFloating(), .floated)
        setModes([ws.name: .onDemand])
        recordNewWindowOrigin(1, .modeFloat) // Re-detected while the workspace was on-demand
        setModes([:])
        cacheClosedWindowIfNeeded()
        try await enforceWorkspaceWindowModes()
        assertTrue(w.isFloating)
        assertEquals(ws.floatingWindows.map(\.windowId), [1])
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
        assertTrue(keepsGeometryOnQuit(1))
    }

    // MARK: - window-mode command

    /// "Both commands act on the focused workspace, or on `--workspace <name>`."
    @Test func windowModeForwardsWorkspaceFlag() async {
        assertTrue(Workspace.get(byName: "A").focusWorkspace())
        let rec = GapRecorder()
        workspaceMenuActionHandler = { c, a, w in rec.calls.append((c, a, w)); return (true, "") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("window-mode --workspace B on-demand")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(rec.calls.count, 1)
        assertEquals(rec.calls.first?.command, "window-mode")
        assertEquals(rec.calls.first?.action, "on-demand")
        assertEquals(rec.calls.first?.workspace, "B")
        assertEquals(globalFocus.workspace.name, "A")
    }

    @Test func windowModeUnknownWorkspaceFlagIsForwardedByName() async {
        assertTrue(Workspace.get(byName: "A").focusWorkspace())
        let rec = GapRecorder()
        workspaceMenuActionHandler = { c, a, w in rec.calls.append((c, a, w)); return (true, "") }
        defer { workspaceMenuActionHandler = nil }
        _ = await run("window-mode --workspace wmg_target native")
        assertEquals(rec.calls.map(\.workspace), ["wmg_target"])
    }

    /// A mode change rearranges windows, so a frozen world from before it must not be restored later.
    @Test func windowModeCommandResetsClosedWindowsCache() async {
        TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer)
        workspaceMenuActionHandler = { _, _, _ in (true, "") }
        defer { workspaceMenuActionHandler = nil }
        cacheClosedWindowIfNeeded()
        assertTrue(isInClosedWindowsCache(1))
        let result = await run("window-mode cycle")
        assertEquals(result.exitCode.rawValue, 0)
        assertFalse(isInClosedWindowsCache(1))
    }

    @Test func arrangeCommandResetsClosedWindowsCache() async {
        TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer)
        workspaceMenuActionHandler = { _, _, _ in (true, "") }
        defer { workspaceMenuActionHandler = nil }
        cacheClosedWindowIfNeeded()
        assertTrue(isInClosedWindowsCache(1))
        _ = await run("arrange next")
        assertFalse(isInClosedWindowsCache(1))
    }
}
