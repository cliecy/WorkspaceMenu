@testable import AppBundle
import Common
import Testing

private var landscape: MonitorInfo { makeTestMonitorInfo(id: 1, name: "Landscape", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)) }
private var portrait: MonitorInfo { makeTestMonitorInfo(id: 2, name: "Portrait", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1080, height: 1920)) }

@MainActor
@Suite(.serializedGlobally)
struct AutoRootOrientationTest {
    init() {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = [landscape, portrait]
        rearrangeMonitorsForTests()
        config.defaultRootContainerOrientation = .auto
    }

    @Test func testLandscapeToPortraitViaForceAssignment() {
        let workspace = Workspace.get(byName: "a")
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1, index: INDEX_BIND_LAST).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        workspace.normalizeContainers()
        assertEquals(workspace.workspaceMonitorInfo.name, "Landscape")
        assertEquals(workspace.rootTilingContainer.orientation, .h)

        // [workspace-to-monitor-force-assignment] changed and the config reloaded
        config.workspaceToMonitorForceAssignment = ["a": [.pattern("Portrait")!]]
        Workspace.forceAssignWorkspaces()
        workspace.normalizeContainers()

        assertEquals(workspace.workspaceMonitorInfo.name, "Portrait")
        assertEquals(workspace.rootTilingContainer.orientation, .v)
        // Nested containers are left alone
        assertEquals(workspace.rootTilingContainer.layoutDescription, .v_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    @Test func testPortraitToLandscapeViaMoveWorkspaceToMonitor() async throws {
        let workspace = Workspace.get(byName: "b")
        #expect(portrait.setVisibleWorkspace(workspace))
        #expect(workspace.focusWorkspace())
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .v)

        let result = try await parseCommand("move-workspace-to-monitor main").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        workspace.normalizeContainers()

        assertEquals(workspace.workspaceMonitorInfo.name, "Landscape")
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testEmptyWorkspace() {
        let workspace = Workspace.get(byName: "c")
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .h)

        config.workspaceToMonitorForceAssignment = ["c": [.secondary]]
        Workspace.forceAssignWorkspaces()
        workspace.normalizeContainers()
        assertEquals(workspace.workspaceMonitorInfo.name, "Portrait")
        assertEquals(workspace.rootTilingContainer.orientation, .v)

        config.workspaceToMonitorForceAssignment = ["c": [.main]]
        Workspace.forceAssignWorkspaces()
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .h)
    }

    @Test func testMonitorDisconnect() {
        let workspace = Workspace.get(byName: "d")
        #expect(portrait.setVisibleWorkspace(workspace))
        #expect(workspace.focusWorkspace())
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .v)

        unsafe testMonitorInfos = [landscape]
        gcMonitors() // The portrait monitor's workspaces move to the main monitor
        workspace.normalizeContainers()

        assertEquals(workspace.workspaceMonitorInfo.name, "Landscape")
        assertEquals(workspace.rootTilingContainer.orientation, .h)
    }

    @Test func testNonAutoConfigIsUntouched() {
        for (setting, expected) in [(DefaultContainerOrientation.horizontal, Orientation.h), (.vertical, .v)] {
            config.defaultRootContainerOrientation = setting
            config.workspaceToMonitorForceAssignment = [:]
            let workspace = Workspace.get(byName: "e-\(setting)")
            TestWindow.new(id: setting == .horizontal ? 1 : 2, parent: workspace.rootTilingContainer)
            workspace.normalizeContainers()
            assertEquals(workspace.rootTilingContainer.orientation, expected)

            for monitor in ["Portrait", "Landscape"] {
                config.workspaceToMonitorForceAssignment = [workspace.name: [.pattern(monitor)!]]
                Workspace.forceAssignWorkspaces()
                workspace.normalizeContainers()
                assertEquals(workspace.workspaceMonitorInfo.name, monitor)
                assertEquals(workspace.rootTilingContainer.orientation, expected)
            }
        }
    }

    @Test func testManualRootOrientationSurvivesUntilShapeChanges() {
        let workspace = Workspace.get(byName: "f")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .h)

        workspace.rootTilingContainer.changeOrientation(.v) // What `split` / `layout` on the root do
        for _ in 1 ... 2 { workspace.normalizeContainers() } // Staying on the same monitor keeps the manual choice
        assertEquals(workspace.rootTilingContainer.orientation, .v)

        // On the portrait monitor the manual choice already matches the shape, so nothing changes
        config.workspaceToMonitorForceAssignment = ["f": [.pattern("Portrait")!]]
        Workspace.forceAssignWorkspaces()
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .v)

        // Back on the landscape monitor, the root follows the shape again
        config.workspaceToMonitorForceAssignment = ["f": [.pattern("Landscape")!]]
        Workspace.forceAssignWorkspaces()
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .h)
    }
}
