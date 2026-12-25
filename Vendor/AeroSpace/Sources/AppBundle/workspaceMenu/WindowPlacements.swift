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
        } ?? window.hiddenProportionalPosition.map { CGPoint(x: $0.x, y: $0.y) }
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
            hiddenInCorner: window.isHiddenInCorner,
            hiddenPosition: position,
            floatingSize: home?.size ?? window.lastFloatingSize,
            tileFrame: (maximized ?? window.lastAppliedLayoutPhysicalRect).map(\.cgRect),
            monitorFrame: monitor.map(\.rect.cgRect),
            monitorVisibleFrame: monitor.map(\.visibleRect.cgRect),
        )
    }
}

/// Moves windows to the given frames on quit. Every app gets its request at once on its own Accessibility
/// thread, so one app that does not respond delays nobody else. Returns after all writes finished or after
/// `timeout` seconds, whichever comes first, so quitting never hangs. Returns how many writes finished.
@MainActor @discardableResult
public func workspaceMenuRestoreFramesForQuit(_ frames: [UInt64: CGRect], timeout: TimeInterval) -> Int {
    let writes: [QuitWrite] = MacWindow.allWindowsMap.values.compactMap { window in
        guard !window.inNativeSpace, let frame = frames[window.windowId.rawId] else { return nil }
        return { done in
            window.macApp.setAxFrameForQuit(
                window.windowId, Point(x: frame.minX, y: frame.minY), CGSize(width: frame.width, height: frame.height),
                done: done,
            )
        }
    }
    return runQuitWrites(writes, timeout: timeout)
}

/// Starts one frame write; it calls `done` when finished, possibly more than once or never.
typealias QuitWrite = @MainActor (_ done: @escaping @Sendable () -> Void) -> Void

/// Starts every write, then waits until all of them called `done` or `timeout` passed. A write that calls `done`
/// twice counts once and cannot unbalance the wait. Returns how many finished in time.
@MainActor
func runQuitWrites(_ writes: [QuitWrite], timeout: TimeInterval) -> Int {
    let group = DispatchGroup()
    let finished = QuitWriteCounter()
    for write in writes {
        group.enter()
        let once = QuitWriteOnce { finished.add(); group.leave() }
        write { once.run() }
    }
    _ = group.wait(timeout: .now() + timeout)
    return finished.value
}

extension Window {
    /// It floats, or will once it comes back from the Dock, a Space of its own or a hidden app.
    @MainActor var floatsWhenShown: Bool { isFloating || layoutReason == .macos(prevParentKind: .floatingWindowsContainer) }
}

extension Rect {
    var cgRect: CGRect { CGRect(x: topLeftX, y: topLeftY, width: width, height: height) }
}

private final class QuitWriteOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var body: (@Sendable () -> Void)?
    init(_ body: @escaping @Sendable () -> Void) { self.body = body }
    func run() {
        lock.lock()
        let body = self.body
        self.body = nil
        lock.unlock()
        body?()
    }
}

private final class QuitWriteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
