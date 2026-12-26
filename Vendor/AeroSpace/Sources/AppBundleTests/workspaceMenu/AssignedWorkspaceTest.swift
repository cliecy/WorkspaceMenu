@testable import AppBundle
import Common
import Testing

/// Assigned workspaces that are empty and not persistent don't exist until they are used or their display needs one.
@MainActor
@Suite(.serializedGlobally)
struct AssignedWorkspaceTest {
    private let builtIn = makeTestMonitorInfo(id: 1, name: "Built-in", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1512, height: 982))
    private let second = makeTestMonitorInfo(id: 2, name: "Second", rect: Rect(topLeftX: 1512, topLeftY: 0, width: 1920, height: 1080))

    init() {
        setUpWorkspacesForTests()
        config.persistentWorkspaces = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
        config.workspaceToMonitorForceAssignment = ["12": [.pattern("Second")!], "10": [.pattern("Second")!], "0": [.pattern("Built-in")!]]
    }

    private func show(_ displays: [MonitorInfo]) {
        unsafe testMonitorInfos = displays
        rearrangeMonitorsForTests()
    }

    @Test func aDisplayThatConnectsShowsItsWorkspace() async {
        show([builtIn])
        #expect(Workspace.get(byName: "1").focusWorkspace())
        await refreshModel_nonCancellable()
        #expect(!Workspace.all.contains { ["0", "10", "12"].contains($0.name) })
        show([builtIn, second])
        await refreshModel_nonCancellable()
        #expect(second.visibleWorkspace.name == "10")
        #expect(globalFocus.workspace.name == "1")
        #expect(!Workspace.all.contains { $0.name == "12" })
    }

    @Test func atTheStartEachDisplayShowsItsWorkspace() async {
        show([builtIn, second])
        Workspace.garbageCollectUnusedWorkspaces() // The order of initAppBundle
        for monitor in Monitor.all {
            _ = monitor.getWorkspacesContainerOrCreate().children.filterIsInstance(of: Workspace.self).min()?.focusWorkspace()
        }
        await refreshModel_nonCancellable()
        #expect(second.visibleWorkspace.name == "10")
    }

    @Test func aDisplayWithoutAssignedWorkspacesGetsANewNumber() async {
        config.workspaceToMonitorForceAssignment = ["10": [.pattern("Built-in")!]]
        show([builtIn, second])
        await refreshModel_nonCancellable()
        #expect(second.visibleWorkspace.name == "11")
    }

    /// The focus callbacks and the menu bar can ask a display for its workspace before the assignment is applied again.
    @Test(arguments: [false, true], ["1", "10"])
    func aDisplayThatComesBackGetsItsWorkspaceBack(askedFirst: Bool, focused: String) async {
        show([builtIn, second])
        let one = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer)
        let ten = TestWindow.new(id: 10, parent: Workspace.get(byName: "10").rootTilingContainer)
        #expect(one.focusWindow())
        #expect(ten.focusWindow())
        await refreshModel_nonCancellable()

        unsafe testMonitorInfos = [builtIn]
        gcMonitors()
        await refreshModel_nonCancellable()
        #expect(Workspace.get(byName: focused).focusWorkspace())
        await refreshModel_nonCancellable()
        #expect(builtIn.visibleWorkspace.name == focused)
        #expect(workspaces(on: builtIn).isSuperset(of: ["1", "10"]))

        unsafe testMonitorInfos = [builtIn, second]
        gcMonitors()
        if askedFirst { #expect(second.visibleWorkspace.name == "10") }
        await refreshModel_nonCancellable()
        #expect(second.visibleWorkspace.name == "10")
        #expect(builtIn.visibleWorkspace.name == "1")
        #expect(globalFocus.workspace.name == focused)
        #expect(globalFocus.windowOrNil === (focused == "1" ? one : ten))
        #expect(globalFocus.workspace.isVisible)
        #expect(workspaces(on: second) == ["10"])
        #expect(!workspaces(on: builtIn).contains("10"))
        #expect(one.visualWorkspace?.name == "1")
        #expect(ten.visualWorkspace?.name == "10")
    }

    @Test(arguments: [false, true])
    func displaysThatSwapPlacesKeepTheirWorkspaces(askedFirst: Bool) async {
        show([builtIn, second])
        let windows = ["0", "1", "10"].map { name in
            TestWindow.new(id: OpaqueWindowId(UInt64(name)! + 100), parent: Workspace.get(byName: name).rootTilingContainer)
        }
        #expect(Workspace.get(byName: "10").focusWorkspace())
        #expect(Workspace.get(byName: "1").focusWorkspace())
        await refreshModel_nonCancellable()

        let movedSecond = makeTestMonitorInfo(id: 2, name: "Second", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))
        let movedBuiltIn = makeTestMonitorInfo(id: 1, name: "Built-in", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1512, height: 982))
        unsafe testMonitorInfos = [movedBuiltIn, movedSecond]
        gcMonitors()
        if askedFirst { _ = (movedSecond.visibleWorkspace, movedBuiltIn.visibleWorkspace) }
        await refreshModel_nonCancellable()
        // Each display goes on showing what it showed, wherever it stands now. On 2.x the corners decided
        #expect(movedBuiltIn.visibleWorkspace.name == "1")
        #expect(movedSecond.visibleWorkspace.name == "10")
        #expect(globalFocus.workspace.name == "1")
        #expect(workspaces(on: movedBuiltIn).isSuperset(of: ["0", "1"]))
        #expect(workspaces(on: movedSecond).contains("10") && workspaces(on: movedSecond).isDisjoint(with: ["0", "1"]))
        #expect(windows.map { $0.visualWorkspace?.name } == ["0", "1", "10"])
    }

    private func workspaces(on display: MonitorInfo) -> Set<String> {
        Set(display.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().children
            .filterIsInstance(of: Workspace.self).map(\.name))
    }
}
