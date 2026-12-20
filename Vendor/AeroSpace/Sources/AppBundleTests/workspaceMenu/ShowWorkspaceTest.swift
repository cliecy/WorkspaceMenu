@testable import AppBundle
import Common
import Testing

private var landscape: MonitorInfo { makeTestMonitorInfo(id: 1, name: "LG ULTRAFINE (2)", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)) }
private var portrait: MonitorInfo { makeTestMonitorInfo(id: 2, name: "LG ULTRAFINE (1)", rect: Rect(topLeftX: 1920, topLeftY: -367, width: 1080, height: 1920)) }

/// `workspaceMenuShowWorkspace` shows a workspace on its own display for the panel's "look, don't go": focus
/// stays where it is, so the on-focus-changed and on-focused-monitor-changed callbacks (which move the mouse in
/// the starter config) never run.
@MainActor
@Suite(.serializedGlobally)
struct ShowWorkspaceTest {
    init() {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = [landscape, portrait]
        rearrangeMonitorsForTests()
        let onPortrait = [MonitorDescription.pattern("LG ULTRAFINE \\(1\\)")!]
        config.workspaceToMonitorForceAssignment = ["6": onPortrait, "7": onPortrait, "8": onPortrait, "9": onPortrait]
        Workspace.forceAssignWorkspaces()
    }

    @Test func testShowsWithoutMovingFocusOrRunningCallbacks() async {
        #expect(Workspace.get(byName: "1").focusWorkspace())
        #expect(portrait.setVisibleWorkspace(Workspace.get(byName: "6")))
        await checkOnFocusChangedCallbacks_nonCancellable() // Settle the last known focus first
        // Callbacks with a visible effect: if either ran, focus would end up on workspace 3 or 4
        config.onFocusChanged = parseCommand("workspace 3").cmdOrDie
        config.onFocusedMonitorChanged = parseCommand("workspace 4").cmdOrDie

        #expect(workspaceMenuShowWorkspace("9") == .shown)
        #expect(Workspace.get(byName: "9").isVisible)
        #expect(Workspace.get(byName: "9").workspaceMonitorInfo.name == "LG ULTRAFINE (1)")
        #expect(!Workspace.get(byName: "6").isVisible)
        #expect(globalFocus.workspace.name == "1")
        await checkOnFocusChangedCallbacks_nonCancellable()
        #expect(globalFocus.workspace.name == "1") // Neither callback ran

        // The same callbacks do run when focus really moves, so the check above can fail
        #expect(Workspace.get(byName: "8").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        #expect(globalFocus.workspace.name != "8")
    }

    @Test func testOtherCases() {
        #expect(Workspace.get(byName: "1").focusWorkspace())
        #expect(portrait.setVisibleWorkspace(Workspace.get(byName: "6")))
        #expect(workspaceMenuShowWorkspace("1") == .alreadyVisible)
        #expect(workspaceMenuShowWorkspace("6") == .alreadyVisible)
        // Workspace 2 lives on the focused display: the host switches to it instead
        #expect(workspaceMenuShowWorkspace("2") == .focusedMonitor)
        #expect(globalFocus.workspace.name == "1" && Workspace.get(byName: "1").isVisible)
        // Pinned elsewhere since it was bound: the force assignment wins
        _ = Workspace.get(byName: "7")
        config.workspaceToMonitorForceAssignment["7"] = [.pattern("LG ULTRAFINE \\(2\\)")!]
        #expect(workspaceMenuShowWorkspace("7") == .notAllowed)
        #expect(Workspace.get(byName: "6").isVisible)
    }
}
