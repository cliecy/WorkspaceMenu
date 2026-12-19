import AppKit
import Common

/// Only explicit commands should raise a Space, never an unrelated model refresh.
@MainActor final class SwitchIntent {
    @TaskLocal static var current: SwitchIntent?
    var desktop: String?
    var fullscreen: OpaqueWindowId?
}

/// A new explicit command supersedes pending host retries. A screen is supplied
/// only if there is no desktop window for macOS to activate.
@MainActor public var workspaceMenuSwitchRequested: (@MainActor (Int?) -> Void)?

@MainActor public var workspaceMenuSpacesChanged: (@MainActor () -> Void)?
@MainActor private var reportedSpaces = Set<OpaqueWindowId>()

@MainActor func publishNativeSpaceChanges() {
    guard let notify = workspaceMenuSpacesChanged else { return }
    let current = Set(MacWindow.allWindows.filter { $0.inNativeSpace && $0.lifeStatus != .dead }.map(\.windowId))
    guard reportedSpaces != current else { return }
    reportedSpaces = current
    notify()
}

public struct NativeSpaceWindow: Sendable {
    public let id: UInt64
    public let nativeID: UInt32?
    public let pid: Int32
    public let app: String
    public let origin: String
    public let screen: Int
}

@MainActor public func workspaceMenuNativeSpaces() -> [NativeSpaceWindow] {
    // .invisible includes windows on other macOS Spaces.
    MacWindow.allWindows.compactMap { window in
        guard window.inNativeSpace, window.lifeStatus != .dead, let ws = window.nodeWorkspace else { return nil }
        let app = window.macApp
        return NativeSpaceWindow(id: window.windowId.rawId, nativeID: app.nativeWindowId(of: window.windowId),
                                 pid: app.pid, app: app.nsApp.localizedName ?? "", origin: ws.name,
                                 screen: ws.workspaceMonitorInfo.monitorAppKitNsScreenScreensId)
    }
}

@MainActor public func workspaceMenuNativeFocus() async -> UInt64? {
    (try? await getNativeFocusedWindow(.cancellable))?.windowId.rawId
}

@MainActor public func workspaceMenuNativeTitle(_ id: UInt64) async -> String? {
    guard let window = MacWindow.allWindowsMap[OpaqueWindowId(id)], window.inNativeSpace else { return nil }
    return try? await window.getTitle(.cancellable)
}

@MainActor public func workspaceMenuRaiseSpace(_ id: UInt64, pid: Int32, nativeID: UInt32?) -> Bool {
    guard workspaceMenuEngineReady, TrayMenuModel.shared.isEnabled,
          let window = MacWindow.allWindowsMap[OpaqueWindowId(id)], window.inNativeSpace,
          window.lifeStatus != .dead, window.macApp.pid == pid,
          window.macApp.nativeWindowId(of: window.windowId) == nativeID else { return false }
    window.nativeFocus()
    return true
}
