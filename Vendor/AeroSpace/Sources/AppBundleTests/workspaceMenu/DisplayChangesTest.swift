@testable import AppBundle
import AppKit
import Common
import Testing

/// By order: the test says when the displays have settled.
@MainActor
@Suite(.serializedGlobally)
final class DisplayChangesTest {
    private let changes = DisplayChanges()
    private let app = NotificationCenter(), workspace = NotificationCenter()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var refreshes: [String] = []

    init() {
        setUpWorkspacesForTests()
        changes.untilSettled = { [unowned self] in await withCheckedContinuation { waiting.append($0) } }
        changes.refresh = { [unowned self] in refreshes.append($0.description) }
        changes.observe(app: app, workspace: workspace)
    }

    private func screensChanged() { app.post(name: NSApplication.didChangeScreenParametersNotification, object: nil) }
    private func woke() { workspace.post(name: NSWorkspace.didWakeNotification, object: nil) }

    private func until(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 5000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("Never happened: \(what)")
        throw CancellationError()
    }

    /// Everything waiting so far settles, oldest first, and has run when this returns.
    private func settle() async {
        let all = waiting
        waiting = []
        for one in all { one.resume() }
        for _ in 0 ..< 20 { await Task.yield() }
    }

    @Test func aBurstGetsOneRefreshAfterItsLastNotification() async throws {
        woke()
        try await until("the first one waits") { waiting.count == 1 }
        screensChanged()
        try await until("the second one waits") { waiting.count == 2 }
        screensChanged()
        try await until("the third one waits") { waiting.count == 3 }
        #expect(refreshes.isEmpty)
        let last = waiting.removeLast()
        await settle()
        #expect(refreshes.isEmpty)
        waiting = [last]
        await settle()
        #expect(refreshes.count == 1)

        woke() // Another time
        try await until("it waits") { waiting.count == 1 }
        await settle()
        #expect(refreshes.count == 2)
    }

    @Test func nothingHappensWhilePaused() async throws {
        defer { TrayMenuModel.shared.isEnabled = true }
        screensChanged()
        try await until("it waits") { waiting.count == 1 }
        TrayMenuModel.shared.isEnabled = false // Also when paused only during the wait
        await settle()
        woke()
        try await until("it waits") { waiting.count == 1 }
        await settle()
        #expect(refreshes.isEmpty)
    }

    /// The one refresh is enough: what it does first already sees the new displays.
    @Test func workspacesAreOnTheRightDisplayAndInItsDirectionAfterOneRefresh() async throws {
        let landscape = makeTestMonitorInfo(id: 1, name: "Built-in", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1512, height: 982))
        let portrait = makeTestMonitorInfo(id: 2, name: "Portrait", rect: Rect(topLeftX: 1512, topLeftY: 0, width: 1440, height: 2560))
        unsafe testMonitorInfos = [landscape]
        rearrangeMonitorsForTests()
        config.defaultRootContainerOrientation = .auto
        config.workspaceToMonitorForceAssignment = ["9": [.pattern("Portrait")!, .pattern("Built-in")!]]
        let nine = Workspace.get(byName: "9")
        TestWindow.new(id: 1, parent: nine.rootTilingContainer)
        TestWindow.new(id: 2, parent: nine.rootTilingContainer)
        await refreshModel_nonCancellable()
        #expect(nine.workspaceMonitorInfo.name == "Built-in" && nine.rootTilingContainer.orientation == .h)

        for (displays, name, orientation) in [([landscape, portrait], "Portrait", Orientation.v), ([landscape], "Built-in", .h)] {
            refreshes = []
            unsafe testMonitorInfos = displays
            screensChanged()
            try await until("it waits") { waiting.count == 1 }
            await settle()
            #expect(refreshes.count == 1)
            await refreshModel_nonCancellable() // How every refresh starts, before it lays windows out
            #expect(nine.workspaceMonitorInfo.name == name && nine.rootTilingContainer.orientation == orientation, "\(name)")
            // One that isn't pinned, opened on the portrait display before it goes away
            let free = Workspace.get(byName: "free")
            if name == "Portrait" {
                #expect(portrait.bindWorkspace(free))
                TestWindow.new(id: 3, parent: free.rootTilingContainer)
                TestWindow.new(id: 4, parent: free.rootTilingContainer)
                await refreshModel_nonCancellable()
            }
            #expect(free.workspaceMonitorInfo.name == name && free.rootTilingContainer.orientation == orientation, "\(name)")
        }
    }
}
