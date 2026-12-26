import Common

protocol AbstractApp: AnyObject, Hashable, AeroAny {
    var pid: Int32 { get }
    var rawAppBundleId: String? { get }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window?
    var name: String? { get }
    var execPath: String? { get }
    var bundlePath: String? { get }
    /// WorkspaceMenu: with Cmd-H, for example
    @MainActor var isHidden: Bool { get }
    @MainActor var hasQuit: Bool { get }
    @MainActor func unhide()
    /// It has no icon in the Dock, as a launcher
    @MainActor var isAccessory: Bool { get }
}

extension AbstractApp {
    @MainActor var isHidden: Bool { false }
    @MainActor var hasQuit: Bool { false }
    @MainActor func unhide() {}
    @MainActor var isAccessory: Bool { false }

    static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.pid == rhs.pid {
            check(lhs === rhs)
            return true
        } else {
            check(lhs !== rhs)
            return false
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
    }
}

extension Window {
    var macAppUnsafe: MacApp { app as! MacApp }
}
