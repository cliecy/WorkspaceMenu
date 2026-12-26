import AppKit
import Common
import DefiMacOS
import Foundation
@testable import AppBundle

// The engine on the fake Mac. Everything that decides something is the app's own code: commands and sessions, the tree,
// `RefreshOwner`, `FocusOwner`, `SwitchDriver` with its owner, the writers, `WindowSight`, native tabs, dragging and the
// observers. What is here only stands where the app calls Accessibility or AppKit, and says for which place of the app it does.

/// What the judge has to know from inside a program.
@MainActor
protocol SwitchUnderTest: AnyObject {
    /// Called right before and after the body of a command, with the number of its press. Afterwards the tree says what the user wants.
    var willRun: ((String, _ press: Int?) -> Void)? { get set }
    /// It was paused, or hadn't resumed yet. The key went to the app in front.
    var hasIgnored: ((String) -> Void)? { get set }
    var hasRun: ((String, _ press: Int?) -> Void)? { get set }
    /// In the body of a command: the close button of this window is pressed.
    var closes: ((UInt32) -> Void)? { get set }
    var hasQuit: Bool { get }
    /// What is not finished. Nothing, once everything has come to rest.
    var waiting: [String] { get }
    /// What it knows of this window, for the trace.
    func knows(of window: UInt32) -> String
}

/// Faults that somebody could have put into a part, to see that the judge finds them. They begin once the judge watches.
struct Sabotage {
    /// Between a writer and its app.
    var app: (FakeApp) -> any WriterApp = { $0 }
    /// Between the engine and macOS, when an app or our own empty desktop (nil) is to come to the front.
    var activate: @MainActor (_ engine: EngineOnMac, _ app: FakeApp?, _ goOn: @escaping () -> Void) -> Void = { _, _, goOn in goOn() }
    /// At the end of the body of a command.
    var hasRun: @MainActor (_ engine: EngineOnMac, _ command: String) -> Void = { _, _ in }
    /// The window that `close` is for.
    var closes: @MainActor (_ engine: EngineOnMac, _ window: UInt32) -> UInt32 = { $1 }
    /// Whether the app ends together with this window. The engine says that it does, or that it doesn't.
    var ends: @MainActor (_ window: UInt32, _ word: Bool) -> Bool = { $1 }
    /// What is left of the file after a restart.
    var restores: (SavedArrangement?) -> SavedArrangement? = { $0 }
    /// What an app calls its window.
    var kind: @MainActor (_ window: UInt32) -> AxUiElementWindowType = { _ in .window }
    /// Where the pointer goes when the engine wants it somewhere. Nil: it stays.
    var pointer: (CGPoint) -> CGPoint? = { $0 }
    /// What macOS says when it is asked whether a window is on any Space.
    var isOnASpace: @MainActor (_ window: FakeWindow, _ truth: Bool) -> Bool = { $1 }
    /// What the engine wants to have up beside a scrolling row, and what was up before.
    var pictures: @MainActor (_ new: [RowPicture], _ before: [RowPicture]) -> [RowPicture] = { new, _ in new }
    /// Whether the program believes that it may take pictures, and whether macOS gives a new one when it is asked for this many of them.
    var mayTakePictures: @MainActor (_ truth: Bool) -> Bool = { $0 }, takesPicture: @MainActor (_ number: Int) -> Bool = { _ in true }
}

/// The engine's state is global, so there is one of these at a time, from `init` to `finish`. In between nothing may wait with
/// `await`: a run is one plain function.
@MainActor
final class EngineOnMac: FakeMacProgram, SwitchUnderTest {
    let mac: FakeMac
    let sabotage: Sabotage
    private(set) var apps: [Int32: EngineApp] = [:]
    var willRun: ((String, Int?) -> Void)?, hasRun: ((String, Int?) -> Void)?, hasIgnored: ((String) -> Void)?, closes: ((UInt32) -> Void)?
    private(set) var hasQuit = false
    private let appCenter = NotificationCenter(), workspaceCenter = NotificationCenter()

    init(_ mac: FakeMac, gaps: Gaps = .zero, _ sabotage: Sabotage = Sabotage()) {
        (self.mac, self.sabotage) = (mac, sabotage)
        motion = mac.habits.covers == .none && !mac.habits.glides ? nil : MotionOnMac(mac)
        pictures = PicturesOnMac(mac, sabotage)
        mac.main.takesTasks()
        setUpWorkspacesForTests()
        TrayMenuModel.shared.isEnabled = true
        // As in the app. No callback starts a program here.
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.defaultRootContainerOrientation = .auto
        config.automaticallyUnhideMacosHiddenApps = mac.habits.unhidesApps
        config.onFocusChanged = mac.habits.pointerFollows == .window ? parseCommand("move-mouse window-lazy-center").cmdOrDie : .empty
        config.onFocusedMonitorChanged = mac.habits.pointerFollows == .display ? parseCommand("move-mouse monitor-lazy-center").cmdOrDie : .empty
        workspaceMenuMovePointer = { [mac] point in
            if let point = sabotage.pointer(point) { mac.putPointer(at: point) }
            return true
        }
        config.onWindowDetected = mac.habits.sends.sorted { $0.key < $1.key }.map { app, workspace in
            WindowDetectedCallback(matcher: .legacy(LegacyWindowDetectedCallbackMatcher(appId: "fake.\(app)")), rawRun: parseCommand("move-node-to-workspace \(workspace)").cmdOrDie)
        }
        config.execOnWorkspaceChange = []
        config.workspaceToMonitorForceAssignment = mac.habits.binds.mapValues { [.pattern("^Display \($0)$")!] }
        config.gaps = gaps
        currentlyManipulatedWithMouseWindowId = nil
        workspaceMenuSwitchRequested = nil
        resetClosedWindowsCache()
        CloseHides.shared.reset()

        makeRowDisplayLink = { [mac] in LinkOnMac(mac, $0, $1) }
        swipesPictures = mac.habits.swipesPictures
        RowFill.shared = RowFill(pictures)
        displaysClipWindows = { [mac] in mac.habits.hasSeparateSpaces ?? true }

        let clock = mac.clock, main = mac.main
        unsafe EngineTime.soon = { main.post("soon", $0) }
        EngineTime.current = EngineTime(now: { clock.instant }, sleep: { [unowned self] in await sleep(until: clock.time(of: $0)) })
        takeDisplays()
        rearrangeMonitorsForTests()
        check(Workspace.get(byName: "1").focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces()

        config.focusFollowsMouse.enabled = mac.habits.focusFollowsPointer
        resetHoverForTests()
        PointerLookup.shared.look = { [mac] point, tell in
            guard let window = mac.window(at: CGPoint(x: point.x, y: point.y)) else { return mac.main.post("pointer") { tell(.nothing) } }
            let app = window.app, id = window.id
            app.thread.run {
                let sight: PointerSight = if case .answer(true) = app.readAtPointer(limit: .seconds(1)) { .window(id) } else { .unknown }
                mac.main.post("pointer") { tell(sight) }
            }
        }
        mac.handMoves = { [unowned self] in handMoves($0, $1) }
        mac.moveHand(isDown: false)
        appForTests = FrontOnMac(self)
        nativeTabsServerForTests = tabs
        WindowPermission.shared.ask = { [mac] in mac.isPermitted }
        WindowPermission.shared.askApps = { [mac] in mac.isPermitted }
        WindowPermission.shared.registered = { [unowned self] in Set(apps.keys) }
        workspaceMenuHoldDesktop = { [unowned self] in heldDisplay = UInt32($0); return true }
        workspaceMenuDesktopHasKeyboard = { [mac] in mac.toldFront == myPid }
        FocusOwner.shared.activate = { [unowned self] in activate(pid: $0) }
        FocusOwner.shared.insist = { [unowned self] in insist(pid: $0) }
        FocusOwner.shared.comeForward = { [unowned self] in comeForward(isRepeated: $0) }
        FocusOwner.shared.withdraw = { [unowned self] in raising = nil }
        FocusOwner.shared.appInFront = { [mac] in mac.toldFront }
        FocusOwner.shared.app = { [unowned self] in apps[$0] }
        FocusOwner.shared.isNoApp = { [mac] pid in pid != myPid && !mac.apps.contains { $0.pid == pid } }
        FocusOwner.shared.isNewApp = { [mac] pid in mac.apps.first { $0.pid == pid }?.startedAt.map { mac.clock.now - $0 < 10_000.ms } ?? false }
        FocusOwner.shared.isCommandDown = { [mac] in mac.keyboard.isCommandDown }
        FocusOwner.shared.sinceShortcut = { [mac] in mac.keyboard.keyAt.map { .microseconds(mac.clock.now - $0) } ?? .zero }
        FocusOwner.shared.windows = { [mac] tell in
            let numbers = mac.isListReadable ? Set(mac.windows.values.filter { $0.place != .closed }.map(\.id)) : nil
            mac.clock.after(mac.main.least == 0 ? 0 : mac.pick(1.ms ... 5.ms)) { mac.main.post("all windows") { tell(numbers) } }
        }
        SwitchDriver.shared = SwitchDriver(outside)
        GlobalObserver.apps = { [unowned self] in Array(apps.values) }
        GlobalObserver.observe(app: appCenter, workspace: workspaceCenter)
        mac.program = self
        if mac.trace.isOn { traces() }
    }

    /// `initAppBundle`, once the windows are in the tree.
    func start() {
        RefreshOwner.shared.source = source
        begins("the start") { try await runLightSession(.startup, .forceRun) {} }
    }

    /// What would be in the file if it was written now.
    func save() -> SavedArrangement? {
        SavedPlaces.shared.displayUUIDs = displayUUIDs
        return SavedArrangement.decode(workspaceMenuArrangement().encoded())
    }

    private var displayUUIDs: () -> [(origin: CGPoint, uuid: String)] { { [mac] in mac.toldDisplays.map { ($0.frame.origin, "display \($0.id)") } } }

    /// `initAppBundle` once more: nobody has told it of any window, and it has only what was saved.
    func startsAgain(from saved: SavedArrangement?) {
        for app in mac.apps where !app.isKnownToHaveEnded && !app.isStarting { takes(app) }
        workspaceMenuRestore(sabotage.restores(saved), sameSession: true)
        SavedPlaces.shared.displayUUIDs = displayUUIDs
        SavedPlaces.shared.isRunning = { [mac] pid in mac.apps.contains { $0.pid == pid && !$0.isKnownToHaveEnded } }
        SavedPlaces.shared.startingApps = { [] }
        begins("the start") { [self] in
            showFirstWorkspaces()
            await RefreshOwner.shared.start(source)
            try await runLightSession(.startup, .forceRun) { try await layoutAtStartup() }
        }
    }

    /// The monitor for `.mouseMoved` hears nothing while a button is down, and nothing that goes to our own app.
    private func handMoves(_ isDown: Bool, _ at: CGPoint) {
        let before = unsafe mouseForTests, point = Point(x: at.x, y: at.y)
        unsafe mouseForTests = (isDown, point)
        // A picture beside the row is a window of ours. It hears what no monitor does
        if !isDown, before?.isLeftButtonDown == false, before?.location != point, mac.rowView(at: at) != nil { return mac.main.post("pointer") { [pictures] in pictures.onMove?(at) } }
        if !mac.habits.focusFollowsPointer || isDown || before?.isLeftButtonDown != false || before?.location == point || mac.toldFront == myPid { return }
        mac.main.post("pointer") { mouseMoved(to: point, whatIsAt: PointerLookup.shared.whatIsAt) }
    }

    /// Nothing of this run may reach the next one.
    func finish() {
        workspaceMenuMovePointer = { _ in true } // What still runs must never move the real pointer of this Mac
        makeRowDisplayLink = { _, _ in nil }
        swipesPictures = false
        RowFill.shared.end()
        RowFill.shared = RowFill(FakeRowPictures(isAllowed: false))
        pictures.finish()
        (config.onFocusChanged, config.onFocusedMonitorChanged, config.focusFollowsMouse.enabled) = (.empty, .empty, false)
        resetHoverForTests() // Before the sleepers wake: it looks again and again
        mac.program = nil
        mac.watcher = nil
        RefreshOwner.shared.reset()
        if !hasQuit { SwitchDriver.shared.askForQuit([:]) } // Whoever waits for it goes on
        isOver = true
        for sleeper in Array(sleepers.values) { sleeper.wake() }
        motion?.finish()
        for app in mac.apps { app.thread.finish() }
        mac.main.endsEverything()
        mac.main.leavesTasks()

        SwitchDriver.trace = nil
        TrayMenuModel.shared.isEnabled = true
        appForTests = nil
        nativeTabsServerForTests = nil
        WindowPermission.shared = WindowPermission(refused: .shared)
        GlobalObserver.apps = GlobalObserver.realApps
        workspaceMenuHoldDesktop = nil
        workspaceMenuDesktopHasKeyboard = nil
        currentlyManipulatedWithMouseWindowId = nil
        unsafe mouseForTests = mouseAtRest
        EngineTime.current = .real
        unsafe EngineTime.soon = EngineTime.realSoon
        RefreshOwner.shared.reset()
        FocusOwner.shared.reset()
        SwitchDriver.shared = SwitchDriver(.none)
        NativeTabs.shared.reset()
        for node in Workspace.all.flatMap(\.children) + macosMinimizedWindowsContainer.children + macosPopupWindowsContainer.children { node.unbindFromParent() }
        check(MacApp.allAppsMap.isEmpty && MacWindow.allWindowsMap.isEmpty, "The fake Mac reached the real one")
    }

    // MARK: Time

    private final class Sleeper: @unchecked Sendable {
        var goesOn: CheckedContinuation<Void, Never>?
        var event: MacClock.Event?
        private var isAwake = false

        func waits(_ continuation: CheckedContinuation<Void, Never>) { if isAwake { continuation.resume() } else { goesOn = continuation } }
        func wake() {
            isAwake = true
            event?.cancel()
            goesOn?.resume()
            goesOn = nil
        }
    }

    private var sleepers: [ObjectIdentifier: Sleeper] = [:]
    private var isOver = false

    /// `Task.sleep`, a little late as always.
    private func sleep(until time: Micro) async {
        if isOver { return mac.clock.skip(to: time) } // Whoever waits for this time in a loop has to get there
        let sleeper = Sleeper(), id = ObjectIdentifier(sleeper)
        sleepers[id] = sleeper
        sleeper.event = mac.clock.at(time + (mac.main.least == 0 ? 0 : mac.pick(0 ... 1.ms))) { sleeper.wake() }
        await withTaskCancellationHandler { await withCheckedContinuation { sleeper.waits($0) } } onCancel: { sleeper.wake() }
        sleepers[id] = nil
    }

    // MARK: Windows and apps

    func window(_ id: UInt32) -> Window? { Window.all.first { $0.number == id } }

    /// Everything that was there when the engine started. `RefreshOwner.start` would sort the windows by display only.
    func takes(_ fake: FakeWindow, on workspace: String, isFree: Bool) {
        let app = takes(fake.app)
        app.knows(fake.id)
        app.add(fake.id, on: Workspace.get(byName: workspace), size: fake.own.size, isFree: isFree)
    }

    @discardableResult
    func takes(_ fake: FakeApp) -> EngineApp {
        if let known = apps[fake.pid] { return known }
        let app = EngineApp(fake, self)
        apps[fake.pid] = app
        return app
    }

    /// `MacApp.windows(of:)`
    private func windows(of pid: Int32) async throws -> AppWindows {
        if let app = apps[pid] { return try await app.windows() }
        guard let fake = mac.app(pid) else { return .has([:]) } // The Finder, and our own
        if fake.isKnownToHaveEnded { return .quit }
        return try await meets(pid)?.windows() ?? .silent
    }

    /// `MacApp.getOrRegister`. An app that has just been started is asked what it is, and to tell us what happens in it. Nil: it says nothing yet. Whoever
    /// asks meanwhile waits for the same answer.
    fileprivate func meets(_ pid: Int32) async throws -> EngineApp? {
        if let app = apps[pid] { return app }
        guard let fake = mac.app(pid), !fake.isKnownToHaveEnded else { return nil }
        try checkCancellation(.cancellable)
        if meeting[pid] != nil {
            await withCheckedContinuation { meeting[pid]!.append($0) }
            return apps[pid]
        }
        meeting[pid] = []
        let early = Early()
        let answers = try? await fake.thread.ask(.nonCancellable) { _ in
            for _ in 0 ..< 4 { guard case .answer = fake.readRole(limit: EngineApp.limit) else { return false } }
            fake.listener = { early.notices.append(($0, $1)) }
            return true
        }
        if answers == true, !isOver {
            let app = takes(fake)
            for (notice, window) in early.notices { app.heard(notice, about: window) }
        }
        for goOn in meeting.removeValue(forKey: pid) ?? [] { goOn.resume() }
        return apps[pid]
    }

    private var meeting: [Int32: [CheckedContinuation<Void, Never>]] = [:]

    /// What an app says between its answer and the moment when the main thread has heard of that.
    private final class Early: @unchecked Sendable { var notices: [(String, UInt32)] = [] }

    /// `RefreshSource.live`
    private var source: RefreshSource {
        RefreshSource(
            apps: { [mac] in Set(mac.apps.filter { !$0.isKnownToHaveEnded }.map(\.pid)).union(Window.all.map(\.app.pid)) },
            ask: { [unowned self] in try await windows(of: $0) },
            register: { [unowned self] id, pid in try await apps[pid]?.register(UInt32(id.rawId)) },
            isAway: { [mac] in mac.isLocked },
        )
    }

    /// Other programs have windows, too: the Finder's desktop, for example. So a list without any of ours isn't empty.
    private static let foreign = UInt64(UInt32.max)
    /// `NativeTabsServer.live`. It is asked once in each pass, so the pass takes its time here.
    private var tabs: NativeTabsServer {
        NativeTabsServer(
            shown: { [mac, sabotage] in
                mac.main.spend(mac.pick(mac.habits.thinks))
                var shown = Set(mac.windows.values.filter { sabotage.isOnASpace($0, $0.stillSeen ?? (($0.place == .desktop || $0.place == .fullscreen) && !$0.app.isHidden)) }.map { UInt64($0.id) })
                shown.insert(Self.foreign)
                for window in mac.bubbles.keys { shown.insert(UInt64(FakeMac.bubbles + window)) }
                if mac.habits.drawsFrames { for window in mac.windows.values where window.isOnScreen { shown.insert(UInt64(FakeMac.frames + window.id)) } }
                return shown
            },
            frames: { [mac] ids in
                Dictionary(uniqueKeysWithValues: ids.compactMap { id in mac.windows[UInt32(id.rawId)].flatMap { $0.place == .closed ? nil : (id, $0.shown) } })
            },
            now: { [mac] in TimeInterval(mac.clock.now) / 1_000_000 },
            windows: { [mac] pid in
                var windows = Dictionary(uniqueKeysWithValues: mac.windows.values.filter { $0.app.pid == pid && ($0.place != .closed || $0.stillSeen != nil) }
                    .map { (OpaqueWindowId(UInt64($0.id)), (frame: $0.shown, isOnScreen: $0.stillSeen ?? $0.isOnScreen)) })
                if mac.apps.contains(where: { $0.pid == pid && $0.traits.hasHiddenWindow }) { windows[OpaqueWindowId(9_000_000 + UInt64(pid))] = (CGRect(x: 10, y: 10, width: 600, height: 400), false) }
                for window in mac.windows.values where window.app.pid == pid { if let frame = mac.bubble(over: window) { windows[OpaqueWindowId(UInt64(FakeMac.bubbles + window.id))] = (frame, true) } }
                return windows
            },
        )
    }

    /// `SwitchDriver.Outside.live`
    private var outside: SwitchDriver.Outside {
        var outside = SwitchDriver.Outside(
            list: mac.list,
            writer: { ($0.app as? EngineApp)?.writer },
            writers: { [unowned self] in apps.sorted { $0.key < $1.key }.map(\.value.writer) },
            strayWriter: { [unowned self] in apps[$1]?.writer },
            askSize: { window, answer in
                Task.startUnstructured { @MainActor in answer(try? await (window.app as? EngineApp)?.frame(of: window.number, .nonCancellable)?.size) }
            },
        )
        SwitchMotion.style = mac.habits.covers != .none && !(mac.habits.swipesPictures && mac.habits.glides) ? .slide : mac.habits.glides ? .soft : .off
        SwitchMotion.reducesMotion = { [mac] in mac.habits.reducesMotion }
        if let motion { outside.motion = { $0.makeMotion(host: motion, blur: NoBlur()) } }
        return outside
    }

    /// Pictures between two workspaces. Nil: the user has switched them off.
    let motion: MotionOnMac?
    let pictures: PicturesOnMac

    // MARK: The front

    /// The writer's number of the raise that an activation waits for, as in `MacApp`.
    private var raising: (app: EngineApp, number: Int)?
    private var heldDisplay: UInt32 = 1

    /// `MacApp.nativeFocus`
    fileprivate func focus(_ window: EngineWindow, raise: Bool) {
        raising = nil
        let app = window.engineApp
        if !raise, globalUnsortedMonitorInfos.count == 1, Window.all.count(where: { $0.app === app }) == 1 { return activate(app.fake) }
        let number = app.writer.raise(window.number)
        raising = (app, number)
        Task.startUnstructured { @MainActor [self] in
            await EngineTime.current.sleep(EngineTime.current.now() + MacApp.raiseLimit)
            raised(number, by: app)
        }
    }

    /// `MacApp.raised`
    fileprivate func raised(_ number: Int, by app: EngineApp) {
        guard let raising, raising.number == number, raising.app === app else { return }
        self.raising = nil
        activate(app.fake)
    }

    private func activate(pid: Int32) {
        if let app = apps[pid] { activate(app.fake) }
    }

    /// `FocusOwner.realInsist`
    private func insist(pid: Int32) {
        guard let app = apps[pid]?.fake else { return }
        sabotage.activate(self, app) { app.comesForward() }
    }

    /// `OwnFront.come`
    private func comeForward(isRepeated: Bool) {
        let display = heldDisplay
        sabotage.activate(self, nil) { [mac] in
            if mac.habits.takesUserRequests {
                mac.activateProgram(on: display, asUser: true)
                if !isRepeated { return }
            }
            mac.activateProgram(on: display, asUser: false)
            mac.main.post("comes forward") { mac.activateProgram(on: display, asUser: false) }
        }
    }

    /// `NSRunningApplication.comeToFront`
    private func activate(_ app: FakeApp) {
        sabotage.activate(self, app) { [mac] in mac.activate(app) }
        FocusOwner.shared.activated(app.pid)
    }

    // MARK: What macOS tells

    private func takeDisplays() { unsafe testMonitorInfos = mac.toldDisplays.map(DisplayOnMac.init) }

    func displaysChanged() {
        takeDisplays()
        appCenter.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func workspace(_ notice: Notification.Name, _ app: Int32?) {
        workspaceCenter.post(name: notice, object: nil, userInfo: app.map { [NSWorkspace.applicationUserInfoKey: RunningOnMac($0)] })
    }

    /// `GlobalObserver.initObserver`: com.apple.screenIsLocked
    func locked() { SwitchDriver.shared.locked() }

    /// `DesktopWindow.becomeKey`
    func desktopGotKeyboard() { workspaceMenuDesktopGotKeyboard() }

    /// `GlobalObserver.initObserver`: leftMouseDown
    func buttonDown(on window: UInt32?, isMenu: Bool) {
        pressedDesktop = false
        SwitchDriver.shared.pressed()
        leftButtonWentDown(on: window.flatMap { self.window($0) })
        if TrayMenuModel.shared.isEnabled { FocusOwner.shared.clicked(window.flatMap { self.window($0) }, isMenu: isMenu, number: window) }
    }

    func wallpaperDown() {
        buttonDown(on: nil, isMenu: false)
        pressedDesktop = true
    }

    private var pressedDesktop = false

    /// `GlobalObserver.modifiersChanged`
    func commandChanged(isDown: Bool, at time: Micro) {
        guard TrayMenuModel.shared.isEnabled else { return }
        FocusOwner.shared.commandChanged(isDown: isDown, ago: .microseconds(mac.clock.now - time))
        if isDown { FocusOwner.shared.pressed(isCommand: true) }
    }

    /// `GlobalObserver.initObserver`: leftMouseUp
    func buttonUp() {
        SwitchDriver.shared.released()
        leftButtonWentUp()
        let token: RunSessionGuard? = .isServerEnabled, startedOnDesktop = pressedDesktop
        begins("button up") {
            try await resetManipulatedWithMouseIfPossible()
            guard let token else { return }
            let point = mouseLocation, clicked = point.monitorApproximation
            if startedOnDesktop, isDesktopClick(point, monitor: clicked.rect, visible: clicked.visibleRect, menuBarHeight: 24), clicked.visibleWorkspace != globalFocus.workspace {
                _ = try await runLightSession(.globalObserverLeftMouseUp, token) { clicked.visibleWorkspace.focusWorkspace() }
            } else {
                RefreshOwner.shared.request(.everything, .globalObserverLeftMouseUp)
            }
        }
    }

    // MARK: Commands

    private var open: [Int: String] = [:]
    private var count = 0

    /// `isHeard`: a key or a button, with a place in the order from now on. A command from outside takes its own when it begins.
    private func begins(_ what: String, isHeard: Bool = false, closes: Bool = false, _ body: @escaping @MainActor () async throws -> Void) {
        count += 1
        open[count] = what
        let run: @MainActor () async throws -> Void = { [self, count] in
            defer { open[count] = nil }
            try await body()
        }
        if isHeard { OrderPlace.run(closes: closes, run) } else { Task.startUnstructured { @MainActor in try await run() } }
    }

    /// `HotKey`: the keys go down, first Option and then the shortcut. While paused nobody listens to it. Commands that only read
    /// come from scripts and over the socket (`runSocketCommand`). `byMouse`: `workspaceMenuRunBinding`, and no key goes down.
    func pressed(_ raw: String) { pressed(raw, press: nil) }
    func pressed(_ raw: String, byMouse: Bool = false, press: Int?) {
        guard TrayMenuModel.shared.isEnabled else { hasIgnored?(raw); return }
        let command = parseCommand(raw).cmdOrDie
        if command.flatten().allSatisfy(\.onlyReads) { return begins(raw) { [self] in await run(command, raw, press) } }
        if !byMouse { FocusOwner.shared.pressed(isCommand: false) }
        let keyAt = byMouse ? nil : FocusOwner.shared.shortcutAt
        begins(raw, isHeard: true, closes: command.closes) { [self] in
            guard TrayMenuModel.shared.isEnabled else { hasIgnored?(raw); return } // Paused meanwhile: then there is no `activeMode`
            FocusOwner.shared.usedShortcut()
            try await FocusTurn.$keyAt.withValue(keyAt) {
                try await runCommandSession(.hotkeyBinding, .forceRun, picksWorkspace: command.picksWorkspace, picksFocus: command.picksFocus, closes: command.closes) { await run(command, raw, press) }
            }
        }
    }

    /// WorkspaceMenu has written another number into the configuration and sends `reload-config`. Not that command itself: it reads a file, and it
    /// sets up shortcuts and the start at login of this Mac.
    func changesGaps(_ points: Int) {
        begins("reload-config") {
            try await runCommandSession(.configAutoReload, .forceRun) {
                config.gaps = Gaps(inner: .init(vertical: points, horizontal: points), outer: .init(left: points, bottom: points, top: points, right: points))
            }
        }
    }

    /// `runSocketCommand`, for one that does something. No key of ours goes down.
    func hearsFromCommandLine(_ raw: String) {
        let command = parseCommand(raw).cmdOrDie
        begins(raw) { [self] in
            try await runCommandSession(.socketServer(command.flatten()[0].args), .forceRun, picksWorkspace: command.picksWorkspace, picksFocus: command.picksFocus, closes: command.closes) { await run(command, raw) }
        }
    }

    private func run(_ command: Shell<any Command>, _ raw: String, _ press: Int? = nil) async {
        willRun?(raw, press)
        _ = await command.run(.defaultEnv, .emptyStdin)
        if isJudged { sabotage.hasRun(self, raw) }
        hasRun?(raw, press)
    }

    /// `UnifiedHost.commit`, after a choice in the panel or in Settings: the host puts its table into the engine and asks for a layout.
    func arranges(_ layouts: [String: WorkspaceMenuTilingLayout], loose: Set<String>) {
        workspaceMenuSetWindowModes(default: .automatic, workspaces: Dictionary(uniqueKeysWithValues: loose.map { ($0, .onDemand) }))
        workspaceMenuSetTilingLayouts(default: .free, workspaces: layouts)
        begins("panel") { if let token: RunSessionGuard = .isServerEnabled { try await runLightSession(.menuBarButton, token) {} } }
    }

    /// Pause and Resume in the panel
    func enable(_ isOn: Bool) {
        let command = parseCommand("enable \(isOn ? "on" : "off")").cmdOrDie
        begins(isOn ? "resume" : "pause") { try await runLightSession(.menuBarButton, .forceRun) { _ = await command.run(.defaultEnv, .emptyStdin) } }
    }

    /// `WindowPlaces.quit` and `workspaceMenuRestoreFramesForQuit`. The main thread waits for the writers, and then the process ends.
    func quit() {
        if hasQuit { return }
        guard let main = mac.toldDisplays.first else { return }
        let frames = WindowPlaces.quitFrames(workspaceMenuWindowPlacements(), fallback: ScreenArea(frame: main.frame, visible: main.area))
        if !frames.isEmpty {
            RefreshOwner.shared.stop()
            SwitchDriver.shared.askForQuit(Dictionary(uniqueKeysWithValues: frames.map { (UInt32($0.key), $0.value) }))
            let open = Open(apps.count)
            for app in apps.values.sorted(by: { $0.pid < $1.pid }) { app.writer.finish(within: .seconds(2)) { open.count -= 1 } }
            mac.main.block(atMost: 2100.ms) { open.count == 0 }
        }
        hasQuit = true
        mac.programEnds()
        mac.main.stops()
        for app in mac.apps { app.thread.finish() }
    }

    /// Only one thread of the fake Mac runs at a time.
    private final class Open: @unchecked Sendable {
        var count: Int
        init(_ count: Int) { self.count = count }
    }

    // MARK: At rest

    var isJudged: Bool { mac.watcher != nil }

    var waiting: [String] {
        if hasQuit { return [] }
        var open = open.sorted { $0.key < $1.key }.map { "session \($0.value)" }
        if !SwitchDriver.shared.isAtRest { open.append("the switch: \(SwitchDriver.shared.waiting)") }
        if !RefreshOwner.shared.isAtRest { open.append("a refresh") }
        if !RowGlides.shared.displays.isEmpty { open.append("a row that glides") }
        if TrayMenuModel.shared.isEnabled, let request = FocusOwner.shared.requests.newest, request.state == .waiting || request.state == .sent { open.append("the focus") }
        for app in apps.values.sorted(by: { $0.pid < $1.pid }) where app.writer.owesFlag && !app.fake.hasEnded { open.append("\(app.fake.name) has not got its flag back") }
        if mac.isRestless { open.append("the main thread, which never comes to an end") }
        return open
    }

    func knows(of window: UInt32) -> String {
        SwitchDriver.shared.state.windows[window].map { "the switch knows of window \(window): \($0)".replacingOccurrences(of: "AppBundle.SwitchOwner.", with: "") } ?? "the switch doesn't know window \(window)"
    }

    /// Tasks that sleep, also those that have nothing to do any more when they wake up.
    var openSleepers: Int { sleepers.count }

    // MARK: For the log of one run

    private func traces() {
        var seen = ""
        SwitchDriver.trace = { [mac] event, actions in
            let text = event.short, isLook = if case .looked = event { true } else { false }
            // It looks a hundred times a second, and mostly nothing has changed
            let actions = actions.filter { action in switch action { case .look, .wake: false; default: true } }
            if case .timer = event, actions.isEmpty { return }
            if !isLook || text != seen || !actions.isEmpty { mac.trace.add("  \(text)") }
            if isLook { seen = text }
            for action in actions { mac.trace.add("    → \(action.short)") }
        }
        mac.main.afterJob = { [mac] in
            var last = ""
            return {
                let now = FocusOwner.shared.requests.newest.map { request in
                    "\(request.target.map { $0 == .desktop ? "the desktop" : "window \($0.window.rawId)" } ?? request.app.map { "app \($0)" } ?? "whatever macOS picks") \(request.state)\(request.isClick ? ", a click" : "")\(request.isRepeated ? ", again" : "")"
                } ?? "nothing"
                if now != last { mac.trace.add("  focus: \(now)") }
                last = now
            }
        }()
    }
}

/// `NSWorkspace.frontmostApplication` is whichever app that is when somebody asks.
private final class FrontOnMac: AbstractApp, @unchecked Sendable {
    let pid: Int32 = -1
    let name: String? = nil, rawAppBundleId: String? = nil, execPath: String? = nil, bundlePath: String? = nil
    private unowned let engine: EngineOnMac

    init(_ engine: EngineOnMac) { self.engine = engine }
    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? { try await engine.meets(engine.mac.toldFront)?.getFocusedWindow(cm) }
}

private final class RunningOnMac: NSRunningApplication, @unchecked Sendable {
    private let number: pid_t
    init(_ number: pid_t) { self.number = number; super.init() }
    override var processIdentifier: pid_t { number }
    override var bundleIdentifier: String? { "fake.\(number)" }
}

/// A display as the engine's own list has it.
struct DisplayOnMac: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }

    init(_ display: FakeMac.Display) {
        monitorAppKitNsScreenScreensId = Int(display.id)
        name = "Display \(display.id)"
        rect = Rect(display.frame)
        visibleRect = Rect(display.area)
        isMain = display.frame.origin == .zero
    }
}

// MARK: - An app

/// `MacApp`
final class EngineApp: AbstractApp, @unchecked Sendable {
    let fake: FakeApp
    private(set) var writer: AppWriter!
    fileprivate unowned let engine: EngineOnMac
    /// Windows that the engine listens to. Only for the app's thread, as in `MacApp`.
    private var known: Set<UInt32> = []

    var pid: Int32 { fake.pid }
    var name: String? { fake.name }
    var rawAppBundleId: String? { "fake.\(fake.name)" }
    var execPath: String? { nil }
    var bundlePath: String? { nil }
    @MainActor var isHidden: Bool { fake.isKnownToBeHidden }
    @MainActor var hasQuit: Bool { fake.isKnownToHaveEnded }
    @MainActor func unhide() { engine.mac.unhideInPlace(fake) }

    @MainActor fileprivate init(_ fake: FakeApp, _ engine: EngineOnMac) {
        (self.fake, self.engine) = (fake, engine)
        writer = AppWriter(app: engine.sabotage.app(fake), thread: fake.thread, isAssisted: { false }, debt: Self.debt(fake)) { [unowned self, pid = fake.pid] news in
            SwitchDriver.hear(news, from: pid)
            if case .ended = news.what { unsafe EngineTime.soon { [weak self] in if let self { engine.raised(news.number, by: self) } } }
        }
        fake.listener = { [unowned self] in heard($0, about: $1) }
    }

    /// A program that has crashed notes nothing any more.
    @MainActor private static func debt(_ fake: FakeApp) -> OwedFlags.Debt {
        let debt = fake.mac.owedFlags.debt(of: .init(pid: fake.pid, started: 1)), thread = fake.thread
        return .init(isOwed: debt.isOwed, note: { if !thread.isOver { debt.note($0) } })
    }

    // MARK: Questions

    /// What `AXUIElementSetMessagingTimeout` is set to.
    fileprivate static let limit = Duration.seconds(1)

    /// Something about one window, in this many calls.
    private func ask(_ id: UInt32, calls: Int = 1) -> AxResult<(place: FakeWindow.Place, frame: CGRect)> {
        var last = AxResult<(place: FakeWindow.Place, frame: CGRect)>.fail
        for _ in 0 ..< calls {
            switch fake.readPlace(id, limit: Self.limit) {
                case .answer(let value): last = .succ(value)
                case .silent: return .timeout
                case .refused, .gone: return fake.mac.isPermitted ? .fail : .timeout
            }
        }
        return last
    }

    /// `AxWindow.new`: what kind of window it is, and five subscriptions.
    private func listen(to id: UInt32) -> ResOrTimeout<UInt32?> {
        if isLeftMouseButtonDown { return .timeout }
        switch ask(id, calls: 6) {
            case .succ:
                known.insert(id)
                return .succ(id)
            case .fail: return .succ(nil)
            case .timeout: return .timeout
        }
    }

    /// `MacApp.getFocusedWindow`
    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let id = try await fake.thread.ask(cm) { [self] _ -> UInt32? in
            guard case .answer(let id?) = fake.readMainWindow(limit: Self.limit) else { return nil }
            return known.contains(id) ? id : listen(to: id).valueOrNilIfTimeout ?? nil
        }
        guard let id else { return nil }
        return try await register(id)
    }

    /// `MacApp.windows` and `readWindows`
    @MainActor fileprivate func windows() async throws -> AppWindows {
        if fake.isKnownToHaveEnded {
            writer.close()
            SwitchDriver.shared.forget(app: pid)
            return .quit
        }
        let inTree = Set(Window.all.filter { $0.app === self }.map(\.number))
        let read = try await fake.thread.ask(.cancellable) { [self] job -> (there: Set<UInt32>, unread: Set<UInt32>)? in
            var listed: [UInt32] = []
            switch fake.readWindows(limit: Self.limit) {
                case .answer(let ids): listed = ids
                case .silent: return nil
                case .refused, .gone: if !fake.mac.isPermitted { return nil }
            }
            let reading = try WindowReading(
                known: Dictionary(uniqueKeysWithValues: known.map { ($0, $0) }),
                listed: listed.map { ($0, ()) },
                inTree: inTree,
                answers: { id in
                    try job.checkCancellation()
                    writer.letPass()
                    return switch ask(id) { case .succ: .succ(id); case .fail: .fail; case .timeout: .timeout }
                },
                add: { id, _ in try job.checkCancellation(); writer.letPass(); return listen(to: id) },
            )
            known = Set(reading.there.keys).union(reading.missing.keys.filter(inTree.contains))
            return (Set(reading.there.keys), reading.unread)
        }
        guard let read else { return .silent }
        func ids(_ numbers: Set<UInt32>) -> Set<OpaqueWindowId> { Set(numbers.map { OpaqueWindowId(UInt64($0)) }) }
        return .has(Dictionary(uniqueKeysWithValues: ids(read.there).map { ($0, .alive) }), missing: ids(inTree.subtracting(read.there).subtracting(read.unread)), unread: ids(read.unread))
    }

    /// `MacWindow.getOrRegister`
    @MainActor fileprivate func register(_ id: UInt32) async throws -> Window? {
        if let window = engine.window(id) {
            if window.isNewSince != nil { try await RefreshOwner.shared.settle(window) }
            return window
        }
        let rect = try await frame(of: id, .cancellable)
        if let window = engine.window(id) { return window }
        let window = EngineWindow(id, self, rect?.size)
        window.bind(to: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        try await RefreshOwner.shared.appeared(window, at: rect)
        return window
    }

    /// `MacApp.getAxUiElementWindowType`
    @MainActor fileprivate func kind(of id: UInt32, _ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType>? {
        let kind: AxUiElementWindowType = fake.mac.windows[id]?.isDialog == true ? .dialog : engine.sabotage.kind(id)
        return try await fake.thread.ask(cm) { [self] _ in
            guard known.contains(id) else { return nil }
            return switch ask(id, calls: 5) {
                case .succ: .succ(kind)
                case .timeout: .timeout
                case .fail: nil
            }
        }
    }

    /// Without asking its app. On a workspace that keeps no layout a window floats, and so does one that its app shows as a dialog. Others are tiled
    /// behind the most recent window.
    @MainActor fileprivate func add(_ id: UInt32, on workspace: Workspace, size: CGSize?, isFree: Bool) {
        let window = EngineWindow(id, self, size)
        if isFree || workspace.floatsByMode {
            window.bindAsFloatingWindow(to: workspace)
            recordNewWindowOrigin(window.windowId, isFree ? .dialog : .modeFloat)
        } else {
            let place = workspace.mostRecentWindowRecursive?.nearestAliveTilingParent()
            window.bind(to: place?.parent ?? workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: place.map { $0.index + 1 } ?? INDEX_BIND_LAST)
            recordNewWindowOrigin(window.windowId, .tiling)
        }
    }

    /// The engine knew this window before the run began.
    func knows(_ id: UInt32) { known.insert(id) }

    @MainActor fileprivate func frame(of id: UInt32, _ cm: CancellationMode) async throws -> Rect? {
        try await fake.thread.ask(cm) { [self] _ in ask(id).valueOrNil.map { Rect($0.frame) } }
    }

    /// `MacApp.getMacosWindowNativeState`. Nil: it hasn't said enough.
    @MainActor fileprivate func state(of id: UInt32, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await fake.thread.ask(cm) { [self] _ in
            switch ask(id).valueOrNil?.place {
                case nil: nil
                case .fullscreen: .nativeFullscreen
                case .dock: .nativeMinimized
                default: .normal
            }
        }
    }

    /// `MacApp.getAxWindowsCount`
    @MainActor fileprivate func windowsCount() async -> Int? {
        try? await fake.thread.ask(.nonCancellable) { [self] _ in
            if case .answer(let ids) = fake.readWindows(limit: Self.limit) { ids.count } else { nil }
        }
    }

    /// `MacApp.hasEnded`
    @MainActor fileprivate func hasEnded(_ id: UInt32, _ cm: CancellationMode) async throws -> Bool {
        try await fake.thread.ask(cm) { [self] _ in
            guard known.contains(id) else { return true }
            if case .fail = ask(id) { return true }
            return ask(id).valueOrNil?.place == .dock
        }
    }

    /// `MacApp.closeAndUnregisterAxWindow`
    fileprivate func close(_ id: UInt32) {
        writer.withdraw(id)
        fake.thread.run { [self] in
            guard known.contains(id), case .succ = ask(id) else { return }
            if case .answer = fake.pressClose(id, limit: Self.limit) { known.remove(id) }
        }
    }

    // MARK: What it says

    /// `refreshObs`, `movedObs` and `resizedObs`. Accessibility calls them on the app's thread. Some notices are the app's, for the others
    /// the engine listens to the window.
    fileprivate func heard(_ notice: String, about id: UInt32) {
        fake.thread.hears { [self, pid] in
            let isAboutApp = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification].contains(notice)
            if isAboutApp, !MacApp.notices.contains(notice) { return }
            if !isAboutApp, !known.contains(id) { return }
            guard notice == kAXMovedNotification || notice == kAXResizedNotification else {
                Task.startUnstructured { @MainActor in RefreshOwner.shared.request(.app(pid), .ax(notice)) }
                return
            }
            Task.startUnstructured { @MainActor [engine] in
                let window = engine.window(id) // `noticedWindow`: the app isn't asked
                if notice == kAXMovedNotification { try await windowMoved(window, of: pid, notice) } else { try await windowResized(window, of: pid, notice) }
            }
        }
    }
}

// MARK: - A window

/// `MacWindow`
final class EngineWindow: Window, @unchecked Sendable {
    let engineApp: EngineApp

    @MainActor fileprivate init(_ id: UInt32, _ app: EngineApp, _ size: CGSize?) {
        engineApp = app
        super.init(id: OpaqueWindowId(UInt64(id)), app, lastFloatingSize: size, parent: NilTreeNode.instance, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        if !isLeftMouseButtonDown, let frame = SwitchDriver.shared.frame(of: self) { return frame }
        return try await askAxRect(cm)
    }
    @MainActor override func askAxRect(_ cm: CancellationMode) async throws -> Rect? { try await engineApp.frame(of: number, cm) }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { try await getAxRect(cm)?.size }
    override func getTitle(_ cm: CancellationMode) async throws -> String { "" }
    @MainActor override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState? { try await engineApp.state(of: number, cm) }
    @MainActor override func getWindowType(_ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType>? { try await engineApp.kind(of: number, cm) }

    @MainActor override func hasEnded() async -> Bool {
        if engineApp.fake.isKnownToHaveEnded || engineApp.isHidden { return true }
        return (try? await engineApp.hasEnded(number, .cancellable)) ?? false
    }

    @MainActor override func isListedAlone() async -> Bool { await engineApp.windowsCount() == 1 && engineApp.engine.mac.tabsCount(number) <= 1 }
    @MainActor override func quitApp() -> Bool {
        let engine = engineApp.engine
        engine.closes?(number)
        // One that asks before it closes a window does so before it quits, too
        if engineApp.fake.traits.asksBeforeClosing { return true }
        if engine.isJudged, !engine.sabotage.ends(number, true) { engineApp.close(number) } else { engine.mac.quits(engineApp.fake) }
        return true
    }

    @MainActor override func closeAxWindow() {
        let engine = engineApp.engine, id = engine.isJudged ? engine.sabotage.closes(engine, number) : number
        guard let window = engine.window(id) as? EngineWindow else { return }
        engine.closes?(id)
        RefreshOwner.shared.closing(window)
        window.engineApp.close(id)
        if engine.isJudged, engine.sabotage.ends(id, false) { engine.mac.quits(window.engineApp.fake) }
    }

    @MainActor override func nativeFocus(raise: Bool) { engineApp.focus(self, raise: raise || inNativeSpace) }
}

extension EngineApp {
    @MainActor fileprivate func focus(_ window: EngineWindow, raise: Bool) { engine.focus(window, raise: raise) }
}

// MARK: - The log

extension SwitchOwner.Event {
    fileprivate var short: String {
        switch self {
            case .wish(let wish):
                let scenes = wish.scenes.sorted { $0.key < $1.key }.map { "display \($0.key) shows \($0.value.workspace) [\($0.value.windows.map { "\($0.window)" }.joined(separator: " "))]" }
                return "wish \(wish.number): \(scenes.joined(separator: ", ")), hidden \(wish.hidden.keys.sorted()), focus \(wish.focus.map { "\($0)" } ?? "-")"
            case .looked(nil): return "looked, and the list is no use"
            case .looked(let frames?): return "looked: " + frames.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.map(FakeMac.text) ?? "-")" }.joined(separator: ", ")
            default: return "\(self)"
        }
    }
}

extension SwitchOwner.Action {
    fileprivate var short: String {
        switch self {
            case .ask(let id, let frame, let sizing, let number): "ask \(number): window \(id) to \(FakeMac.text(frame))\(sizing ? "" : ", the place only")"
            case .park(let id, _, let number): "ask \(number): window \(id) into its corner"
            default: "\(self)"
        }
    }
}
