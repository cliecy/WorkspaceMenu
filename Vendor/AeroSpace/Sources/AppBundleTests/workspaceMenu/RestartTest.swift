@testable import AppBundle
import AppKit
import Common
import Testing

/// What a restart of the app loses today (issues #113 and #89). The windows and what the app does with them are the bench's.
@MainActor
@Suite(.serializedGlobally)
struct RestartTest {
    /// What today's app does: it quits or crashes, starts, and then moves each window it has on record back to its
    /// workspace with a command of its own (`WindowPlacesController.bringBack`).
    private func restart(_ bench: PassBench, finding order: [String], _ settings: @MainActor () -> Void = {}) async throws {
        let record = workspaceMenuWindowPlacements().filter { $0.state == .normal }.sorted { $0.id < $1.id }
        bench.quit()
        try await bench.start(finding: order, settings)
        for window in record {
            guard let workspace = window.workspace, Window.get(byId: OpaqueWindowId(window.id))?.nodeWorkspace?.name != workspace else { continue }
            bench.command("move-node-to-workspace --window-id \(window.id) \(workspace)")
            try await bench.settle()
        }
        bench.log.clear()
    }

    private let sideBySide: @MainActor () -> Void = { workspaceMenuSetTilingLayouts(default: .shaped(.columns), workspaces: [:]) }

    @Test func theOrderOfTwoWindowsIsLost() async throws {
        let bench = try await PassBench()
        sideBySide()
        bench.window("a", on: "1"); bench.window("b", on: "2"); bench.window("c", on: "2")
        try await bench.show("2")
        bench.command("move left"); try await bench.settle()
        #expect(bench["c"].frame.minX < bench["b"].frame.minX)
        try await bench.show("1")
        try await restart(bench, finding: ["c", "a", "b"], sideBySide)
        try await bench.show("2")
        withKnownIssue { #expect(bench["c"].frame.minX < bench["b"].frame.minX) }
        try await bench.finish()
    }

    @Test func windowsKeepTheSizeOfWhereTheyWereGathered() async throws {
        let bench = try await PassBench()
        for (label, workspace) in [("a", "1"), ("b", "2"), ("c", "3"), ("d", "4"), ("e", "5")] { bench.window(label, on: workspace) }
        for workspace in ["2", "3", "4", "5", "1"] { try await bench.show(workspace) }
        let size = bench["b"].frame.size
        try await restart(bench, finding: ["a", "b", "c", "d", "e"])
        // Parked in the size it will have, so nothing is resized in view on the first visit
        withKnownIssue { #expect(bench["b"].isInCorner && bench["b"].frame.size == size) }
        try await bench.finish()
    }

    @Test func theWorkspaceTheyWereGatheredInKeepsAnAccordion() async throws {
        let bench = try await PassBench()
        for (label, workspace) in [("a", "1"), ("b", "2"), ("c", "3"), ("d", "4"), ("e", "5")] { bench.window(label, on: workspace) }
        try await bench.onePass()
        try await restart(bench, finding: ["a", "b", "c", "d", "e"])
        withKnownIssue { #expect(Workspace.get(byName: "1").rootTilingContainer.layout == .tiles) }
        try await bench.finish()
    }

    @Test func splitsAndSizesAreLost() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("b", on: "1"); bench.window("c", on: "1")
        try await bench.onePass()
        bench.command("join-with left"); try await bench.settle()
        bench.command("resize width +200"); try await bench.settle()
        let frames = ["a", "b", "c"].map { bench[$0].frame.cgRect }
        #expect(Set(frames.map(\.minX)).count == 2)
        try await restart(bench, finding: ["a", "b", "c"])
        withKnownIssue { #expect(["a", "b", "c"].map { bench[$0].frame.cgRect } == frames) }
        try await bench.finish()
    }

    @Test func displaysShowOtherWorkspaces() async throws {
        let bench = try await PassBench(.sideBySide)
        bench.window("a", on: "1"); bench.window("b", on: "3")
        bench.command("workspace 5"); try await bench.settle()
        bench.command("move-workspace-to-monitor --workspace 5 next"); try await bench.settle()
        bench.window("c", on: "5")
        try await bench.show("3")
        let shown = globalSortedMonitorInfos.map(\.visibleWorkspace.name)
        #expect(shown == ["3", "5"])
        try await restart(bench, finding: ["a", "b", "c"])
        withKnownIssue { #expect(globalSortedMonitorInfos.map(\.visibleWorkspace.name) == shown) }
        withKnownIssue { #expect(globalFocus.workspace.name == "3" && globalFocus.windowOrNil === bench["b"]) }
        try await bench.finish()
    }
}
