@testable import AppBundle
import Common
import Testing

private var landscape: MonitorInfo { makeTestMonitorInfo(id: 1, name: "LG ULTRAFINE (2)", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)) }
private var portrait: MonitorInfo { makeTestMonitorInfo(id: 2, name: "LG ULTRAFINE (1)", rect: Rect(topLeftX: 1920, topLeftY: -367, width: 1080, height: 1920)) }

/// `workspaceMenuWorkspaceShapeChanged` tells the host when a workspace is visible on a display of the other
/// shape, so Arrange-by-layout workspaces that follow the screen get the layout for the new shape.
@MainActor
@Suite(.serializedGlobally)
struct WorkspaceShapeChangeTest {
    init() {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = [landscape, portrait]
        rearrangeMonitorsForTests()
    }

    private func displaysChanged(to monitors: [MonitorInfo]) {
        unsafe testMonitorInfos = monitors
        rearrangeMonitorsForTests()
        Workspace.forceAssignWorkspaces()
        noteWorkspaceMonitorShapes()
    }

    @Test func testReportsVisibleWorkspaceOnOtherShape() {
        var reported: [String] = []
        workspaceMenuWorkspaceShapeChanged = { reported.append($0) }
        let workspace = Workspace.get(byName: "9")
        #expect(portrait.setVisibleWorkspace(workspace))
        noteWorkspaceMonitorShapes()
        #expect(reported == []) // The first sighting only records the shape

        displaysChanged(to: [landscape]) // LG (1) unplugged: workspace 9 moves to the landscape display
        #expect(workspace.workspaceMonitorInfo.name == "LG ULTRAFINE (2)")
        #expect(workspace.isVisible == false)
        #expect(reported == []) // Hidden: its windows sit in a corner and can't be arranged yet

        #expect(workspace.focusWorkspace())
        noteWorkspaceMonitorShapes()
        #expect(reported == ["9"])
        noteWorkspaceMonitorShapes()
        #expect(reported == ["9"]) // Reported once

        displaysChanged(to: [landscape, portrait])
        config.workspaceToMonitorForceAssignment = ["9": [.pattern("LG ULTRAFINE \\(1\\)")!]]
        Workspace.forceAssignWorkspaces()
        #expect(portrait.setVisibleWorkspace(workspace))
        noteWorkspaceMonitorShapes()
        #expect(workspace.workspaceMonitorInfo.name == "LG ULTRAFINE (1)")
        #expect(reported == ["9", "9"])
    }

    @Test func testHiddenRoundTripIsNotReported() {
        var reported: [String] = []
        workspaceMenuWorkspaceShapeChanged = { reported.append($0) }
        let workspace = Workspace.get(byName: "9")
        #expect(portrait.setVisibleWorkspace(workspace))
        noteWorkspaceMonitorShapes()
        #expect(portrait.setVisibleWorkspace(Workspace.get(byName: "6")))
        displaysChanged(to: [landscape]) // Sleep: workspace 9 is hidden on the landscape display
        displaysChanged(to: [landscape, portrait]) // Wake
        config.workspaceToMonitorForceAssignment = ["9": [.pattern("LG ULTRAFINE \\(1\\)")!]]
        Workspace.forceAssignWorkspaces()
        #expect(portrait.setVisibleWorkspace(workspace))
        noteWorkspaceMonitorShapes()
        #expect(reported == []) // Back on a portrait display before anyone saw it on the landscape one
    }
}
