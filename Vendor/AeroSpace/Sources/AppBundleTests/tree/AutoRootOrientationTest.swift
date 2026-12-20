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

    @Test func testManualRootOrientationSurvivesShapeChanges() {
        let workspace = Workspace.get(byName: "f")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .h)

        workspace.rootTilingContainer.changeOrientation(.v) // What `split` on the root does
        for _ in 1 ... 2 { workspace.normalizeContainers() } // Staying on the same monitor keeps the manual choice
        assertEquals(workspace.rootTilingContainer.orientation, .v)

        // The manual choice is kept on monitors of either shape
        for monitor in ["Portrait", "Landscape", "Portrait", "Landscape"] {
            config.workspaceToMonitorForceAssignment = ["f": [.pattern(monitor)!]]
            Workspace.forceAssignWorkspaces()
            workspace.normalizeContainers()
            assertEquals(workspace.workspaceMonitorInfo.name, monitor)
            assertEquals(workspace.rootTilingContainer.orientation, .v)
        }
    }
}

// The setup of the bug report: two LG UltraFine displays, LG (2) landscape and main, LG (1) rotated to portrait,
// plus the built-in display while the lid is open. Workspace 9 prefers the built-in display, then LG (1).
private let builtInName = "Built-in Retina Display"
private func builtIn(main: Bool = false) -> MonitorInfo {
    makeTestMonitorInfo(id: 3, name: builtInName, rect: Rect(topLeftX: main ? 0 : -1512, topLeftY: 0, width: 1512, height: 982))
}
private var lg2: MonitorInfo { makeTestMonitorInfo(id: 1, name: "LG ULTRAFINE (2)", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)) }
private var lg1: MonitorInfo { makeTestMonitorInfo(id: 2, name: "LG ULTRAFINE (1)", rect: Rect(topLeftX: 1920, topLeftY: -367, width: 1080, height: 1920)) }

@MainActor
@Suite(.serializedGlobally)
struct AutoRootOrientationMonitorChangesTest {
    init() {
        setUpWorkspacesForTests()
        config.defaultRootContainerOrientation = .auto
        config.enableNormalizationFlattenContainers = false
        config.enableNormalizationOppositeOrientationForNestedContainers = false
        config.workspaceToMonitorForceAssignment = ["9": [.pattern("built-in")!, .pattern("LG ULTRAFINE \\(1\\)")!]]
    }

    /// What the refresh session does after macOS reports a display change
    private func displaysChanged(to monitors: [MonitorInfo]) {
        unsafe testMonitorInfos = monitors
        rearrangeMonitorsForTests()
        Workspace.forceAssignWorkspaces()
        for workspace in Workspace.all { workspace.normalizeContainers() }
    }

    /// Workspace 9 with ChatGPT and Slack, side by side
    private func workspace9(on monitors: [MonitorInfo]) -> Workspace {
        displaysChanged(to: monitors)
        let workspace = Workspace.get(byName: "9")
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        for workspace in Workspace.all { workspace.normalizeContainers() }
        return workspace
    }

    private func check(_ workspace: Workspace, on monitor: String, _ orientation: Orientation, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(workspace.workspaceMonitorInfo.name == monitor, sourceLocation: sourceLocation)
        #expect(workspace.rootTilingContainer.orientation == orientation, sourceLocation: sourceLocation)
        #expect(workspace.rootTilingContainer.children.count == 2, sourceLocation: sourceLocation)
    }

    private func pressAltBackslash(_ workspace: Workspace) async throws {
        #expect(workspace.rootTilingContainer.children.first.flatMap { $0 as? Window }?.focusWindow() == true)
        let result = try await parseCommand("layout horizontal vertical").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        for workspace in Workspace.all { workspace.normalizeContainers() }
    }

    @Test func testBuiltInAndExternalBackAndForth() {
        let workspace = workspace9(on: [builtIn(), lg2, lg1])
        check(workspace, on: builtInName, .h)
        for _ in 1 ... 2 {
            displaysChanged(to: [lg2, lg1]) // Lid closed
            check(workspace, on: "LG ULTRAFINE (1)", .v)
            displaysChanged(to: [builtIn(), lg2, lg1]) // Lid opened
            check(workspace, on: builtInName, .h)
        }
    }

    @Test func testSleepAndWake() {
        let workspace = workspace9(on: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
        displaysChanged(to: [builtIn(main: true)]) // The external displays sleep first
        check(workspace, on: builtInName, .h)
        displaysChanged(to: [lg2]) // Wake: LG (2) comes back first
        check(workspace, on: "LG ULTRAFINE (2)", .h)
        displaysChanged(to: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
    }

    @Test func testDisconnectAndReconnect() {
        let workspace = workspace9(on: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
        displaysChanged(to: [lg2]) // LG (1) unplugged: its workspaces move to the main display
        check(workspace, on: "LG ULTRAFINE (2)", .h)
        displaysChanged(to: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
    }

    @Test func testWorkspaceCreatedOnBuiltInThenMovedToPortrait() {
        // Workspace 9 is created while the lid is open, then the built-in display goes away
        displaysChanged(to: [builtIn(), lg2, lg1])
        let workspace = Workspace.get(byName: "9")
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.orientation, .h)
        displaysChanged(to: [lg2, lg1])
        // Windows appear only after the move
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        for workspace in Workspace.all { workspace.normalizeContainers() }
        check(workspace, on: "LG ULTRAFINE (1)", .v)
    }

    @Test func testAltBackslashIsKeptAcrossEveryMonitorChange() async throws {
        let workspace = workspace9(on: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
        try await pressAltBackslash(workspace)
        check(workspace, on: "LG ULTRAFINE (1)", .h)

        displaysChanged(to: [builtIn(), lg2, lg1])
        check(workspace, on: builtInName, .h)
        displaysChanged(to: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .h)
        displaysChanged(to: [builtIn(main: true)])
        check(workspace, on: builtInName, .h)
        displaysChanged(to: [lg2])
        check(workspace, on: "LG ULTRAFINE (2)", .h)
        displaysChanged(to: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .h)
    }

    @Test func testAltBackslashOnLandscapeIsKeptOnPortrait() async throws {
        let workspace = workspace9(on: [builtIn(), lg2, lg1])
        check(workspace, on: builtInName, .h)
        try await pressAltBackslash(workspace)
        check(workspace, on: builtInName, .v)
        displaysChanged(to: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
        displaysChanged(to: [builtIn(), lg2, lg1])
        check(workspace, on: builtInName, .v) // The manual choice wins over the landscape shape
    }

    @Test func testAltBackslashTwiceStillCountsAsManual() async throws {
        let workspace = workspace9(on: [lg2, lg1])
        try await pressAltBackslash(workspace)
        try await pressAltBackslash(workspace)
        check(workspace, on: "LG ULTRAFINE (1)", .v)
        displaysChanged(to: [lg2])
        check(workspace, on: "LG ULTRAFINE (2)", .v)
    }

    @Test func testExplicitOrientationEqualToTheAutoOneIsKept() async throws {
        let workspace = workspace9(on: [lg2, lg1])
        #expect(workspace.rootTilingContainer.children.first.flatMap { $0 as? Window }?.focusWindow() == true)
        // Already vertical, so nothing changes now, but it is an explicit pick
        _ = try await parseCommand("layout v_tiles").cmdOrDie.run(.defaultEnv, .emptyStdin)
        displaysChanged(to: [lg2])
        check(workspace, on: "LG ULTRAFINE (2)", .v)
    }

    @Test func testPreferredTilingLayoutIsKept() {
        let workspace = workspace9(on: [lg2, lg1])
        #expect(workspaceMenuSetRootLayout("v_accordion", workspace: "9"))
        displaysChanged(to: [builtIn(), lg2, lg1])
        check(workspace, on: builtInName, .v)
    }

    /// The menu bar panel's ⇆ button flips h_tiles ⇄ v_tiles through workspaceMenuSetRootLayout, so its
    /// choice counts as manual like ⌥\\ and survives every monitor change.
    @Test func testPanelFlipIsKeptLikeAltBackslash() {
        let workspace = workspace9(on: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .v)
        #expect(workspaceMenuSetRootLayout("h_tiles", workspace: "9")) // ⇆ on the portrait display
        check(workspace, on: "LG ULTRAFINE (1)", .h)
        #expect(workspace.rootTilingContainer.autoRootOrientation == nil)
        displaysChanged(to: [lg2])
        check(workspace, on: "LG ULTRAFINE (2)", .h)
        displaysChanged(to: [lg2, lg1])
        check(workspace, on: "LG ULTRAFINE (1)", .h)
        #expect(workspaceMenuSetRootLayout("v_tiles", workspace: "9")) // ⇆ again
        displaysChanged(to: [builtIn(), lg2, lg1])
        check(workspace, on: builtInName, .v)
    }

    @Test func testLayoutWithoutOrientationKeepsAutoOrientation() async throws {
        let workspace = workspace9(on: [lg2, lg1])
        #expect(workspace.rootTilingContainer.children.first.flatMap { $0 as? Window }?.focusWindow() == true)
        _ = try await parseCommand("layout accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        displaysChanged(to: [lg2])
        check(workspace, on: "LG ULTRAFINE (2)", .h)
        assertEquals(workspace.rootTilingContainer.layout, .accordion)
    }
}
