@testable import AppBundle
import AppKit
import Common
import Testing

/// What happened, in order: "ask" = a frame was sent to the app, "moved" = the app took its position.
private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []
    func add(_ event: String) { lock.withLock { events.append(event) } }
    func clear() { lock.withLock { events = [] } }
    var all: [String] { lock.withLock { events } }
    func count(_ event: String) -> Int { all.count { $0 == event } }
    func has(_ event: String) -> Bool { all.contains(event) }
    func isInOrder(_ first: String, _ second: String) -> Bool {
        guard let a = all.firstIndex(of: first), let b = all.firstIndex(of: second) else { return false }
        return a < b
    }
}

/// An app with its own Accessibility thread, like `MacApp`. While `isAnswering` is false, every call to it blocks.
private final class GatedApp: AbstractApp, @unchecked Sendable {
    let pid: Int32, rawAppBundleId: String?, name: String?
    let execPath: String? = nil, bundlePath: String? = nil
    let thread: Thread
    private let condition = NSCondition()
    private var answering = true

    init(_ name: String, pid: Int32) {
        self.pid = pid
        self.name = name
        rawAppBundleId = name
        thread = Thread { RunLoop.current.add(NSMachPort(), forMode: .default); CFRunLoopRun() }
        thread.start()
    }

    var isAnswering: Bool {
        get { condition.withLock { answering } }
        set { condition.withLock { answering = newValue; condition.broadcast() } }
    }

    func answer() { condition.withLock { while !answering { condition.wait() } } }
    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? { nil }

    func quit() {
        isAnswering = true
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
    }
}

/// Sends frames the way `MacWindow` and `MacApp` do, with the same `FrameJob` and `CornerArrivals`.
private final class GatedWindow: Window, @unchecked Sendable {
    let gated: GatedApp
    let label: String
    let log: EventLog
    private let lock = NSLock()
    private var _rect = Rect(topLeftX: 10, topLeftY: 10, width: 500, height: 400)
    private var frameJob: FrameJob?
    /// Some apps say yes and stay where they are.
    var ignoresFrames = false

    @MainActor init(_ id: UInt64, _ label: String, _ app: GatedApp, _ log: EventLog, parent: NonLeafTreeNodeObject) {
        gated = app
        self.label = label
        self.log = log
        super.init(id: OpaqueWindowId(id), app, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    var rect: Rect {
        get { lock.withLock { _rect } }
        set { lock.withLock { _rect = newValue } }
    }

    @MainActor override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        guard !inNativeSpace else { return }
        let moved = topLeft == nil ? nil : CornerArrivals.shared.willMove(self)
        let target = FrameJob.Target(nativeWindowId: UInt32(windowId.rawId), topLeft: topLeft, size: size)
        if frameJob?.isUnderWay(to: target) == true { return }
        frameJob?.cancel()
        log.add("ask \(label)")
        let job = gated.thread.runInLoopAsync(job: RunLoopJob(.cancellable)) { [self] job in
            gated.answer()
            if job.isCancelled { return }
            if !ignoresFrames {
                if let size { rect = Rect(topLeftX: rect.topLeftX, topLeftY: rect.topLeftY, width: size.width, height: size.height) }
                if let topLeft { rect = Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: rect.width, height: rect.height) }
            }
            log.add("moved \(label)")
            moved?()
        }
        frameJob = FrameJob(job: job, target: target)
    }

    @MainActor override func nativeFocus() {
        log.add("ask focus \(label)")
        gated.thread.runInLoopAsync(job: RunLoopJob(.cancellable)) { [self] _ in
            gated.answer()
            log.add("focused \(label)")
        }
    }

    override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        log.add("read \(label)")
        return try await gated.thread.runInLoop(cm) { [self] _ in gated.answer(); return rect }
    }

    override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        try await getAxRect(cm).map { CGSize(width: $0.width, height: $0.height) }
    }

    /// Until everything sent to the app so far is done.
    func settle() async throws { try await gated.thread.runInLoop(.nonCancellable) { _ in } }

    @MainActor var isOnScreen: Bool {
        globalUnsortedMonitorInfos.contains { monitor in
            let visible = CGRect(x: monitor.rect.minX, y: monitor.rect.minY, width: monitor.rect.width, height: monitor.rect.height)
                .intersection(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
            return visible.width > 1 && visible.height > 1
        }
    }
}

/// Switching workspaces: old windows leave only once the new ones are out of their corners. Every check here is about
/// order. Apps answer when the test says so, and nothing depends on how long anything takes.
@MainActor
@Suite(.serializedGlobally)
final class SwitchWithoutDesktopTest {
    private let log = EventLog()
    private var apps: [GatedApp] = []
    private var nextId: UInt64 = 1

    init() {
        setUpWorkspacesForTests()
        CornerArrivals.shared.limit = .seconds(60) // `until` gives up long before
        CornerArrivals.shared.focusLimit = .seconds(60)
    }

    private func window(_ label: String, on workspace: String, app: GatedApp? = nil, floating: Bool = false) -> GatedWindow {
        let app = app ?? GatedApp(label, pid: Int32(1000 + nextId))
        if !apps.contains(where: { $0 === app }) { apps.append(app) }
        let workspace = Workspace.get(byName: workspace)
        defer { nextId += 1 }
        return GatedWindow(nextId, label, app, log,
                           parent: floating ? workspace.floatingWindowsContainer : workspace.rootTilingContainer)
    }

    private func finish() {
        apps.forEach { $0.quit() }
        TrayMenuModel.shared.isEnabled = true
    }

    /// Shows the workspace and waits until every app has done what it was asked.
    private func show(_ workspace: String) async throws {
        #expect(Workspace.get(byName: workspace).focusWorkspace())
        try await layoutWorkspaces()
        try await settle()
        log.clear()
    }

    private func settle() async throws {
        for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) { try await (window as? GatedWindow)?.settle() }
    }

    private func startSwitch(to workspace: String) -> Task<Void, any Error> {
        #expect(Workspace.get(byName: workspace).focusWorkspace())
        return Task { @MainActor in try await layoutWorkspaces() }
    }

    private func until(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 5000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        apps.forEach { $0.isAnswering = true }
        Issue.record("Never happened: \(what). Log: \(log.all)")
        throw CancellationError()
    }

    /// The pass returns by itself, without an app answering and without reaching the limit.
    private func ends(_ pass: Task<Void, any Error>) async throws {
        var ended = false
        Task { @MainActor in _ = await pass.result; ended = true }
        try await until("the pass ends") { ended }
        try await pass.value
    }

    // MARK: - Wait, then hide

    @Test func oldWindowsStayUntilTheNewOnesAreOut() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b"), new2 = window("new2", on: "b")
        try await show("b"); try await show("a")
        #expect(old.isOnScreen && !new.isOnScreen && !new2.isOnScreen)

        new.gated.isAnswering = false
        let pass = startSwitch(to: "b")
        try await until("the pass waits, one window is out") { CornerArrivals.shared.waiterCount == 1 && log.has("moved new2") }
        #expect(!log.has("read old") && !log.has("ask old") && old.isOnScreen)

        new.gated.isAnswering = true
        try await pass.value
        try await settle()
        #expect(log.isInOrder("moved new", "ask old"))
        #expect(!old.isOnScreen && new.isOnScreen && new2.isOnScreen)
    }

    @Test func passesInTheMiddleOfASwitchWaitTooAndDoNotStartTheMoveOver() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")

        new.gated.isAnswering = false
        let first = startSwitch(to: "b")
        try await until("the first pass waits") { CornerArrivals.shared.waiterCount == 1 }
        let later = (0 ..< 3).map { _ in Task { @MainActor in try await layoutWorkspaces() } }
        try await until("all passes wait") { CornerArrivals.shared.waiterCount == 4 }
        #expect(!log.has("ask old") && old.isOnScreen)
        #expect(log.count("ask new") == 1)

        new.gated.isAnswering = true
        for pass in [first] + later { try await pass.value }
        try await settle()
        #expect(log.isInOrder("moved new", "ask old"))
        #expect(!old.isOnScreen && new.isOnScreen)
    }

    @Test func anAppThatDoesNotAnswerHoldsHidingOnlyForTheLimitAndOnlyOnce() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")

        new.gated.isAnswering = false
        CornerArrivals.shared.limit = .milliseconds(30)
        try await ends(startSwitch(to: "b")) // Returns although the app never answered
        try await settleOnly(old)
        #expect(!old.isOnScreen && !log.has("moved new"))

        CornerArrivals.shared.limit = .seconds(60) // What a pass that starts the limit again would get
        old.rect = Rect(topLeftX: 10, topLeftY: 10, width: 500, height: 400)
        let another = window("another", on: "a") // Something to hide again
        for _ in 0 ..< 3 { try await ends(Task { @MainActor in try await layoutWorkspaces() }) }
        try await settleOnly(another)
        #expect(!another.isOnScreen && log.count("ask new") == 1)

        new.gated.isAnswering = true
        try await settle()
        #expect(new.isOnScreen)
    }

    private func settleOnly(_ window: GatedWindow) async throws { try await window.settle() }

    @Test func theLimitIsShort() { #expect(CornerArrivals.defaultLimit <= .milliseconds(300)) }

    @Test func anOldAppThatDoesNotAnswerHoldsUpOnlyItsOwnWindows() async throws {
        defer { finish() }
        let stuck = window("stuck", on: "a"), old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        stuck.gated.isAnswering = false
        let pass = startSwitch(to: "b")
        try await until("the other old window is parked") { log.has("moved old") }
        #expect(!old.isOnScreen && new.isOnScreen && !log.has("ask stuck"))
        stuck.gated.isAnswering = true
        try await pass.value
        try await settle()
        #expect(!stuck.isOnScreen)
    }

    @Test func nothingToHideMeansNoWait() async throws {
        defer { finish() }
        let new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        try await ends(startSwitch(to: "b"))
        #expect(!log.has("moved new"))
    }

    @Test func aCanceledPassStopsWaitingWithoutHiding() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        let pass = startSwitch(to: "b")
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        pass.cancel()
        await #expect(throws: CancellationError.self) { try await pass.value }
        #expect(old.isOnScreen && CornerArrivals.shared.waiterCount == 0)
    }

    // MARK: - Focus

    private var isFocusWaiting: Bool { FocusOwner.shared.requests.newest?.state == .waiting }
    /// macOS says that this window has the focus.
    private func report(_ window: Window) async { await FocusOwner.shared.reported(window, read: FocusOwner.shared.nextRead()) }

    @Test func focusGoesOutBehindTheNewFramesAndBeforeAnythingIsHidden() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        let late = window("late", on: "b")
        try await show("b"); try await show("a")

        // The focused app is quick, another one on the workspace is not: focus must not wait for it
        late.gated.isAnswering = false
        #expect(new.focusWindow())
        let pass = Task { @MainActor in FocusOwner.shared.ask(new); try await layoutWorkspaces() }
        try await until("the new window has the focus") { log.has("focused new") }
        #expect(log.isInOrder("moved new", "ask focus new"))
        #expect(!log.has("read old") && !log.has("ask old") && old.isOnScreen)

        late.gated.isAnswering = true
        try await pass.value
        #expect(log.isInOrder("ask focus new", "read old"))
    }

    @Test func focusDoesNotWaitForASlowOldApp() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        old.gated.isAnswering = false
        #expect(Workspace.get(byName: "b").focusWorkspace())
        let pass = Task { @MainActor in FocusOwner.shared.ask(new); try await layoutWorkspaces() }
        try await until("the new window has the focus") { log.has("focused new") }
        #expect(old.isOnScreen)
        old.gated.isAnswering = true
        try await pass.value
    }

    /// Assistive programs react to an app coming to the front, and make its windows slide if they are still to move.
    @Test func theAppComesToTheFrontOnlyAfterItsWindowMoved() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        #expect(Workspace.get(byName: "b").focusWorkspace())
        let pass = Task { @MainActor in FocusOwner.shared.ask(new); try await layoutWorkspaces() }
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        #expect(isFocusWaiting && !log.has("ask focus new") && old.isOnScreen)

        new.gated.isAnswering = true
        try await pass.value
        #expect(log.isInOrder("moved new", "ask focus new") && log.isInOrder("ask focus new", "read old"))
        #expect(!isFocusWaiting)
    }

    @Test func aSlowAppGetsTheFocusWhenItsTimeIsUp() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        CornerArrivals.shared.focusLimit = .milliseconds(30)
        #expect(Workspace.get(byName: "b").focusWorkspace())
        let pass = Task { @MainActor in FocusOwner.shared.ask(new); try await layoutWorkspaces() }
        try await until("the focus is sent") { log.has("ask focus new") }
        #expect(!log.has("moved new") && old.isOnScreen && !isFocusWaiting)
        new.gated.isAnswering = true
        try await pass.value
    }

    @Test func theFocusLimitIsShort() { #expect(CornerArrivals.defaultFocusLimit <= .milliseconds(100)) }

    @Test func aWindowAlreadyInPlaceGetsTheFocusAtOnce() async throws {
        defer { finish() }
        let one = window("one", on: "a"), two = window("two", on: "a")
        try await show("a")
        one.gated.isAnswering = false
        two.gated.isAnswering = false
        try await ends(Task { @MainActor in FocusOwner.shared.ask(two); try await layoutWorkspaces() })
        #expect(log.has("ask focus two"))
    }

    @Test func aCanceledSwitchStillSendsItsFocus() async throws {
        defer { finish() }
        _ = window("old", on: "a"); let new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        #expect(Workspace.get(byName: "b").focusWorkspace())
        let pass = Task { @MainActor in FocusOwner.shared.ask(new); try await layoutWorkspaces() }
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        pass.cancel()
        await #expect(throws: CancellationError.self) { try await pass.value }
        #expect(log.has("ask focus new") && !isFocusWaiting)
    }

    @Test func leavingAgainEndsTheWaitForTheFocus() async throws {
        defer { finish() }
        let one = window("one", on: "1"), two = window("two", on: "2")
        try await show("2"); try await show("1")
        two.gated.isAnswering = false
        #expect(Workspace.get(byName: "2").focusWorkspace())
        let first = Task { @MainActor in FocusOwner.shared.ask(two); try await layoutWorkspaces() }
        try await until("the first pass waits") { CornerArrivals.shared.waiterCount == 1 }
        let second = startSwitch(to: "1")
        try await until("the wait for the focus ends") { !isFocusWaiting }
        #expect(!log.has("moved two"))
        two.gated.isAnswering = true // Parking it reads its size
        try await first.value
        try await second.value
        try await settle()
        #expect(one.isOnScreen && !two.isOnScreen)
    }

    /// The app of an earlier switch can come to the front while the last one still waits for its window.
    @Test func anOlderFocusReportedDuringTheWaitDoesNotSwitchBack() async throws {
        defer { finish() }
        let one = window("one", on: "1"), two = window("two", on: "2"), three = window("three", on: "3")
        try await show("3"); try await show("2"); try await show("1")
        await report(one)
        #expect(two.focusWindow())
        FocusOwner.shared.ask(two)
        FocusOwner.shared.sendNow()
        three.gated.isAnswering = false
        #expect(Workspace.get(byName: "3").focusWorkspace())
        let pass = Task { @MainActor in FocusOwner.shared.ask(three); try await layoutWorkspaces() }
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        await report(two)
        #expect(globalFocus.workspace.name == "3")
        three.gated.isAnswering = true
        try await pass.value
        await report(three)
        #expect(globalFocus.workspace.name == "3")
        FocusOwner.shared.pressed(isCommand: true)
        await report(two) // The user goes back
        #expect(globalFocus.workspace.name == "2")
    }

    // MARK: - Fast repeated switches

    @Test func passingThroughAWorkspaceEndsOnTheLastOne() async throws {
        defer { finish() }
        let one = window("one", on: "1"), two = window("two", on: "2"), float = window("float", on: "2", floating: true)
        let three = window("three", on: "3")
        try await show("2"); let home = float.rect
        try await show("3"); try await show("1")

        two.gated.isAnswering = false
        float.gated.isAnswering = false
        let first = startSwitch(to: "2")
        // A floating window's frame is read before the pass goes on, so this one may not have come to waiting yet
        try await until("two is asked to come out") { log.has("ask two") && log.has("ask float") }
        let second = startSwitch(to: "3")
        try await until("one is parked, although two still doesn't answer") { log.has("moved one") }
        #expect(log.isInOrder("moved three", "ask one"))

        two.gated.isAnswering = true
        float.gated.isAnswering = true
        try await first.value
        try await second.value
        try await layoutWorkspaces() // The refresh after each session
        try await settle()
        #expect(three.isOnScreen && !one.isOnScreen && !two.isOnScreen && !float.isOnScreen)

        try await show("2")
        #expect(two.isOnScreen && !three.isOnScreen)
        #expect(float.rect.topLeftCorner == home.topLeftCorner) // Never saved from the corner
    }

    @Test func thereAndBackEndsOnTheFirstOneWhichNeverLeaves() async throws {
        defer { finish() }
        let one = window("one", on: "1"), two = window("two", on: "2")
        try await show("2"); try await show("1")

        two.gated.isAnswering = false
        let first = startSwitch(to: "2")
        try await until("the first pass waits") { CornerArrivals.shared.waiterCount == 1 }
        let second = startSwitch(to: "1")
        try await until("two is sent back") { log.count("ask two") == 2 }
        two.gated.isAnswering = true
        try await first.value
        try await second.value
        try await settle()
        #expect(one.isOnScreen && !two.isOnScreen && !one.isHiddenInCorner && two.isHiddenInCorner)
        #expect(log.count("moved two") == 1) // Only the way back: it never flashed up

        try await show("2")
        #expect(two.isOnScreen && !one.isOnScreen)
    }

    @Test func comingBackWhileTheOldWindowIsBeingHiddenKeepsItOnScreen() async throws {
        defer { finish() }
        let one = window("one", on: "1"), two = window("two", on: "2")
        try await show("2"); try await show("1")

        one.gated.isAnswering = false // Hiding starts with reading its frame
        let first = startSwitch(to: "2")
        try await until("hiding has started") { log.has("read one") }
        let second = startSwitch(to: "1")
        try await until("two is parked again") { log.count("moved two") == 2 }
        one.gated.isAnswering = true
        try await first.value
        try await second.value
        try await settle()
        #expect(one.isOnScreen && !one.isHiddenInCorner && !two.isOnScreen)
    }

    // MARK: - Windows that never leave the corner

    enum Gone: CaseIterable { case closed, minimized, appHidden, nativeFullscreen }

    @Test(arguments: Gone.allCases)
    func aWindowThatIsGoneIsNotWaitedFor(_ gone: Gone) async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        let pass = startSwitch(to: "b")
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }

        let workspace = Workspace.get(byName: "b")
        switch gone {
            case .closed: new.unbindFromParent()
            case .minimized: new.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            case .appHidden: new.bind(to: workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            case .nativeFullscreen: new.enterNativeSpace(on: workspace)
        }
        try await ends(Task { @MainActor in try await layoutWorkspaces() }) // The refresh that noticed it
        try await ends(pass)
        try await settleOnly(old)
        #expect(!old.isOnScreen)
        if new.isBound { new.unbindFromParent() }
    }

    @Test func aWindowOfAHiddenAppIsNotWaitedFor() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.bind(to: Workspace.get(byName: "b").macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        new.gated.isAnswering = false
        try await ends(startSwitch(to: "b"))
        try await settleOnly(old)
        #expect(!old.isOnScreen && !log.has("ask new"))
    }

    @Test func aWindowThatStaysInItsCornerIsNotWaitedFor() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.ignoresFrames = true
        try await ends(startSwitch(to: "b")) // It took the frame and stayed: no reason to wait for the limit
        try await settle()
        #expect(!old.isOnScreen)
    }

    /// iPhone Mirroring moves itself back a little when parked. It stays there while other workspaces switch.
    @Test func aParkedWindowThatPushedBackIsLeftAloneDuringASwitch() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b"), mirroring = window("mirroring", on: "c", floating: true)
        try await show("c"); let home = mirroring.rect
        try await show("b"); try await show("a")
        let parked = mirroring.rect
        mirroring.rect = Rect(topLeftX: parked.minX - 17, topLeftY: parked.minY - 77, width: parked.width, height: parked.height)
        let settled = mirroring.rect

        new.gated.isAnswering = false
        let pass = startSwitch(to: "b")
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        new.gated.isAnswering = true
        try await pass.value
        try await layoutWorkspaces()
        try await settle()
        #expect(!log.has("ask mirroring") && mirroring.rect.topLeftCorner == settled.topLeftCorner && !old.isOnScreen)

        try await show("c")
        #expect(mirroring.rect.topLeftCorner == home.topLeftCorner)
    }

    // MARK: - Displays and pausing

    private func useTwoDisplays() {
        unsafe testMonitorInfos = [
            makeTestMonitorInfo(id: 1, name: "Left", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)),
            makeTestMonitorInfo(id: 2, name: "Right", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)),
        ]
        rearrangeMonitorsForTests()
        config.workspaceToMonitorForceAssignment = Dictionary(uniqueKeysWithValues: ["r1", "r2"].map { ($0, [.pattern("Right")!]) })
        Workspace.forceAssignWorkspaces()
    }

    @Test func switchingOnOneDisplayLeavesTheOtherAlone() async throws {
        defer { finish() }
        useTwoDisplays()
        let left = window("left", on: "a"), right1 = window("right1", on: "r1"), right2 = window("right2", on: "r2")
        try await show("a"); try await show("r2"); try await show("r1")
        #expect(left.isOnScreen && right1.isOnScreen && !right2.isOnScreen)
        let before = left.rect

        right2.gated.isAnswering = false
        let pass = startSwitch(to: "r2")
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        #expect(right1.isOnScreen && left.rect.topLeftCorner == before.topLeftCorner)
        right2.gated.isAnswering = true
        try await pass.value
        try await settle()
        #expect(!left.isHiddenInCorner && left.rect.topLeftCorner == before.topLeftCorner)
        #expect(right2.isOnScreen && !right1.isOnScreen)
    }

    @Test func aDisplayUnpluggedDuringTheWait() async throws {
        defer { finish() }
        useTwoDisplays()
        let left = window("left", on: "a"), right1 = window("right1", on: "r1"), right2 = window("right2", on: "r2")
        try await show("a"); try await show("r2"); try await show("r1")

        right2.gated.isAnswering = false
        let pass = startSwitch(to: "r2")
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: "Left", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))]
        rearrangeMonitorsForTests()
        let refresh = Task { @MainActor in try await layoutWorkspaces() }
        right2.gated.isAnswering = true
        try await pass.value
        try await refresh.value
        try await layoutWorkspaces()
        try await settle()
        for window in [left, right1, right2] {
            #expect(window.isOnScreen == (window.nodeWorkspace?.isVisible == true), "\(window.label)")
        }
        #expect([left, right1, right2].count { $0.isOnScreen } == 1)
    }

    @Test func pausingDuringTheWaitHidesNothing() async throws {
        defer { finish() }
        let old = window("old", on: "a"), new = window("new", on: "b")
        try await show("b"); try await show("a")
        new.gated.isAnswering = false
        let pass = startSwitch(to: "b")
        try await until("the pass waits") { CornerArrivals.shared.waiterCount == 1 }
        TrayMenuModel.shared.isEnabled = false
        try await layoutWorkspaces() // `enable off` unhides everything
        try await ends(pass)
        new.gated.isAnswering = true
        try await settle()
        #expect(old.isOnScreen && new.isOnScreen && !old.isHiddenInCorner && !new.isHiddenInCorner)
    }

    // MARK: - Frames

    @Test func onlyTheSameUnfinishedMoveIsKept() async throws {
        defer { finish() }
        let window = window("w", on: "a")
        window.gated.isAnswering = false
        let size = CGSize(width: 300, height: 200)
        window.setAxFrame(Point(x: 1, y: 1), size)
        window.setAxFrame(Point(x: 1, y: 1), size)
        #expect(log.count("ask w") == 1)
        window.setAxFrame(Point(x: 2, y: 1), size)
        #expect(log.count("ask w") == 2)
        window.gated.isAnswering = true
        try await settle()
        #expect(log.count("moved w") == 1 && window.rect.topLeftX == 2)
        // The app may have moved the window since: a finished move is sent again
        window.setAxFrame(Point(x: 2, y: 1), size)
        #expect(log.count("ask w") == 3)
    }

    // MARK: - Workspaces pinned to a display

    @Test func pinnedWorkspacesAlreadyInPlaceKeepTheirOrderOfUse() {
        useTwoDisplays()
        let names = ["r1", "r2", "r3", "r4", "r5"]
        config.workspaceToMonitorForceAssignment = Dictionary(uniqueKeysWithValues: names.map { ($0, [.pattern("Right")!]) })
        let workspaces = names.map { Workspace.get(byName: $0) }
        Workspace.forceAssignWorkspaces()
        for name in ["r3", "r5", "r1", "r4", "r2"] { #expect(Workspace.get(byName: name).focusWorkspace()) }
        let container = workspaces[0].parent!
        let children = container.children, used = Array(container._mruChildren)
        #expect((used.first as? Workspace)?.name == "r2")
        for _ in 0 ..< 3 { Workspace.forceAssignWorkspaces() }
        #expect(container.children == children && Array(container._mruChildren) == used)

        // One that is somewhere else still moves
        config.workspaceToMonitorForceAssignment["r3"] = [.pattern("Left")!]
        Workspace.forceAssignWorkspaces()
        #expect(workspaces[2].workspaceMonitorInfo.name == "Left")
    }

    // MARK: - Lists for the menu bar

    @Test func readingTheListsSendsNoFramesAndRunsNothingElse() async throws {
        defer { finish() }
        let window = window("w", on: "a")
        try await show("a")
        let json = try #require(await workspaceMenuList(["list-windows", "--all", "--json", "--format", "%{window-id} %{workspace}"]))
        let list = try #require(try JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        #expect(list.count == 1 && list[0]["workspace"] as? String == "a" && list[0]["window-id"] as? Int == Int(window.windowId.rawId))
        #expect(await workspaceMenuList(["list-workspaces", "--all", "--json", "--format", "%{workspace}"]) != nil)
        #expect(await workspaceMenuList(["workspace", "b"]) == nil && globalFocus.workspace.name == "a")
        #expect(await workspaceMenuList(["list-windows", "--nonsense"]) == nil)
        #expect(log.all.isEmpty)
        TrayMenuModel.shared.isEnabled = false
        #expect(await workspaceMenuList(["list-workspaces", "--all"]) == nil)
    }
}
