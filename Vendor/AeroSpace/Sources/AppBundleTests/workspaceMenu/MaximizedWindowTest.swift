@testable import AppBundle
import AppKit
import Common
import Testing

/// A window that takes the frames it is given.
private final class FrameWindow: Window {
    var rect: Rect

    @MainActor init(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, rect: Rect = Rect(topLeftX: 100, topLeftY: 100, width: 300, height: 200)) {
        self.rect = rect
        super.init(id: id, TestApp.shared, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    override func nativeFocus() {}
    override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { rect }
    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        rect = Rect(topLeftX: topLeft?.x ?? rect.topLeftX, topLeftY: topLeft?.y ?? rect.topLeftY,
                    width: size?.width ?? rect.width, height: size?.height ?? rect.height)
    }
}

/// Which maximized windows cover others, and when `fullscreen` is reported to the host.
@MainActor
@Suite(.serializedGlobally)
struct MaximizedWindowTest {
    private final class Changes { var list: [(id: UInt64, maximized: Bool, focused: Bool)] = [] }
    private let changes = Changes()

    init() {
        setUpWorkspacesForTests()
        TrayMenuModel.shared.isEnabled = true
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        let changes = changes
        workspaceMenuWindowMaximizedChanged = { id, _, maximized, focused in changes.list.append((id, maximized, focused)) }
    }

    private func run(_ command: String) async throws {
        _ = try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    private func covered() async -> [UInt64: Int] {
        Dictionary(uniqueKeysWithValues: await workspaceMenuMaximizedWindows().map { ($0.id, $0.covered) })
    }

    @Test func aMaximizedTileCoversTheOthersUntilTheHostsButton() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        _ = window.focusWindow()
        #expect(await workspaceMenuMaximizedWindows().isEmpty)
        try await run("fullscreen")
        let found = await workspaceMenuMaximizedWindows()
        assertEquals(found.map(\.id), [1])
        assertEquals(found.first?.workspace, name)
        assertEquals(found.first?.covered, 2) // The floating window is not a tile
        assertEquals(found.first?.focused, true)
        assertEquals(found.first?.restorable, true)
        // The panel's button never toggles: a second press changes and reports nothing.
        try await run("fullscreen off --window-id 1")
        try await run("fullscreen off --window-id 1")
        assertEquals(window.isFullscreen, false)
        #expect(await workspaceMenuMaximizedWindows().isEmpty)
        assertEquals(changes.list.map(\.maximized), [true, false])
        assertEquals(changes.list.map(\.focused), [true, true])
    }

    @Test func focusOnAnotherTileEndsItWithoutAReport() async throws {
        let workspace = Workspace.get(byName: name)
        let window = FrameWindow(id: 1, parent: workspace.rootTilingContainer)
        let other = FrameWindow(id: 2, parent: workspace.rootTilingContainer)
        _ = window.focusWindow()
        try await run("fullscreen")
        _ = other.focusWindow()
        #expect(await workspaceMenuMaximizedWindows().isEmpty)
        try await workspace.layoutWorkspace()
        assertEquals(window.isFullscreen, false)
        assertEquals(changes.list.count, 1)
    }

    @Test func aFocusedFloatingWindowLeavesTheTileMaximized() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        _ = window.focusWindow()
        try await run("fullscreen")
        _ = floating.focusWindow()
        let found = await workspaceMenuMaximizedWindows()
        assertEquals(found.map(\.id), [1])
        assertEquals(found.first?.focused, false) // ⌥F would maximize the floating window
    }

    @Test func aloneOrStackedCoversNothing() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        _ = window.focusWindow()
        try await run("fullscreen")
        #expect(await covered().isEmpty)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        window.markAsMostRecentChild()
        assertEquals(await covered(), [1: 1])
        workspace.rootTilingContainer.layout = .accordion
        #expect(await covered().isEmpty)
    }

    @Test func aStackBesideOtherTilesCountsOnlyTheTiles() async throws {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let stack = TilingContainer(parent: root, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST)
        let window = TestWindow.new(id: 2, parent: stack)
        TestWindow.new(id: 3, parent: stack)
        _ = window.focusWindow()
        try await run("fullscreen")
        assertEquals(await covered(), [2: 1])
    }

    @Test func nativeFullscreenWindowsAndKeepLayoutOffAreNotListed() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let native = TestWindow.new(id: 3, parent: workspace.macOsNativeFullscreenWindowsContainer)
        native.markAsMostRecentChild()
        #expect(await covered().isEmpty)
        _ = window.focusWindow()
        try await run("fullscreen")
        assertEquals(await covered(), [1: 1])
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [workspace.name: .onDemand], tiling: [:])
        #expect(await covered().isEmpty)
    }

    @Test func nothingWhilePaused() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        _ = window.focusWindow()
        try await run("fullscreen")
        TrayMenuModel.shared.isEnabled = false
        defer { TrayMenuModel.shared.isEnabled = true }
        #expect(await covered().isEmpty)
    }

    @Test func aRuleThatMaximizesIsNotReported() async {
        let workspace = Workspace.get(byName: name)
        let detected = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), rawRun: parseCommand("fullscreen on").cmdOrDie),
        ]
        await runOnWindowDetected(ifConventional: detected)
        assertEquals(detected.isFullscreen, true)
        assertEquals(changes.list.count, 0)
    }

    @Test func aFloatingWindowCoversTheTilesWhileItFillsTheDisplay() async throws {
        let workspace = Workspace.get(byName: name)
        let tile = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let floating = FrameWindow(id: 3, parent: workspace.floatingWindowsContainer)
        let small = floating.rect
        _ = floating.focusWindow()
        try await run("fullscreen")
        assertEquals(changes.list.map(\.id), [3])
        assertEquals(await covered(), [3: 2])
        // Dragged or resized away, it no longer covers the display.
        let full = floating.rect
        floating.rect = small
        #expect(await covered().isEmpty)
        floating.rect = full
        // A tile used after it is in front again.
        _ = tile.focusWindow()
        #expect(await covered().isEmpty)
        _ = floating.focusWindow()
        try await run("fullscreen off --window-id 3")
        assertEquals(floating.rect.width, small.width)
        assertEquals(changes.list.map(\.maximized), [true, false])
        #expect(await covered().isEmpty)
    }
}
