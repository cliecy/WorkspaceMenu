import AppKit
import Common
@testable import AppBundle

/// A display as the engine's own list has it.
struct TreeDisplay: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }

    init(_ display: FakeMac.Display) {
        monitorAppKitNsScreenScreensId = Int(display.id)
        name = "Display \(display.id)"
        rect = Rect(display.frame)
        visibleRect = Rect(display.area)
        isMain = display.frame.origin == .zero
    }
}

extension Rect {
    /// `CGRect.toRect()` is for AppKit's coordinates.
    init(_ frame: CGRect) { self.init(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height) }
}

/// What the engine's commands do with a window comes here. Each switch under test has its own way.
@MainActor
protocol TreeKeeper: AnyObject {
    func wants(_ window: TreeWindow, _ topLeft: Point?, _ size: CGSize?)
    /// Where the window is, as far as commands are concerned.
    func frame(of window: TreeWindow) async throws -> Rect?
    func focuses(_ window: TreeWindow)
    func closes(_ window: TreeWindow)
}

/// A window of the fake Mac in the engine's tree.
final class TreeWindow: Window, @unchecked Sendable {
    let fake: FakeWindow
    private unowned let tree: EngineTree

    @MainActor fileprivate init(_ fake: FakeWindow, _ tree: EngineTree) {
        (self.fake, self.tree) = (fake, tree)
        super.init(id: OpaqueWindowId(UInt64(fake.id)), fake.app, lastFloatingSize: fake.own.size, parent: NilTreeNode.instance, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { MainActor.assumeIsolated { tree.keeper?.wants(self, topLeft, size) } }
    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { try await tree.keeper?.frame(of: self) }
    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { try await getAxRect(cm)?.size }
    override func getTitle(_ cm: CancellationMode) async throws -> String { "" }
    override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { fake.place == .fullscreen }
    override func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { fake.place == .dock }
    override func closeAxWindow() { MainActor.assumeIsolated { tree.keeper?.closes(self) } }
    @MainActor override func nativeFocus() { tree.keeper?.focuses(self) }
}

/// The engine's own tree, commands and focus, with the windows of the fake Mac in it. There is only one at a time, because
/// all of the engine's state is global.
@MainActor
final class EngineTree {
    let mac: FakeMac
    weak var keeper: (any TreeKeeper)?
    private(set) var windows: [UInt32: TreeWindow] = [:]

    init(_ mac: FakeMac, gaps: Gaps = .zero) {
        self.mac = mac
        setUpWorkspacesForTests()
        TrayMenuModel.shared.isEnabled = true
        // As in the app. The callbacks could move the pointer or start programs.
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.defaultRootContainerOrientation = .auto
        config.onFocusChanged = .empty
        config.onFocusedMonitorChanged = .empty
        config.onWindowDetected = []
        config.execOnWorkspaceChange = []
        config.workspaceToMonitorForceAssignment = [:]
        config.gaps = gaps
        currentlyManipulatedWithMouseWindowId = nil
        updateFocusCache(nil) // It remembers the last window of the test before
        workspaceMenuSwitchRequested = nil
        resetClosedWindowsCache()
        takeDisplays()
        rearrangeMonitorsForTests()
        check(Workspace.get(byName: "1").focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces()
    }

    /// The engine must not outlive the run.
    func finish() {
        keeper = nil
        currentlyManipulatedWithMouseWindowId = nil
        TrayMenuModel.shared.isEnabled = true
        for node in Workspace.all.flatMap(\.children) + macosMinimizedWindowsContainer.children { node.unbindFromParent() }
        check(MacApp.allAppsMap.isEmpty && MacWindow.allWindowsMap.isEmpty, "The fake Mac reached the real one")
        windows = [:]
    }

    /// The engine's list of displays, which can be a little behind the real ones.
    func takeDisplays() { unsafe testMonitorInfos = mac.toldDisplays.map(TreeDisplay.init) }

    // MARK: Windows

    /// As `MacWindow.getOrRegister`: on a workspace that keeps no layout a window floats. Others are tiled behind the most
    /// recent window.
    @discardableResult
    func add(_ fake: FakeWindow, on workspace: Workspace? = nil, floating: Bool = false) -> TreeWindow {
        let workspace = workspace ?? globalFocus.workspace, window = TreeWindow(fake, self)
        windows[fake.id] = window
        if floating || workspace.floatsByMode {
            window.bindAsFloatingWindow(to: workspace)
            recordNewWindowOrigin(window.windowId, floating ? nil : .modeFloat)
        } else if let (parent, index) = workspace.mostRecentWindowRecursive?.nearestAliveTilingParent() {
            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index + 1)
        } else {
            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        return window
    }

    /// As `MacWindow.garbageCollect`: the focus stays on the workspace.
    func remove(_ id: UInt32) {
        guard let window = windows.removeValue(forKey: id), window.isBound else { return }
        let workspace = window.nodeWorkspace
        window.unbindFromParent()
        guard let workspace, workspace == globalFocus.workspace else { return }
        _ = setFocus(to: workspace.toLiveFocus())
    }

    /// As `NativeTabs.takePlace`: another tab of the group shows. The old one is no longer in the tree here.
    func replace(_ old: UInt32, by fake: FakeWindow) {
        guard let window = windows.removeValue(forKey: old), let workspace = window.nodeWorkspace else { return }
        let hadFocus = globalFocus.windowOrNil === window
        var recency = Array(workspace.windowsByRecency)
        let new = TreeWindow(fake, self)
        windows[fake.id] = new
        new.lastFloatingSize = window.lastFloatingSize
        new.isFullscreen = window.isFullscreen
        new.noOuterGapsInFullscreen = window.noOuterGapsInFullscreen
        new.layoutReason = window.layoutReason
        let place = window.unbindFromParent()
        new.bind(to: place.parent, adaptiveWeight: place.adaptiveWeight, index: place.index)
        replaceSlot(window.windowId, by: new.windowId, workspace.name, order: nil)
        replaceWindowFlags(window.windowId, by: new.windowId, workspace.name)
        replaceInWindowSet(window.windowId, by: new.windowId, workspace.name)
        if let index = recency.firstIndex(where: { $0 === window }) { recency[index] = new }
        for window in recency.reversed() { window.markAsMostRecentChild() }
        if hadFocus { _ = new.focusWindow() }
    }

    /// As `normalizeLayoutReason`, which needs a real app for one question (the refresh package changes that): windows in the
    /// Dock, in a Space of their own or of a hidden app leave the layout, and take their place again.
    func sort(_ id: UInt32, _ place: FakeWindow.Place, isHidden: Bool) async {
        guard let window = windows[id], window.isBound else { return }
        let workspace = window.nodeWorkspace ?? globalFocus.workspace
        let isHidden = isHidden && place == .desktop
        switch window.layoutReason {
            case .standard:
                guard let parent = window.windowParentCases else { return }
                if place == .fullscreen {
                    window.enterNativeSpace(on: workspace)
                } else if place == .dock {
                    window.layoutReason = .macos(prevParentKind: parent.kind)
                    window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                } else if isHidden {
                    window.layoutReason = .macos(prevParentKind: parent.kind)
                    window.bind(to: workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
                }
            case .macos(let kind):
                if place == .fullscreen, !window.inNativeSpace {
                    window.enterNativeSpace(on: workspace)
                } else if place == .desktop, !isHidden {
                    // `relayoutWindow` asks the real app what kind of window it is, so the tile is put back by hand
                    if kind == .tilingContainer, !workspace.floatsByMode {
                        window.unbindFromParent()
                        if let (parent, index) = workspace.mostRecentWindowRecursive?.nearestAliveTilingParent() {
                            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index + 1)
                        } else {
                            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                        }
                    } else {
                        window.bindAsFloatingWindow(to: workspace)
                    }
                    window.layoutReason = .standard
                }
        }
    }

    // MARK: Commands

    /// As a session of the engine runs the commands of a shortcut.
    func run(_ command: String) async {
        await $refreshSessionEvent.withValue(.hotkeyBinding) {
            await refreshModel_nonCancellable()
            _ = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
            await refreshModel_nonCancellable()
        }
    }
}
