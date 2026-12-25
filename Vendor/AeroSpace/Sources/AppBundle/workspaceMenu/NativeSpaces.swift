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

/// An empty workspace: the invisible window on this screen gets the keyboard once our app is in front, which the engine
/// asks for. False if there is none, or if it isn't on the Space that is showing.
@MainActor public var workspaceMenuHoldDesktop: (@MainActor (Int) -> Bool)?
/// The invisible window has the keyboard.
@MainActor public var workspaceMenuDesktopHasKeyboard: (@MainActor () -> Bool)?
/// The invisible window has got the keyboard. If the engine hasn't asked for that, for example because our settings have
/// closed, the focused window gets it back. macOS says nothing by itself, because our app was in front already.
@MainActor public func workspaceMenuDesktopGotKeyboard() {
    if TrayMenuModel.shared.isEnabled { RefreshOwner.shared.request(.look, .menuBarButton) }
}

@MainActor public var workspaceMenuSpacesChanged: (@MainActor () -> Void)?
@MainActor private var reportedSpaces = Set<OpaqueWindowId>()

@MainActor func publishNativeSpaceChanges() {
    guard let notify = workspaceMenuSpacesChanged else { return }
    let current = Set(MacWindow.allWindows.filter { $0.inNativeSpace && $0.lifeStatus != .dead && !NativeTabs.shared.isBackgroundTab($0.windowId) }.map(\.windowId))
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
        guard window.inNativeSpace, window.lifeStatus != .dead, let ws = window.nodeWorkspace,
              // A fullscreen window's background tabs leave fullscreen with it.
              !NativeTabs.shared.isBackgroundTab(window.windowId) else { return nil }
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
    // The focus of the model goes there first. Otherwise the next refresh asks for the window that still has it
    FocusOwner.shared.choose(window)
    RefreshOwner.shared.request(.layout, .menuBarButton)
    return true
}

/// Nothing newer has been asked for since `workspaceMenuRaiseSpace`.
@MainActor public func workspaceMenuIsStillWanted(_ id: UInt64) -> Bool {
    FocusOwner.shared.requests.isAskedFor(OpaqueWindowId(id)) && FocusOwner.shared.requests.newest?.target?.window.rawId == id
}

/// A short-lived capability for one visible desktop. Never recreate a vanished
/// workspace by name, or accept a recycled window ID after an AX suspension.
@MainActor public final class DesktopCollection {
    private let target: Workspace
    private let screen: Int
    private let displayID: CGDirectDisplayID
    public let windows: [NativeSpaceWindow]

    public init?(name: String, screen: Int) {
        guard let ws = Workspace.all.first(where: { $0.name == name }),
              let displayID = Self.displayID(screen) else { return nil }
        self.displayID = displayID
        target = ws
        self.screen = screen
        windows = workspaceMenuNativeSpaces()
        guard valid else { return nil }
    }

    private static func displayID(_ screen: Int) -> CGDirectDisplayID? {
        let screens = NSScreen.screens
        guard screen > 0, screen <= screens.count else { return nil }
        return (screens[screen - 1].deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    public var valid: Bool {
        workspaceMenuEngineReady && TrayMenuModel.shared.isEnabled && target.isVisible &&
        Self.displayID(screen) == displayID && target.nodeMonitorInfo?.monitorAppKitNsScreenScreensId == screen &&
        Workspace.all.contains { $0 === target }
    }

    private func resolve(_ item: NativeSpaceWindow) -> MacWindow? {
        guard let window = MacWindow.allWindowsMap[OpaqueWindowId(item.id)],
              window.lifeStatus != .dead, window.macApp.pid == item.pid,
              window.macApp.nativeWindowId(of: window.windowId) == item.nativeID else { return nil }
        return window
    }

    public enum State: Sendable { case fullscreen, restoring, desktop, unknown }

    public func state(_ item: NativeSpaceWindow) async -> State {
        guard let window = resolve(item),
              let full = try? await window.macApp.isMacosNativeFullscreen(window.windowId, .nonCancellable),
              resolve(item) === window else { return .unknown }
        if full { return .fullscreen }
        return window.desktopMRU != nil ? .desktop : .restoring
    }

    public func requestExit(_ item: NativeSpaceWindow) async {
        guard valid, let window = resolve(item), window.inNativeSpace else { return }
        // A write may time out even when macOS accepts it. Only a later AX read counts.
        _ = try? await window.macApp.setNativeFullscreen(window.windowId, false)
        RefreshOwner.shared.request(.app(item.pid), .menuBarButton)
    }

    public func move(_ item: NativeSpaceWindow) -> Bool {
        guard valid, let window = resolve(item), window.desktopMRU != nil else { return false }
        collectDesktopWindow(window, onto: target)
        return contains(item)
    }

    public func contains(_ item: NativeSpaceWindow) -> Bool {
        guard let window = resolve(item) else { return false }
        return window.nodeWorkspace === target && window.desktopMRU != nil
    }

    public func finish() async -> Bool {
        await workspaceMenuSession {
            guard self.valid else { return false }
            return self.target.focusWorkspace(explicit: true)
        } == true
    }
}
