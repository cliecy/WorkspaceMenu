import AppKit
import Common

open class Window: TreeNode, Hashable {
    let windowId: OpaqueWindowId
    let app: any AbstractApp
    var lastFloatingSize: CGSize?
    var isFullscreen: Bool = false
    var noOuterGapsInFullscreen: Bool = false
    var layoutReason: LayoutReason = .standard
    var lifeStatus: WindowLifeStatus = .alive

    @MainActor
    init(id: OpaqueWindowId, _ app: any AbstractApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.windowId = id
        self.app = app
        self.lastFloatingSize = lastFloatingSize
        super.init(parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static func get(byId windowId: OpaqueWindowId) -> Window? { // todo make non optional
        isUnitTest
            ? Workspace.all.flatMap { $0.allLeafWindowsRecursive }.first(where: { $0.windowId == windowId })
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

    func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { die("Not implemented") }
    func getTitle(_ cm: CancellationMode) async throws -> String { die("Not implemented") }

    func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { false }
    func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { false }
    func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState {
        if try await isMacosFullscreen(cm) { return .nativeFullscreen }
        if try await isMacosMinimized(cm) { return .nativeMinimized }
        return .normal
    }

    fileprivate(set) var hiddenProportionalPosition: Point?
    fileprivate var hiddenCornerOrigin: Point?
    fileprivate var recentUnhide: (origin: Point, restored: Rect?, time: TimeInterval)?
    var inNativeSpace: Bool { parent is MacosFullscreenWindowsContainer }

    @MainActor func enterNativeSpace(on workspace: Workspace) {
        guard let parent = windowParentCases else { return }
        if case .standard = layoutReason { layoutReason = .macos(prevParentKind: parent.kind) }
        hiddenProportionalPosition = nil
        hiddenCornerOrigin = nil
        recentUnhide = nil
        CornerArrivals.shared.forget(windowId)
        lastAppliedLayoutPhysicalRect = nil
        lastAppliedLayoutVirtualRect = nil
        bind(to: workspace.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
    }

    var isHiddenInCorner: Bool { hiddenProportionalPosition != nil }
    @MainActor func nativeFocus() { die("Not implemented") }
    @MainActor func nativeFocus(raise: Bool) { nativeFocus() } // WorkspaceMenu
    @MainActor func hasEnded() async -> Bool { false } // WorkspaceMenu: closed, minimized or hidden
    func getAxRect(_ cm: CancellationMode) async throws -> Rect? { die("Not implemented") }
    func getCenter(_ cm: CancellationMode) async throws -> Point? { try await getAxRect(cm)?.center }

    @MainActor func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { die("Not implemented") }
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

/// How far (in points, per axis) a parked window may sit from its corner and still count as hidden.
private let cornerSettleDistance: CGFloat = 100

@MainActor
extension Window {
    /// `isWanted` is asked again after each Accessibility read: the workspace may be back on screen by then.
    func hideInCorner(_ corner: OptimalHideCorner, isWanted: @MainActor () -> Bool = { true }) async throws {
        guard !inNativeSpace, let nodeMonitorInfo else { return }
        // WorkspaceMenu: asked to come out, but its app has not moved it yet. The parking frame below replaces that
        // request, so a workspace passed through quickly doesn't flash up.
        if !isHiddenInCorner, let position = CornerArrivals.shared.positionIfStillParked(self) {
            hiddenProportionalPosition = position
        }
        CornerArrivals.shared.forget(windowId)
        // Don't accidentally override prevUnhiddenEmulationPosition in case of subsequent `hideInCorner` calls
        if !isHiddenInCorner {
            guard let live = try await getAxRect(.cancellable),
                  !inNativeSpace, isWanted(), let windowRect = cornerSafeRect(live) else { return }
            noAwait {
                // Check for isHiddenInCorner for the second time because of the suspension point above
                if isHiddenInCorner { return }
                let topLeftCorner = windowRect.topLeftCorner
                let monitorRect = windowRect.center.monitorApproximation.rect // Similar to layoutFloatingWindow. Non idempotent
                let absolutePoint = topLeftCorner - monitorRect.topLeftCorner
                hiddenProportionalPosition =
                    Point(x: absolutePoint.x / monitorRect.width, y: absolutePoint.y / monitorRect.height)
                if isFloating {
                    lastFloatingSize = windowRect.size
                }
            }
        }
        let p: Point
        switch corner {
            case .bottomLeftCorner:
                guard let s = try await getAxSize(.cancellable) else { fallthrough }
                // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/AeroSpace/issues/527
                // todo this ad hoc won't be necessary once I implement optimization suggested by Zalim
                let onePixelOffset = (app as? MacApp)?.appId == .zoom ? .zero : Point(x: 1, y: -1)
                p = nodeMonitorInfo.visibleRect.bottomLeftCorner + onePixelOffset + Point(x: -s.width, y: 0)
            case .bottomRightCorner:
                // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/AeroSpace/issues/527
                // todo this ad hoc won't be necessary once I implement optimization suggested by Zalim
                let onePixelOffset = (app as? MacApp)?.appId == .zoom ? .zero : Point(x: 1, y: 1)
                p = nodeMonitorInfo.visibleRect.bottomRightCorner - onePixelOffset
        }
        // Some windows (iPhone Mirroring) keep a sliver on screen and move themselves back when
        // parked. Re-parking them on every refresh makes them flicker, so leave a window that
        // already settled next to the same corner. A window that wandered off is parked again.
        if let parked = hiddenCornerOrigin, abs(parked.x - p.x) <= 1, abs(parked.y - p.y) <= 1,
           let live = try await getAxRect(.cancellable)?.topLeftCorner,
           abs(live.x - p.x) <= cornerSettleDistance, abs(live.y - p.y) <= cornerSettleDistance {
            return
        }
        // A size or frame read may have suspended across an unhide.
        guard !inNativeSpace, isHiddenInCorner, isWanted() else { return }
        recentUnhide = nil
        hiddenCornerOrigin = p
        setAxFrame(p, nil)
    }

    func unhideFromCorner(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !inNativeSpace, let position = hiddenProportionalPosition, let nodeWorkspace, parent != nil else { return }
        CornerArrivals.shared.leave(self, position: position)
        // Tiled windows are positioned by layoutRecursive. Until then a nil target is safer
        // than centering the pointer on a parked AX window.
        let restored = isFloating
            ? nodeWorkspace.workspaceMonitorInfo.rect.restoredFrame(position: position, size: lastFloatingSize ?? .zero)
            : nil
        if let restored { setAxFrame(restored.topLeftCorner, nil) }
        if let origin = hiddenCornerOrigin { recentUnhide = (origin, restored, now) }
        hiddenCornerOrigin = nil
        hiddenProportionalPosition = nil
    }

    func clearCornerRestore() { recentUnhide = nil }

    /// AX writes are asynchronous. Only substitute for the exact parked origin (allowing
    /// one point of rounding), and stop at the first live frame or after half a second.
    func cornerSafeRect(_ live: Rect, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Rect? {
        guard let recent = recentUnhide else { return live }
        guard now - recent.time < 0.5, abs(live.minX - recent.origin.x) <= 1,
              abs(live.minY - recent.origin.y) <= 1 else {
            recentUnhide = nil
            return live
        }
        guard let restored = recent.restored else { return nil }
        if restored.size != .zero { return restored }
        return Rect(topLeftX: restored.minX, topLeftY: restored.minY, width: live.width, height: live.height)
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
