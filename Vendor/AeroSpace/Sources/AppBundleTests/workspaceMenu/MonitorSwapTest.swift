@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: gcMonitors() notices a display that changes its frame or visible frame while the number of
// displays stays the same.
@MainActor
@Suite(.serializedGlobally)
struct MonitorSwapTest {
    init() async throws {
        setUpWorkspacesForTests()
    }

    @Test func aDisplaySwappedAtTheSameCornerIsReadAgain() {
        let workspace = Workspace.get(byName: name)
        assertTrue(workspace.focusWorkspace())
        assertEquals(workspace.workspaceMonitorInfo.rect.width, 1920)

        // The external 1920 × 1080 display goes, the built-in one takes its place at (0, 0).
        let builtIn = Rect(topLeftX: 0, topLeftY: 0, width: 1512, height: 982)
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: "Built-in", rect: builtIn)]
        gcMonitors()

        assertEquals(Monitor.all.count, 1)
        assertEquals(workspace.workspaceMonitorInfo.rect.width, 1512)
        assertEquals(workspace.workspaceMonitorInfo.visibleRect.height, 982)
    }

    @Test func theDockMovingAwayIsReadWithoutLosingTheWorkspace() {
        let workspace = Workspace.get(byName: name)
        assertTrue(workspace.focusWorkspace())
        let monitor = Monitor.all.singleOrNil()
        let full = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        // Same display and count; only the visible frame changes, as when the Dock moves to or from it.
        let visible = Rect(topLeftX: 0, topLeftY: 25, width: 1920, height: 1000)
        unsafe testMonitorInfos = [DockedMonitorInfo(rect: full, visibleRect: visible)]
        gcMonitors()

        assertTrue(Monitor.all.singleOrNil() === monitor)
        assertEquals(workspace.workspaceMonitorInfo.visibleRect.height, 1000)
        assertTrue(workspace.isVisible)
    }
}

/// A display whose visible frame is smaller than its frame, as with the Dock on it.
private struct DockedMonitorInfo: MonitorInfo {
    let rect: Rect
    let visibleRect: Rect
    var monitorAppKitNsScreenScreensId: Int { 1 }
    var name: String { "Docked" }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    var isMain: Bool { true }
}
