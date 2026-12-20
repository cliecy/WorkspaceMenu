import AppKit
import Common
import Foundation

// WorkspaceMenu: read-only window placements for the host, and a time-limited frame write for quitting.
// The host records which workspace each window is on, so a relaunch after a crash can put windows back,
// and on quit it brings every window hidden in a screen corner back to where it was before it was hidden.
// Nothing here changes how the engine lays out or hides windows.

/// One window the engine manages. All rects use the engine's top-left origin, global coordinates.
public struct WorkspaceMenuWindowPlacement: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case normal
        case minimized
        case hiddenApp
        /// In a macOS native fullscreen space. Its frame belongs to macOS.
        case fullscreen
        case popup
    }

    public let id: UInt64
    public let pid: Int32
    public let bundleId: String?
    /// nil while the window is not bound to a workspace.
    public let workspace: String?
    public let workspaceVisible: Bool
    public let state: State
    public let floating: Bool
    /// A visible window whose geometry the user chose (mode-floated or pinned). Quitting leaves it alone.
    public let keepsGeometry: Bool
    /// Parked in a screen corner because its workspace is not visible.
    public let hiddenInCorner: Bool
    /// Where the window was when it was hidden, as a fraction of `hiddenMonitorFrame`'s size.
    public let hiddenPosition: CGPoint?
    /// The size a floating window had when it was hidden or last floated.
    public let floatingSize: CGSize?
    /// The last tiled frame the engine applied.
    public let tileFrame: CGRect?
    /// The full frame and the visible frame (without menu bar and Dock) of the workspace's monitor.
    public let monitorFrame: CGRect?
    public let monitorVisibleFrame: CGRect?
}

/// Every window the engine manages, without asking any app over Accessibility. Safe to call on quit.
@MainActor public func workspaceMenuWindowPlacements() -> [WorkspaceMenuWindowPlacement] {
    workspaceMenuPlacements(of: isUnitTest
        ? Workspace.all.flatMap { $0.allLeafWindowsRecursive }
        : Array(MacWindow.allWindowsMap.values))
}

@MainActor func workspaceMenuPlacements(of windows: [Window]) -> [WorkspaceMenuWindowPlacement] {
    windows.map { window in
        let workspace = window.nodeWorkspace
        let monitor = workspace?.workspaceMonitorInfo
        let state: WorkspaceMenuWindowPlacement.State = switch window.parent {
            case is MacosFullscreenWindowsContainer: .fullscreen
            case is MacosMinimizedWindowsContainer: .minimized
            case is MacosHiddenAppsWindowsContainer: .hiddenApp
            case is MacosPopupWindowsContainer: .popup
            default: .normal
        }
        return WorkspaceMenuWindowPlacement(
            id: window.windowId.rawId,
            pid: window.app.pid,
            bundleId: window.app.rawAppBundleId,
            workspace: workspace?.name,
            workspaceVisible: workspace?.isVisible ?? false,
            state: state,
            floating: window.isFloating,
            keepsGeometry: keepsGeometryOnQuit(window.windowId),
            hiddenInCorner: window.isHiddenInCorner,
            hiddenPosition: window.hiddenProportionalPosition.map { CGPoint(x: $0.x, y: $0.y) },
            floatingSize: window.lastFloatingSize,
            tileFrame: window.lastAppliedLayoutPhysicalRect.map(\.cgRect),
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
    let group = DispatchGroup()
    let finished = QuitWriteCounter()
    for window in MacWindow.allWindowsMap.values where !window.inNativeSpace {
        guard let frame = frames[window.windowId.rawId] else { continue }
        group.enter()
        let once = QuitWriteOnce { finished.add(); group.leave() }
        window.macApp.setAxFrameForQuit(
            window.windowId, Point(x: frame.minX, y: frame.minY), CGSize(width: frame.width, height: frame.height),
            done: { once.run() },
        )
    }
    _ = group.wait(timeout: .now() + timeout)
    return finished.value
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
