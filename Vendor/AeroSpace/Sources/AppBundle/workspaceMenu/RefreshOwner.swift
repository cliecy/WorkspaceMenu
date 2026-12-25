import AppKit
import Common

/// The apps and windows that the engine reads. Tests bring their own.
@MainActor
struct RefreshSource {
    /// The apps to ask when everything is wanted.
    var apps: @MainActor () -> Set<pid_t>
    var ask: @MainActor (pid_t) async throws -> AppWindows
    /// Puts a window into the tree. Nil if its app didn't say what kind of window it is.
    var register: @MainActor (OpaqueWindowId, pid_t) async throws -> Window?
    /// The screen is locked, the displays sleep, or someone else is using the Mac. Apps list no windows then.
    var isAway: @MainActor () -> Bool

    static let live = RefreshSource(
        apps: {
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier).toSet()
                .union(MacApp.allAppsMap.keys).union(Window.all.map(\.app.pid))
        },
        ask: MacApp.windows,
        register: { id, pid in
            guard let app = MacApp.allAppsMap[pid] else { return nil }
            return try await MacWindow.getOrRegister(windowId: id, macApp: app)
        },
        isAway: {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == lockScreenAppBundleId { return true }
            let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
            if session["CGSSessionScreenIsLocked"] as? Bool == true { return true }
            let isOnConsole = session[kCGSessionOnConsoleKey as String] as? Bool == true
            wasOnConsole = wasOnConsole || isOnConsole
            return wasOnConsole && !isOnConsole || CGDisplayIsAsleep(CGMainDisplayID()) != 0
        },
    )
    /// A session that is only shared over the network never is.
    private static var wasOnConsole = false
}

/// WorkspaceMenu: keeps the tree in line with the apps. `RefreshRequests` says when, and this does it: it asks the apps, runs
/// the passes, and lets windows into the tree and out of it.
@MainActor
final class RefreshOwner {
    static let shared = RefreshOwner()

    /// For the owner of the switch: whether a window that has just moved did so because the engine asked for it. Then nobody
    /// needs to look after it.
    var isOurs: @MainActor (Window) -> Bool = { _ in false }

    /// Without one nothing is read. The engine brings it when it starts, so unit tests never ask the apps of this Mac.
    var source: RefreshSource? { didSet { step() } }
    private var requests = RefreshRequests()
    /// Of the newest request. The next pass runs with it.
    private var event = RefreshSessionEvent.startup
    private var questions: [pid_t: Task<Void, Never>] = [:]
    private var pass: Task<Void, Never>?
    private var look: Task<Void, Never>?
    private var alarm: (due: ContinuousClock.Instant, task: Task<Void, Never>)?
    private var doubts = WindowDoubts()
    /// Workspaces as they were before a window in them counted as closed.
    private var before: [String: TreeSnapshot] = [:]

    /// Of the questions where the focus is: the last one, and the last one that was answered.
    private var focusReads = (last: 0, answered: 0)

    private var now: ContinuousClock.Instant { EngineTime.current.now() }

    // MARK: Requests

    /// While paused it goes nowhere: resuming is a command, and those ask everything.
    func request(_ subject: RefreshRequests.Subject, _ event: RefreshSessionEvent, _ time: RefreshRequests.Time = .now) {
        guard TrayMenuModel.shared.isEnabled else { return }
        self.event = event
        requests.request(subject, time, now: now)
        step()
    }

    /// A window moved or changed its size. Nil if it isn't in the tree.
    func moved(_ window: Window?, of pid: pid_t, _ event: RefreshSessionEvent) {
        guard let window else { return request(.app(pid), event) }
        if !isOurs(window) { request(.window(window.windowId, of: pid), event) }
    }

    func commandBegan() {
        before = [:] // It can change the workspaces on purpose
        cut()
        endLook() // It asks for the focus itself, and lays out
        requests.commandBegan(now: now)
        step()
    }

    func commandEnded(_ event: RefreshSessionEvent) {
        self.event = event
        cut()
        requests.commandEnded(now: now)
        step()
    }

    // MARK: Starting and stopping

    /// Fills the tree. It waits for all apps, because only now do windows go to the workspace of the display they are on.
    /// Requests that come in the meantime are seen to afterwards.
    func start(_ source: RefreshSource) async {
        let asked = now, apps = source.apps().sorted()
        let answers = try? await apps.mapConcurrentlyOnMain(.nonCancellable) { (try? await source.ask($0)) ?? .silent }
        var work = RefreshRequests.Work()
        for (pid, windows) in zip(apps, answers ?? []) where windows != .silent {
            work.answers[pid] = .init(asked: asked, hasNews: false, windows: windows)
        }
        _ = await runRefreshPass(work, from: source, .startup, layoutWorkspaces: false)
        self.source = source
    }

    /// The engine is about to quit. Nothing may touch the windows after it has put them back.
    func stop() {
        source = nil
        cut()
    }

    /// For tests.
    func reset() {
        stop()
        alarm?.task.cancel()
        alarm = nil
        isOurs = { _ in false }
        requests = RefreshRequests()
        doubts = WindowDoubts()
        before = [:]
    }

    /// For tests.
    var isAtRest: Bool {
        questions.isEmpty && !requests.isPassRunning && look == nil && (source == nil || !TrayMenuModel.shared.isEnabled || requests.due == nil)
    }

    // MARK: Carrying out

    private func cut() {
        for question in questions.values { question.cancel() }
        questions = [:]
        pass?.cancel()
    }

    private func endLook() {
        look?.cancel()
        look = nil
    }

    private func step() {
        guard let source, TrayMenuModel.shared.isEnabled else { return endLook() }
        let actions = requests.next(now: now, allApps: source.apps)
        let isAway = actions.contains { if case .ask = $0 { true } else { false } } && source.isAway()
        for action in actions {
            switch action {
                case .ask(let pid): ask(pid, source, isAway: isAway)
                case .pass(let work): run(work, source)
                case .look: look(source)
            }
        }
        if alarm?.due != requests.due { setAlarm(requests.due) }
    }

    /// Detached, because this can be called in the middle of a command, and what follows is no part of it.
    private static func start(_ body: @escaping @MainActor @Sendable () async -> Void) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated, operation: body)
    }

    private func ask(_ pid: pid_t, _ source: RefreshSource, isAway: Bool) {
        questions[pid] = Self.start { [self] in
            var windows = (try? await source.ask(pid)) ?? .silent
            if Task.isCancelled { return }
            if case .has(let has, let missing, let unread) = windows, !missing.isEmpty, isAway || source.isAway() {
                windows = .has(has, unread: unread.union(missing))
            }
            questions[pid] = nil
            requests.answered(pid, windows, changesTree: windows.changesTree, now: now)
            step()
        }
    }

    private func run(_ work: RefreshRequests.Work, _ source: RefreshSource) {
        let event = event
        pass = Self.start { [self] in
            let unsettled = await runRefreshPass(work, from: source, event)
            requests.passEnded(work, unsettled, now: now)
            step()
        }
    }

    private func look(_ source: RefreshSource) {
        endLook()
        let event = event
        look = Self.start { [self] in
            _ = await runRefreshPass(.init(), from: source, event)
            if !Task.isCancelled { look = nil }
        }
    }

    private func setAlarm(_ due: ContinuousClock.Instant?) {
        alarm?.task.cancel()
        alarm = due.map { due in
            (due, Self.start { [self] in
                await EngineTime.current.sleep(due)
                if Task.isCancelled { return }
                alarm = nil
                step()
            })
        }
    }

    // MARK: The focus

    // A look can ask for the focus while a pass still waits for the app that was in front before.

    func nextFocusRead() -> Int {
        focusReads.last += 1
        return focusReads.last
    }

    /// Nobody has answered a later question.
    func isNews(_ focusRead: Int) -> Bool {
        if focusRead < focusReads.answered { return false }
        focusReads.answered = focusRead
        return true
    }

    // MARK: Windows

    /// The part of a pass that lets windows into the tree and out of it. If it is cut short, it can be done again.
    func take(_ work: RefreshRequests.Work, from source: RefreshSource) async throws -> RefreshRequests.Unsettled {
        var unsettled = RefreshRequests.Unsettled()
        let answers = work.answers.sorted { $0.key < $1.key }
        let windows = Window.all.sorted { $0.windowId.rawId < $1.windowId.rawId }.grouped { $0.app.pid }
        for (pid, answer) in answers {
            for window in windows[pid] ?? [] {
                switch doubts.find(window.windowId, in: answer, now: now) {
                    case .there: isThere(window, answer)
                    case .out: leave(window)
                    case .gone: remove(window)
                    case .unknown: break
                }
                if doubts.contains(window.windowId) { unsettled.inDoubt.insert(pid) }
            }
            if case .has(_, _, let unread) = answer.windows, !unread.isEmpty { unsettled.unread.insert(pid) }
        }
        let known = Window.all.map(\.windowId).toSet()
        for (pid, answer) in answers {
            guard case .has(let has, _, _) = answer.windows else { continue }
            for (id, status) in has.sorted(by: { $0.key.rawId < $1.key.rawId }) where !known.contains(id) {
                try checkCancellation(.cancellable)
                switch try await source.register(id, pid) {
                    case let window?: window.lifeStatus = status
                    case nil: unsettled.unread.insert(pid)
                }
            }
        }
        return unsettled
    }

    /// `close`: the window counts as closed at once. If its app refuses, it comes back to its place.
    func closing(_ window: Window) {
        doubts.closing(window.windowId, now: now)
        leave(window)
    }

    private func leave(_ window: Window) {
        if window.lifeStatus == .dead { return }
        cacheClosedWindowIfNeeded()
        let workspace = window.nodeWorkspace
        if let workspace, before[workspace.name] == nil { before[workspace.name] = TreeSnapshot(workspace) }
        window.lifeStatus = .dead
        workspace?.normalizeContainers()
        window.handOverFocus()
    }

    private func isThere(_ window: Window, _ answer: RefreshRequests.Answer) {
        guard case .has(let has, _, _) = answer.windows, let status = has[window.windowId] else { return }
        let wasOut = window.lifeStatus == .dead
        window.lifeStatus = status
        guard wasOut, let workspace = window.nodeWorkspace else { return }
        if before[workspace.name]?.restore() == true { before[workspace.name] = nil } // The others had taken its space
        workspace.normalizeContainers()
    }

    private func remove(_ window: Window) {
        leave(window)
        if let workspace = window.nodeWorkspace { before[workspace.name] = nil }
        window.garbageCollect()
    }
}

extension AppWindows {
    @MainActor fileprivate var changesTree: Bool {
        switch self {
            case .has(let has, let missing, _): !missing.isEmpty || has.keys.contains { Window.get(byId: $0) == nil }
            case .silent: false
            case .quit: true
        }
    }
}

extension Window {
    @MainActor static var all: [Window] {
        if !isUnitTest { return MacWindow.allWindows }
        return Workspace.all.flatMap(\.allLeafWindowsRecursive) + macosMinimizedWindowsContainer.allLeafWindowsRecursive
            + macosPopupWindowsContainer.allLeafWindowsRecursive
    }
}
