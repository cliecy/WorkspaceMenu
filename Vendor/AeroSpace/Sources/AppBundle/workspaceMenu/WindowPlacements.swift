import AppKit
import Common
import Foundation

// WorkspaceMenu: read-only window placements for the host, and a time-limited frame write for quitting, which brings
// every window hidden in a screen corner back to where it belongs.
// Nothing here changes how the engine lays out or hides windows.

/// Every window the engine manages, without asking any app over Accessibility. Safe to call on quit.
@MainActor public func workspaceMenuWindowPlacements() -> [WindowPlacement] {
    let windows: [Window] = isUnitTest ? Workspace.all.flatMap { $0.allLeafWindowsRecursive } : Array(MacWindow.allWindowsMap.values)
    // A tab group is one window, the tab it shows.
    return workspaceMenuPlacements(of: windows.filter { !NativeTabs.shared.isBackgroundTab($0.windowId) })
}

@MainActor func workspaceMenuPlacements(of windows: [Window]) -> [WindowPlacement] {
    windows.map { window in
        let workspace = window.nodeWorkspace
        // Not `workspaceMonitorInfo`, which dies when the workspace is not on a monitor for a moment (displays
        // being rearranged). This runs on every refresh and on quit, so it must never crash: without a monitor,
        // the placement simply has no frames.
        let monitor = workspace?.nodeMonitorInfo
        let state: WindowPlacement.State = switch window.parent {
            case is MacosFullscreenWindowsContainer: .fullscreen
            case is MacosMinimizedWindowsContainer: .minimized
            case is MacosHiddenAppsWindowsContainer: .hiddenApp
            case is MacosPopupWindowsContainer: .popup
            default: .normal
        }
        // After a crash it was found in its corner. That is not where it was before it was hidden.
        let home = SavedPlaces.shared.home(of: window)
        let position = home.flatMap { home in
            monitor.map { CGPoint(x: (home.minX - $0.rect.minX) / $0.width, y: (home.minY - $0.rect.minY) / $0.height) }
        } ?? (SwitchDriver.shared.home(of: window)?.position).map { CGPoint(x: $0.x, y: $0.y) }
        let maximized = window.isFullscreen && window.parent is TilingContainer
            ? monitor.map { window.noOuterGapsInFullscreen ? $0.visibleRect : $0.visibleRectPaddedByOuterGaps } : nil
        return WindowPlacement(
            id: window.windowId.rawId,
            pid: window.app.pid,
            bundleId: window.app.rawAppBundleId,
            workspace: workspace?.name,
            workspaceVisible: workspace?.isVisible ?? false,
            state: state,
            floating: window.floatsWhenShown,
            hiddenInCorner: SwitchDriver.shared.mayBeParked(window),
            hiddenPosition: position,
            floatingSize: home?.size ?? window.lastFloatingSize,
            // A column out of view goes to the nearer side of its display, not to a corner nor to another display
            tileFrame: (maximized ?? window.lastAppliedLayoutPhysicalRect).map { rect in
                guard window.scrollingWorkspace != nil, let monitor else { return rect.cgRect }
                return WindowPlaces.fit(rect.cgRect, in: monitor.visibleRectPaddedByOuterGaps.cgRect)
            },
            monitorFrame: monitor.map(\.rect.cgRect),
            monitorVisibleFrame: monitor.map(\.visibleRect.cgRect),
        )
    }
}

/// Moves windows to the given frames on quit, all apps at once, so one app that does not respond delays nobody else. Returns
/// after all of them are done or after `timeout` seconds, whichever comes first, so quitting never hangs. Returns how many
/// windows were asked.
@MainActor @discardableResult
public func workspaceMenuRestoreFramesForQuit(_ frames: [UInt64: CGRect], timeout: TimeInterval) -> Int {
    RefreshOwner.shared.stop()
    let windows = Window.all.compactMap { window in frames[window.windowId.rawId].map { (window.number, $0) } }
    SwitchDriver.shared.quit(Dictionary(windows) { $1 }, timeout: .seconds(timeout))
    return windows.count
}

extension Window {
    /// It floats, or will once it comes back from the Dock, a Space of its own or a hidden app.
    @MainActor var floatsWhenShown: Bool { isFloating || layoutReason == .macos(prevParentKind: .floatingWindowsContainer) }
}

extension Rect {
    var cgRect: CGRect { CGRect(x: topLeftX, y: topLeftY, width: width, height: height) }
}
