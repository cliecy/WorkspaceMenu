@testable import AppBundle
import Common
import Testing

/// Which floating windows a person floated (the host offers to return those) and when a float or a return is
/// announced: from a key or a command in an automatic workspace, never from an on-window-detected rule.
@MainActor
@Suite(.serializedGlobally)
struct FloatingOriginTest {
    private final class Changes { var list: [(UInt64, Bool)] = [] }
    private let changes = Changes()

    init() {
        setUpWorkspacesForTests()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        let changes = changes
        workspaceMenuWindowFloatingChanged = { id, _, floating, _ in changes.list.append((id, floating)) }
    }

    private func run(_ command: String) async throws {
        _ = try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    @Test func aFloatByCommandIsAPersonsAndIsAnnounced() async throws {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        try await run("layout floating --window-id 1")
        assertEquals(workspaceMenuHandFloatedWindows(), [1])
        assertEquals(changes.list.map(\.0), [1])
        assertEquals(changes.list.map(\.1), [true])
        // Floating it again moves nothing and announces nothing.
        try await run("layout floating --window-id 1")
        assertEquals(changes.list.count, 1)
        try await run("layout tiling --window-id 1")
        assertEquals(workspaceMenuHandFloatedWindows(), [])
        assertEquals(changes.list.map(\.1), [true, false])
    }

    @Test func theToggleKeyIsAnnouncedBothWays() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        _ = window.focusWindow()
        try await run("layout floating tiling")
        assertEquals(workspaceMenuHandFloatedWindows(), [1])
        try await run("layout floating tiling")
        assertEquals(workspaceMenuHandFloatedWindows(), [])
        assertEquals(changes.list.map(\.1), [true, false])
    }

    @Test func aRuleFloatIsNotAPersonsAndIsNotAnnounced() async {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let detected = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), rawRun: parseCommand("layout floating").cmdOrDie),
        ]
        await runOnWindowDetected(ifConventional: detected)
        assertEquals(detected.isFloating, true)
        assertEquals(workspaceMenuHandFloatedWindows(), [])
        assertEquals(changes.list.count, 0)
    }

    @Test func aRuleTheHostAppliedLeavesTheWindowOutOfReturnAll() async throws {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        try await run("layout floating --window-id 1")
        workspaceMenuNoteRuleFloated(1)
        assertEquals(workspaceMenuHandFloatedWindows(), [])
    }

    @Test func nothingIsAnnouncedOrListedOutsideAutomaticWorkspaces() async throws {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        try await run("layout floating --window-id 1")
        changes.list = []
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [workspace.name: .onDemand], tiling: [:])
        assertEquals(workspaceMenuHandFloatedWindows(), [])
        try await run("layout tiling --window-id 1")
        assertEquals(changes.list.count, 0)
    }
}
