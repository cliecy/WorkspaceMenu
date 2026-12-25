@testable import AppBundle
import Common
import Testing

/// Which window counts as used last. What a command does to one that hasn't the focus is no use of it.
@MainActor @Suite(.serializedGlobally) struct UsedLastTest {
    init() { setUpWorkspacesForTests() }

    private func run(_ command: String) async {
        #expect(await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue == 0, "\(command)")
        for workspace in Workspace.all { workspace.normalizeContainers() }
    }

    private var focused: UInt64? { globalFocus.windowOrNil?.windowId.rawId }

    /// A row of 1 and 2 above 3. Window 1 was used last there.
    private func rowAbove() -> [Window] {
        let root = Workspace.get(byName: "a").rootTilingContainer
        root.changeOrientation(.v)
        let row = TilingContainer.newHTiles(parent: root, adaptiveWeight: 1)
        let windows = [TestWindow.new(id: 1, parent: row), TestWindow.new(id: 2, parent: row), TestWindow.new(id: 3, parent: root)]
        for index in [1, 0, 2] { _ = windows[index].focusWindow() }
        return windows
    }

    @Test func focusGoesToTheOneUsedLastNotToTheOneMovedLast() async {
        _ = rowAbove()
        await run("move --window-id 2 left")
        await run("focus up")
        #expect(focused == 1)
    }

    @Test func aWindowThatIsSentToAWorkspaceIsNotTheOneUsedLastThere() async {
        _ = rowAbove()
        let there = Workspace.get(byName: "b")
        let old = TestWindow.new(id: 4, parent: there.rootTilingContainer), last = TestWindow.new(id: 5, parent: there.rootTilingContainer)
        _ = old.focusWindow()
        _ = last.focusWindow()
        _ = Workspace.get(byName: "a").focusWorkspace()
        await run("move-node-to-workspace --window-id 2 b")
        #expect(there.mostRecentWindowRecursive == last)
        await run("workspace b")
        #expect(focused == 5)
    }

    /// The window in front of an accordion is the one used last, also when others change places in there.
    @Test func whatStandsInFrontOfAnAccordionStays() async {
        let root = Workspace.get(byName: "a").rootTilingContainer
        root.layout = .accordion
        let windows = (1 ... 4).map { TestWindow.new(id: OpaqueWindowId($0), parent: root) }
        _ = windows[1].focusWindow()
        _ = Workspace.get(byName: "b").focusWorkspace()
        await run("move --window-id 4 left")
        await run("swap --window-id 1 right")
        #expect(root.mostRecentChild == windows[1])
    }

    /// Main window 1 and a stack of 2 and 3. The key back undoes the move of 2, also if 3 was used later than 1.
    @Test(arguments: [[1, 3, 2], [3, 1, 2]], [false, true]) func aMoveAndItsOppositeChangeNothing(_ used: [Int], _ looksAtOther: Bool) async {
        let workspace = Workspace.get(byName: "a")
        workspaceMenuSetTilingLayouts(default: .shaped(.main), workspaces: [:])
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        workspace.conformToLayout()
        for number in used { _ = windows[number - 1].focusWindow() }
        await run("move left")
        workspace.conformToLayout()
        #expect(workspaceMenuSlotOrder(workspace.name) == [2, 1, 3])
        if looksAtOther {
            _ = windows[2].focusWindow()
            _ = windows[1].focusWindow()
        }
        await run("move right")
        workspace.conformToLayout()
        #expect(workspaceMenuSlotOrder(workspace.name) == [1, 2, 3])
    }
}
