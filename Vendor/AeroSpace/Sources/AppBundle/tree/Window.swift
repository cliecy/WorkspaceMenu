import AppKit
import Common

open class Window: TreeNode, Hashable {
    let windowId: OpaqueWindowId
    let app: any AbstractApp
    var lastFloatingSize: CGSize?
    /// WorkspaceMenu: higher the later it had the focus or was opened.
    var usedAt = 0
    var isFullscreen: Bool = false
    var noOuterGapsInFullscreen: Bool = false
    var layoutReason: LayoutReason = .standard
    var lifeStatus: WindowLifeStatus = .alive
    /// WorkspaceMenu: since when it waits among the popups for somebody to see what it is. Nil once that is known (`RefreshOwner.settle`).
    var isNewSince: ContinuousClock.Instant?
    /// When the tree came to know it. Nil: it was there at the start.
    var knownSince: ContinuousClock.Instant?

    @MainActor
    init(id: OpaqueWindowId, _ app: any AbstractApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.windowId = id
        self.app = app
        self.lastFloatingSize = lastFloatingSize
        super.init(parent: parent, adaptiveWeight: adaptiveWeight, index: index)
        usedAt = Self.nextUse()
    }

    @MainActor private(set) static var uses = 0
    @MainActor static func nextUse() -> Int {
        uses += 1
        return uses
    }

    @MainActor static func get(byId windowId: OpaqueWindowId) -> Window? { // todo make non optional
        isUnitTest
            ? Window.all.first(where: { $0.windowId == windowId }) // WorkspaceMenu: also minimized ones, as in the app
            : MacWindow.allWindowsMap[windowId]
    }

    @MainActor static func get(byNativeId nativeWindowId: UInt32, pid: pid_t) -> Window? {
        MacApp.allAppsMap[pid]?.opaqueWindowId(of: nativeWindowId).flatMap { get(byId: $0) }
    }

    @MainActor
    func closeAxWindow() { die("Not implemented") }

    /// WorkspaceMenu: it is gone for good (`RefreshOwner`).
    @MainActor func garbageCollect() { unbindFromParent() }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(windowId)
    }

    @MainActor func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { die("Not implemented") }
    func getTitle(_ cm: CancellationMode) async throws -> String { die("Not implemented") }

    func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { false }
    func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { false }
    /// WorkspaceMenu: nil if nobody says.
    func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        if try await isMacosFullscreen(cm) { return .nativeFullscreen }
        if try await isMacosMinimized(cm) { return .nativeMinimized }
        return .normal
    }

    /// WorkspaceMenu: what its app says it is. Nil if the app doesn't have it any more.
    @MainActor func getWindowType(_ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType>? { die("Not implemented") }

    var inNativeSpace: Bool { parent is MacosFullscreenWindowsContainer }

    @MainActor func enterNativeSpace(on workspace: Workspace) {
        guard windowParentCases != nil else { return }
        LeftPlaces.leave(self, from: workspace, to: workspace.macOsNativeFullscreenWindowsContainer)
        lastAppliedLayoutPhysicalRect = nil
        lastAppliedLayoutVirtualRect = nil
    }

    /// WorkspaceMenu: it has been asked out of sight.
    @MainActor var isHiddenInCorner: Bool { SwitchDriver.shared.isHidden(self) }
    @MainActor func nativeFocus() { die("Not implemented") }
    @MainActor func nativeFocus(raise: Bool) { nativeFocus() } // WorkspaceMenu
    @MainActor func hasEnded() async -> Bool { false } // WorkspaceMenu: closed, minimized or hidden
    /// WorkspaceMenu: for `close --quit-if-last-window`. Its app names one window.
    @MainActor func isListedAlone() async -> Bool { die("Not implemented") }
    @MainActor func quitApp() -> Bool { die("Not implemented") } // WorkspaceMenu
    @MainActor func getAxRect(_ cm: CancellationMode) async throws -> Rect? { die("Not implemented") }
    /// WorkspaceMenu: what its app says, whatever the engine knows.
    @MainActor func askAxRect(_ cm: CancellationMode) async throws -> Rect? { try await getAxRect(cm) }
    @MainActor func getCenter(_ cm: CancellationMode) async throws -> Point? { try await getAxRect(cm)?.center }

    /// WorkspaceMenu: for commands. A wish carries it out (`SwitchDriver`).
    @MainActor func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { SwitchDriver.shared.wants(self, topLeft, size) }
}

extension Rect {
    /// Project a window's saved position onto this monitor, keeping its origin on screen even
    /// when the window is larger than the destination display.
    func restoredFrame(position: Point, size: CGSize) -> Rect {
        let x = (minX + width * position.x).coerce(in: minX ... max(minX, maxX - size.width))
        let y = (minY + height * position.y).coerce(in: minY ... max(minY, maxY - size.height))
        return Rect(topLeftX: x, topLeftY: y, width: size.width, height: size.height)
    }
}

enum MacosWindowNativeState: Sendable {
    case normal
    case nativeMinimized
    case nativeFullscreen
}

enum LayoutReason: Equatable {
    case standard
    /// Reason for the cur temp layout is macOS native fullscreen, minimize, or hide
    case macos(prevParentKind: WindowParentCases.Kind)
}

extension Window {
    var isFloating: Bool { // todo drop. It will be a source of bugs when sticky is introduced
        switch windowParentCases {
            case .floatingWindowsContainer: true
            case .macosFullscreenWindowsContainer: false
            case .macosHiddenAppsWindowsContainer: false
            case .macosMinimizedWindowsContainer: false
            case .macosPopupWindowsContainer: false
            case .tilingContainer: false
            case nil: false
        }
    }

    @discardableResult
    @MainActor
    func bindAsFloatingWindow(to workspace: Workspace) -> BindingData? {
        bind(to: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    func asMacWindow() -> MacWindow { self as! MacWindow }
}
