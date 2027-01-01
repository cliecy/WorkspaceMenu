import AppKit
import Common

/// WorkspaceMenu: whether macOS lets the engine move windows now.
///
/// The permission can go while the engine runs. A command would then still switch the workspace in the tree while every
/// window stays where it is. So without it no session begins and the tree waits as it is. Afterwards everything is looked at
/// anew, and what could not be carried out is tried again.
///
/// macOS can also say yes while every app refuses us, for example after WorkspaceMenu was removed from the list. That is the
/// same loss, except that the apps go on being asked. Only they can tell when it is over.
@MainActor
final class WindowPermission {
    static var shared: WindowPermission = .init(refused: .shared)

    private let refused: RefusedApps
    /// What macOS says. AXUIElement.h asks not to keep the answer. One person measured 4 µs for the question, and 0.35 ms at
    /// most.
    var ask: @MainActor () -> Bool = { isUnitTest || AXIsProcessTrustedWithOptions(optionsWithoutPrompt) }
    /// Whether any app answers now, beyond what macOS says.
    var askApps: @MainActor () async -> Bool = { await MacApp.doesAnyAnswer() }
    /// The apps we have registered with.
    var registered: @MainActor () -> Set<pid_t> = { Set(MacApp.allAppsMap.keys) }
    var isPaused: @MainActor () -> Bool = { !TrayMenuModel.shared.isEnabled }

    // What follows from a change
    var leaveMode: @MainActor () async -> Void = {
        if let activeMode, activeMode != mainModeId { await NoSession.run(.globalObserver("permission")) { await activateMode_nonCancellable(mainModeId) } }
    }
    /// For the apps that answer again, or nil if it may be any.
    var tryAgain: @MainActor (Set<pid_t>?) -> Void = { apps in
        SwitchDriver.shared.tryAgain()
        FocusOwner.shared.tryAgain(apps)
    }
    var refresh: @MainActor (RefreshRequests.Subject) -> Void = { subject in
        if RefreshOwner.shared.source != nil { RefreshOwner.shared.request(subject, .globalObserver("permission")) }
    }
    var tellHost: @MainActor () -> Void = { workspaceMenuAccessChanged?() }

    /// What macOS said last. As long as that is no, no app may be asked for anything: with a permission for chosen apps, every
    /// request to another one can bring up a question by macOS.
    private(set) var mayAsk = true
    /// No window can be moved: macOS says no, or all apps do.
    private(set) var isAway = false
    private var refusing: Set<pid_t> = []

    init(refused: RefusedApps) { self.refused = refused }

    /// A refresh also runs while every app refuses us. That is how they are asked again.
    func mayRefresh() -> Bool {
        look()
        return mayAsk
    }

    /// Whether a session may begin.
    func mayRun(_ event: RefreshSessionEvent? = nil) -> Bool {
        // Only `enable` gets here then. What the apps have said was before the pause
        if isPaused() { refused.startOver(registered: []) }
        look()
        // The engine waits for the permission before it starts, and must get to the end of its start
        return !isAway || event?.isStartup == true
    }

    /// The same for the host. It asks again and again while the answer is no, and that makes the engine ask the apps again.
    func mayRunForHost() -> Bool {
        look()
        if isAway, mayAsk { refresh(.everything) }
        return !isAway
    }

    /// Whether an app has answered just now. macOS can go on saying yes for a while after the permission has gone, and a mouse
    /// tap that is switched on then holds up the whole input.
    func isConfirmed() async -> Bool {
        if !mayRefresh() { return false }
        let hasAnswer = await askApps()
        return hasAnswer && mayRefresh()
    }

    /// One of them refuses us, or answers again.
    func appsChanged() { look() }

    /// This can be called in the middle of a command. What follows from a change is no part of it and comes later.
    private func look() {
        let says = ask(), wasAway = isAway, before = refusing
        if says, !mayAsk { refused.startOver(registered: registered()) }
        mayAsk = says
        // Paused, nobody asks the apps, and their old answers would count for ever
        isAway = !says || !isPaused() && refused.isRefused(byAll: registered())
        refusing = refused.all
        if isAway == wasAway, refusing == before { return }
        let isBack = wasAway && !isAway, answering = isAway ? [] : before.subtracting(refusing)
        Task.detached(priority: .userInitiated) { await self.follow(hasGone: !wasAway, isBack: isBack, answering: answering) }
    }

    private func follow(hasGone: Bool, isBack: Bool, answering: Set<pid_t>) async {
        if hasGone, isAway { await leaveMode() }
        if isBack || !answering.isEmpty { tryAgain(isBack ? nil : answering) }
        if isBack { refresh(.displays) }
        tellHost()
    }
}

@MainActor private let optionsWithoutPrompt = axTrustedCheckOptions(prompt: false)

/// What a command gets that would need a window.
struct WindowPermissionMissing: LocalizedError {
    var errorDescription: String? {
        "macOS doesn't let WorkspaceMenu move windows now. Allow it in System Settings under Privacy & Security."
    }
}

// MARK: - Host API

/// Runs when macOS starts or stops letting the engine move windows, those of one app or all.
@MainActor public var workspaceMenuAccessChanged: (@MainActor () -> Void)? = nil

/// Runs when a shortcut from the config did nothing, because macOS doesn't let the engine move windows.
@MainActor public var workspaceMenuShortcutRefused: (@MainActor () -> Void)? = nil

/// Whether the engine can move windows now. While it can't, call this every few seconds: it makes the engine look again.
@MainActor public func workspaceMenuCanMoveWindows() -> Bool {
    // Before that the engine waits for the permission by itself, and has nothing to refresh
    if !workspaceMenuEngineReady { return WindowPermission.shared.mayRefresh() }
    return WindowPermission.shared.mayRunForHost()
}

/// The same, but it takes an app's word for it instead of macOS's.
@MainActor public func workspaceMenuConfirmAccess() async -> Bool {
    if !workspaceMenuEngineReady { return WindowPermission.shared.mayRefresh() }
    return await WindowPermission.shared.isConfirmed()
}

/// The names of the apps that refuse us at the moment, without background processes.
@MainActor public func workspaceMenuRefusedApps() -> [String] {
    RefusedApps.shared.all
        .compactMap { NSRunningApplication(processIdentifier: $0) }
        .filter { $0.activationPolicy == .regular }
        .compactMap(\.localizedName)
        .sorted()
}
