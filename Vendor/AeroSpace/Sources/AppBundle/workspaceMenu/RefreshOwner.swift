import AppKit
import Common

/// The apps and windows that the engine reads. Tests bring their own.
@MainActor
struct RefreshSource {
    /// The apps to ask when everything is wanted.
    var apps: @MainActor () -> Set<pid_t>
    var ask: @MainActor (pid_t) async throws -> AppWindows
    /// Puts a window into the tree (`RefreshOwner.appeared`). Nil if it can't.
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

extension RefreshRequests.Answer {
    fileprivate func has(_ id: OpaqueWindowId) -> Bool { if case .has(let has, _, _) = windows { has[id] != nil } else { false } }
}

/// WorkspaceMenu: keeps the tree in line with the apps. `RefreshRequests` says when, and this does it: it asks the apps, runs
/// the passes, and lets windows into the tree and out of it.
@MainActor
final class RefreshOwner {
    static let shared = RefreshOwner()

    /// For the owner of the switch: whether a window that has just moved did so because the engine asked for it. Then nobody
    /// needs to look after it.
    var isOurs = realIsOurs
    static let realIsOurs: @MainActor (Window) -> Bool = { SwitchDriver.shared.isOurs($0) }

    /// Without one nothing is read. The engine brings it when it starts, so unit tests never ask the apps of this Mac.
    var source: RefreshSource? { didSet { step() } }
    private var requests = RefreshRequests()
    /// Of the newest request. The next pass runs with it.
    private var event = RefreshSessionEvent.startup
    private var questions: [pid_t: Task<Void, Never>] = [:]
    private var pass: Task<Void, Never>?
    private var look: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var alarm: (due: ContinuousClock.Instant, task: Task<Void, Never>)?
    private var doubts = WindowDoubts()
    /// Apps that were asked for their windows and didn't say, or not everything. They may have more.
    private(set) var unanswered: Set<pid_t> = []
    /// Workspaces as they were before a window in them counted as closed, until the user changes a layout.
    private var before: [String: TreeSnapshot] = [:]

    /// A window that was told to close, until it is clear what has become of it.
    private struct Closing {
        let since: ContinuousClock.Instant
        /// Another tab may show in its place. So it keeps the place and the keys until its app has said that it is gone.
        let keepsPlace: Bool
        let app: pid_t
        /// What was on the screen then.
        let shown: Set<UInt32>
        /// If it doesn't: the window that has the focus instead. Nobody has chosen that one.
        var heir: OpaqueWindowId?
        /// Since when it has gone, and no other tab is where it was.
        var overAt: ContinuousClock.Instant?

        mutating func isOver(_ now: ContinuousClock.Instant) { overAt = overAt ?? now }
    }
    private var closings: [OpaqueWindowId: Closing] = [:]
    /// Since when their app no longer has these windows, though another tab has not taken their place yet.
    private var goneSince: [OpaqueWindowId: ContinuousClock.Instant] = [:]
    /// How long that can take, or an app that asks "Save?" before it closes a window.
    private static let closingLimit: Duration = .seconds(1)

    private var now: ContinuousClock.Instant { EngineTime.current.now() }

    // MARK: Requests

    /// While paused it goes nowhere: resuming is a command, and those ask everything.
    func request(_ subject: RefreshRequests.Subject, _ event: RefreshSessionEvent, _ time: RefreshRequests.Time = .now) {
        guard TrayMenuModel.shared.isEnabled else { return }
        self.event = event
        if case .app(let pid) = subject, case .ax(kAXUIElementDestroyedNotification) = event { FocusOwner.shared.somethingClosed(in: pid) }
        requests.request(subject, time, now: now)
        step()
    }

    /// A window moved or changed its size. Nil if it isn't in the tree.
    func moved(_ window: Window?, of pid: pid_t, _ event: RefreshSessionEvent) {
        guard let window else { return request(.app(pid), event) }
        if !isOurs(window) { request(.window(window.windowId, of: pid), event) }
    }

    func commandBegan() {
        endLook() // It asks for the focus itself, and lays out
        if requests.commandBegan(now: now) { cut() }
        step()
    }

    func commandEnded(_ event: RefreshSessionEvent) {
        self.event = event
        if requests.commandEnded(now: now) { cut() }
        step()
    }

    /// The user has changed something about it, and that stays.
    func layoutChanged() { before = [:] }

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
        unanswered = Set(apps)
        _ = await runRefreshPass(work, from: source, .startup, layoutWorkspaces: false)
        self.source = source
    }

    /// The engine is about to quit. Nothing may touch the windows after it has put them back.
    func stop() {
        source = nil
        cut()
        watch?.cancel()
        watch = nil
    }

    /// For tests.
    func reset() {
        stop()
        alarm?.task.cancel()
        alarm = nil
        isOurs = Self.realIsOurs
        requests = RefreshRequests()
        doubts = WindowDoubts()
        (closings, goneSince, cameUpOn) = ([:], [:], [:])
        unanswered = []
        before = [:]
    }

    /// For tests.
    var isAtRest: Bool {
        questions.isEmpty && !requests.isPassRunning && look == nil && watch == nil
            && (source == nil || !TrayMenuModel.shared.isEnabled || !WindowPermission.shared.mayAsk || requests.due == nil)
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
        // Without the permission everything asked for waits here
        guard let source, TrayMenuModel.shared.isEnabled, WindowPermission.shared.mayRefresh() else { return endLook() }
        let actions = requests.next(now: now, haveDisplaysMoved: { haveMonitorsMoved }, allApps: source.apps)
        if requests.isBetweenDisplays {
            endLook()
            pass?.cancel()
        }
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
            // The program has started while nobody could see the windows, and now all come at once. One that comes alone would
            // take the space of those that were saved beside it
            let awaitsMore = SavedPlaces.shared.isWaiting(for: Set(questions.keys))
            requests.answered(pid, windows, changesTree: windows.changesTree && !awaitsMore, now: now)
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

    // MARK: Windows

    /// The part of a pass that lets windows into the tree and out of it. If it is cut short, it can be done again.
    func take(_ work: RefreshRequests.Work, from source: RefreshSource) async throws -> RefreshRequests.Unsettled {
        var unsettled = RefreshRequests.Unsettled()
        let answers = work.answers.sorted { $0.key < $1.key }
        let windows = Window.all.sorted { $0.windowId.rawId < $1.windowId.rawId }.grouped { $0.app.pid }
        for (pid, answer) in answers {
            for window in windows[pid] ?? [] {
                switch doubts.find(window.windowId, in: answer, now: now) {
                    case .there:
                        if closings.removeValue(forKey: window.windowId) != nil {
                            FocusOwner.shared.staysOpen(window)
                            unsettled.inDoubt.insert(pid) // What its app has said about the keys meanwhile wasn't listened to: "Save?" can be a window
                        }
                        goneSince[window.windowId] = nil
                        isThere(window, answer)
                    case .out where keepsPlace(window, answer), .gone where keepsPlace(window, answer): unsettled.inDoubt.insert(pid)
                    case .out:
                        leave(window)
                        if answer.has(window.windowId) {
                            FocusOwner.shared.isStillThere(window)
                        } else if !SwitchDriver.shared.isOnScreen(window.number) {
                            closings[window.windowId]?.isOver(now)
                        }
                    // For a moment after the screen was unlocked, an app can name no window at all. The window server has them
                    case .gone where answer.windows.namesNone && SavedPlaces.shared.shownWindows?.contains(window.windowId.rawId) == true:
                        unsettled.unread.insert(pid)
                        continue
                    case .gone: remove(window)
                    case .unknown: break
                }
                if doubts.contains(window.windowId) || !answer.windows.isAbout(window.windowId) { unsettled.inDoubt.insert(pid) }
            }
            if case .has(_, _, let unread) = answer.windows, !unread.isEmpty { unsettled.unread.insert(pid) }
        }
        for window in popups where work.answers[window.app.pid] != nil || work.windows[window.windowId] != nil {
            try checkCancellation(.cancellable)
            try await settle(window)
            // It may have the keyboard, and this pass has already asked who has
            if window.nodeWorkspace != nil { unsettled.inDoubt.insert(window.app.pid) }
        }
        let known = Window.all.map(\.windowId).toSet()
        if isStartup { try await collect(answers.map { ($0.key, $0.value) }, without: known, from: source) }
        defer { collected = nil }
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
        for window in newWindows where isReady(window) { unsettled.unread.insert(window.app.pid) } // Its app didn't say what it is
        unanswered = unanswered.subtracting(work.answers.keys).union(unsettled.unread)
        return unsettled
    }

    /// What the apps say at startup about each of their windows. Nil: nothing.
    private var collected: [OpaqueWindowId: AxUiElementWindowType?]?

    /// At startup there are windows of all apps to read, and each can take a dozen questions. All apps are asked at once, or a few slow ones
    /// would hold up everything for many seconds. The windows get their places afterwards, in the order in which they always do.
    private func collect(_ answers: [(pid: pid_t, answer: RefreshRequests.Answer)], without known: Set<OpaqueWindowId>, from source: RefreshSource) async throws {
        (collected, isCollecting) = ([:], true)
        defer { isCollecting = false }
        _ = try await answers.mapConcurrentlyOnMain(.cancellable) { pid, answer in
            guard case .has(let has, _, _) = answer.windows else { return }
            for id in has.keys.sorted(by: { $0.rawId < $1.rawId }) where !known.contains(id) { _ = try await source.register(id, pid) }
        }
    }
    private var isCollecting = false

    /// The `close` command must never reach a window that the user doesn't mean. Pressed again before the last window has gone, it would
    /// close the one beside it, and right after another tab has come to the front the one behind that. It closes nothing then.
    func mayClose(_ window: Window) -> Bool {
        let pressed = FocusTurn.current?.time ?? now // An app that is slow can hold up the command for longer than the limit
        for (id, closing) in closings where id == window.windowId || closing.heir == window.windowId {
            // Its app can say later that it is gone. The person saw the next one in front by then
            if id != window.windowId, FocusTurn.current?.sawGone(id, of: closing.app, beside: closing.shown, behind: window.windowId) == true { continue }
            let overAt = closing.overAt ?? closing.since + Self.closingLimit
            if pressed < overAt { return false }
            if id != window.windowId, pressed < overAt + .milliseconds(500), FocusTurn.current?.sawNew(of: closing.app, beside: closing.shown) == true { return false }
        }
        return window.app.isHidden || window.parent is MacosMinimizedWindowsContainer || NativeTabs.shared.isShown(window.windowId)
    }

    /// A command has told its app to close it, and the app has said neither that it is gone nor that it stays.
    func isStillClosing(_ id: OpaqueWindowId) -> Bool { closings[id].map { $0.overAt == nil } ?? false }

    /// A tab of its app has been closed, and the next one may not show yet. For a moment this one is the first in the list instead.
    func isBesideClosing(_ window: Window) -> Bool {
        closings.contains { id, closing in
            id != window.windowId && closing.keepsPlace && closing.overAt == nil && closing.app == window.app.pid && closing.shown.contains(window.number) && now < closing.since + Self.closingLimit
        }
    }

    /// A command has closed it, or is about to.
    func isClosedByCommand(_ id: OpaqueWindowId) -> Bool { closings[id] != nil || popupsToClose[id] != nil }
    /// Dialogs and the like that a command has told to close. The engine keeps no place for them, and the next `close` can come while they still show.
    private var popupsToClose: [OpaqueWindowId: ContinuousClock.Instant] = [:]

    /// `close`: the window counts as closed at once, unless another tab may take its place. If its app refuses, it comes back to it.
    func closing(_ window: Window, isAppQuitting: Bool = false) {
        let id = window.windowId
        if window.parent is MacosPopupWindowsContainer { // It has no place, and no keys to hand on
            popupsToClose = popupsToClose.filter { now < $0.value + .seconds(10) }
            return popupsToClose[id] = now
        }
        doubts.closing(id, now: now)
        FocusOwner.shared.closing(window)
        let keepsPlace = !isAppQuitting && NativeTabs.shared.mayHaveTabBehind(window)
        closings = closings.filter { now < $0.value.since + .seconds(10) }
        closings[id] = Closing(since: now, keepsPlace: keepsPlace, app: window.app.pid, shown: SwitchDriver.shared.order().map { Set($0.map(\.id)) } ?? [])
        if keepsPlace { return }
        let hadFocus = globalFocus.windowOrNil == window
        leave(window)
        if hadFocus { closings[id]?.heir = globalFocus.windowOrNil?.windowId }
    }

    /// The window that got the focus when this one closed. If another tab shows after all, the keys belong there.
    func heir(of id: OpaqueWindowId) -> OpaqueWindowId? { closings[id].flatMap { now < $0.since + .seconds(3) ? $0.heir : nil } }

    /// A command closes it, and its place waits for the next tab.
    func keepsPlace(_ id: OpaqueWindowId) -> Bool { closings[id]?.keepsPlace == true }

    /// The app no longer has the window before the window server shows the next tab instead, and a slow one needs longer to say which that
    /// is. If the others took the space and the keys meanwhile, all would move twice, and the next key would go to the wrong window.
    private func keepsPlace(_ window: Window, _ answer: RefreshRequests.Answer) -> Bool {
        let id = window.windowId
        if answer.windows == .quit { return false }
        if answer.has(id) { return closings[id]?.keepsPlace == true }
        let since = goneSince[id] ?? now
        goneSince[id] = since
        guard now < since + Self.closingLimit else { return false }
        return NativeTabs.shared.nextTabShows(after: window) || SwitchDriver.shared.isOnScreen(window.number) && NativeTabs.shared.mayHaveTabBehind(window)
    }

    private func leave(_ window: Window) {
        if window.lifeStatus == .dead { return }
        if !(window.parent is MacosPopupWindowsContainer) { cacheClosedWindowIfNeeded() }
        let workspace = window.nodeWorkspace
        if let workspace, before[workspace.name] == nil { before[workspace.name] = TreeSnapshot(workspace) }
        window.lifeStatus = .dead
        workspace?.normalizeContainers()
        window.handOverFocus()
    }

    private func isThere(_ window: Window, _ answer: RefreshRequests.Answer) {
        guard case .has(let has, _, _) = answer.windows, let status = has[window.windowId] else { return }
        let wasOut = window.lifeStatus == .dead
        // Its app doesn't say that it is the tab behind another one
        window.lifeStatus = NativeTabs.shared.isLeftOut(window.windowId) ? .invisible : status
        guard wasOut, let workspace = window.nodeWorkspace else { return }
        if before[workspace.name]?.restore() == true { before[workspace.name] = nil } else { giveSpaceBack(to: window) }
        workspace.normalizeContainers()
    }

    /// The others have taken its space, and the layout takes what is too much from all of them alike. This one gets so much
    /// that it is as big as before after that.
    private func giveSpaceBack(to window: Window) {
        var node: TreeNode = window
        while let parent = node.parent as? TilingContainer {
            let others = parent.inhabitedChildren.filter { $0 !== node }
            if others.isEmpty { node = parent; continue }
            if parent.layout == .accordion { return }
            let size = node.getWeight(parent.orientation)
            let free = others.reduce(parent.getWeight(parent.orientation)) { $0 - $1.getWeight(parent.orientation) }
            return node.setWeight(parent.orientation, size + (size - free) / CGFloat(others.count))
        }
    }

    private func remove(_ window: Window) {
        leave(window)
        if let workspace = window.nodeWorkspace { before[workspace.name] = nil }
        doubts.removed(window.windowId)
        goneSince[window.windowId] = nil
        closings[window.windowId]?.isOver(now)
        NativeTabs.shared.hasClosed(window.windowId)
        window.garbageCollect()
    }

    // MARK: New windows

    /// How long a new window can take to show up.
    static let showTime: Duration = .milliseconds(300)

    private var popups: [Window] { macosPopupWindowsContainer.children.filterIsInstance(of: Window.self).filter { $0.lifeStatus != .dead } }
    private var newWindows: [Window] { popups.filter { $0.isNewSince != nil } }

    /// The tree didn't know the window. Like every window, it is among the popups until it is clear that it is more than that.
    func appeared(_ window: Window, at rect: Rect?) async throws {
        window.isNewSince = now
        window.knownSince = now
        SwitchDriver.shared.appears(window.number, at: rect)
        try await settle(window)
    }

    /// If a popup is a window to lay out, it gets its place on the workspace in front. Nothing waits between the last look at
    /// it and that, so it never comes to a workspace that the user has left.
    func settle(_ window: Window) async throws {
        guard isReady(window), let type = try await type(of: window) else { return }
        if isCollecting { return }
        // It may have closed while its app took its time, or somebody else was faster
        guard window.parent is MacosPopupWindowsContainer, window.lifeStatus != .dead, isReady(window) else { return }
        let cameUp = cameUpOn.removeValue(forKey: window.number).map(workspace)
        if type == .popup { return window.isNewSince = nil }
        let display = isStartup ? SwitchDriver.shared.frame(of: window)?.center.monitorApproximation ?? mainMonitorInfo : nil
        window.relayoutWindow(as: type, on: display?.visibleWorkspace ?? cameUp ?? globalFocus.workspace)
        let isNew = window.isNewSince != nil
        // Its rules can wait, and take it elsewhere. Until then nobody else follows it here (`FocusOwner.reported`)
        defer { window.isNewSince = nil }
        if isNew, try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window) { return }
        await runOnWindowDetected(ifConventional: window)
    }

    private func type(of window: Window) async throws -> AxUiElementWindowType? {
        if !isCollecting, let known = collected?[window.windowId] { return known }
        var type: AxUiElementWindowType?
        if case .succ(let answer)? = try await window.getWindowType(.cancellable) { type = answer }
        if isCollecting { collected?[window.windowId] = .some(type) }
        return type
    }

    /// Windows that were on the screen when the user went on, before the engine knew what they are, with the workspace they came up on. They
    /// belong there: a dialog of a slow app must not follow the user.
    private var cameUpOn: [UInt32: (name: String, display: CGPoint)] = [:]

    /// One without windows is gone once the user has left it. It comes to life again on the display where it was.
    private func workspace(_ place: (name: String, display: CGPoint)) -> Workspace {
        if let there = Workspace.existing(place.name) { return there }
        let workspace = Workspace.get(byName: place.name)
        if let display = globalSortedMonitorInfos.first(where: { $0.rect.cgRect.origin == place.display }) { _ = display.bindWorkspace(workspace) }
        return workspace
    }

    /// The user goes to another workspace.
    func leaves(_ workspace: Workspace) {
        guard source != nil, !isStartup else { return }
        let known = Set((Window.all + popups).filter { $0.isNewSince == nil }.map(\.number))
        let unknown = Set(SwitchDriver.shared.windowsOnScreen()).subtracting(known)
        cameUpOn = cameUpOn.filter { unknown.contains($0.key) }
        let place = (workspace.name, workspace.workspaceMonitorInfo.rect.cgRect.origin)
        for id in unknown where cameUpOn[id] == nil { cameUpOn[id] = place }
    }

    /// The user has clicked it since, so it goes where they are.
    func isUsed(_ number: UInt32) { cameUpOn[number] = nil }

    /// What its app calls it counts now. While a window opens or closes that can be anything, so it has to be on screen. A new
    /// one that doesn't show up for a while counts all the same: it is minimized or on another Space, for example. Until then, whoever finds
    /// that it doesn't show yet has it looked at again.
    private func isReady(_ window: Window) -> Bool {
        let glance = SwitchDriver.shared.glance(at: window)
        if glance?.isAboveAll == true {
            window.isNewSince = nil // It is a popup
            return false
        }
        if glance?.isOnScreen == true { return true }
        guard let since = window.isNewSince else { return false }
        if isStartup || window.app.isHidden || now >= since + Self.showTime { return true }
        watchNewWindows()
        return false
    }

    /// Nobody says when a window shows up. So as long as one doesn't, all new ones are looked at every now and then.
    private func watchNewWindows() {
        if watch != nil || source == nil { return }
        watch = Self.start { [self] in
            await EngineTime.current.sleep(now + WindowSight.shortestPause)
            if Task.isCancelled { return }
            watch = nil
            for window in newWindows where isReady(window) { request(.app(window.app.pid), .globalObserver("newWindow")) }
        }
    }
}

extension AppWindows {
    @MainActor fileprivate var changesTree: Bool {
        switch self {
            case .has(let has, let missing, _):
                !missing.isEmpty || !Window.all.filter { $0.isNewSince == nil }.map(\.windowId).toSet().isSuperset(of: has.keys)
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
