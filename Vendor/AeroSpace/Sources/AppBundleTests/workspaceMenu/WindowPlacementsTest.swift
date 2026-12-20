@testable import AppBundle
import AppKit
import Common
import Testing

private var landscape: MonitorInfo { makeTestMonitorInfo(id: 1, name: "Landscape", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)) }
private var portrait: MonitorInfo { makeTestMonitorInfo(id: 2, name: "Portrait", rect: Rect(topLeftX: 1920, topLeftY: -367, width: 1080, height: 1920)) }

/// A floating test window whose frame requests land in `rect`, so it can be parked in a corner.
private final class PlacementTestWindow: Window, CustomStringConvertible {
    var rect: Rect?

    @MainActor
    init(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, rect: Rect?) {
        self.rect = rect
        super.init(id: id, TestApp.shared, lastFloatingSize: rect.map { CGSize(width: $0.width, height: $0.height) },
                   parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestApp.shared._windows.append(self)
    }

    nonisolated var description: String { "PlacementTestWindow(\(windowId))" }
    @MainActor override func nativeFocus() {}
    override func closeAxWindow() { unbindFromParent() }
    override func getTitle(_ cm: CancellationMode) async throws -> String { description }
    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { rect }
    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        rect.map { CGSize(width: $0.width, height: $0.height) }
    }
    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        let old = rect ?? Rect(topLeftX: 0, topLeftY: 0, width: 0, height: 0)
        rect = Rect(topLeftX: topLeft?.x ?? old.topLeftX, topLeftY: topLeft?.y ?? old.topLeftY,
                    width: size?.width ?? old.width, height: size?.height ?? old.height)
    }
}

/// `workspaceMenuWindowPlacements` reports what the host needs to record windows and to bring hidden ones back on
/// quit, using the monitor each workspace is on, never where a parked window's frame happens to point.
@MainActor
@Suite(.serializedGlobally)
struct WindowPlacementsTest {
    init() async throws {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = [landscape, portrait]
        rearrangeMonitorsForTests()
        config.workspaceToMonitorForceAssignment = ["6": [MonitorDescription.pattern("Portrait")!]]
        Workspace.forceAssignWorkspaces()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: ["6": .native, "3": .onDemand], tiling: [:])
    }

    @Test func reportsWorkspaceMonitorAndHiddenPosition() async throws {
        #expect(Workspace.get(byName: "1").focusWorkspace())
        let six = Workspace.get(byName: "6")
        #expect(portrait.setVisibleWorkspace(six))
        let tiled = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer)
        tiled.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 25, width: 960, height: 1055)
        let floating = PlacementTestWindow(id: 2, parent: six.floatingWindowsContainer,
                                           rect: Rect(topLeftX: 1920 + 108, topLeftY: -367 + 192, width: 540, height: 800))
        #expect(portrait.setVisibleWorkspace(Workspace.get(byName: "7")))
        try await floating.hideInCorner(.bottomRightCorner)

        let placements = Dictionary(uniqueKeysWithValues: workspaceMenuWindowPlacements().map { ($0.id, $0) })
        let one = try #require(placements[1])
        #expect(one.workspace == "1" && one.workspaceVisible && !one.hiddenInCorner && !one.floating)
        #expect(one.state == .normal)
        #expect(one.tileFrame == CGRect(x: 0, y: 25, width: 960, height: 1055))
        #expect(one.monitorFrame == CGRect(x: 0, y: 0, width: 1920, height: 1080))

        let two = try #require(placements[2])
        #expect(two.workspace == "6" && !two.workspaceVisible && two.hiddenInCorner && two.floating)
        #expect(two.floatingSize == CGSize(width: 540, height: 800))
        #expect(two.monitorFrame == CGRect(x: 1920, y: -367, width: 1080, height: 1920))
        let position = try #require(two.hiddenPosition)
        #expect(abs(position.x - 0.1) < 0.001 && abs(position.y - 0.1) < 0.001)
        // Parked: the frame now points at the corner, but the placement still names the portrait monitor
        #expect(try #require(floating.rect).topLeftX > 1920 + 1000)
    }

    @Test func reportsNativeStates() {
        let ws = Workspace.get(byName: "1")
        let window = TestWindow.new(id: 3, parent: ws.rootTilingContainer)
        window.enterNativeSpace(on: ws)
        let minimized = TestWindow.new(id: 4, parent: macosMinimizedWindowsContainer)
        // Unit tests have no MacWindow map, so pass the minimized window (outside every workspace) explicitly
        let placements = Dictionary(uniqueKeysWithValues: workspaceMenuPlacements(of: [window, minimized]).map { ($0.id, $0) })
        #expect(placements[3]?.state == .fullscreen)
        #expect(placements[3]?.workspace == "1")
        #expect(placements[4]?.state == .minimized)
        #expect(placements[4]?.workspace == nil)
    }

    @Test func workspaceWithoutMonitorDoesNotCrash() {
        let orphan = Workspace.get(byName: "orphan")
        let window = TestWindow.new(id: 30, parent: orphan.rootTilingContainer)
        // Displays being rearranged: the workspace is not on any monitor for a moment
        let binding = orphan.unbindFromParent()
        // Put it back, or later test setups find an unbound workspace
        defer { orphan.bind(to: binding.parent, adaptiveWeight: binding.adaptiveWeight, index: binding.index) }
        #expect(orphan.nodeMonitorInfo == nil)
        let placement = workspaceMenuPlacements(of: [window]).first
        #expect(placement?.workspace == "orphan")
        #expect(placement?.monitorFrame == nil && placement?.monitorVisibleFrame == nil)
    }

    @Test func floatingFramesIncludeDialogsAndPinnedWindows() async {
        let three = Workspace.get(byName: "3")
        #expect(three.focusWorkspace())
        let plain = PlacementTestWindow(id: 41, parent: three.floatingWindowsContainer, rect: Rect(topLeftX: 10, topLeftY: 40, width: 400, height: 300))
        let dialog = PlacementTestWindow(id: 42, parent: three.floatingWindowsContainer, rect: Rect(topLeftX: -399, topLeftY: 1054, width: 400, height: 300))
        let pinned = PlacementTestWindow(id: 43, parent: three.floatingWindowsContainer, rect: Rect(topLeftX: 1919, topLeftY: 1054, width: 400, height: 300))
        recordNewWindowOrigin(dialog.windowId, .dialog)
        recordExplicitFloating(pinned.windowId)
        defer {
            recordNewWindowOrigin(dialog.windowId, nil)
            recordNewWindowOrigin(pinned.windowId, nil)
            _ = plain
        }
        // Arrange by layout leaves dialogs and pinned windows out of what it may move...
        let arrangeable = Set((await workspaceMenuWorkspaceInfo("3"))?.windows.map(\.id) ?? [])
        #expect(arrangeable == [41])
        // ...but a stuck one must still be found and brought back at launch
        let all = await workspaceMenuFloatingWindowFrames("3")
        #expect(Set(all.map(\.id)) == [41, 42, 43])
        #expect(all.first { $0.id == 42 }?.frame == CGRect(x: -399, y: 1054, width: 400, height: 300))
        #expect(workspaceMenuSetFrames([42: CGRect(x: 100, y: 100, width: 400, height: 300),
                                        43: CGRect(x: 600, y: 100, width: 400, height: 300)], workspace: "3") == 2)
        #expect(dialog.rect?.topLeftX == 100 && pinned.rect?.topLeftX == 600)
        #expect(await workspaceMenuFloatingWindowFrames("missing").isEmpty)
    }

    @Test func quitWritesFinishOnceAndNeverHang() {
        #expect(runQuitWrites([], timeout: 5) == 0)
        // Written at once, or the window was already gone (`orElse`): both call done right away
        #expect(runQuitWrites([{ done in done() }, { done in done() }], timeout: 5) == 2)
        // A done that runs twice counts once and does not unbalance the wait
        #expect(runQuitWrites([{ done in done(); done() }, { done in done() }], timeout: 5) == 2)
        // Finished later on another thread, inside the limit
        let later: QuitWrite = { done in DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { done() } }
        #expect(runQuitWrites([later], timeout: 5) == 1)
        // An app that never answers: the wait ends at the limit, and the others still count
        let start = Date()
        let finished = runQuitWrites([{ _ in }, { done in done() }], timeout: 0.3)
        let elapsed = Date().timeIntervalSince(start)
        #expect(finished == 1)
        #expect(elapsed >= 0.25 && elapsed < 2)
        // A late answer after the limit is harmless
        let late: QuitWrite = { done in DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { done() } }
        #expect(runQuitWrites([late], timeout: 0.1) == 0)
        Thread.sleep(forTimeInterval: 0.5)
        // Nothing to restore when no window is known
        #expect(workspaceMenuRestoreFramesForQuit([1: CGRect(x: 0, y: 0, width: 10, height: 10)], timeout: 0.1) == 0)
    }
}
