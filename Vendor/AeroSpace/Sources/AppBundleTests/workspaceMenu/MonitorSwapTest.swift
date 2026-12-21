@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: gcMonitors() notices a display that changes size while the number of displays stays the same.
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

    @Test func anUnchangedLayoutKeepsItsMonitors() {
        let before = Monitor.all.map(ObjectIdentifier.init)
        gcMonitors()
        assertEquals(Monitor.all.map(ObjectIdentifier.init), before)
    }
}
