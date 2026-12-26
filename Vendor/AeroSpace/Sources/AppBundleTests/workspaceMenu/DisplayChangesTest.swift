@testable import AppBundle
import AppKit
import Common
import Testing

/// Displays that come, go and wake up, on the bench. Its notifications go through `GlobalObserver` as those of macOS do.
@MainActor
@Suite(.serializedGlobally)
struct DisplayChangesTest {
    /// macOS reports one change in several steps.
    @Test func aBurstGetsOneRefreshAfterItsLastNotification() async throws {
        let bench = try await makeBench(.one)
        for _ in 0 ..< 3 { bench.wake(); await bench.pass(200); bench.setDisplays(.one); await bench.pass(250) }
        await bench.pass(49)
        #expect(!bench.log.has(.readWindows("a"))) // Waking up only brings a look
        await bench.pass(1)
        try await bench.settle()
        #expect(bench.log.count(.readWindows("a")) == 1 && bench.log.count(.readWindows("b")) == 1)

        bench.log.clear()
        bench.wake() // Another time
        try await bench.settle()
        #expect(bench.log.count(.readWindows("a")) == 1)
        try await bench.finish()
    }

    @Test(arguments: [false, true]) func nothingHappensWhilePaused(pausesDuringTheWait: Bool) async throws {
        let bench = try await makeBench(.one)
        if pausesDuringTheWait { bench.wake() }
        _ = bench.pause()
        try await bench.settle()
        bench.log.clear()
        bench.setDisplays(.portrait)
        bench.wake()
        await bench.pass(5000)
        #expect(bench.log.all("read windows").isEmpty && bench.log.all("read focus").isEmpty)
        try await bench.finish()
    }

    /// The one refresh is enough, also when no app says anything.
    @Test func workspacesAreOnTheRightDisplayAndInItsDirectionAfterOneRefresh() async throws {
        let bench = try await makeBench([.wide], on: ["9", "9", "free", "free"])
        config.workspaceToMonitorForceAssignment = ["9": [.pattern("Tall")!, .pattern("Wide")!]]
        let nine = Workspace.get(byName: "9"), free = Workspace.get(byName: "free")
        for app in bench.apps.dropFirst() { app.answers = .held }
        bench.setDisplays(.wideAndTall)
        await bench.pass(301)
        #expect(nine.workspaceMonitorInfo.name == "Tall" && nine.rootTilingContainer.orientation == .v)
        #expect(free.workspaceMonitorInfo.name == "Wide" && free.rootTilingContainer.orientation == .h)

        // One that isn't pinned, on the display that goes
        #expect(bench.displays[1].bindWorkspace(free))
        bench.session("moved") {}
        await bench.pass(1000)
        #expect(free.workspaceMonitorInfo.name == "Tall" && free.rootTilingContainer.orientation == .v)
        bench.setDisplays([.wide])
        await bench.pass(301)
        for workspace in [nine, free] {
            #expect(workspace.workspaceMonitorInfo.name == "Wide" && workspace.rootTilingContainer.orientation == .h, "\(workspace.name)")
        }
        try await bench.finish()
    }

    /// The lid closes before the other display is ready, or a switch between two Macs. For a moment macOS lists nothing.
    @Test func withoutAnyDisplayEverythingStays() async throws {
        let bench = try await makeBench(.sideBySide)
        let before = arrangement(bench)
        bench.setDisplays([])
        await bench.pass(1000)
        gcMonitors()
        bench.refresh()
        await bench.pass(1000)
        #expect(arrangement(bench) == before)
        bench.setDisplays(.sideBySide)
        try await bench.settle()
        #expect(arrangement(bench) == before)
        try await bench.finish()
    }

    enum UnderWay: CaseIterable { case nothing, aPass, aLook }

    /// On waking, or when a cable is plugged in, macOS can leave out one of two displays for a moment. Whatever else happens
    /// meanwhile, each display goes on showing what it showed, and no window is sent away.
    @Test(arguments: [0, 1], UnderWay.allCases) func aDisplayThatIsMissingForAMomentChangesNothing(stays: Int, underWay: UnderWay) async throws {
        let bench = try await makeBench(.sideBySide, on: ["1", "2", "3"])
        let both = bench.displays, before = arrangement(bench)
        if underWay != .nothing {
            bench.windows[0].benchApp.answers = .after(40)
            if underWay == .aPass { bench.changeTitle(of: bench.windows[2]) } else { RefreshOwner.shared.request(.look, .globalObserver("didActivateApplication")) }
            await bench.pass(10)
            #expect(bench.log.has(.readFocus("a")))
        }
        bench.setDisplays(stays == 0 ? [both[0]] : [BenchDisplay(2, "Right", 1600, 900)])
        for step in 0 ..< 15 {
            if step == 5 { bench.comesByItself(bench.windows[1]) } else { bench.changeTitle(of: bench.windows[step % 3]) }
            await bench.pass(10)
        }
        #expect(bench.log.all("ask").isEmpty && bench.log.all("hide").isEmpty, "Nothing moves before it is back: \(bench.log.text)")
        bench.setDisplays(both)
        try await bench.settle()
        #expect(arrangement(bench) == before, "\(bench.log.text)")
        #expect(bench.log.all("hide").allSatisfy { $0.mark.who == "c" }, "Only what was out of sight before: \(bench.log.text)")
        try await bench.finish()
    }

    /// The user doesn't wait for the last step. A shortcut works with the displays that are there.
    @Test func aShortcutWhileDisplaysChangeWorksAtOnce() async throws {
        let bench = try await makeBench(.sideBySide, on: ["1", "2", "3"])
        bench.setDisplays([.wide])
        await bench.pass(50)
        bench.command("workspace 3")
        await bench.pass(50)
        #expect(globalFocus.workspace.name == "3" && bench.windows[2].frame.minX == 0 && bench.windows[0].isInCorner)
        try await bench.settle()
        #expect(globalFocus.workspace.name == "3" && bench.windows[1].isInCorner)
        try await bench.finish()
    }

    @Test func twoDisplaysInOnePlaceCountAsOne() async throws {
        let bench = try await makeBench(.sideBySide)
        bench.setDisplays([.wide, BenchDisplay(2, "Right", 1600, 900)]) // The second one isn't arranged yet
        await bench.pass(1000)
        #expect(globalUnsortedMonitorInfos.map(\.name) == ["Wide"])
        bench.setDisplays(.sideBySide)
        try await bench.settle()
        #expect(bench.windows.allSatisfy { $0.isInCorner == !$0.nodeWorkspace!.isVisible })
        try await bench.finish()
    }

    /// The keyboard must not stay in a window that nobody can see.
    @Test(arguments: [0, 1]) func theFocusedWorkspaceStaysVisibleWhenADisplayGoes(focused: Int) async throws {
        let bench = try await makeBench(.sideBySide)
        let window = bench.windows[focused]
        bench.click(window)
        try await bench.settle()
        #expect(globalFocus.windowOrNil === window)
        // The other display goes, and then this one instead
        for left in [[bench.displays[focused]], [bench.displays[1 - focused]]] {
            bench.setDisplays(left)
            try await bench.settle()
            #expect(globalFocus.windowOrNil === window && globalFocus.workspace.isVisible && !window.isInCorner, "\(left[0].name)")
        }
        try await bench.finish()
    }

    /// The config is read again, and says that the focused workspace belongs on the other display.
    @Test func theFocusedWorkspaceStaysVisibleWhenItHasToMove() async throws {
        let bench = try await makeBench(.sideBySide)
        bench.click(bench.windows[0])
        try await bench.settle()
        config.workspaceToMonitorForceAssignment = ["1": [.pattern("Right")!]]
        bench.session("reload", .configAutoReload) {}
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1" && globalFocus.workspace.isVisible && globalFocus.workspace.workspaceMonitorInfo.name == "Right")
        #expect(!bench.windows[0].isInCorner && bench.windows[0].frame.minX >= 1920)
        try await bench.finish()
    }

    // MARK: Helpers

    /// A window for each of these workspaces, in an app of its own. On two displays, workspace 2 shows on the second.
    private func makeBench(_ displays: [BenchDisplay], on workspaces: [String] = ["1", "2"]) async throws -> PassBench {
        let bench = try await PassBench(displays)
        for (label, workspace) in zip("abcdefg", workspaces) { bench.window(String(label), on: workspace) }
        if displays.count > 1 { #expect(displays[1].setVisibleWorkspace(Workspace.get(byName: "2"))) }
        bench.click(bench.windows[0])
        bench.refreshesFollow = true
        for name in Set(workspaces).sorted().reversed() { try await bench.show(name) }
        return bench
    }

    private func arrangement(_ bench: PassBench) -> [String] {
        bench.windows.map { "\($0.label) on \($0.nodeWorkspace?.name ?? "none") at \(benchText($0.frame.topLeftCorner, $0.frame.size))" }
            + globalUnsortedMonitorInfos.map { "\($0.name) shows \($0.visibleWorkspace.name)" }
    }
}
