import AppKit
import Common

/// WorkspaceMenu: the only one that asks macOS for the focus and that follows what macOS says about it. `FocusRequests`
/// decides, this carries it out.
@MainActor
final class FocusOwner {
    static let shared = FocusOwner()

    /// How long a command that picks a workspace waits to hear what is in front. It doesn't need to know.
    static let frontLimit: Duration = .milliseconds(20)

    private(set) var requests = FocusRequests()
    fileprivate var lastTurn: FocusTurn?

    // For tests
    static let realRefresh: @MainActor () -> Void = { scheduleCancellableCompleteRefreshSession(.globalObserver("focus")) }
    static let realWithdraw: @MainActor () -> Void = { MacApp.withdrawFocus() }
    /// Asks macOS again where the focus is.
    var refresh = realRefresh
    var withdraw = realWithdraw

    func reset() {
        requests = FocusRequests()
        lastTurn = nil
        refresh = Self.realRefresh
        withdraw = Self.realWithdraw
    }

    // MARK: Asking

    /// The next layout pass sends it, once the window has moved.
    func ask(_ window: Window?, raises: Bool = false, waitsForFrame: Bool = true) {
        perform(requests.asked(window.map(target), raises: raises, waitsForFrame: waitsForFrame, now: now))
    }

    /// For a window that no layout pass moves.
    func askAtOnce(_ window: Window, raises: Bool) {
        ask(window, raises: raises, waitsForFrame: false)
        if let newest = requests.newest { perform(requests.send(newest.number, now: now)) }
    }

    /// Runs in the middle of a layout pass: the windows to show have their frames, and nothing is hidden yet.
    func sendInPass(_ before: @MainActor () -> Void) async {
        guard let request = requests.newest, request.state == .waiting else { return before() }
        if request.waitsForFrame, let window = request.target.flatMap({ Window.get(byId: $0.window) }) {
            await CornerArrivals.shared.waitToFocus(window)
        }
        before()
        send(request.number)
    }

    /// The pass was cut short. Its focus still goes out.
    func sendNow() {
        if let request = requests.newest, request.state == .waiting { send(request.number) }
    }

    private func send(_ number: Int) {
        guard let request = requests.newest, request.number == number, request.state == .waiting, !requests.isUnasked else { return }
        // The window may have closed or gone elsewhere since. What has the focus on its workspace now takes its place
        let window = globalFocus.windowOrNil
        if request.target != window.map(target) { ask(window, raises: request.raises, waitsForFrame: false) }
        if let newest = requests.newest { perform(requests.send(newest.number, now: now)) }
    }

    // MARK: Hearing from macOS

    func nextRead() -> Int { requests.nextNumber() }

    /// The data should flow (from nativeFocused to focused) and (from nativeFocused to lastKnown).
    func reported(_ window: Window?, read: Int) {
        if window?.parent is MacosPopupWindowsContainer { return }
        perform(requests.reported(window.map(target), read: read, now: now))
        if requests.lastRead == read { (window?.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = window?.windowId }
    }

    func cameToFront(pid: Int32) { perform(requests.cameToFront(pid: pid, now: now)) }

    func clicked(_ window: Window?) { perform(requests.clicked(window.map(target), now: now)) }

    /// A window closed, and macOS picks the next one of its app by itself.
    func leaveToMacOS() { requests.leaveToMacOS() }

    // MARK: Doing

    private var now: ContinuousClock.Instant { EngineTime.current.now() }
    private func target(_ window: Window) -> FocusRequests.Target { .init(window: window.windowId, pid: window.app.pid) }

    private func perform(_ actions: [FocusRequests.Action]) {
        for action in actions {
            switch action {
                case .withdraw: withdraw()
                case .send(let id, let raise):
                    guard let window = Window.get(byId: id) else { continue }
                    if raise, let window = window as? MacWindow {
                        window.macApp.nativeFocus(id, forceRaise: true)
                    } else {
                        window.nativeFocus()
                    }
                case .check(let number, let time):
                    Task.startUnstructured { @MainActor in
                        await EngineTime.current.sleep(time)
                        if self.requests.due(number) { self.refresh() }
                    }
                case .follow(let id):
                    // A minimized window or one of a hidden app has no workspace to go to
                    if id.flatMap({ Window.get(byId: $0) })?.focusWindow() != true { requests.leaveToMacOS() }
            }
        }
    }

    fileprivate func decided(by turn: FocusTurn) { requests.decided(by: turn.number) }
}

/// WorkspaceMenu: one command or other session that may change the focus, from when it started. Bodies start in the order of
/// the keys. They can still overlap, because some of them wait for apps, and are not made to wait for each other. Instead
/// a command only decides about the focus as long as no newer one has (`setFocus`). After that it goes on with the focus
/// as it last saw it, so that it doesn't act on a window of the newer command.
@MainActor
final class FocusTurn {
    @TaskLocal static var current: FocusTurn?
    /// Asking what is in front, for the bench.
    @TaskLocal static var isReading = false

    let number: Int
    private let deadline: ContinuousClock.Instant
    private var previous: FocusTurn?
    private let begun = Signal()
    private(set) var isInBody = false
    /// It goes to a workspace, whatever is in front.
    private let picksWorkspace: Bool
    private let isMouse: Bool
    private var before: Window?
    fileprivate(set) var focus: FrozenFocus

    init(picksWorkspace: Bool, isMouse: Bool) {
        let owner = FocusOwner.shared
        self.picksWorkspace = picksWorkspace
        self.isMouse = isMouse
        number = owner.nextRead()
        deadline = EngineTime.current.now() + FocusOwner.frontLimit
        previous = owner.lastTurn
        focus = currentFocus
        owner.lastTurn = self
    }

    var isOverruled: Bool { FocusOwner.shared.requests.isOverruled(number) }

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
        if decides { FocusOwner.shared.decided(by: current) }
        return decides
    }

    /// Tells the owner what is in front. A command that picks a workspace doesn't wait for an app that doesn't answer.
    func readFront() async throws {
        if picksWorkspace {
            let answered = Signal()
            Task.startUnstructured { @MainActor in
                defer { answered.fire() }
                do { self.heard(try await self.focusedWindow()) } catch {} // The next refresh asks again
            }
            await answered.wait(until: deadline)
            try checkCancellation(.cancellable)
        } else {
            heard(try await focusedWindow())
        }
        await previous?.begun.wait(until: deadline)
        previous = nil
        before = globalFocus.windowOrNil
    }

    private func focusedWindow() async throws -> Window? {
        try await Self.$isReading.withValue(true) {
            let window = try await getNativeFocusedWindow(.cancellable)
            if let window { try await debugWindowsIfRecording(window, .cancellable) }
            return window
        }
    }

    private func heard(_ window: Window?) {
        let owner = FocusOwner.shared
        // Overruled while it asked: the user pressed the key with this window in front
        if let focus = window?.toLiveFocusOrNil(), let window, isOverruled, !isInBody, owner.requests.isNews(.init(window: window.windowId, pid: window.app.pid)) {
            self.focus = focus.frozen
        }
        owner.reported(window, read: number)
    }

    /// Runs the command. One that picks a workspace also decides when it finds that workspace already in front.
    func run<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        if !isOverruled { focus = currentFocus }
        isInBody = true
        begun.fire()
        defer {
            if picksWorkspace { FocusOwner.shared.decided(by: self) }
            isInBody = false
        }
        return try await Self.$current.withValue(self) { try await body() }
    }

    /// The body is done. The model has its focus, and macOS gets to know.
    func ask(_ intent: SwitchIntent) {
        let owner = FocusOwner.shared
        let focus = globalFocus.windowOrNil
        if isOverruled {
            // It can still have moved the focused window away. A click is newer than that
            if before != focus, owner.requests.newest?.isClick != true { owner.ask(focus) }
            return
        }
        let leavesNativeSpace = intent.desktop != nil && before?.inNativeSpace == true
        let entersNativeSpace = intent.fullscreen != nil && intent.fullscreen == focus?.windowId
        // Also without a change in the model, macOS can be elsewhere
        let isElsewhere = (picksWorkspace || isMouse) && !owner.requests.isInFront(focus?.windowId)
        guard before != focus || entersNativeSpace || isElsewhere || owner.requests.isUnasked else { return }
        // From a native fullscreen Space macOS switches the Space first. Nothing slides in sight there.
        owner.ask(focus, raises: focus != nil && (leavesNativeSpace || entersNativeSpace), waitsForFrame: before?.inNativeSpace != true)
    }

    /// It ended early. Nobody has to wait for it.
    func end() { begun.fire(); previous = nil }
}

/// Something that happens once.
@MainActor
final class Signal {
    private var isFired = false
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var lastId = 0

    func fire() {
        isFired = true
        let woken = waiters.values
        waiters = [:]
        for waiter in woken { waiter.resume() }
    }

    func wait(until deadline: ContinuousClock.Instant) async {
        if isFired { return }
        lastId += 1
        let id = lastId
        let timer = Task.startUnstructured { @MainActor in
            await EngineTime.current.sleep(deadline)
            self.waiters.removeValue(forKey: id)?.resume()
        }
        await withCheckedContinuation { waiters[id] = $0 }
        timer.cancel()
    }
}
