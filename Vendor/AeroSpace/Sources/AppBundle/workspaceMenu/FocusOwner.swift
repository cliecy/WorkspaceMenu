import AppKit
import Carbon
import Common
import os

/// WorkspaceMenu: the only one that asks macOS for the focus and that follows what macOS says about it. `FocusRequests`
/// decides, this carries it out.
@MainActor
final class FocusOwner {
    static let shared = FocusOwner()

    /// How long a command that names its workspace waits to hear what is in front. It doesn't need to know, and most apps say it
    /// within 3 ms. With a slow one every key would come that much later.
    static let namedLimit: Duration = .milliseconds(5)
    /// The same for the next workspace or the last one: that depends on where the user is.
    static let frontLimit: Duration = .milliseconds(20)
    /// The same for any other command, if the window in front is known. An app that hangs must not keep the user in it.
    static let sureLimit: Duration = .milliseconds(100)
    /// How long a command waits for the body of the one before it, which can wait for an app itself.
    static let bodyLimit: Duration = .milliseconds(500)
    /// How long an app has to say whether its window is still there. One that hangs keeps its windows.
    static let endLimit: Duration = .milliseconds(100)
    /// How long an app that macOS lets come to the front takes for that. After it macOS has refused.
    static let activationLimit: Duration = .milliseconds(50)

    private(set) var requests = FocusRequests()
    fileprivate var lastPlace: OrderPlace?
    /// When the last `close` was through.
    fileprivate var closeEndedAt: ContinuousClock.Instant?
    /// The last request that a command has made by picking a window or a workspace.
    fileprivate var requestOfCommand: Int?
    /// The person has picked it. If not, it is what a `close` has left.
    fileprivate var isRequestPicked = false
    /// The window of that one, as long as it is on its way.
    fileprivate var askedByCommand: OpaqueWindowId? { requests.newest?.number == requestOfCommand ? asked : nil }
    /// The window that is on its way, whoever has asked for it.
    fileprivate var asked: OpaqueWindowId? { requests.newest?.target.flatMap { $0 != .desktop && requests.isComing($0) ? $0.window : nil } }
    /// What can have been in front when that command asked, and those right before it that were still on their way.
    fileprivate var leftByCommand: Set<OpaqueWindowId> = []

    /// When the key of that command went down.
    fileprivate var requestedAt: ContinuousClock.Instant?
    /// The app that came to the front last, and when.
    fileprivate var lastCame: (pid: Int32, at: ContinuousClock.Instant)?

    // For tests
    static let realRefresh: @MainActor () -> Void = { RefreshOwner.shared.request(.layout, .globalObserver("focus")) }
    static let realWithdraw: @MainActor () -> Void = { MacApp.withdrawFocus() }
    /// Asks macOS again where the focus is.
    var refresh = realRefresh
    var withdraw = realWithdraw
    static let realActivate: @MainActor (Int32) -> Void = { NSRunningApplication(processIdentifier: $0)?.comeToFront() }
    var activate = realActivate
    /// macOS refuses `activate()` if the user has done nothing in the app that asks: after a command from the command line, a rule
    /// or a callback, for example. It doesn't refuse this. Our own app comes with `comeForward`.
    static let realInsist: @MainActor (Int32) -> Void = { pid in
        if isUnitTest { return }
        DispatchQueue.global(qos: .userInteractive).async {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }
    var insist = realInsist
    /// Brings our own app to the front. True if it was asked for a moment ago and hasn't come.
    static let realComeForward: @MainActor (Bool) -> Void = { OwnFront.come(isRepeated: $0) }
    var comeForward = realComeForward
    static let realAppInFront: @MainActor () -> Int32? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var appInFront = realAppInFront
    /// A window of our own that has the keyboard: the settings, a question, or the panel. The one that holds the empty desktop is none.
    struct OwnWindow { var close: (@MainActor () -> Void)? }
    static let realOwnWindow: @MainActor () -> OwnWindow? = {
        guard let window = (NSApp as NSApplication?)?.keyWindow, window.isVisible, window is NSPanel || window.styleMask.contains(.titled) else { return nil }
        if !window.styleMask.contains(.closable) { return OwnWindow() }
        return OwnWindow { window.performClose(nil) }
    }
    var ownWindow = realOwnWindow
    static let realApp: @MainActor (Int32) -> (any AbstractApp)? = { MacApp.allAppsMap[$0] }
    var app = realApp
    /// Some programs draw frames around the windows of others, for example. An app that has just started is one, also if the engine doesn't know it.
    static let realIsNoApp: @MainActor (Int32) -> Bool = { pid in
        pid != myPid && MacApp.allAppsMap[pid] == nil && NSRunningApplication(processIdentifier: pid).map { $0.activationPolicy == .prohibited } ?? true
    }
    var isNoApp = realIsNoApp
    /// Whether this app has been started in the last ten seconds. A big one bounces that long in the Dock before it comes to the front.
    static let realIsNewApp: @MainActor (Int32) -> Bool = { pid in
        NSRunningApplication(processIdentifier: pid)?.launchDate.map { -$0.timeIntervalSinceNow < 10 } ?? false
    }
    var isNewApp = realIsNewApp
    /// The numbers of all windows, also of those that the engine doesn't know yet because their app is slow. Nil if macOS
    /// doesn't say.
    static let realWindows: @MainActor (@escaping @MainActor (Set<UInt32>?) -> Void) -> Void = { tell in
        DispatchQueue.global(qos: .userInteractive).async { // Reading the list takes a while
            let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
            let numbers = rows.map { Set($0.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }) }
            Task.startUnstructured { @MainActor in tell(numbers) }
        }
    }
    var windows = realWindows
    /// Whether Command is held. Nobody listens to the keys, and nobody asks when the last one went down: macOS renews that only twice a second,
    /// and names a moment up to half a second before the key.
    static let realIsCommandDown: @MainActor () -> Bool = { CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) }
    var isCommandDown = realIsCommandDown
    /// How long ago the shortcut went down that is being heard. It can have waited for the main thread.
    static let realSinceShortcut: @MainActor () -> Duration = {
        guard let event = GetCurrentEvent(), GetEventClass(event) == OSType(kEventClassKeyboard), GetEventKind(event) == UInt32(kEventHotKeyPressed) else { return .zero }
        return .seconds(max(0, GetCurrentEventTime() - GetEventTime(event)))
    }
    var sinceShortcut = realSinceShortcut
    var shortcutAt: ContinuousClock.Instant { now - sinceShortcut() }

    func reset() {
        requests = FocusRequests()
        (lastPlace, closeEndedAt) = (nil, nil)
        requestOfCommand = nil
        followedFrom = nil
        unsure = []
        hidden = nil
        sent = nil
        known = nil
        overlays = nil
        activation += 1
        toClose = nil
        docked = nil
        FocusTurn.bodies = []
        refresh = Self.realRefresh
        withdraw = Self.realWithdraw
        activate = Self.realActivate
        insist = Self.realInsist
        comeForward = Self.realComeForward
        appInFront = Self.realAppInFront
        ownWindow = Self.realOwnWindow
        app = Self.realApp
        windows = Self.realWindows
        isCommandDown = Self.realIsCommandDown
        sinceShortcut = Self.realSinceShortcut
        commandDownAt = nil
        (ownKeyAt, lastCommand) = (nil, nil)
        somethingClosed = nil
        answerTimes = [:]
        (waiting, closes) = (nil, nil)
        desktopWatch += 1
    }

    // MARK: Asking

    /// The next layout pass sends it, once the window has moved.
    func ask(_ window: Window?, raises: Bool = false, waitsForFrame: Bool = true) {
        let actions = requests.asked(target(window), raises: raises, waitsForFrame: waitsForFrame, now: now)
        if !actions.isEmpty, let number = requests.newest?.number {
            known = nil
            windows { [self] in if requests.newest?.number == number { known = $0 } }
        }
        perform(actions)
    }

    /// The windows that were there at the newest request. Nil until that is known.
    private var known: Set<UInt32>?

    /// For a window that no layout pass moves.
    func askAtOnce(_ window: Window, raises: Bool) {
        ask(window, raises: raises, waitsForFrame: false)
        if let newest = requests.newest { perform(requests.send(newest.number, now: now)) }
    }

    /// The user picked it in our panel, outside of any command.
    func choose(_ window: Window) {
        let before = currentFocus
        requests.decided(by: requests.nextNumber())
        _ = window.focusWindow()
        userLeft(before)
        askAtOnce(window, raises: true)
    }

    private func userLeft(_ before: FrozenFocus) {
        if currentFocus.workspaceName != before.workspaceName { SavedPlaces.shared.userWentElsewhere() }
    }

    /// The newest request goes out, if it hasn't yet.
    func sendNow() {
        if let request = requests.newest, request.state == .waiting { send(request.number) }
    }

    func send(_ number: Int) {
        guard let request = requests.newest, request.number == number, request.state == .waiting, !requests.isUnasked else { return }
        // The window may have closed or gone elsewhere since. What has the focus on its workspace now takes its place
        let window = globalFocus.windowOrNil
        if request.target != target(window) { ask(window, raises: request.raises, waitsForFrame: false) }
        if let newest = requests.newest { perform(requests.send(newest.number, now: now)) }
    }

    /// These apps refused us and answer again, or nil if it may be any.
    func tryAgain(_ apps: Set<Int32>?) {
        if let actions = requests.tryAgain(apps, now: now) { perform(actions) } else { refresh() }
    }

    /// At the end of a refresh, which may have changed the tree: a window closed or opened, or a click didn't take. The
    /// newest request is always for the window that the model has.
    func askIfUnasked() {
        leaveHiddenApp()
        settleFocus()
        let focus = currentFocus.live.windowOrNil
        if !isAskedFor(focus) { ask(focus) }
    }

    // MARK: Hearing from macOS

    func nextRead() -> Int { requests.nextNumber() }

    /// The data should flow (from nativeFocused to focused).
    func reported(_ window: Window?, read: Int) async {
        if let window, let overlays, overlays.pid == window.app.pid, overlays.ids.contains(where: { !SwitchDriver.shared.isOnScreen($0) }) {
            self.overlays = nil
            requests.overlayClosed(pid: window.app.pid)
        }
        if window?.isNewSince != nil { return } // Nobody knows yet whether it is a popup. The answer comes with its place
        if let window, isPickedAfterClose(window) { return }
        let left = requests.leftOnScreen(report(window), read: read, now: now)
        if let left {
            var hasGone = isHidden(left.pid)
            let limit = requests.isByShortcut ? Self.sightLimit : .zero
            if !hasGone, left == .anyWindow(ofApp: left.pid) { hasGone = await becomes(within: limit) { self.hasLeftScreen(left.pid) } } else if !hasGone { hasGone = await leavesScreen(left.window, within: limit) }
            if hasGone { requests.leftHasGone(left.pid) }
        }
        if let pid = requests.leftOffScreen(report(window)) {
            if await hides(pid) { requests.leftIsHidden(pid, now: now) } else { requests.leftIsNotHidden(pid) }
        }
        if let last = requests.leaves(report(window), read: read, now: now), await hasEnded(last.window), await !isChosen(report(window), after: last) {
            // On no Space, and nobody has said why: it can also have gone with ⌘H since the question above
            if requests.isByItself(after: last.pid), let window = Window.get(byId: last.window), window.app.isHidden || isInDock(window), await hides(last.pid) { requests.leftHasGone(last.pid) }
            if requests.leftOffScreen(report(window)) == last.pid {
                requests.leftIsHidden(last.pid, now: now)
            } else {
                // One that hides as soon as another one is chosen has not made macOS choose that one
                let isAppGone = hasQuit(last.pid) || app(last.pid)?.isHidden == true && requests.newest?.app != window?.app.pid
                _ = requests.ended(last, isAppGone: isAppGone, inFront: appInFront(), now: now)
            }
        }
        if let pid = requests.waitsForQuit(report(window), read: read, now: now), await quits(pid) { requests.quit(pid: pid) }
        // The user was in this window when the key was pressed, and the answer came too late for the command
        if let window, let workspace = window.nodeWorkspace, workspace != currentFocus.live.workspace, requests.isFromBefore(target(window), read: read) {
            window.markAsMostRecentChild()
        }
        let before = currentFocus, shown = window?.nodeWorkspace?.workspaceMonitorInfo.visibleWorkspace.name
        perform(requests.reported(report(window), read: read, now: now))
        if let left = left?.pid ?? window.flatMap({ requests.doubtedLeft(before: $0.app.pid, now: now) }), let shown, currentFocus.workspaceName != before.workspaceName, let number = requests.newest?.number {
            unsure.removeAll { $0.pid == left || now > $0.time + FocusRequests.regret }
            unsure.append(Unsure(pid: left, from: before, followed: currentFocus.workspaceName, shown: shown, number: number, time: now))
        }
    }

    /// A window that was followed to another workspace, though ⌘H can have brought it instead of the app before it.
    private struct Unsure {
        /// The app that was in front until then.
        let pid: Int32
        let from: FrozenFocus
        let followed: String
        /// The workspace that was in view there before.
        let shown: String
        /// The request that stands for it.
        let number: Int
        let time: ContinuousClock.Instant
    }
    /// The last ones. The user can be two apps on before macOS says that the first was hidden.
    private var unsure: [Unsure] = []
    private static let sightLimit: Duration = .milliseconds(50)

    private func leavesScreen(_ id: OpaqueWindowId, within limit: Duration) async -> Bool {
        guard let window = Window.get(byId: id), !window.inNativeSpace else { return false }
        return await becomes(within: limit) { SwitchDriver.shared.isOffScreen(window.number) }
    }

    /// The window of a hidden app that would have the focus if nobody had hidden it.
    var lostToHiding: Window? {
        if requests.isGoingOn { return nil }
        let window = globalFocus.windowOrNil, isHidden = window?.app.isHidden == true
        return isHidden ? window : requests.isPickedForUser ? prevFocus?.windowOrNil?.takeIf { $0.app.isHidden } : nil
    }

    /// macOS says only now that this app is hidden, and what came after it has been followed. Nobody has chosen that, so all displays
    /// show again what they did.
    func hid(_ pid: Int32) {
        if app(pid)?.isAccessory != true { hidden = (pid, now) }
        if requests.hid(pid, now: now), !leaveHiddenApp() { ask(currentFocus.live.windowOrNil) }
        guard let index = unsure.firstIndex(where: { $0.pid == pid }) else { return }
        let unsure = unsure.remove(at: index)
        guard now < unsure.time + FocusRequests.regret else { return }
        let followed = Workspace.get(byName: unsure.followed), monitor = followed.workspaceMonitorInfo
        let hasGoneOn = requests.newest?.number != unsure.number || requests.isUnasked
        if !hasGoneOn { _ = setFocus(to: unsure.from.live) }
        let shown = Workspace.get(byName: unsure.shown)
        if followed.isVisible, !shown.isVisible, currentFocus.live.workspace != followed { _ = monitor.setVisibleWorkspace(shown) }
        if !hasGoneOn { requests.leftWasHidden(pid, now: now) }
    }

    /// The app that was hidden last. `automatically-unhide-macos-hidden-apps` can have it back before anybody asks. It counts until
    /// the app is in front again or the user does something.
    private var hidden: (pid: Int32, at: ContinuousClock.Instant)?
    private func isHidden(_ pid: Int32) -> Bool {
        app(pid)?.isHidden == true || hidden.map { $0.pid == pid && now < $0.at + FocusRequests.regret } ?? false
    }

    private func report(_ window: Window?) -> FocusRequests.Report {
        guard let window else {
            if workspaceMenuDesktopHasKeyboard?() != true { return .nothing }
            return .window(.desktop, isElsewhere: currentFocus.live.windowOrNil != nil)
        }
        if window.parent is MacosPopupWindowsContainer { return .popup(pid: window.app.pid) }
        // A minimized window or one of a hidden app has no workspace to go to
        guard let workspace = window.toLiveFocusOrNil()?.workspace else { return .nothing }
        return .window(target(window), isElsewhere: workspace != currentFocus.live.workspace, isNew: known?.contains(window.number) == false,
                       hasSpace: window.inNativeSpace)
    }

    /// Another app has been in front between the two, and it still shows a window. So macOS had no reason to go on to the next app: that
    /// is a choice of the user, whatever has become of the window before.
    private func isChosen(_ report: FocusRequests.Report, after last: FocusRequests.Target) async -> Bool {
        guard let pid = requests.appBetween(last, report) else { return false }
        return await !becomes(within: Self.sightLimit) { !Window.all.contains { $0.app.pid == pid && SwitchDriver.shared.isOnScreen($0.number) } }
    }

    private func hasEnded(_ id: OpaqueWindowId) async -> Bool {
        // The window server knows at once. The app can be busy with other questions, and then its answer comes too late
        guard let window = Window.get(byId: id), !SwitchDriver.shared.isGone(window.number), !isInDock(window) else { return true }
        let answered = Signal()
        var hasEnded = false
        let question = Task.startUnstructured { @MainActor in
            hasEnded = await window.hasEnded()
            answered.fire()
        }
        await answered.wait(until: now + Self.endLimit)
        question.cancel()
        return hasEnded || SwitchDriver.shared.isGone(window.number) || isInDock(window)
    }

    /// The window that had the keyboard last no longer exists. The window server knows that at once.
    private var isKeyboardGone: Bool {
        guard let last = requests.lastKeyboard, last != .desktop else { return false }
        return Window.get(byId: last.window).map { SwitchDriver.shared.isGone($0.number) } ?? true
    }

    /// It has left the screen. The window server can still have it: a closed window stays in the list as long as its app keeps it.
    private var isKeyboardOffScreen: Bool {
        guard let last = requests.lastKeyboard, last != .desktop, let window = Window.get(byId: last.window), !window.inNativeSpace else { return false }
        return SwitchDriver.shared.isOffScreen(window.number)
    }

    /// The user does something. If the window with the keyboard has gone by now, this has nothing to do with it.
    private func acts() {
        if isKeyboardGone || isKeyboardOffScreen && somethingClosed?.pid == requests.lastKeyboard?.pid || requests.lastKeyboard.flatMap({ Window.get(byId: $0.window) }).map(isInDock) == true { requests.actsAfterEnd() }
    }

    /// Its app can be slow to say that a window is in the Dock. Then the window is on no Space, unlike one on another desktop.
    private func isInDock(_ window: Window) -> Bool {
        if window.app.isHidden || !SwitchDriver.shared.isOffScreen(window.number) || NativeTabs.shared.isBackgroundTab(window.windowId) { return false }
        if SavedPlaces.shared.shownWindows.map({ $0.contains(UInt64(window.number)) }) ?? true { return false }
        docked = window.windowId
        return true
    }
    /// The last one of which `isInDock` was true.
    private var docked: OpaqueWindowId?

    private func hasQuit(_ pid: Int32) -> Bool { app(pid)?.hasQuit ?? true }

    /// Its windows close a moment before it is gone.
    private func quits(_ pid: Int32) async -> Bool { await becomes(within: Self.endLimit) { self.hasQuit(pid) } }

    /// The same with ⌘H. An app that is hidden and says so later than this is taken for one that is not.
    private func hides(_ pid: Int32) async -> Bool { await becomes(within: Self.hideLimit) { self.isHidden(pid) } }
    static let hideLimit: Duration = .milliseconds(300)

    /// In a task of its own: a command cancels the refresh that asks this, and then no sleep in it waits any more. A fixed number
    /// of rounds ends whatever the clock does.
    private func becomes(within limit: Duration, _ isTrue: @escaping @MainActor () -> Bool) async -> Bool {
        if isTrue() || limit == .zero { return isTrue() }
        let known = Signal(), pause: Duration = .milliseconds(10)
        Task.startUnstructured { @MainActor in
            for _ in 0 ..< Int(limit / pause) where !isTrue() { await EngineTime.current.sleep(self.now + pause) }
            known.fire()
        }
        await known.wait(until: nil)
        return isTrue()
    }

    /// None of its windows is on the screen, as far as they are known. For an app that hasn't said yet which of them had the keyboard.
    private func hasLeftScreen(_ pid: Int32) -> Bool {
        let windows = Window.all.filter { $0.app.pid == pid && $0.lifeStatus != .dead && !($0.parent is MacosMinimizedWindowsContainer) }
        return !windows.isEmpty && windows.allSatisfy { !$0.inNativeSpace && SwitchDriver.shared.isOffScreen($0.number) }
    }

    func cameToFront(pid: Int32) {
        if commandDownAt != nil, !isCommandDown() { // Heard before the key
            letsGoOfCommand()
            commandDownAt = nil
        }
        // Known by now, and the next app would cover it
        if let left = requests.leftOfFront, left != pid, isHidden(left) { requests.leftIsHidden(left, now: now) }
        // The person has come back to it since the command. Then it isn't what that command has left
        if pid != requests.appInFront {
            leftByCommand = leftByCommand.filter { Window.get(byId: $0)?.app.pid != pid }
            if pid != FocusRequests.Target.desktop.pid { lastCame = (pid, now) }
        }
        if pid != FocusRequests.Target.desktop.pid, pid != requests.appInFront, comesWithCommand {
            acts()
            requests.pressed(isCommand: true)
        }
        let isLeftHidden = requests.appInFront.map { $0 != pid && isHidden($0) } ?? false
        if hidden?.pid == pid { hidden = nil }
        let isLeftAccessory = requests.appInFront.map { app($0)?.isAccessory == true } ?? false
        let left = requests.windowInFront.flatMap { $0.pid == pid || $0 == .desktop ? nil : Window.get(byId: $0.window) }
        let isLeftOffScreen = left.map { !$0.inNativeSpace && SwitchDriver.shared.isOffScreen($0.number) } ?? (requests.windowInFront == nil && requests.appInFront.map { $0 != pid && hasLeftScreen($0) } == true)
        // Otherwise nobody would take it for a choice of the user. After `close` no key that went down later has closed it
        let isLeftGone = requests.isChoiceOpen && isKeyboardGone && requests.lastKeyboard.map { hasQuit($0.pid) } == true && toClose.map { $0 != requests.lastKeyboard?.window } ?? true
        perform(requests.cameToFront(pid: pid, isLeftHidden: isLeftHidden, isLeftAccessory: isLeftAccessory, isLeftOffScreen: isLeftOffScreen, isLeftGone: isLeftGone, isByShortcut: isShortcutHeld, now: now))
        if let left = requests.undecided {
            Task.startUnstructured { @MainActor in
                if await !self.leavesScreen(left.window, within: Self.sightLimit) { self.perform(self.requests.leftStays(left, now: self.now)) }
            }
        }
        if pid == FocusRequests.Target.desktop.pid { watchPointerOnDesktop() }
        overlays = pid == FocusRequests.Target.desktop.pid ? nil : (pid, SwitchDriver.shared.overlays(of: pid))
        Task.startUnstructured { @MainActor in // It can show a moment after its app has come
            await EngineTime.current.sleep(self.now + Self.overlayLimit)
            if self.overlays?.pid == pid { self.overlays?.ids.formUnion(SwitchDriver.shared.overlays(of: pid)) }
        }
    }

    /// The app that came to the front last, with its windows above everything. When one of them is gone by the time the app says
    /// which window it has, macOS has picked that one: a launcher that closed before its slow app answered.
    private var overlays: (pid: Int32, ids: Set<UInt32>)?
    private static let overlayLimit: Duration = .milliseconds(50)

    /// The user has hidden the app of the focused window. Asking for it would show it again. The next window here has the
    /// focus now. A command that names a hidden window still gets it: that request is on its way.
    @discardableResult
    func leaveHiddenApp() -> Bool {
        let focus = currentFocus.live
        guard let window = focus.windowOrNil, window.isOfHiddenApp else { return false }
        if requests.isComing(target(window)) { return false }
        _ = setFocus(to: focus.workspace.toLiveFocus())
        closed(window, on: focus.workspace)
        return true
    }

    /// A command closes it. Its app can ask whether to save first, and that question needs the keys.
    func closing(_ window: Window) {
        toClose = window.windowId
        // We let go of the window with that, so its app tells nobody that it has closed
        somethingClosed = (window.app.pid, FocusTurn.current?.time ?? now)
    }
    private var toClose: OpaqueWindowId?
    /// Its app has kept it. What closes it later is something else.
    func staysOpen(_ window: Window) { if toClose == window.windowId { toClose = nil } }
    /// The keys are still with a window that a command has closed.
    var closingInFront: OpaqueWindowId? { waitsForClose ? closes?.window : nil }
    /// An app that hangs doesn't keep them. A slow one can need several answers to say that the window stays.
    private static let closeLimit: Duration = .seconds(1)
    private var closes: (window: OpaqueWindowId, until: ContinuousClock.Instant)?
    /// A slow app has to be asked about ten times or more until it has said whether it still has the window. An app that hangs has answered as
    /// quickly as always until then.
    private func closeLimit(_ pid: pid_t) -> Duration { min(.seconds(3), max(Self.closeLimit, (answerTimes[pid] ?? .zero) * 20)) }
    /// How long an app took to say which of its windows has the keyboard.
    private var answerTimes: [pid_t: Duration] = [:]
    fileprivate func answered(_ pid: pid_t, after time: Duration) { answerTimes[pid] = time }
    func isStillThere(_ window: Window) { if closes?.window == window.windowId { closes?.until = now + closeLimit(window.app.pid) } }

    /// A command closes the window with the keys, and it keeps its place because another tab may show. Until then its app names a window of
    /// its own choice, and nobody has chosen that one. When the place is given up, the keys go to the window used before.
    private func isPickedAfterClose(_ window: Window) -> Bool {
        guard let toClose, toClose != window.windowId, let closing = Window.get(byId: toClose), closing.app.pid == window.app.pid,
              RefreshOwner.shared.keepsPlace(toClose), currentFocus.live.windowOrNil == closing, requests.isInFront(toClose) else { return false }
        return !requests.isChoiceOpen && requests.newest?.target != target(window) && window.nodeWorkspace != nil && !NativeTabs.shared.isBackgroundTab(window.windowId)
    }

    /// The request that stands for this wait.
    private var waiting: Int?
    fileprivate var waitsForClose: Bool { waiting != nil && waiting == requests.newest?.number }

    /// The window counts as closed already, but its app is still at it. The model has gone on. macOS is asked only when the
    /// window has left the screen, unless something else decides before that.
    private func waitsForClose(_ window: Window, on workspace: Workspace) {
        requests.leaveToMacOS(isClosing: true)
        waiting = requests.newest?.number
        closes = (window.windowId, now + closeLimit(window.app.pid))
        let number = waiting, since = now, pid = window.app.pid, others = NativeTabs.shared.onScreen(pid)
        /// Its app shows another window since then, perhaps with "Save?". A slow app needs many answers until the engine knows that one.
        func hasAnother() -> Bool { now < since + .seconds(6) && appInFront() == pid && !NativeTabs.shared.onScreen(pid).isSubset(of: others) }
        func leaveItToTheApp() {
            waiting = nil
            requests.leaveToMacOS()
            RefreshOwner.shared.request(.app(pid), .globalObserver("closeRefused"))
        }
        Task.startUnstructured { @MainActor in
            // The answer to this command itself can still be on its way
            while let closes = self.closes, window.lifeStatus == .dead, SwitchDriver.shared.isOnScreen(window.number),
                  self.now < max(closes.until, since + self.closeLimit(pid)) || hasAnother()
            {
                await EngineTime.current.sleep(self.now + .milliseconds(10))
                if self.requests.newest?.number != number || self.requests.isUnasked { return }
                // macOS has gone on to another app already, although the window still fades. With Command held the person can have done that
                if let front = self.requests.windowInFront, self.appInFront() == front.pid {
                    if front.pid != pid, !self.isCommandDown() { break }
                    // The question is a window of its own, and has the keys
                    if front.pid == pid, front.window != window.windowId, !others.contains(front.window), Window.get(byId: front.window)?.nodeWorkspace != nil { return leaveItToTheApp() }
                }
            }
            self.waiting = nil
            if window.lifeStatus == .dead {
                self.closed(window, on: workspace)
                // Its app has handed over to another one meanwhile
                if self.requests.newest?.number == number { self.ask(currentFocus.live.windowOrNil) }
                return self.sendNow() // Perhaps no layout pass follows
            }
            // It asks, and is back in its place
            guard currentFocus.live.workspace == window.nodeWorkspace, window.focusWindow() else { return }
            if hasAnother() { leaveItToTheApp() } else { self.ask(window) }
        }
    }

    /// The window is no longer in the tree, and the focus is where it belongs without it.
    func closed(_ window: Window, on workspace: Workspace) {
        let isAsked = toClose == window.windowId
        toClose = nil
        if isAsked, requests.isInFront(window.windowId), workspace == currentFocus.live.workspace, SwitchDriver.shared.isOnScreen(window.number) {
            return waitsForClose(window, on: workspace)
        }
        let hadKeyboard = requests.isInFront(window.windowId)
        // Its app can have said already that it has no window now
        let isAppInFront = appInFront() == window.app.pid && requests.windowInFront == target(window)
        let focus = currentFocus.live
        let isAppGone = hasQuit(window.app.pid) || window.app.isHidden
        guard requests.ended(target(window), isAppGone: isAppGone, inFront: appInFront(), now: now), workspace == focus.workspace else { return }
        // Guard against "Apple Reminders popup" bug: https://github.com/nikitabobko/AeroSpace/issues/201
        let keepsKeys = focus.windowOrNil == nil && isAppInFront && !isAppGone && !hasWindow(window.app.pid, besides: window)
        // After `close` it is the window used before, also if this one could have been a tab and so kept its place until it was gone
        if keepsKeys || hadKeyboard && !isAsked && focus.windowOrNil?.app.pid == window.app.pid {
            // Without a window of its own to type into, the app keeps the keys. ⌘N and ⌘T open the next one
            requests.leaveToMacOS(isOnEmptyWorkspace: keepsKeys)
        } else {
            // Force focus to fix macOS annoyance with focused apps without windows.
            //   https://github.com/nikitabobko/AeroSpace/issues/65
            ask(focus.windowOrNil)
        }
    }

    /// One that could get the keys, also out of sight on another workspace.
    private func hasWindow(_ pid: Int32, besides window: Window) -> Bool {
        Window.all.contains { $0 !== window && $0.app.pid == pid && $0.lifeStatus != .dead && !($0.parent is MacosMinimizedWindowsContainer) }
    }

    /// Where the focus was before a window was followed.
    private var followedFrom: FrozenFocus?

    /// Another tab shows in its place. True if the focus has gone back from it.
    func replaced(_ old: OpaqueWindowId, by new: Window) -> Bool {
        let isElsewhere = followedFrom.map { $0.workspaceName != new.nodeWorkspace?.name } ?? false
        guard requests.replaced(old, by: target(new), isElsewhere: isElsewhere), let followedFrom else { return false }
        return setFocus(to: followedFrom.live)
    }

    // MARK: The user

    /// Nil is anything that isn't a window of ours, such as the Dock or a menu. A popup is no window to follow either: it is on no
    /// workspace, and only its app comes to the front.
    /// `number`: also of a window that the engine doesn't know yet.
    func clicked(_ window: Window?, isMenu: Bool = false, number: UInt32? = nil) {
        if let number { RefreshOwner.shared.isUsed(number) }
        let window = window?.visualWorkspace == nil ? nil : window
        if let window, window.nodeWorkspace?.isVisible != true, requests.isMisplaced(target(window), now: now) { return }
        acts()
        hidden = nil
        desktopWatch += 1
        perform(requests.clicked(window.map(target), isMenu: isMenu, now: now))
    }

    func pressed(isCommand: Bool) {
        desktopWatch += 1
        requests.pressed(isCommand: isCommand)
    }

    /// Since when Command is held, as far as anybody has heard.
    private var commandDownAt: ContinuousClock.Instant?
    /// `ago`: the event can have waited for this thread.
    func commandChanged(isDown: Bool, ago: Duration = .zero) {
        if !isDown { letsGoOfCommand() }
        commandDownAt = isDown ? now - ago : nil
        if isDown { (hidden, frontAtCommand) = (nil, requests.appInFront.flatMap { $0 == FocusRequests.Target.desktop.pid ? nil : $0 }) }
        // Heard late, this can be the Command of the ⌘W that closed the window
        if isDown, ago < .milliseconds(20) { acts() }
        requests.commandChanged(at: now - ago)
    }

    private func letsGoOfCommand() {
        if let commandDownAt { lastCommand = (commandDownAt, now, frontAtCommand.map { hasQuit($0) || isHidden($0) } ?? false) }
    }
    /// The app in front as Command went down.
    private var frontAtCommand: Int32?
    /// The last time that Command was held, and whether that app had ended by the time it went up.
    private var lastCommand: (down: ContinuousClock.Instant, up: ContinuousClock.Instant, isAppGone: Bool)?

    /// The app in front ends with ⌘Q, or with its last window, or hides, and this one comes after Command has gone up. If the first one had gone before that,
    /// this is ⌘Tab, also if the chosen app is late: what macOS brings itself comes 0 to 16 ms after the end and doesn't wait for Command. If it ends only now, it can be either. For W and then
    /// Tab people hold Command longer than for a single W.
    private var comesWithCommand: Bool {
        guard let (down, up, isAppGone) = lastCommand, commandDownAt == nil, ownKeyAt.map({ $0 < down }) ?? true else { return false }
        if isAppGone { return now < up + .milliseconds(900) }
        return up >= down + .milliseconds(250) && now < up + .milliseconds(100) && (isKeyboardGone || isKeyboardOffScreen)
    }

    /// At once, also in a slow app: a window, or something in one.
    func somethingClosed(in pid: Int32) { somethingClosed = (pid, now) }
    private var somethingClosed: (pid: Int32, at: ContinuousClock.Instant)?

    /// See `FocusRequests.cameToFront`.
    private var isShortcutHeld: Bool {
        guard let commandDownAt, isCommandDown() else { return false }
        return ownKeyAt.map { $0 < commandDownAt } ?? true
    }
    /// When a shortcut of ours was heard last. One with Command hides nothing.
    private var ownKeyAt: ContinuousClock.Instant?

    /// Nothing was followed while the engine was paused. The user is where macOS says.
    func resumed() { requests.resumed() }

    func usedShortcut() {
        hidden = nil
        ownKeyAt = now
        desktopWatch += 1
        requests.usedShortcut()
    }

    // MARK: Doing

    private var now: ContinuousClock.Instant { EngineTime.current.now() }
    private func target(_ window: Window?) -> FocusRequests.Target { window.map { .init(window: $0.windowId, pid: $0.app.pid) } ?? .desktop }
    /// Nil is an empty workspace.
    fileprivate func isAskedFor(_ focus: Window?) -> Bool { requests.isAskedFor(target(focus).window) }
    fileprivate func isSure(of focus: Window?) -> Bool { requests.isSure(of: target(focus).window, isCommandDown: isCommandDown(), now: now) }
    func isToRaise(_ window: Window) -> Bool { requests.isToRaise(target(window)) }
    fileprivate func isInFront(_ focus: Window?) -> Bool { requests.isInFront(target(focus).window) }

    private func holdDesktop(isRepeated: Bool) {
        guard !serverArgs.isReadOnly, workspaceMenuHoldDesktop?(globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId) == true else { return }
        comeForward(isRepeated)
    }

    /// macOS can still put a window of a hidden workspace in front when the empty desktop has the keys already or is no longer asked for,
    /// and doesn't always say so: the other one of an app, for example, when the last one here has gone to the Dock.
    private func watchDesktop() {
        desktopWatch += 1
        let number = desktopWatch, end = now + FocusRequests.lateness
        Task.startUnstructured { @MainActor in
            var (next, waits) = (self.now, FocusRequests.desktopPatience[...])
            while self.now < end {
                await EngineTime.current.sleep(self.now + .milliseconds(50))
                guard self.desktopWatch == number, self.requests.restsOnDesktop else { return }
                guard self.requests.newest?.state != .sent, self.now >= next, let front = self.appInFront(), front != FocusRequests.Target.desktop.pid else { continue }
                if front != self.requests.appInFront {
                    self.refresh() // Nobody has said that it came. It has to say which window it has
                } else if let last = self.requests.windowInFront, Window.get(byId: last.window)?.nodeWorkspace?.isVisible == false {
                    self.holdDesktop(isRepeated: waits.count < FocusRequests.desktopPatience.count)
                } else {
                    continue
                }
                guard let wait = waits.popFirst() else { return }
                next = self.now + wait
            }
        }
    }
    /// Goes up when the desktop is sent for, and when the user does something.
    private var desktopWatch = 0

    /// Counts what was asked to come to the front, and what was taken back.
    private var activation = 0

    /// `NSRunningApplication.comeToFront` has asked for it, after the raise if there is one. Until the app is there, the keys go to
    /// a window that can be hidden, so nobody waits for the second try of the request.
    func activated(_ pid: Int32) {
        SwitchMotion.focusWent()
        if pid == FocusRequests.Target.desktop.pid { return } // See `OwnFront`
        activation += 1
        let number = activation
        Task.startUnstructured { @MainActor in
            await EngineTime.current.sleep(self.now + Self.activationLimit)
            guard self.activation == number, !serverArgs.isReadOnly, self.appInFront() != pid else { return }
            self.requests.insisted(pid: pid, now: self.now)
            self.insist(pid)
        }
    }

    /// Nobody presses that many keys. If it happens, one request leads to the next, and the chain has to end.
    static let mostInASecond = 200
    private(set) var sent: (since: ContinuousClock.Instant, count: Int)?

    /// The app may be asked once more.
    private func mayAsk() -> Bool {
        if let since = sent?.since, now < since + .seconds(1) { sent!.count += 1 } else { sent = (now, 1) }
        if sent!.count == Self.mostInASecond + 1 {
            Logger(subsystem: aeroSpaceAppId, category: "focus").fault("More than \(Self.mostInASecond) requests for the focus in a second. The rest of them is dropped")
        }
        return sent!.count <= Self.mostInASecond
    }

    private func perform(_ actions: [FocusRequests.Action]) {
        for action in actions {
            switch action {
                case .activate, .send: if !mayAsk() { continue }
                default: break
            }
            switch action {
                case .withdraw:
                    activation += 1
                    withdraw()
                case .activate(let pid): activate(pid)
                case .send where !WindowPermission.shared.mayAsk: break // The app would be asked to raise the window
                case .send(FocusRequests.Target.desktop.window, _):
                    holdDesktop(isRepeated: requests.newest?.desktopTries ?? 0 > 0)
                    watchDesktop()
                case .send(let id, let raise):
                    // Raising it could bring it back from the Dock. Its app says soon that it is there, and then the next one is asked for
                    guard let window = Window.get(byId: id), docked != id || !isInDock(window) else { continue }
                    // The window server no longer has it, and its slow app hasn't said so. To ask for it would only bring the app, and until the
                    // next window is asked for no hidden one of another app may have the keys
                    if SwitchDriver.shared.isGone(window.number) {
                        if appInFront() != window.app.pid { holdDesktop(isRepeated: false) }
                        continue
                    }
                    window.nativeFocus(raise: raise)
                case .check(let number, let time):
                    Task.startUnstructured { @MainActor in
                        await EngineTime.current.sleep(time)
                        if let actions = self.requests.due(number, now: self.now, isNew: self.isNewApp) { self.perform(actions) } else { self.refresh() }
                    }
                case .follow(let id):
                    let before = currentFocus
                    followedFrom = before
                    _ = Window.get(byId: id)?.focusWindow()
                    if currentFocus.workspaceName != before.workspaceName { pointerIsOverSomethingNew() }
                    if requests.isUsersChoice { userLeft(before) }
            }
        }
    }

    fileprivate func decided(by turn: FocusTurn) {
        docked = nil // Whoever names a window wants it. And one behind a tab that nobody has heard of yet only looks as if it was in the Dock
        requests.decided(by: turn.number)
    }
}

/// WorkspaceMenu: the place of an order among the others, taken in the moment a key, a mouse button, a gesture or a command is heard.
/// What runs only a few milliseconds later, because the main thread was busy, keeps it.
@MainActor
final class OrderPlace {
    /// For the session that the order is about to begin.
    @TaskLocal static var heard: OrderPlace?

    let number: Int
    let time = EngineTime.current.now()
    /// The one before it wasn't done yet.
    let isInARow: Bool
    fileprivate var previous: OrderPlace?
    /// Where this one has left the focus.
    fileprivate(set) var focus: FrozenFocus
    /// Its session has begun, or there is none. Only then is it known how long it may wait.
    fileprivate let taken = Signal()
    /// Its body has begun.
    fileprivate let begun = Signal()
    fileprivate let done = Signal()
    /// It ended before its body ran.
    private(set) var isOver = false
    /// It goes to a workspace by its name, and so it never waits long.
    fileprivate var isWorkspaceNamed = false
    /// Ends the wait for the app in front. Nil if this one must not go on without its answer.
    fileprivate var goOn: (@MainActor () -> Void)?
    /// For the ones after it, once `taken` has fired: it closes a window, or it says where the focus goes, or it came right after one that does.
    fileprivate var isClosing = false, isPicking = false, isAfterPick = false
    /// What `close` was pressed for.
    fileprivate var press: Press?

    /// What was in front in the moment of the press.
    @MainActor
    struct Press {
        /// The windows of apps, front to back. The window server knows at once which one is in front, also if the engine is still behind. Nil: the
        /// list couldn't be read.
        let order: [SeenWindow]? = FocusTurn.orderInView()
        /// One that stays on top of the others is somewhere, also on a workspace that isn't in view.
        let appsWithWindowOnTop: Set<Int32> = Set(SwitchDriver.shared.order()?.filter { $0.layer > 0 }.map(\.pid) ?? [])
        let appInFront: Int32? = FocusOwner.shared.appInFront()
        /// A window of our own with the keyboard.
        let ownWindow: FocusOwner.OwnWindow? = FocusOwner.shared.ownWindow()
        /// The keys were still with this one, which a command before had closed.
        let closingInFront: OpaqueWindowId? = FocusOwner.shared.closingInFront
        /// We had asked for this one, and it wasn't there yet.
        let asked: OpaqueWindowId? = FocusOwner.shared.asked
        /// The window that a command before has asked for, if its app wasn't in front with it yet. Nil also if something else has come to the
        /// front since then: a new window, or the next one of the app that they left.
        let ledTo: OpaqueWindowId?
        /// The person has picked that one, and not a `close` by closing the one before it.
        let isPicked: Bool
        let workspace: String = currentFocus.workspaceName
        /// The first of the windows was in a corner: its workspace is hidden, and its app is in front all the same.
        let isFirstAway: Bool

        init() {
            let first = FocusTurn.first(of: order, appInFront).map { OpaqueWindowId(UInt64($0.id)) }
            isFirstAway = first.flatMap { Window.get(byId: $0) }?.nodeWorkspace?.isVisible == false
            // A slow app has held that command up, and the person has gone to another app since they pressed its key. `close` is for what they see. An app
            // that they had chosen right before the key can come a little after it
            let owner = FocusOwner.shared, inFront = appInFront, left = owner.leftByCommand
            var asked = owner.askedByCommand
            if let last = owner.lastCame, last.pid == inFront, let requestedAt = owner.requestedAt, last.at > requestedAt + .milliseconds(200),
               asked.flatMap({ Window.get(byId: $0) })?.app.pid != inFront { asked = nil }
            // Nobody knows what that command has left. Then only a window that is out of sight isn't what the person has in front
            let isLeft = left.isEmpty ? isFirstAway : first.map(left.contains) == true
            ledTo = first == nil || first == asked || isLeft ? asked : nil
            isPicked = ledTo != nil && FocusOwner.shared.isRequestPicked
        }
    }

    /// What follows from another one. Nobody waits for it.
    fileprivate init(following _: Void) {
        number = 0
        focus = currentFocus
        isInARow = false
    }

    init(closes: Bool = false) {
        let owner = FocusOwner.shared
        press = closes ? Press() : nil
        number = owner.nextRead()
        focus = currentFocus
        previous = owner.lastPlace
        isInARow = previous?.done.isFired == false
        owner.lastPlace = self
    }

    /// Runs `body` as the order that was heard now.
    static func run(closes: Bool = false, _ body: @escaping @MainActor () async throws -> Void) {
        let place = OrderPlace(closes: closes)
        $heard.withValue(place) {
            _ = Task.startUnstructured { @MainActor in
                defer { place.end() }
                try await body()
            }
        }
    }

    /// Nobody has to wait for it any more.
    fileprivate func end() {
        if begun.isFired { return }
        isOver = true
        taken.fire()
        begun.fire()
        done.fire()
    }

    /// A later one goes to a workspace and is held up. This one and those before it go on without the apps they wait for, as they would a
    /// little later anyway. False if one of them can't.
    fileprivate func hurry() -> Bool {
        if begun.isFired { return done.isFired }
        if isOver { return previous?.hurry() ?? true }
        guard let goOn, previous?.hurry() ?? true else { return false }
        goOn()
        return true
    }
}

/// WorkspaceMenu: one command or other session that may change the focus, from when it started. Bodies start in the order in which
/// the orders were heard (`OrderPlace`). They can still overlap, because some of them wait for apps. Only one that can't go on without
/// the answer of an app, because it doesn't know the window in front, is passed by a command that goes to a workspace. It runs later, and does
/// its work with its own window: a command only decides about the focus as long as no newer one has (`setFocus`). After that it goes on with
/// the focus as it last saw it, so that it doesn't act on a window of the newer command.
@MainActor
final class FocusTurn {
    @TaskLocal static var current: FocusTurn?
    /// When the key of this command went down. Nil: a mouse button, a gesture or a script.
    @TaskLocal static var keyAt: ContinuousClock.Instant?
    /// Asking what is in front, for the bench.
    @TaskLocal static var isReading = false
    /// The number of the session or refresh that this runs in. What follows from a command isn't newer than the command.
    @TaskLocal static var cause: Int?

    private let place: OrderPlace
    let number: Int
    private let read: Int
    var time: ContinuousClock.Instant { place.time }
    private let deadline: ContinuousClock.Instant?
    fileprivate static var bodies: Set<ObjectIdentifier> = []
    static var isAnyInBody: Bool { !bodies.isEmpty }
    private(set) var isInBody = false
    /// It goes to a workspace, whatever is in front.
    private let picksWorkspace: WorkspacePick?
    /// It says where the focus goes, also if the model has it there already.
    private let picksFocus: Bool
    private var before: Window?
    /// The display that its workspace was on.
    private var displayBefore: CGPoint?
    /// The app in front has said what it has, or nobody waits for that any more.
    private let answered = Signal()
    /// What the app in front has said for this command.
    private var front: Window?
    /// Where the focus is for this command. Until its body runs, where it was when the key was pressed.
    fileprivate(set) var focus: FrozenFocus { didSet { place.focus = focus } }
    /// The rules when the key was pressed.
    private let atKey: FocusRequests
    private var isInARow: Bool { place.isInARow }
    /// Where that one has left the focus.
    private var handedOn: FrozenFocus?
    /// The windows that were to be seen when the key was pressed, also those that the engine doesn't know. Nil: nobody has looked.
    private let seen: Set<UInt64>?
    private var appInFront: Int32? { place.press?.appInFront }
    private var order: [SeenWindow]? { place.press?.order }
    private var first: SeenWindow? { Self.first(of: order, appInFront) }
    /// What another app keeps on top is above the window in front, and has no keys.
    fileprivate static func first(of order: [SeenWindow]?, _ appInFront: Int32?) -> SeenWindow? {
        order?.first { $0.layer == 0 || $0.pid == appInFront && $0.pid != myPid }
    }
    /// The engine knows no window in front of this one. There can be a bubble of its app, or a window of it that stays on top.
    private func isFirst(_ window: Window, of order: [SeenWindow]?) -> Bool {
        guard let order, Self.first(of: order, window.app.pid)?.pid == window.app.pid, let place = order.firstIndex(where: { UInt64($0.id) == window.windowId.rawId }) else { return false }
        return order[..<place].allSatisfy { $0.layer > 0 || Window.get(byId: OpaqueWindowId(UInt64($0.id))).map { $0.lifeStatus == .dead } ?? true }
    }
    private func isFirstNow(_ window: Window) -> Bool { isFirst(window, of: Self.orderInView()) }
    /// The windows of apps, front to back. One that stays on top of the others comes first in the list also in its corner, while its workspace is
    /// hidden, and is in front of nothing there.
    fileprivate static func orderInView() -> [SeenWindow]? {
        SwitchDriver.shared.order()?.filter { $0.layer == 0 || Window.get(byId: OpaqueWindowId(UInt64($0.id)))?.nodeWorkspace?.isVisible != false }
    }
    /// An app without a window can be in front of it, or our empty workspace. macOS names the app in front a little late, so it may also do that
    /// by now. Then the one before it has a window here, too: if its last one has just gone, nobody has chosen what macOS brings.
    private var isFirstInFront: Bool {
        guard let order, let first else { return false }
        return first.pid == appInFront || first.pid == FocusOwner.shared.appInFront() && appInFront != myPid && order.contains { $0.pid == appInFront }
    }
    /// A window on another workspace, also one in view on another display, is in front for the person only if they have gone there. macOS puts one
    /// in front too when the last window here has gone.
    private func isWhereTheyAre(_ window: Window) -> Bool {
        guard let workspace = window.nodeWorkspace?.name else { return true }
        return workspace == place.press?.workspace || workspace == currentFocus.workspaceName || FocusOwner.shared.requests.newest?.app == window.app.pid
    }
    /// A command before was still picking the window or the workspace then.
    private let isAfterPick: Bool
    private let closes: Bool
    /// The `close` before it was still running then. Nobody has seen yet what that one leaves in front.
    private let isDuringClose: Bool

    init(picksWorkspace: WorkspacePick?, picksFocus: Bool, closes: Bool) {
        let owner = FocusOwner.shared
        self.picksWorkspace = picksWorkspace
        self.closes = closes
        let heard = OrderPlace.heard.flatMap { $0.taken.isFired ? nil : $0 }
        place = heard ?? OrderPlace(closes: closes)
        if closes, place.press == nil { place.press = .init() }
        read = place.number
        number = Self.cause ?? read
        SwitchLog.shared?.reached(.command)
        focus = currentFocus
        let seen = picksWorkspace == nil ? NativeTabs.shared.shownNow : nil
        self.seen = seen
        self.picksFocus = picksFocus
        let window = currentFocus.live.windowOrNil
        let isSure = owner.isSure(of: window)
        // Another tab can be in front of the window that the engine knows. `close` has to know which one, so a slow app gets longer to say it.
        // The others needn't wait: they act on the tab that the engine knows, and the one in front takes over its place
        let first = Self.first(of: place.press?.order, place.press?.appInFront)
        // Then nobody has to say anything first. Its app can also be in one of its windows that stays on top, and that one isn't in view yet
        let appsWithWindowOnTop = place.press?.appsWithWindowOnTop ?? []
        let isKnown = first?.layer == 0 && first.map { appsWithWindowOnTop.contains($0.pid) } != true && first.flatMap { Window.get(byId: OpaqueWindowId(UInt64($0.id))) }.map {
            $0.isNewSince == nil && $0.lifeStatus != .dead && !RefreshOwner.shared.isBesideClosing($0) && !RefreshOwner.shared.isClosedByCommand($0.windowId)
        } == true
        let isBehind = (closes || !picksFocus) && window.map { seen?.contains($0.windowId.rawId) == false } ?? false
        let hasOtherTab = isBehind && !closes && window.map { owner.isInFront($0) && owner.appInFront() == $0.app.pid && NativeTabs.shared.nextTabShows(after: $0) } == true
        let limit: Duration? = picksWorkspace == .named ? FocusOwner.namedLimit
            : picksWorkspace != nil ? FocusOwner.frontLimit
            : isKnown ? FocusOwner.sureLimit
            : isSure && closes && (isBehind || first != nil) ? .seconds(3)
            : isSure || hasOtherTab ? FocusOwner.sureLimit : nil
        deadline = limit.map { EngineTime.current.now() + $0 }
        atKey = owner.requests
        // One that hasn't begun yet can be another `close`. In doubt nothing closes
        let last = place.isInARow ? place.previous : nil
        isAfterPick = last.map { $0.isPicking || $0.isAfterPick } ?? false
        // While the main thread is busy, the key can be heard only when the one before is through
        let keyAt = Self.keyAt ?? place.time
        isDuringClose = closes && (last.map { $0.isClosing || !$0.taken.isFired } == true || owner.closeEndedAt.map { keyAt < $0 } == true)
        (place.isAfterPick, place.isPicking, place.isClosing) = (isAfterPick, picksWorkspace != nil || picksFocus, closes)
        // A wrong guess would close another window
        if deadline != nil, !closes { place.goOn = { [answered] in answered.fire() } }
        place.focus = focus
        place.isWorkspaceNamed = picksWorkspace == .named
        place.taken.fire()
    }

    private init(following cause: Int) {
        picksWorkspace = nil
        picksFocus = false
        read = cause
        number = cause
        place = OrderPlace(following: ())
        deadline = nil
        atKey = FocusOwner.shared.requests
        isAfterPick = false
        (closes, isDuringClose) = (false, false)
        seen = nil
        focus = currentFocus
    }

    /// Callbacks and rules that run in a session or refresh, outside the command itself.
    static func followUp<T>(_ body: @MainActor () async -> T) async -> T {
        if current?.isInBody == true { return await body() }
        let turn = FocusTurn(following: cause ?? FocusOwner.shared.nextRead())
        return await turn.inBody(body)
    }

    var isOverruled: Bool { FocusOwner.shared.requests.isOverruled(number) }

    /// The user can have meant this window with their key: it was there before that, and the app in front has named no other one that waits
    /// for its place in the tree. The engine can hear of a window only through this command, for example of a tab that was open before the
    /// engine started. So what counts is what macOS showed.
    func wasThere(_ window: Window) -> Bool {
        if let front, front != window, front.isNewSince != nil { return false }
        return window.knownSince.map { $0 <= time } ?? true || seen?.contains(window.windowId.rawId) == true
    }

    enum Other { case popup(Window), own((@MainActor () -> Void)?) }
    /// What has the keyboard is no window to go to. Nil also if the command itself has just picked one.
    var otherInFront: Other? {
        if hasDecided { return nil }
        if let own = place.press?.ownWindow { return .own(own.close) }
        guard let front, front.app.pid == appInFront ?? front.app.pid || front.app.pid == first?.pid, front.parent is MacosPopupWindowsContainer, front.isNewSince == nil, front.lifeStatus != .dead else { return nil }
        return .popup(front)
    }
    private var hasDecided = false

    /// `close` says itself which window it means. If not, the command has just picked one, or names one.
    var knowsWhatToClose: Bool { !hasDecided && (order != nil || appInFront != nil) }

    /// When the key went down, this one had left the screen, and the other one was in front.
    func sawGone(_ id: OpaqueWindowId, of pid: pid_t, beside others: Set<UInt32>, behind other: OpaqueWindowId) -> Bool {
        guard let order, first.map({ UInt64($0.id) == other.rawId }) == true, isFirstInFront, !order.contains(where: { UInt64($0.id) == id.rawId }) else { return false }
        return !sawNew(of: pid, beside: others)
    }

    /// Its app showed one that wasn't on the screen before: the next tab. Then the engine has gone on to the window beside too early.
    func sawNew(of pid: pid_t, beside others: Set<UInt32>) -> Bool {
        order?.contains { $0.pid == pid && !others.contains($0.id) } == true
    }

    /// What `close` may close: the window that was in front at the press and still is, or the one that the command right before it has picked.
    /// Anything in doubt closes nothing. What has the focus by now doesn't count: the app in front can have ended while this waited, and then it
    /// is a window that nobody meant.
    func windowToClose() async -> Window? {
        guard let window = await windowMeant() else { return nil }
        // The one in front at the press was closing, and it still showed: a dialog, for example. Its app, and the engine, had gone on to the one below
        let isPicked = isAfterPick || place.press?.isPicked == true
        if !isPicked, let first = first.map({ OpaqueWindowId(UInt64($0.id)) }), first != window.windowId, RefreshOwner.shared.isClosedByCommand(first) { return nil }
        return window
    }

    private func windowMeant() async -> Window? {
        if isDuringClose { return nil }
        let ledTo = place.press?.ledTo
        if isAfterPick || ledTo != nil {
            guard let picked = isAfterPick ? handedOn?.live.windowOrNil : ledTo.flatMap({ Window.get(byId: $0) }) else { return nil }
            // The person has named it, and macOS is about to bring it
            let deadline = EngineTime.current.now() + Self.pickLimit
            while !isFirstNow(picked) {
                if EngineTime.current.now() >= deadline { return nil }
                await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(10))
            }
            if isUnderDialog(picked) { return nil }
            return picked.lifeStatus == .dead ? nil : picked
        }
        guard order != nil else { return globalFocus.windowOrNil.flatMap { wasThere($0) && isInFront($0) ? $0 : nil } }
        guard let first, isFirstInFront else { return nil }
        // What lies on it, or stays on top of the others of its app, needn't have the keys. Only its app knows
        let seen = first.layer == 0 ? Window.get(byId: OpaqueWindowId(UInt64(first.id))) : nil
        guard let window = seen ?? front, window.app.pid == first.pid, window.lifeStatus != .dead, window.isNewSince == nil, isFirst(window, of: order), isFirstNow(window) else { return nil }
        if seen == nil {
            // Its app has said it, and perhaps only after another window of it had come to the front: with a click, or late
            guard let now = Self.orderInView(), now.first(where: { $0.pid == first.pid })?.id == order?.first(where: { $0.pid == first.pid })?.id else { return nil }
            // The same for those below what stays on top: it has named the next one after another `close`
            guard first.layer == 0 || now.first(where: { $0.pid == first.pid && $0.layer == 0 })?.id == order?.first(where: { $0.pid == first.pid && $0.layer == 0 })?.id else { return nil }
            // It names the one that we have asked it for meanwhile, and not what was in front
            if window.windowId == place.press?.asked { return nil }
            // Nobody works in the window below a file dialog. It names that one when the dialog has gone, or before it has come
            if UInt64(first.id) != window.windowId.rawId, isUnderDialog(window) { return nil }
        }
        if window.parent is MacosPopupWindowsContainer { return window }
        // Its app knows better: another tab has the keys, and the list hasn't got it yet
        if let front, front.app.pid == window.app.pid, front != window { return nil }
        if front == nil, RefreshOwner.shared.isBesideClosing(window) || place.press?.appsWithWindowOnTop.contains(window.app.pid) == true { return nil }
        if !window.inNativeSpace, place.press?.isFirstAway == true || !NativeTabs.shared.isShown(window.windowId) { return nil }
        return isWhereTheyAre(window) ? window : nil
    }
    private static let pickLimit: Duration = .milliseconds(500)

    /// What stays on top of the others, a note or a dialog, is the first window also after the person has gone to another app, and macOS names that app up to
    /// about 40 ms late. The other way round, one that they have just gone to looks like the note of another app for as long. True if macOS names another app by
    /// now than at the press: then nobody can say which window was meant.
    func isInDoubtAboutWhatIsOnTop() async -> Bool {
        guard place.press?.appsWithWindowOnTop.isEmpty == false, place.press?.isPicked != true, !isAfterPick else { return false }
        if EngineTime.current.now() < time + Self.toldLimit { await EngineTime.current.sleep(time + Self.toldLimit) }
        return FocusOwner.shared.appInFront() != appInFront
    }
    private static let toldLimit: Duration = .milliseconds(100)

    /// "Open…", "Save as…" or an alert of its app lies over it, as `NSWindow.Level.modalPanel`. The person means that one, whatever a command before has
    /// picked.
    private func isUnderDialog(_ window: Window) -> Bool {
        Self.orderInView()?.prefix { UInt64($0.id) != window.windowId.rawId }.contains { $0.pid == window.app.pid && $0.layer == Int(NSWindow.Level.modalPanel.rawValue) } == true
    }

    /// The person can see this window in front. The model can be elsewhere: with the next window while the one before is still closing, or with
    /// the last one while an app without any has come.
    private func isInFront(_ window: Window) -> Bool {
        if let front, front != window, front.lifeStatus == .dead || RefreshOwner.shared.isStillClosing(front.windowId) { return false }
        if let closing = place.press?.closingInFront, closing != window.windowId, RefreshOwner.shared.isStillClosing(closing) { return false }
        guard let appInFront, appInFront != window.app.pid else { return true }
        return atKey.isUnasked || atKey.isComing(.init(window: window.windowId, pid: window.app.pid))
    }

    /// The command in whose body this runs, if it no longer decides.
    static var overruled: FocusTurn? {
        guard let current, current.isInBody, current.isOverruled else { return nil }
        return current
    }

    /// `setFocus` in this command's body.
    static func decide(_ focus: FrozenFocus) -> Bool {
        guard let current, current.isInBody else { return true }
        let decides = !current.isOverruled
        current.focus = focus
        current.hasDecided = true
        if decides { FocusOwner.shared.decided(by: current) }
        return decides
    }

    /// Tells the owner what is in front. A command that picks a workspace doesn't wait for an app that doesn't answer, and nor
    /// does one that knows its window.
    func readFront() async throws {
        if let deadline {
            Task.startUnstructured { @MainActor in
                defer { self.answered.fire() }
                do { try await self.heard(try await self.focusedWindow()) } catch {} // The next refresh asks again
            }
            await answered.wait(until: deadline)
            try checkCancellation(.cancellable)
        } else {
            try await heard(try await focusedWindow())
        }
        SwitchLog.shared?.reached(.front)
        while let last = place.previous {
            if picksWorkspace == .named {
                guard await hasBegun(last) else { place.previous = last.previous; continue }
            } else {
                await last.begun.wait(until: picksWorkspace == .fromHere ? time + FocusOwner.bodyLimit : nil)
                // The others go on from where the one before has left the focus and the windows
                await last.done.wait(until: EngineTime.current.now() + FocusOwner.bodyLimit)
            }
            if last.isOver { place.previous = last.previous; continue } // It never ran: then the one before it counts
            if isInARow, last.begun.isFired, !atKey.isOverruled(last.number) { handedOn = last.focus }
            place.previous = nil
        }
        before = globalFocus.windowOrNil
        displayBefore = before?.nodeMonitorInfo?.corner
    }

    /// Waits until the one before has begun. False if that takes an app that doesn't answer: then this one goes past it.
    private func hasBegun(_ last: OrderPlace) async -> Bool {
        await last.taken.wait(until: EngineTime.current.now() + FocusOwner.bodyLimit)
        if last.isWorkspaceNamed { // It waits for nobody either
            await last.begun.wait(until: EngineTime.current.now() + FocusOwner.bodyLimit)
        } else {
            await last.begun.wait(until: deadline)
            if !last.begun.isFired, last.hurry() { await last.begun.wait(until: EngineTime.current.now() + FocusOwner.bodyLimit) }
        }
        return last.begun.isFired
    }

    private func focusedWindow() async throws -> Window? {
        try await Self.$isReading.withValue(true) {
            let asked = EngineTime.current.now()
            let window = try await getNativeFocusedWindow(.cancellable)
            if let window { FocusOwner.shared.answered(window.app.pid, after: EngineTime.current.now() - asked) }
            if let window { try await debugWindowsIfRecording(window, .cancellable) }
            return window
        }
    }

    private func heard(_ window: Window?) async throws {
        let owner = FocusOwner.shared
        if let window { front = window }
        if let window { try await NativeTabs.shared.beforeCommand(in: window) }
        // Overruled while it asked, and the user pressed the key with this window in front
        if let live = window?.toLiveFocusOrNil(), let window, isOverruled, !isInBody,
           owner.requests.wasInFront(.init(window: window.windowId, pid: window.app.pid), isElsewhere: live.workspace.name != focus.workspaceName, read: read, atKey, at: time)
        {
            focus = live.frozen
        }
        await owner.reported(window, read: read)
    }

    /// Runs the command. One that picks a workspace also decides when it finds that workspace already in front.
    func run<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        // A refresh can have found the new tab while this one waited. It has to have its place before the command does something with it
        if picksWorkspace == nil, let window = globalFocus.windowOrNil { try? await NativeTabs.shared.beforeCommand(in: window) }
        if !isOverruled { focus = currentFocus } else if let handedOn { focus = handedOn }
        // Another tab has taken its place while a slow app was asked. The user means the window, not the tab behind
        if let id = focus.windowId, NativeTabs.shared.isBackgroundTab(id), let shown = Window.get(byId: NativeTabs.shared.showing(id)), shown.windowId != id,
           let live = shown.toLiveFocusOrNil()
        {
            focus = live.frozen
        }
        place.begun.fire()
        place.previous = nil
        defer {
            if picksWorkspace != nil { FocusOwner.shared.decided(by: self) }
            settleFocus()
            place.done.fire()
            if closes { FocusOwner.shared.closeEndedAt = EngineTime.current.now() }
        }
        return try await inBody(body)
    }

    private func inBody<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        isInBody = true
        Self.bodies.insert(ObjectIdentifier(self))
        defer {
            isInBody = false
            Self.bodies.remove(ObjectIdentifier(self))
        }
        return try await Self.$current.withValue(self) { try await body() }
    }

    /// The body is done. The model has its focus, and macOS gets to know.
    func ask(_ intent: SwitchIntent) {
        let owner = FocusOwner.shared
        if !picksFocus, picksWorkspace == nil, owner.waitsForClose { return }
        if !picksFocus, before == globalFocus.windowOrNil, owner.leaveHiddenApp() { return }
        let focus = globalFocus.windowOrNil
        if isOverruled {
            // It can still have moved the focused window away. A click is newer than that
            if !owner.isAskedFor(currentFocus.live.windowOrNil) { owner.ask(currentFocus.live.windowOrNil) }
            return
        }
        let leavesNativeSpace = intent.desktop != nil && before?.inNativeSpace == true
        let entersNativeSpace = intent.fullscreen != nil && intent.fullscreen == focus?.windowId
        // Also without a change in the model, macOS can be elsewhere
        let isElsewhere = (picksWorkspace != nil || picksFocus) && !owner.isInFront(focus)
        // The window with the keys goes to a display where an app is in full screen: the person wants to see it there. It would stay behind, and
        // macOS says nothing, because its app is in front already
        let display = focus?.inNativeSpace == false ? focus?.nodeMonitorInfo : nil
        let goesBehind = display.map { $0.corner != displayBefore && SwitchDriver.shared.windowInFullscreenSpace(on: $0) != nil } ?? false
        if goesBehind { intent.desktop = globalFocus.workspace.name }
        guard before != focus || entersNativeSpace || isElsewhere || goesBehind || !owner.isAskedFor(focus) else { return }
        var left: Set<OpaqueWindowId> = owner.askedByCommand == nil ? [] : owner.leftByCommand
        left.formUnion([before?.windowId, owner.requests.windowInFront?.window].compactMap(\.self))
        // From a native fullscreen Space macOS switches the Space first. Nothing slides in sight there.
        owner.ask(focus, raises: focus != nil && (leavesNativeSpace || entersNativeSpace || goesBehind), waitsForFrame: before?.inNativeSpace != true)
        // What only follows from something older is no choice of the person, and `close` isn't for it
        if number == read, picksWorkspace != nil || picksFocus || hasDecided { (owner.requestOfCommand, owner.leftByCommand, owner.isRequestPicked, owner.requestedAt) = (owner.requests.newest?.number, left, picksWorkspace != nil || picksFocus, time) }
    }

    /// Nobody has to wait for it any more.
    func end() { place.end() }
}

/// Something that happens once.
@MainActor
final class Signal {
    private(set) var isFired = false
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var lastId = 0

    func fire() {
        isFired = true
        let woken = waiters.values
        waiters = [:]
        for waiter in woken { waiter.resume() }
    }

    func wait(until deadline: ContinuousClock.Instant?) async {
        if isFired { return }
        lastId += 1
        let id = lastId
        let timer = deadline.map { deadline in
            Task.startUnstructured { @MainActor in
                await EngineTime.current.sleep(deadline)
                self.waiters.removeValue(forKey: id)?.resume()
            }
        }
        await withCheckedContinuation { waiters[id] = $0 }
        timer?.cancel()
    }
}
