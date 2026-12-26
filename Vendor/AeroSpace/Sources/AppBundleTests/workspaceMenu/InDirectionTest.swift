@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// What `Surroundings` hands to the rule, and today's rule for displays and floating windows. That every command asks it:
/// the tests of the commands.
@MainActor
@Suite(.serializedGlobally)
struct InDirectionTest {
    init() { setUpWorkspacesForTests() }

    private func displays(_ rects: [Rect]) {
        unsafe testMonitorInfos = rects.enumerated().map { makeTestMonitorInfo(id: $0 + 1, name: "\($0 + 1)", rect: $1) }
        rearrangeMonitorsForTests()
    }

    private func threeInARow() {
        displays((0 ..< 3).map { Rect(topLeftX: CGFloat($0) * 1920, topLeftY: 0, width: 1920, height: 1080) })
    }

    private func shown(on display: Int) -> Workspace { globalUnsortedMonitorInfos[display - 1].visibleWorkspace }

    private func run(_ raw: String) async -> Bool {
        await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue == 0
    }

    // MARK: What there is to choose from

    @Test func framesAreThoseOfTheTreeThisMoment() {
        threeInARow()
        let left = shown(on: 1), right = shown(on: 2)
        config.gaps = Gaps(inner: .zero, outer: .init(left: 30, bottom: 30, top: 30, right: 30))
        let tile = TestWindow.new(id: 1, parent: left.rootTilingContainer, adaptiveWeight: 960)
        TestWindow.new(id: 2, parent: left.rootTilingContainer, adaptiveWeight: 960)
        tile.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 4000, topLeftY: 0, width: 100, height: 100) // From before
        let floating = TestWindow.new(id: 3, parent: right.floatingWindowsContainer)
        let floatingRect = Rect(topLeftX: 2000, topLeftY: 700, width: 300, height: 200)
        SwitchDriver.shared.appears(floating.number, at: floatingRect)
        TestWindow.new(id: 4, parent: right.floatingWindowsContainer) // Nobody has seen it yet
        TestWindow.new(id: 5, parent: Workspace.get(byName: "hidden").rootTilingContainer)

        let fromTile = Surroundings(tile, in: left)
        let windows = fromTile.windows.sorted { $0.window.number < $1.window.number }
        assertEquals(windows.map(\.window.windowId), [1, 2, 3])
        assertEquals(windows.map(\.frame.cgRect), [CGRect(x: 0, y: 0, width: 960, height: 1080), CGRect(x: 960, y: 0, width: 960, height: 1080), floatingRect.cgRect])
        assertEquals(fromTile.from.cgRect, CGRect(x: 0, y: 0, width: 960, height: 1080))
        assertEquals(fromTile.displays.map(\.name), ["1", "2", "3"])
        assertEquals(Surroundings(floating, in: right).from.cgRect, floatingRect.cgRect)
        assertEquals(Surroundings(floating, in: right).display.name, "2")

        assertEquals(Surroundings(Window.get(byId: 4), in: right).from.cgRect, right.workspaceMonitorInfo.rect.cgRect)
        assertEquals(Surroundings(nil, in: right).from.cgRect, right.workspaceMonitorInfo.rect.cgRect)

        tile.isFullscreen = true
        assertEquals(Surroundings(tile, in: left).from.width, 960) // Another one is in front, so the next pass ends it
        tile.markAsMostRecentChild()
        assertEquals(Surroundings(tile, in: left).from.cgRect, left.workspaceMonitorInfo.rect.cgRect)
    }

    /// A command that names a window can start from a workspace nobody sees.
    @Test func theWorkspaceOfTheCommandCountsAlsoWhenHidden() {
        let hidden = Workspace.get(byName: "hidden")
        for id in 1 ... 2 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: hidden.rootTilingContainer, adaptiveWeight: 960) }
        let seen = Surroundings(Window.get(byId: 2), in: hidden)
        assertEquals(seen.from.minX, 960)
        #expect(!seen.hasFocus)
    }

    @Test func aScrollingRowCountsAsFarAsItIsInView() {
        threeInARow()
        workspaceMenuSetTilingLayouts(default: .scrolling, workspaces: [:])
        let workspace = shown(on: 2)
        let windows = (1 ... 6).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: workspace.rootTilingContainer) }
        workspace.conformToLayout()
        for focused in windows {
            _ = focused.focusWindow()
            workspace.conformToLayout()
            // What the last pass noted is of no use: the row may have scrolled since
            for window in windows { window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: -5000, topLeftY: 0, width: 10, height: 10) }
            let seen = Surroundings(focused, in: workspace)
            let display = workspace.workspaceMonitorInfo.rect
            #expect(seen.windows.contains { $0.window == focused })
            #expect(seen.windows.count < windows.count)
            #expect(seen.from.width > 100 && seen.from.cgRect != display.cgRect)
            for (_, frame) in seen.windows {
                #expect(frame.minX >= display.minX && frame.maxX <= display.maxX && frame.width > 0)
            }
        }
    }

    /// `focus` puts floating windows into the tree for a moment. What it looks from is where they float.
    @Test func lookingAroundChangesNothing() {
        workspaceMenuSetTilingLayouts(default: .scrolling, workspaces: [:])
        let workspace = globalFocus.workspace
        for id in 1 ... 5 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.rootTilingContainer) }
        workspace.conformToLayout()
        _ = Window.get(byId: 1)!.focusWindow() // The row hasn't scrolled there yet
        let strip = strips[workspace.name]?.strip, tree = workspace.rootTilingContainer.layoutDescription
        for direction in CardinalDirection.allCases { _ = Surroundings(globalFocus.windowOrNil, in: workspace).look(direction) }
        #expect(strips[workspace.name]?.strip == strip)
        assertEquals(workspace.rootTilingContainer.layoutDescription, tree)
    }

    // MARK: Displays

    @Test func displaysInARowAndAroundTheEnd() {
        threeInARow()
        func look(from display: Int, _ direction: CardinalDirection) -> [String?] {
            let seen = Surroundings(nil, in: shown(on: display)).look(direction)
            return [seen.display?.name, seen.wrappedDisplay?.name]
        }
        assertEquals(look(from: 1, .right), ["2", "2"])
        assertEquals(look(from: 2, .right), ["3", "3"])
        assertEquals(look(from: 3, .right), [nil, "1"])
        assertEquals(look(from: 1, .left), [nil, "3"])
        assertEquals(look(from: 2, .up), [nil, "2"])
    }

    /// The tree still has a display that macOS no longer lists. The one with its number stands in for it, or the main one.
    @Test func aDisplayThatIsGone() {
        threeInARow()
        func look(id: Int) -> String? {
            let gone = makeTestMonitorInfo(id: id, name: "gone", rect: Rect(topLeftX: 9000, topLeftY: 0, width: 100, height: 100))
            return Surroundings(nil, in: globalFocus.workspace, on: gone).look(.right).display?.name
        }
        assertEquals(look(id: 9), "2")
        assertEquals(look(id: 2), "3")
    }

    /// The four that go to a display agree, also at the end of a workspace's tree.
    @Test func everyCommandGoesToTheSameDisplay() async {
        for command in ["focus --boundaries all-monitors-outer-frame", "move --boundaries all-monitors-outer-frame", "focus-monitor", "move-node-to-monitor --focus-follows-window", "move-workspace-to-monitor"] {
            setUpWorkspacesForTests()
            threeInARow()
            let window = TestWindow.new(id: 1, parent: shown(on: 2).rootTilingContainer)
            _ = window.focusWindow()
            #expect(await run(command + " right"))
            assertEquals(globalFocus.workspace.workspaceMonitorInfo.name, "3", additionalMsg: command)
        }
    }

    // MARK: Floating windows

    private func float(_ rects: [Int: (CGFloat, CGFloat)]) -> Workspace {
        let workspace = globalFocus.workspace
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: [:])
        for (id, at) in rects.sorted(by: { $0.key < $1.key }) {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: at.0, topLeftY: at.1, width: 400, height: 300))
        }
        _ = Window.get(byId: 1)!.focusWindow()
        return workspace
    }

    @Test func amongFloatingWindowsTheNearestInTheRow() async {
        _ = float([1: (0, 0), 2: (500, 0), 3: (1000, 0), 4: (0, 400), 5: (450, 600)])
        for (command, expected) in [("focus right", 2), ("focus right", 3), ("focus left", 2), ("focus left", 1), ("focus down", 4), ("focus up", 1)] {
            #expect(await run(command))
            assertEquals(globalFocus.windowOrNil?.windowId, OpaqueWindowId(UInt64(expected)), additionalMsg: command)
        }
        #expect(await run("focus --boundaries-action fail left") == false)
        #expect(await run("focus --boundaries-action wrap-around-the-workspace left"))
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    @Test func floatingWindowsOnTopOfEachOtherTakeTurns() async {
        _ = float([1: (0, 0), 2: (0, 0), 3: (4, 0)])
        _ = await run("focus down")
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
        _ = await run("focus up")
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        _ = await run("focus up")
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    @Test func fromTheLastFloatingWindowToTheNextDisplay() async {
        threeInARow()
        _ = shown(on: 1).focusWorkspace()
        _ = float([1: (0, 0), 2: (500, 0)])
        #expect(await run("focus --boundaries all-monitors-outer-frame right"))
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
        #expect(await run("focus --boundaries all-monitors-outer-frame right"))
        assertEquals(globalFocus.workspace.workspaceMonitorInfo.name, "2")
    }
}
