import AppKit
import Common

/// WorkspaceMenu: whether macOS lets the engine move windows now. Every session asks before it begins.
///
/// The permission can go while the engine runs. A command would then still switch the workspace in the tree while every
/// window stays where it is, and a floating window on its way out of a corner would count as shown and never come out. So
/// no session begins without the permission, and the tree waits as it is.
@MainActor
final class WindowPermission {
    static let shared = WindowPermission(refused: .shared)

    private let refused: RefusedApps
    /// What macOS says. AXUIElement.h asks not to keep the answer, and asking takes about a microsecond.
    var ask: @MainActor () -> Bool = { isUnitTest || AXIsProcessTrustedWithOptions(optionsWithoutPrompt) }
    /// The apps we have registered with.
    var registered: @MainActor () -> Set<pid_t> = { Set(MacApp.allAppsMap.keys) }
    var isPaused: @MainActor () -> Bool = { !TrayMenuModel.shared.isEnabled }
    var refresh: @MainActor (_ event: RefreshSessionEvent) -> Void = { scheduleCancellableCompleteRefreshSession($0) }
    var onChange: @MainActor () -> Void = { workspaceMenuAccessChanged?() }
    private var isMissing = false

    init(refused: RefusedApps) { self.refused = refused }

    /// A refresh sends no window anywhere new. It also runs while every app refuses us, which is how they are asked again.
    func mayRefresh(_ event: RefreshSessionEvent? = nil) -> Bool {
        // The engine waits for the permission before it starts, and must get to the end of its start
        if event?.isStartup == true { return true }
        let isGiven = ask()
        if isGiven == isMissing {
            isMissing = !isGiven
            if isGiven { refused.startOver(registered: registered()) }
            // Behind the session that is about to begin
            Task.startUnstructured { @MainActor in self.onChange() }
        }
        return isGiven
    }

    /// macOS can say yes while every app refuses us, for example after WorkspaceMenu was removed from the list.
    func mayRun(_ event: RefreshSessionEvent? = nil) -> Bool {
        if event?.isStartup == true { return true }
        guard mayRefresh() else { return false }
        if isPaused() {
            // Only `enable` gets here. Nobody has looked since the pause, so the permission may have come and gone, and
            // what the apps answered last may be out of date
            refused.startOver(registered: registered())
            return true
        }
        let refusing = refused.all
        return refusing.isEmpty || !registered().isSubset(of: refusing)
    }

    /// The same for the host, which asks again and again while the answer is no. So this is also where the engine looks
    /// again: at everything once the permission is back, and at the apps that refuse us.
    func mayRunForHost() -> Bool {
        let wasMissing = isMissing
        guard mayRefresh() else { return false }
        if isPaused() { return true }
        let mayRun = mayRun()
        if wasMissing || !mayRun { refresh(.globalObserver("permission")) }
        return mayRun
    }
}

@MainActor private let optionsWithoutPrompt = axTrustedCheckOptions(prompt: false)

/// What a command gets instead of a session.
struct WindowPermissionMissing: LocalizedError {
    var errorDescription: String? {
        "macOS doesn't let WorkspaceMenu move windows now. Allow it in System Settings under Privacy & Security."
    }
}

// MARK: - Host API

/// Runs when macOS starts or stops letting the engine move windows, those of one app or all.
@MainActor public var workspaceMenuAccessChanged: (@MainActor () -> Void)? = nil

/// Whether the engine can move windows now. While it can't, call this every few seconds: it makes the engine look again.
@MainActor public func workspaceMenuCanMoveWindows() -> Bool {
    // Before that the engine waits for the permission by itself, and has nothing to refresh
    if !workspaceMenuEngineReady { return WindowPermission.shared.mayRefresh() }
    return WindowPermission.shared.mayRunForHost()
}

/// The names of the apps that refuse us at the moment, without background processes.
@MainActor public func workspaceMenuRefusedApps() -> [String] {
    RefusedApps.shared.all
        .compactMap { NSRunningApplication(processIdentifier: $0) }
        .filter { $0.activationPolicy == .regular }
        .compactMap(\.localizedName)
        .sorted()
}
