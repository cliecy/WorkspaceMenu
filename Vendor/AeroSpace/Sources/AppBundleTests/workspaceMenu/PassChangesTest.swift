@testable import AppBundle
import AppKit
import Common
import Testing

/// A window that says where it is only when the test tells it to.
private final class WaitingWindow: Window, @unchecked Sendable {
    @MainActor var rect: Rect
    @MainActor var holdsAnswers = false
    @MainActor private(set) var asked: [Point] = []
    @MainActor private var waiting: [CheckedContinuation<Void, Never>] = []
    @MainActor var isAsked: Bool { !waiting.isEmpty }

    @MainActor init(_ id: UInt64, _ workspace: Workspace, _ rect: Rect) {
        self.rect = rect
        super.init(id: OpaqueWindowId(id), TestApp.shared, lastFloatingSize: nil, parent: workspace.floatingWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        if holdsAnswers { await withCheckedContinuation { waiting.append($0) } }
        return rect
    }
    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { rect.size }
    @MainActor override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { if let topLeft { asked.append(topLeft) } }

    @MainActor func answer() {
        holdsAnswers = false
        for one in waiting { one.resume() }
        waiting = []
    }
}

private struct Display: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    var visibleRect: Rect { rect }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    var isMain: Bool { rect.topLeftX == 0 }

    init(_ id: Int, x: CGFloat) {
        monitorAppKitNsScreenScreensId = id
        name = "Display \(id)"
        rect = Rect(topLeftX: x, topLeftY: 0, width: 1000, height: 800)
    }
}

/// A layout pass waits for a slow app to say where its floating window is. What the pass was about can be gone by the
/// time the app answers. Before the fix, the first and the third test here ended the engine.
@MainActor
@Suite(.serializedGlobally)
struct PassChangesTest {
    private let left = Display(1, x: 0), right = Display(2, x: 1000)

    private func setUp(_ displays: [any MonitorInfo]) {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = displays
        rearrangeMonitorsForTests()
    }

    /// Starts a pass and returns once it waits for the window.
    private func passWaiting(for window: WaitingWindow) async throws -> Task<Void, any Error> {
        window.holdsAnswers = true
        let pass = Task { @MainActor in try await layoutWorkspaces() }
        for _ in 0 ..< 10000 where !window.isAsked { await Task.yield() }
        try #require(window.isAsked)
        return pass
    }

    @Test func theWorkspaceIsDroppedWhileThePassWaits() async throws {
        setUp([left])
        let a = Workspace.get(byName: "a"), b = Workspace.get(byName: "b")
        #expect(b.focusWorkspace())
        let window = WaitingWindow(1, b, Rect(topLeftX: 100, topLeftY: 100, width: 300, height: 200))
        let pass = try await passWaiting(for: window)

        // Another command takes the window along to a workspace, and the empty one is dropped
        window.bindAsFloatingWindow(to: a)
        #expect(a.focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(b.nodeMonitorInfo == nil)
        window.answer()
        try await pass.value
        #expect(window.asked.isEmpty)
        #expect(window.nodeWorkspace === a && !window.isHiddenInCorner)
    }

    /// The pass was about workspace b on the right display. It must not pull a window there that has left b since.
    @Test func aWindowMovesOnWhileThePassWaits() async throws {
        setUp([left, right])
        let a = Workspace.get(byName: "a"), b = Workspace.get(byName: "b")
        #expect(left.setVisibleWorkspace(a) && right.setVisibleWorkspace(b) && a.focusWorkspace())
        let moving = WaitingWindow(1, b, Rect(topLeftX: 100, topLeftY: 100, width: 300, height: 200))
        let staying = WaitingWindow(2, b, Rect(topLeftX: 200, topLeftY: 100, width: 300, height: 200))
        let pass = try await passWaiting(for: moving)

        moving.bindAsFloatingWindow(to: a)
        moving.answer()
        try await pass.value
        #expect(moving.asked.isEmpty)
        #expect(staying.asked.last == Point(x: 1200, y: 100)) // Still pulled onto its display, as always
    }

    @Test(arguments: [false, true]) func aDisplayGoesWhileThePassWaits(waitsOnTheOneThatGoes: Bool) async throws {
        setUp(waitsOnTheOneThatGoes ? [right, left] : [left, right])
        let a = Workspace.get(byName: "a"), b = Workspace.get(byName: "b")
        #expect(left.setVisibleWorkspace(a) && right.setVisibleWorkspace(b) && a.focusWorkspace())
        let window = WaitingWindow(1, waitsOnTheOneThatGoes ? b : a, Rect(topLeftX: waitsOnTheOneThatGoes ? 1100 : 100, topLeftY: 100, width: 300, height: 200))
        let other = WaitingWindow(2, waitsOnTheOneThatGoes ? a : b, Rect(topLeftX: waitsOnTheOneThatGoes ? 100 : 1100, topLeftY: 100, width: 300, height: 200))
        let pass = try await passWaiting(for: window)

        unsafe testMonitorInfos = [left]
        gcMonitors() // Another session notices it first
        window.answer()
        try await pass.value
        #expect(Workspace.all.filter(\.isVisible).count == 1)
        #expect(Set([window, other].map { $0.nodeWorkspace?.nodeMonitorInfo?.rect.minX }) == [0])
    }

    @Test func aDisplayThatIsGoneStandsForTheNearestOne() {
        let far = Display(3, x: 5000)
        setUp([left, right])
        #expect(far.toMonitorOrRearrangeMonitors().info.rect.minX == 1000)
        unsafe testMonitorInfos = [left]
        gcMonitors()
        #expect(right.toMonitorOrRearrangeMonitors().info.rect.minX == 0)
        #expect(right.visibleWorkspace === left.visibleWorkspace)
        // While no display is there at all, everything stays as it was
        unsafe testMonitorInfos = []
        #expect(right.toMonitorOrRearrangeMonitors().info.rect.minX == 0)
        unsafe testMonitorInfos = [left]
    }
}
