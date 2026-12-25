import AppKit
import Common
import Synchronization

// Potential alternative implementation
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0392-custom-actor-executors.md
// (only available since #macos14)
private final class Strays: Sendable { let ids = Mutex<Set<UInt32>>([]) }

final class MacApp: AbstractApp {
    /*conforms*/ let pid: Int32
    /*conforms*/ let rawAppBundleId: String?
    let appId: KnownBundleId?
    let nsApp: NSRunningApplication
    private let axApp: ThreadGuardedValue<AXUIElement>
    private let appAxSubscriptions: ThreadGuardedValue<[AxSubscription]> // keep subscriptions in memory
    private let windows: ThreadGuardedValue<[UInt32: AxWindow]> = .init([:])
    private let renewal: Renewal // WorkspaceMenu
    let writer: AppWriter // WorkspaceMenu: the only one that asks the app to move its windows
    private let strays = Strays() // WorkspaceMenu: see `strayWriter`
    private var thread: Thread?
    private var windowIdMapping = BiDictionary<OpaqueWindowId, UInt32>()
    /// The writer's number of the raise that an activation waits for.
    @MainActor private static var raising: (app: MacApp, number: Int)?

    /*conforms*/ var name: String? { nsApp.localizedName }
    /*conforms*/ var execPath: String? { nsApp.executableURL?.path }
    /*conforms*/ var bundlePath: String? { nsApp.bundleURL?.path }
    /*conforms*/ @MainActor var isHidden: Bool { nsApp.isHidden }
    /*conforms*/ @MainActor var hasQuit: Bool { nsApp.isTerminated }
    /*conforms*/ @MainActor func unhide() { if !isUnitTest { nsApp.unhide() } }
    /*conforms*/ @MainActor var isAccessory: Bool { nsApp.activationPolicy != .regular }

    // todo think if it's possible to integrate this global mutable state to https://github.com/nikitabobko/AeroSpace/issues/1215
    //      and make deinitialization automatic in deinit
    @MainActor static var allAppsMap: [pid_t: MacApp] = [:]
    @MainActor private static var wipPids: [pid_t: AwaitableOneTimeBroadcastLatch] = [:]

    private init(
        _ nsApp: NSRunningApplication,
        _ axApp: AXUIElement,
        _ axSubscriptions: [AxSubscription],
        _ thread: Thread,
    ) {
        self.nsApp = nsApp
        self.axApp = .init(axApp)
        self.pid = nsApp.processIdentifier
        self.rawAppBundleId = nsApp.bundleIdentifier
        self.appId = nsApp.bundleIdentifier.flatMap { KnownBundleId.init(rawValue: $0) }
        assert(!axSubscriptions.isEmpty)
        self.appAxSubscriptions = .init(axSubscriptions)
        self.thread = thread
        renewal = Renewal(nsApp: nsApp, axApp: self.axApp, subscriptions: appAxSubscriptions, windows: windows)
        writer = AppWriter(
            app: AxWriterApp(app: { [axApp = self.axApp] in axApp.threadGuarded }, window: { [windows, strays, axApp = self.axApp] id in
                if let known = windows.threadGuarded[id] { return known.ax }
                guard strays.ids.withLock({ $0.contains(id) }) else { return nil }
                return axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil?.first { $0.windowId == id }?.ax
            }),
            thread: RunLoopWriterThread(thread: thread),
            debt: OwedFlags.shared.debt(of: nsApp.processIdentifier),
            news: { [pid = nsApp.processIdentifier] in SwitchDriver.hear($0, from: pid) },
        )
    }

    /// WorkspaceMenu: the engine lets go and hasn't met this window. The app is asked for it when its turn comes.
    func strayWriter(_ id: UInt32) -> AppWriter {
        _ = strays.ids.withLock { $0.insert(id) }
        return writer
    }

    @MainActor @discardableResult static func getOrRegister(_ nsApp: NSRunningApplication) async throws -> MacApp? {
        // Don't perceive any of the lock screen windows as real windows
        // Otherwise, false positive ax notifications might trigger that lead to gcWindows
        if nsApp.bundleIdentifier == lockScreenAppBundleId { return nil }
        let pid = nsApp.processIdentifier
        // AX requests crash if you send them to yourself
        if pid == myPid { return nil }

        if let existing = allAppsMap[pid] { return existing }
        try checkCancellation(.cancellable)
        if let wip = wipPids[pid] {
            try await wip.await(.cancellable)
            return allAppsMap[pid]
        }
        let wip = AwaitableOneTimeBroadcastLatch()
        wipPids[pid] = wip

        let thread = Thread {
            $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: pid, idForDebug: nsApp.idForDebug)) {
                let axApp = AXUIElementCreateApplication(nsApp.processIdentifier)
                let job = RunLoopJob(.cancellable)
                // WorkspaceMenu: a question comes first, because it notes a refusal. What we can't register for doesn't say why
                let answers = if case .timeout = axApp.getIndividual(Ax.roleAttr) { false } else { true }
                var isTabNoticeMissing = false
                let subscriptions = answers ? (try? subscribe(nsApp, axApp, job, isTabNoticeMissing: &isTabNoticeMissing))?.valueOrNilIfTimeout ?? [] : []
                let isGood = !subscriptions.isEmpty
                let app = isGood ? MacApp(nsApp, axApp, subscriptions, Thread.current) : nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let lapsedThreadGuarded = app?.renewal.lapsed
                if isTabNoticeMissing { lapsedThreadGuarded?.threadGuarded.addTabs() }
                let windowsThreadGuarded = app?.windows
                let axAppThreadGuarded = app?.axApp

                Task.startUnstructured { @MainActor in
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    lapsedThreadGuarded?.destroy()
                    appAxSubscriptionsThreadGuarded?.destroy()
                    windowsThreadGuarded?.destroy()
                    axAppThreadGuarded?.destroy()
                }
            }
        }
        thread.name = "AxAppThread \(nsApp.idForDebug)"
        thread.start()

        try await wip.await(.cancellable)
        return allAppsMap[pid]
    }

    /// WorkspaceMenu: what the engine wants to hear from an app about itself. When another tab comes to the front, apps say only that their
    /// main window has changed (AppKit, Finder and Terminal on macOS 26 and 27).
    static let notices = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification]

    /// `isTabNoticeMissing`: the app was too late to say whether it tells of its tabs. `Renewal` asks it again.
    fileprivate static func subscribe(_ nsApp: NSRunningApplication, _ axApp: AXUIElement, _ job: RunLoopJob, isTabNoticeMissing: inout Bool) throws -> ResOrTimeout<[AxSubscription]> {
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, notices.filter { $0 != kAXMainWindowChangedNotification || experimentalNativeTabs }),
        ]
        let needed = try unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers)
        if experimentalNativeTabs { return needed }
        return try withExtra(needed) {
            let more = try subscribeToTabs(nsApp, axApp, job)
            if case .timeout = more { isTabNoticeMissing = true }
            return more
        }
    }

    /// WorkspaceMenu: asked for on its own, because one refusal or late answer takes back everything that was asked for together. An app
    /// without the extra notice is managed all the same.
    static func withExtra<T>(_ needed: ResOrTimeout<[T]>, _ ask: () throws -> ResOrTimeout<[T]>) rethrows -> ResOrTimeout<[T]> {
        guard case .succ(let all) = needed, !all.isEmpty else { return needed }
        return switch try ask() {
            case .succ(let more): .succ(all + more)
            case .timeout: needed
        }
    }

    /// Empty if the app refuses.
    fileprivate static func subscribeToTabs(_ nsApp: NSRunningApplication, _ axApp: AXUIElement, _ job: RunLoopJob) throws -> ResOrTimeout<[AxSubscription]> {
        try unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, [(refreshObs, [kAXMainWindowChangedNotification])])
    }

    func nativeWindowId(of windowId: OpaqueWindowId) -> UInt32? { experimentalNativeTabs ? windowIdMapping.forward[windowId] : UInt32.init(windowId.rawId) }

    func opaqueWindowId(of nativeWindowId: UInt32) -> OpaqueWindowId? { experimentalNativeTabs ? windowIdMapping.backward[nativeWindowId] : OpaqueWindowId(UInt64(nativeWindowId)) }

    @MainActor private func getOrRegisterOpaqueWindowId(_ nativeWindowId: UInt32) -> OpaqueWindowId {
        if !experimentalNativeTabs { return OpaqueWindowId(UInt64(nativeWindowId)) }
        if let existing = windowIdMapping.backward[nativeWindowId] { return existing }
        let windowId = OpaqueWindowId.nextUniqId()
        windowIdMapping.put(windowId, nativeWindowId)
        return windowId
    }

    func closeAndUnregisterAxWindow(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return }
        writer.withdraw(nativeWindowId)
        // WorkspaceMenu: an app that hangs gets to this when it is back. By then nobody means that press any more
        let until = ContinuousClock.now + CloseCommand.pressLimit
        _ = withWindowAsync(windowId, .cancellable) { [windows] window, job in
            guard ContinuousClock.now < until, let closeButton = window.getIndividual(Ax.closeButtonAttr).valueOrNil else { return }
            if AXUIElementPerformAction(closeButton.cast, kAXPressAction as CFString) == .success {
                windows.threadGuarded.removeValue(forKey: nativeWindowId)
            }
        }
    }

    func getAxSize(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> CGSize? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.sizeAttr).valueOrNil
        }
    }

    // todo merge together with detectNewWindows
    func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let nativeWindowId = try await thread?.runInLoop(cm) { [nsApp, axApp, windows] job in
            try axApp.threadGuarded.getIndividual(Ax.focusedWindowAttr).valueOrNil
                .flatMap { try windows.threadGuarded.getOrRegisterAxWindow(windowId: $0.windowId, $0.ax.cast, nsApp, job).valueOrNilIfTimeout ?? nil }?
                .windowId
        }
        guard let nativeWindowId else { return nil }
        return try await MacWindow.getOrRegister(windowId: getOrRegisterOpaqueWindowId(nativeWindowId), macApp: self)
    }

    /// WorkspaceMenu: takes back an activation that waits for its raise.
    @MainActor static func withdrawFocus() { raising = nil }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId, forceRaise: Bool = false) {
        MacApp.raising = nil
        if serverArgs.isReadOnly { return }
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        // Beware of the macOS bug: https://github.com/nikitabobko/AeroSpace/issues/101
        // WorkspaceMenu: only for an app with one window. Which of several has the focus isn't known for sure, and
        // activating an app that is already in front would leave the keyboard where it is.
        if !forceRaise && (!NSScreen.screensHaveSeparateSpaces || globalUnsortedMonitorInfos.count == 1) &&
            MacWindow.allWindows.count(where: { $0.macApp === self }) == 1
        {
            return nsApp.comeToFront()
        }
        guard let id = nativeWindowId(of: windowId) else { return nsApp.comeToFront() }
        // Raise firstly to make sure that by the time we activate the app, the window would be already on top
        let number = writer.raise(id)
        MacApp.raising = (self, number)
        // WorkspaceMenu: an app that doesn't answer still comes to the front. The window follows
        Task.startUnstructured { @MainActor [pid] in
            try await Task.sleep(for: MacApp.raiseLimit)
            MacApp.raised(number, by: pid)
        }
    }

    /// WorkspaceMenu: the raise has ended, or takes too long.
    @MainActor static func raised(_ number: Int, by pid: pid_t) {
        guard let raising, raising.number == number, raising.app.pid == pid else { return }
        self.raising = nil
        raising.app.nsApp.comeToFront()
    }

    static let raiseLimit: Duration = .milliseconds(100) // WorkspaceMenu

    /// WorkspaceMenu: the window is gone or minimized.
    func hasEnded(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool {
        guard let nativeWindowId = nativeWindowId(of: windowId), let thread else { return true }
        return try await thread.runInLoop(cm) { [windows] _ in
            guard let window = windows.threadGuarded[nativeWindowId]?.ax else { return true }
            if case .fail = window.containingNativeWindowId() { return true }
            return window.getIndividual(Ax.minimizedAttr).valueOrNil == true
        }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil?.count
        }
    }

    /// WorkspaceMenu: the native tabs of a window. Zero without a tab bar. Accessibility leaves out the windows of the tabs behind.
    func getTabsCount(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Int? {
        try await withWindow(windowId, cm) { window, _ in
            (window.getIndividual(Ax.childrenAttr).valueOrNil ?? []).reduce(0) { max($0, $1.getIndividual(Ax.tabsAttr).valueOrNil ?? 0) }
        }
    }

    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await withWindow(windowId, cm) { window, _ in
            AppBundle::getAxRect(window: window)
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            isTooSmall(window) ? .succ(false) : window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .succ(false)
    }

    /// WorkspaceMenu: nil if the app doesn't have it any more.
    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType>? {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            isTooSmall(window) ? .succ(.popup) : window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        }
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } ?? .succ(false)
    }

    func setNativeFullscreen(_ windowId: OpaqueWindowId, _ value: Bool) async throws -> Bool {
        nativeWindowId(of: windowId).map(writer.withdraw)
        // Finish the AX write before a subsequent layout can enqueue a frame change.
        return try await withWindow(windowId, .nonCancellable) { window, _ in
            window.set(Ax.isFullscreenAttr, value)
        } == true
    }

    func setNativeMinimized(_ windowId: OpaqueWindowId, _ value: Bool) {
        nativeWindowId(of: windowId).map(writer.withdraw)
        _ = withWindowAsync(windowId, .nonCancellable) { window, job in window.set(Ax.minimizedAttr, value) }
    }

    func dumpWindowAxInfo(windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> [String: Json] {
        try await withWindow(windowId, cm) { window, job in
            dumpAxRecursive(window, .window)
        } ?? [:]
    }

    func dumpAppAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await thread?.runInLoop(cm) { [axApp] job in
            dumpAxRecursive(axApp.threadGuarded, .app)
        } ?? [:]
    }

    func getAxTitle(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.titleAttr).valueOrNil
        }
    }

    func isMacosNativeFullscreen(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.isFullscreenAttr).valueOrNil
        }
    }

    func isMacosNativeMinimized(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.minimizedAttr).valueOrNil
        }
    }

    /// WorkspaceMenu: nil if the app doesn't say, as while the screen is locked.
    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await withWindow(windowId, cm) { window, job in
            let (isFullscreen, isMinimized) = window.getMultiple(Ax.isFullscreenAttr, Ax.minimizedAttr)
            return MacosWindowNativeState(isFullscreen: isFullscreen, isMinimized: isMinimized)
        }
    }

    /// WorkspaceMenu: asks one app for its windows (`RefreshOwner`).
    @MainActor static func windows(of pid: pid_t) async throws -> AppWindows {
        if pid == myPid { return .has([:]) } // AX requests crash if you send them to yourself
        guard let nsApp = allAppsMap[pid]?.nsApp ?? NSRunningApplication(processIdentifier: pid), !nsApp.isTerminated else {
            await allAppsMap[pid]?.destroy()
            RefusedApps.shared.forget(pid)
            return .quit
        }
        // "About this Mac" window, TouchID, and a lot of other utility windows
        // We don't monitor them actively as we do for regular apps, but if a window of one of those utility
        // apps got focused it will end up in allAppsMap
        if allAppsMap[pid] == nil && nsApp.activationPolicy != .regular { return .has([:]) }
        return try await getOrRegister(nsApp)?.readWindows() ?? .silent
    }

    @MainActor private func readWindows() async throws -> AppWindows {
        guard let thread else { return .quit }
        let inTree = MacWindow.allWindows.filter { $0.macApp === self }.map(\.windowId).toSet()
        let nativeInTree = inTree.compactMap(nativeWindowId).toSet()
        let read = try await thread
            .runInLoop(.cancellable) { [nsApp, windows, axApp, renewal, bgTabsScheduledForPrune, writer] (job) -> ([UInt32: WindowLifeStatus], [UInt32: AxNativeTabGroupFingerprint], unread: Set<UInt32>)? in
                let axWindows: [WindowIdAndAxUiElement]
                switch axApp.threadGuarded.getIndividual(Ax.windowsAttr) {
                    case .succ(let it): axWindows = it
                    case .fail: axWindows = []
                    case .timeout: return nil
                }
                RefusedApps.shared.answered(nsApp.processIdentifier)
                let reading = try WindowReading(
                    known: windows.threadGuarded.filter { !bgTabsScheduledForPrune.contains($0.key) },
                    listed: axWindows.map { ($0.windowId, $0.ax) },
                    inTree: nativeInTree,
                    answers: { try job.checkCancellation(); writer.letPass(); return $0.ax.containingNativeWindowId() },
                    add: { try job.checkCancellation(); writer.letPass(); return try AxWindow.new(windowId: $0, $1, nsApp, job) },
                )
                // As long as the tree has a missing window, it can be asked once more
                windows.threadGuarded = reading.there.merging(reading.missing.filter { nativeInTree.contains($0.key) }) { there, _ in there }
                renewal.goOn()
                let listed = axWindows.map(\.windowId).toSet()
                return (
                    reading.there.keys.associate(with: { it in !experimentalNativeTabs || listed.contains(it) ? .alive : .invisible }),
                    reading.there.mapValues(\.fingerprint),
                    reading.unread,
                )
            }
        guard case (var aliveOrInvisible, let fingerprints, let unread)? = read else { return .silent }
        bgTabsScheduledForPrune = []

        nonidempotentNativeTabSwapHeuristic(&aliveOrInvisible, fingerprints)

        var aliveOrInvisibleMap: [OpaqueWindowId: WindowLifeStatus] = [:]
        for (id, lifeStatus) in aliveOrInvisible {
            aliveOrInvisibleMap[getOrRegisterOpaqueWindowId(id)] = lifeStatus
        }
        windowIdMapping.removeAll { windowId, _ in
            aliveOrInvisibleMap[windowId] == nil && MacWindow.allWindowsMap[windowId] == nil && !isInClosedWindowsCache(windowId)
        }
        let unreadIds = unread.map(getOrRegisterOpaqueWindowId).toSet()
        return .has(aliveOrInvisibleMap, missing: inTree.subtracting(aliveOrInvisibleMap.keys).subtracting(unreadIds), unread: unreadIds)
    }

    /// For `WindowPermission`: whether any app that we know answers now. Those that hang or refuse don't hold up the others.
    @MainActor static func doesAnyAnswer() async -> Bool {
        let settled = Signal()
        var (open, hasAnswer) = (allAppsMap.count, false)
        for app in allAppsMap.values {
            Task.startUnstructured { @MainActor in
                let role = try? await app.thread?.runInLoop(.cancellable) { [axApp = app.axApp] _ in axApp.threadGuarded.getIndividual(Ax.roleAttr).valueOrNil }
                open -= 1
                if role != nil { hasAnswer = true }
                if hasAnswer || open == 0 { settled.fire() }
            }
        }
        if open > 0 { await settled.wait(until: nil) }
        return hasAnswer
    }

    private var bgTabsScheduledForPrune: Set<UInt32> = []
    private var lifeStatusesOfLastRefresh: [UInt32: WindowLifeStatus] = [:]
    private var fingerprintsOfLastRefresh: [UInt32: AxNativeTabGroupFingerprint] = [:]
    @MainActor private func nonidempotentNativeTabSwapHeuristic(
        _ aliveOrInvisible: inout [UInt32: WindowLifeStatus],
        _ fingerprints: [UInt32: AxNativeTabGroupFingerprint],
    ) {
        if !experimentalNativeTabs { return }
        let noLongerAlive = lifeStatusesOfLastRefresh.filter { (id, lifeStatus) in lifeStatus == .alive && aliveOrInvisible[id] != .alive }
        let becameAlive = aliveOrInvisible.filter { (id, lifeStatus) in lifeStatus == .alive && lifeStatusesOfLastRefresh[id] != .alive }
        if let backgroundTabId = noLongerAlive.singleOrNil()?.key,
           let frontmostTabId = becameAlive.singleOrNil()?.key,
           let backgroundTabFingerprint = fingerprintsOfLastRefresh[backgroundTabId],
           backgroundTabFingerprint == fingerprints[frontmostTabId]
        {
            let tabGroupWindowId = getOrRegisterOpaqueWindowId(backgroundTabId)
            windowIdMapping.put(tabGroupWindowId, frontmostTabId)
            aliveOrInvisible[backgroundTabId] = nil
            bgTabsScheduledForPrune.insert(backgroundTabId)
        }

        lifeStatusesOfLastRefresh = aliveOrInvisible
        fingerprintsOfLastRefresh = fingerprints
    }

    private func destroy() async {
        _ = await Task.startUnstructured { @MainActor [pid] in _ = MacApp.allAppsMap.removeValue(forKey: pid) }.result
        writer.close()
        await SwitchDriver.shared.forget(app: pid)
        thread?.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { job in CFRunLoopStop(CFRunLoopGetCurrent()) }
        thread = nil // Disallow all future job submissions
    }

    private func withWindow<T>(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> T?,
    ) async throws -> T? {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return nil }
        return try await thread?.runInLoop(cm) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return nil }
            return try body(window.ax, job)
        }
    }

    private func withWindowAsync(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        orElse: (@Sendable () -> Void)? = nil, // WorkspaceMenu: runs when the window is not known to the AX thread
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> (),
    ) -> RunLoopJob {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return .cancelled }
        return thread?.runInLoopAsync(job: RunLoopJob(cm)) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { orElse?(); return }
            try? body(window.ax, job)
        } ?? .cancelled
    }
}

/// WorkspaceMenu: registers anew with an app for what macOS may have dropped. Each one is a job of its own, behind what the app
/// is asked meanwhile.
private struct Renewal: Sendable {
    let nsApp: NSRunningApplication
    let axApp: ThreadGuardedValue<AXUIElement>
    let subscriptions: ThreadGuardedValue<[AxSubscription]>
    let windows: ThreadGuardedValue<[UInt32: AxWindow]>
    let lapsed: ThreadGuardedValue<LapsedRegistrations> = .init(.init())

    /// On the app's thread, after an answer.
    func goOn() {
        if RefusedApps.shared.takeLapsed(nsApp.processIdentifier) { lapsed.threadGuarded.add(windows: windows.threadGuarded.keys) }
        if lapsed.threadGuarded.isEmpty { return }
        Thread.current.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { job in
            var isTabsToAsk = false
            let isMore = lapsed.threadGuarded.renewNext { item in
                switch item {
                    case .app:
                        var isTabNoticeMissing = false
                        guard case .succ(let new)? = try? MacApp.subscribe(nsApp, axApp.threadGuarded, job, isTabNoticeMissing: &isTabNoticeMissing) else { return .timeout }
                        if !new.isEmpty { subscriptions.threadGuarded = new }
                        if isTabNoticeMissing { isTabsToAsk = true }
                        return .succ(())
                    case .tabs:
                        guard case .succ(let new)? = try? MacApp.subscribeToTabs(nsApp, axApp.threadGuarded, job) else { return .timeout }
                        subscriptions.threadGuarded += new
                        return .succ(())
                    // Nothing to do for one that has closed meanwhile
                    case .window(let id): return windows.threadGuarded[id]?.subscribeAnew(nsApp, job) ?? .succ(())
                }
            }
            if isTabsToAsk { lapsed.threadGuarded.addTabs() }
            if isMore { goOn() }
        }
    }
}

// periphery:ignore - Equatable
private struct AxNativeTabGroupFingerprint: Equatable, Sendable {
    var axSubrole: String
    var hasCloseButton: Bool
    var hasFullscreenButton: Bool
    var hasMinimizeButton: Bool
}

private final class AxWindow {
    let windowId: UInt32
    let ax: AXUIElement
    let fingerprint: AxNativeTabGroupFingerprint
    // periphery:ignore
    private var axSubscriptions: [AxSubscription] // keep subscriptions in memory

    private init(windowId: UInt32, _ ax: AXUIElement, _ fingerprint: AxNativeTabGroupFingerprint, _ axSubscriptions: [AxSubscription]) {
        self.windowId = windowId
        self.ax = ax
        self.fingerprint = fingerprint
        assert(!axSubscriptions.isEmpty)
        self.axSubscriptions = axSubscriptions
    }

    /// Nil if it can't be subscribed to
    static func new(windowId: UInt32, _ ax: AXUIElement, _ nsApp: NSRunningApplication, _ job: RunLoopJob) throws -> ResOrTimeout<AxWindow?> {
        // Delay new window detection if mouse is down
        // It helps with apps that allow dragging their tabs out to create new windows
        // https://github.com/nikitabobko/AeroSpace/issues/1001
        if isLeftMouseButtonDown { return .timeout }

        let (subrole, closeButton, fullscreenButton, minimizeButton) = ax.getMultiple(
            Ax.subroleAttr,
            Ax.closeButtonAttr,
            Ax.fullscreenButtonAttr,
            Ax.minimizeButtonAttr,
        )
        guard case .succ(let subrole) = subrole.asResOrTimeout,
              case .succ(let closeButton) = closeButton.asResOrTimeout,
              case .succ(let fullscreenButton) = fullscreenButton.asResOrTimeout,
              case .succ(let minimizeButton) = minimizeButton.asResOrTimeout
        else { return .timeout }
        let fingerprint = AxNativeTabGroupFingerprint(
            axSubrole: subrole ?? "",
            hasCloseButton: closeButton != nil,
            hasFullscreenButton: fullscreenButton != nil,
            hasMinimizeButton: minimizeButton != nil,
        )
        guard case .succ(let subscriptions) = try subscribe(ax, windowId, nsApp, job) else { return .timeout }
        return .succ(subscriptions.isEmpty ? nil : AxWindow(windowId: windowId, ax, fingerprint, subscriptions))
    }

    private static func subscribe(_ ax: AXUIElement, _ windowId: UInt32, _ nsApp: NSRunningApplication, _ job: RunLoopJob) throws -> ResOrTimeout<[AxSubscription]> {
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        return try unsafe AxSubscription.bulkSubscribe(nsApp, ax, job, handlers, windowId: windowId)
    }

    /// WorkspaceMenu: the old ones stay until the new ones work. A window that can't be subscribed to any more has closed.
    func subscribeAnew(_ nsApp: NSRunningApplication, _ job: RunLoopJob) -> ResOrTimeout<Void> {
        guard case .succ(let new)? = try? Self.subscribe(ax, windowId, nsApp, job) else { return .timeout }
        if !new.isEmpty { axSubscriptions = new }
        return .succ(())
    }
}

extension [UInt32: AxWindow] {
    @discardableResult fileprivate mutating func getOrRegisterAxWindow(
        windowId id: UInt32,
        _ axWindow: AXUIElement,
        _ nsApp: NSRunningApplication,
        _ job: RunLoopJob,
    ) throws -> ResOrTimeout<AxWindow?> {
        if let existing = self[id] { return .succ(existing) }
        let window = try AxWindow.new(windowId: id, axWindow, nsApp, job)
        if case .succ(let window?) = window { self[id] = window }
        return window
    }
}

private func isTooSmall(_ window: AXUIElement) -> Bool { window.getIndividual(Ax.sizeAttr).valueOrNil?.isTooSmallToUse ?? false }

extension CGSize {
    /// WorkspaceMenu: nobody works in such a window. Typeless keeps an invisible one of 1 by 1 points, which would get a tile
    /// and the keyboard.
    var isTooSmallToUse: Bool { min(width, height) < 20 }
}

func getAxRect(window: AXUIElement) -> Rect? {
    let (topLeftCorner, size) = window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr)
    guard let topLeftCorner = topLeftCorner.valueOrNil, let size = size.valueOrNil else { return nil }
    return Rect(topLeftX: topLeftCorner.x, topLeftY: topLeftCorner.y, width: size.width, height: size.height)
}

extension NSRunningApplication {
    /// WorkspaceMenu
    @MainActor func comeToFront() {
        defer { FocusOwner.shared.activated(processIdentifier) }
        if isUnitTest { return }
        if #available(macOS 14, *) {
            activate()
        } else {
            // Deprecated since #macos14
            activate(options: .activateIgnoringOtherApps)
        }
    }
}
