import AppKit
import Common

// Potential alternative implementation
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0392-custom-actor-executors.md
// (only available since #macos14)
final class MacApp: AbstractApp {
    /*conforms*/ let pid: Int32
    /*conforms*/ let rawAppBundleId: String?
    let appId: KnownBundleId?
    let nsApp: NSRunningApplication
    private let axApp: ThreadGuardedValue<AXUIElement>
    private let appAxSubscriptions: ThreadGuardedValue<[AxSubscription]> // keep subscriptions in memory
    private let windows: ThreadGuardedValue<[UInt32: AxWindow]> = .init([:])
    private let frameWriter: ThreadGuardedValue<FrameWriter> = .init(FrameWriter()) // WorkspaceMenu
    private var thread: Thread?
    private var setFrameJobs: [OpaqueWindowId: FrameJob] = [:]
    private var windowIdMapping = BiDictionary<OpaqueWindowId, UInt32>()
    @MainActor private static var focusJob: RunLoopJob? = nil

    /*conforms*/ var name: String? { nsApp.localizedName }
    /*conforms*/ var execPath: String? { nsApp.executableURL?.path }
    /*conforms*/ var bundlePath: String? { nsApp.bundleURL?.path }
    /*conforms*/ @MainActor var isHidden: Bool { nsApp.isHidden }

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
                let handlers: HandlerToNotifKeyMapping = unsafe [
                    (refreshObs, [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] + (experimentalNativeTabs ? [kAXMainWindowChangedNotification] : [])),
                ]
                let job = RunLoopJob(.cancellable)
                let subscriptions = (try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers))?.valueOrNilIfTimeout ?? []
                let isGood = !subscriptions.isEmpty
                let app = isGood ? MacApp(nsApp, axApp, subscriptions, Thread.current) : nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let windowsThreadGuarded = app?.windows
                let axAppThreadGuarded = app?.axApp
                let frameWriterThreadGuarded = app?.frameWriter

                Task.startUnstructured { @MainActor in
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    appAxSubscriptionsThreadGuarded?.destroy()
                    windowsThreadGuarded?.destroy()
                    axAppThreadGuarded?.destroy()
                    frameWriterThreadGuarded?.destroy()
                }
            }
        }
        thread.name = "AxAppThread \(nsApp.idForDebug)"
        thread.start()

        try await wip.await(.cancellable)
        return allAppsMap[pid]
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
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return }
        _ = withWindowAsync(windowId, .cancellable) { [windows] window, job in
            guard let closeButton = window.getIndividual(Ax.closeButtonAttr).valueOrNil else { return }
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

    /// WorkspaceMenu: takes back what an app's thread hasn't got to. Checked again right before the app is activated.
    @MainActor static func withdrawFocus() { focusJob?.cancel() }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId, forceRaise: Bool = false) {
        if serverArgs.isReadOnly { return }
        MacApp.focusJob?.cancel()
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        // Beware of the macOS bug: https://github.com/nikitabobko/AeroSpace/issues/101
        // WorkspaceMenu: only for an app with one window. Which of several has the focus isn't known for sure, and
        // activating an app that is already in front would leave the keyboard where it is.
        if !forceRaise && (!NSScreen.screensHaveSeparateSpaces || globalUnsortedMonitorInfos.count == 1) &&
            MacWindow.allWindows.count(where: { $0.macApp === self }) == 1
        {
            nsApp.comeToFront()
        } else {
            let job = withWindowAsync(windowId, .cancellable) { [nsApp] window, job in
                // Raise firstly to make sure that by the time we activate the app, the window would be already on top
                window.set(Ax.isMainAttr, true)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                try job.checkCancellation() // WorkspaceMenu: a newer request can come while the app raises its window
                nsApp.comeToFront()
            }
            MacApp.focusJob = job
            // WorkspaceMenu: an app that doesn't answer still comes to the front. The window follows
            Task.startUnstructured { @MainActor [nsApp] in
                try await Task.sleep(for: MacApp.raiseLimit)
                if !job.isCancelled, !job.isFinished { nsApp.comeToFront() }
            }
        }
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

    /// WorkspaceMenu: `moved` runs once the app has taken the position, or when it never will.
    func setAxFrame(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?, request: SizeRequest?, moved: (@Sendable () -> Void)? = nil) {
        let target = nativeWindowId(of: windowId).map { FrameJob.Target(nativeWindowId: $0, topLeft: topLeft, size: size) }
        // WorkspaceMenu: let the same move finish instead of starting it over
        if let target, setFrameJobs[windowId]?.isUnderWay(to: target) == true { return }
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        let job = withWindowAsync(windowId, .cancellable, orElse: moved) { [axApp, frameWriter] window, job in
            try frameWriter.threadGuarded.write(to: AxFrameTarget(app: axApp.threadGuarded, window: window), topLeft, size, job, request: request, moved: moved)
        }
        if job.isCancelled { moved?() }
        setFrameJobs[windowId] = FrameJob(job: job, target: target)
    }

    func setAxFrameForTermination(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        let semaphore = DispatchSemaphore(value: 0)
        // WorkspaceMenu: signal when the window is gone too, and never block quitting for longer than a
        // second on one window. Without this, a window missing from the AX thread's map hangs quit forever.
        let job = withWindowAsync(windowId, .nonCancellable, orElse: { semaphore.signal() }) { [axApp, frameWriter] window, job in
            try? frameWriter.threadGuarded.write(to: AxFrameTarget(app: axApp.threadGuarded, window: window), topLeft, size, job)
            semaphore.signal()
        }
        switch job.isCancelled {
            case true: return
            case false: _ = semaphore.wait(timeout: .now() + .seconds(1))
        }
    }

    /// WorkspaceMenu: `setAxFrameForTermination` without the wait, for `workspaceMenuRestoreFramesForQuit`,
    /// which waits for all apps at once. `done` runs once the frame is written, or at once when the window is
    /// gone or the app has no AX thread.
    func setAxFrameForQuit(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?, done: @Sendable @escaping () -> Void) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        let job = withWindowAsync(windowId, .nonCancellable, orElse: done) { [axApp, frameWriter] window, job in
            try? frameWriter.threadGuarded.write(to: AxFrameTarget(app: axApp.threadGuarded, window: window), topLeft, size, job)
            done()
        }
        if job.isCancelled { done() }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil?.count
        }
    }

    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await withWindow(windowId, cm) { window, _ in
            AppBundle::getAxRect(window: window)
        }
    }

    func getAxRectForTermination(_ windowId: OpaqueWindowId) -> Rect? {
        let future = CompletableFuture<Rect?>()
        let job = withWindowAsync(windowId, .nonCancellable, orElse: { future.complete(nil) }) { window, _ in
            future.complete(AppBundle::getAxRect(window: window))
        }
        return switch job.isCancelled {
            case true: nil
            case false: future.blockingGet(timeout: .seconds(1)) ?? nil // WorkspaceMenu: never hang quit
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .succ(false)
    }

    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .succ(.window)
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } ?? .succ(false)
    }

    func setNativeFullscreen(_ windowId: OpaqueWindowId, _ value: Bool) async throws -> Bool {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        // Finish the AX write before a subsequent layout can enqueue a frame change.
        return try await withWindow(windowId, .nonCancellable) { window, _ in
            window.set(Ax.isFullscreenAttr, value)
        } == true
    }

    func setNativeMinimized(_ windowId: OpaqueWindowId, _ value: Bool) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = FrameJob(job: withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.minimizedAttr, value)
        })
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

    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await withWindow(windowId, cm) { window, job in
            let (isFullscreen, isMinimized) = window.getMultiple(Ax.isFullscreenAttr, Ax.minimizedAttr)
            if isFullscreen.valueOrNil == true { return .nativeFullscreen }
            if isMinimized.valueOrNil == true { return .nativeMinimized }
            return .normal
        }
    }

    @MainActor func getWindowLevel(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacOsWindowLevel? {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return nil }
        return try await AppBundle::getWindowLevel(forNativeId: nativeWindowId, cm)
    }

    /// WorkspaceMenu: asks one app for its windows (`RefreshOwner`).
    @MainActor static func windows(of pid: pid_t) async throws -> AppWindows {
        if pid == myPid { return .has([:]) } // AX requests crash if you send them to yourself
        guard let nsApp = allAppsMap[pid]?.nsApp ?? NSRunningApplication(processIdentifier: pid), !nsApp.isTerminated else {
            await allAppsMap[pid]?.destroy()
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
            .runInLoop(.cancellable) { [nsApp, windows, axApp, bgTabsScheduledForPrune] (job) -> ([UInt32: WindowLifeStatus], [UInt32: AxNativeTabGroupFingerprint], unread: Set<UInt32>)? in
                let axWindows: [WindowIdAndAxUiElement]
                switch axApp.threadGuarded.getIndividual(Ax.windowsAttr) {
                    case .succ(let it): axWindows = it
                    case .fail: axWindows = []
                    case .timeout: return nil
                }
                let reading = try WindowReading(
                    known: windows.threadGuarded.filter { !bgTabsScheduledForPrune.contains($0.key) },
                    listed: axWindows.map { ($0.windowId, $0.ax) },
                    inTree: nativeInTree,
                    answers: { try job.checkCancellation(); return $0.ax.containingNativeWindowId() },
                    add: { try job.checkCancellation(); return try AxWindow.new(windowId: $0, $1, nsApp, job) },
                )
                // As long as the tree has a missing window, it can be asked once more
                windows.threadGuarded = reading.there.merging(reading.missing.filter { nativeInTree.contains($0.key) }) { there, _ in there }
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
        for windowId in setFrameJobs.keys {
            if !aliveOrInvisibleMap.keys.contains(windowId) {
                setFrameJobs.removeValue(forKey: windowId)?.cancel()
            }
        }
        windowIdMapping.removeAll { windowId, _ in
            aliveOrInvisibleMap[windowId] == nil && MacWindow.allWindowsMap[windowId] == nil && !isInClosedWindowsCache(windowId)
        }
        let unreadIds = unread.map(getOrRegisterOpaqueWindowId).toSet()
        return .has(aliveOrInvisibleMap, missing: inTree.subtracting(aliveOrInvisibleMap.keys).subtracting(unreadIds), unread: unreadIds)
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
        for (_, job) in setFrameJobs {
            job.cancel()
        }
        setFrameJobs = [:]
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
    private let axSubscriptions: [AxSubscription] // keep subscriptions in memory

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
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        guard case .succ(let subscriptions) = try unsafe AxSubscription.bulkSubscribe(nsApp, ax, job, handlers) else { return .timeout }
        return .succ(subscriptions.isEmpty ? nil : AxWindow(windowId: windowId, ax, fingerprint, subscriptions))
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

func getAxRect(window: AXUIElement) -> Rect? {
    let (topLeftCorner, size) = window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr)
    guard let topLeftCorner = topLeftCorner.valueOrNil, let size = size.valueOrNil else { return nil }
    return Rect(topLeftX: topLeftCorner.x, topLeftY: topLeftCorner.y, width: size.width, height: size.height)
}

extension NSRunningApplication {
    /// WorkspaceMenu
    func comeToFront() {
        if #available(macOS 14, *) {
            activate()
        } else {
            // Deprecated since #macos14
            activate(options: .activateIgnoringOtherApps)
        }
    }
}
