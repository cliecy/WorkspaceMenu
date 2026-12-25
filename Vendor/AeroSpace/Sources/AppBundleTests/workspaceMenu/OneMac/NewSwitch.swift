import AppKit
import Common
import Foundation
@testable import AppBundle

/// A program that manages the windows of the fake Mac.
@MainActor
protocol SwitchUnderTest: FakeMacProgram {
    var name: String { get }
    var tree: EngineTree { get }
    /// Called right before and after the body of a command. Afterwards the tree says what the user wants.
    var willRun: ((String) -> Void)? { get set }
    var hasRun: ((String) -> Void)? { get set }
    func start() async
    func pause()
    func resume() async
    /// The program ends. It may take a second.
    func quit()
    var hasQuit: Bool { get }
    /// What is not finished. Nothing, once everything has come to rest.
    var waiting: [String] { get }
}

/// The switch of 3.0 on the fake Mac: `FramePlan` → owner → `AppWriter` → apps, and `WindowSight` on the fake window list. All
/// that decides something about a switch is the real code. This is only the wire between the parts.
///
/// Three packages are not here yet, and stand-ins do the least of their work, the same for both owners:
/// - focus: a command first asks the app in front which of its windows has the keys, and one for a workspace waits 20 ms at
///   most. Whatever the user did last counts: an older command that runs late keeps its own focus. Clicks and the Command key
///   tell a person from a late app.
/// - refresh: its numbers, see `Refreshes` below. The focused workspace is always shown (R2).
/// - native tabs: the tab that shows takes the place of the other one at once.
@MainActor
final class NewSwitch: SwitchUnderTest, TreeKeeper {
    let mac: FakeMac
    let tree: EngineTree
    let brain: any SwitchBrain
    var willRun: ((String) -> Void)?, hasRun: ((String) -> Void)?
    private(set) var hasQuit = false
    private(set) var plan: FramePlan?

    private let sight: WindowSight
    private var writers: [Int32: AppWriter] = [:]
    private var number = 0
    private var focusWanted = SwitchTarget.desktop

    var name: String { brain.name }

    init(_ mac: FakeMac, _ tree: EngineTree, _ brain: any SwitchBrain) {
        (self.mac, self.tree, self.brain) = (mac, tree, brain)
        sight = WindowSight(from: mac.list)
        tree.keeper = self
        mac.program = self
    }

    /// The tree is as the test has set it up, and nothing has been asked of any app.
    func start() async { await makeWish(isCommand: true) }

    private var now: Micro { mac.clock.now }
    /// Rounded up: whatever happens within a millisecond is over at its end.
    private var time: Int { (now + 999) / 1000 }
    private var isOn: Bool { TrayMenuModel.shared.isEnabled && !hasQuit }

    // MARK: - The owner

    private var untold: [SwitchNews] = []
    private var isTelling = false

    private func tell(_ news: SwitchNews) {
        untold.append(news)
        if isTelling { return }
        isTelling = true
        defer { isTelling = false }
        while !untold.isEmpty {
            let news = untold.removeFirst()
            mac.trace.add("  \(news.text)")
            for order in brain.step(news, now: time) {
                mac.trace.add("    → \(order)")
                carryOut(order)
            }
        }
    }

    private var timer: MacClock.Event?

    private func carryOut(_ order: SwitchOrder) {
        switch order {
            case .ask(let window, let origin, let size, let number, let isParking): write(window, origin, size, number, isParking: isParking)
            case .focus(let target): focus(target)
            case .dropFocus: focusNumber += 1
            case .look(let windows): look(at: windows)
            case .refresh(nil): refresh()
            case .refresh(let window?): follow(window)
            case .wake(let time):
                timer?.cancel()
                timer = time.map { time in mac.clock.at(max(now, time.ms)) { [self] in timer = nil; mac.main.post("timer") { [self] in tell(.timer) } } }
            case .cover(let display, let number): mac.cover(display) { [self] answer in tell(.cover(display, number: number, isUp: answer == .up)) }
            case .land(let display): landing.insert(display); endCovers()
            case .cancelCover(let display): uncover(display)
        }
    }

    // MARK: Covers

    private var landing: Set<UInt32> = []

    private func uncover(_ display: UInt32) {
        landing.remove(display)
        guard mac.covers[display] != nil else { return }
        mac.uncover(display)
        mac.main.post("lifted") { [self] in tell(.lifted(display)) }
    }

    /// A cover goes once its pictures stand still and the windows are in place. As a net, after 2950 ms.
    private func endCovers() {
        for (display, cover) in mac.covers {
            let isReady = brain.hostEndsCovers ? shown(on: display).allSatisfy(brain.hasArrived) : landing.contains(display)
            if isReady && now >= cover.stillAt || now >= cover.since + 2950.ms { uncover(display); continue }
            let next = isReady ? cover.stillAt : cover.since + 2950.ms
            mac.clock.at(max(next, now + 1)) { [self] in mac.main.post("cover") { [self] in endCovers() } }
        }
    }

    private func shown(on display: UInt32) -> [UInt32] {
        plan?.displays.first { $0.id == display }.map { $0.windows.map(\.window.number) + $0.stays.map(\.window.number) } ?? []
    }

    // MARK: - Frames

    private struct Request {
        let window: UInt32
        var number: Int
        var isPlaced = false
    }

    /// By app and by the writer's number.
    private var requests: [Int32: [Int: Request]] = [:]
    /// When an app last answered for a window.
    private var answeredAt: [UInt32: Micro] = [:]

    private func writer(_ app: FakeApp) -> AppWriter {
        if let writer = writers[app.pid] { return writer }
        let writer = AppWriter(app: app, thread: app.thread, isAssisted: { false }) { [weak self, mac, pid = app.pid] news in
            mac.main.post("answer") { self?.heard(news, pid) }
        }
        writers[app.pid] = writer
        return writer
    }

    private func write(_ window: UInt32, _ origin: CGPoint, _ size: CGSize?, _ number: Int, isParking: Bool) {
        guard let app = tree.windows[window]?.fake.app ?? mac.windows[window]?.app else {
            return mac.main.post("answer") { [self] in tell(.ended(number, .gone, before: nil)) }
        }
        // The home of a tile is its place in the layout
        let isFree = plan?.hidden.first { $0.window.number == window }.map { $0.slot == nil } ?? true
        let key = writer(app).ask(window, WantedFrame(topLeft: Point(x: origin.x, y: origin.y), size: size), isFocused: focusWanted == .window(window), wantsFrameBefore: isParking && isFree)
        if let same = requests[app.pid]?[key] {
            // It joined the one that is open. That one may be half done
            mac.main.post("answer") { [self] in
                tell(.ended(same.number, .replaced, before: nil))
                if same.isPlaced { tell(.placed(number)) }
            }
        }
        requests[app.pid, default: [:]][key] = Request(window: window, number: number, isPlaced: requests[app.pid]?[key]?.isPlaced ?? false)
    }

    private func heard(_ news: WriteNews, _ pid: Int32) {
        if hasQuit { return }
        if raise?.key == news.number, raise?.app.pid == pid, case .ended = news.what { return bringToFront() }
        guard let request = requests[pid]?[news.number] else { return }
        answeredAt[request.window] = now
        switch news.what {
            case .placed:
                requests[pid]![news.number]!.isPlaced = true
                tell(.placed(request.number))
            case .ended(let end, let before):
                requests[pid]![news.number] = nil
                tell(.ended(request.number, end, before: before))
        }
    }

    private func withdraw(_ window: UInt32) { (tree.windows[window]?.fake ?? mac.windows[window]).flatMap { writers[$0.app.pid] }?.withdraw(window) }

    // MARK: Focus

    private var focusNumber = 0
    private var raise: (key: Int, app: FakeApp, number: Int)?

    private func focus(_ target: SwitchTarget) {
        focusNumber += 1
        raise = nil
        switch target {
            case .desktop: mac.activateDesktop(of: UInt32(globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId))
            case .app(let pid): mac.app(pid).map(mac.activate)
            case .window(let window):
                guard let app = tree.windows[window]?.fake.app else { return }
                // The short way brings the app's own last window, so it is only for apps with a single one (F3)
                if tree.windows.values.count(where: { $0.fake.app === app }) == 1 { return mac.activate(app) }
                let number = focusNumber
                raise = (writer(app).raise(window), app, number)
                mac.clock.after(100.ms) { [self] in mac.main.post("focus") { [self] in if raise?.number == number { bringToFront() } } }
        }
    }

    private func bringToFront() {
        guard let raise else { return }
        self.raise = nil
        if raise.number == focusNumber { mac.activate(raise.app) }
    }

    // MARK: Looking

    private var toLook: (isAll: Bool, windows: Set<UInt32>)?
    private var lookAt: MacClock.Event?

    private func look(at windows: Set<UInt32>?) {
        toLook = (toLook?.isAll ?? false || windows == nil, (toLook?.windows ?? []).union(windows ?? []))
        planLook()
    }

    private func planLook() {
        guard toLook != nil, lookAt == nil else { return }
        lookAt = mac.clock.at(max(now, mac.clock.time(of: sight.nextLook))) { [self] in
            mac.main.post("look") { [self] in
                lookAt = nil
                look()
            }
        }
    }

    private func look() {
        guard let wanted = toLook, !hasQuit else { return }
        toLook = nil
        let known = brain.windows
        let ids = (wanted.isAll ? wanted.windows.union(known) : wanted.windows).sorted()
        if ids.isEmpty { return tell(.looked([:], displays: mac.displays.map(\.frame), at: now / 1000)) }
        // Asked for a size and not there yet
        let resizing = Set(requests.values.flatMap(\.values).map(\.window)).union(answeredAt.filter { now - $0.value < 300.ms }.keys)
        let parked = known.filter { mac.windows[$0].map { mac.isOutOfSight($0.shown) } ?? false && !resizing.contains($0) }
        let began = now
        let reading = wanted.isAll ? sight.lookAtAll(and: ids, resizing: resizing) : sight.look(at: ids, witnesses: parked, resizing: resizing)
        for id in sight.sizesToAsk { askSize(id) }
        var windows: [UInt32: CGRect?]?
        if let seen = reading.seenOrNil {
            var all: [UInt32: CGRect?] = [:]
            for id in ids {
                switch seen[id] {
                    case .here(let window): all[id] = .some(window.frame)
                    case .offScreen, .gone: all[id] = .some(nil)
                    case .notAsked, .unclear: break
                }
            }
            windows = all
        }
        tell(.looked(windows, displays: reading.seenOrNil?.displays ?? mac.displays.map(\.frame), at: began / 1000))
        endCovers()
    }

    private func askSize(_ window: UInt32) {
        guard let app = mac.windows[window]?.app else { return }
        app.thread.run { [weak self, mac] in
            let size: CGSize? = if case .answer(let frame) = app.readFrame(window, limit: .seconds(1)) { frame.size } else { nil }
            mac.main.post("size") { self?.sight.appSays(window, size) }
        }
    }

    // MARK: - The plan

    /// What commands want of windows, until they are seen there.
    private var asks: [UInt32: FramePlan.Ask] = [:]
    /// New, or back from somewhere. Not in any plan since.
    private var appearing: Set<UInt32> = []
    /// Where the app itself last said its windows are.
    private var told: [UInt32: CGRect] = [:]

    func wants(_ window: TreeWindow, _ topLeft: Point?, _ size: CGSize?) {
        var ask = asks[window.number] ?? FramePlan.Ask()
        ask.topLeft = topLeft ?? ask.topLeft
        ask.size = size ?? ask.size
        asks[window.number] = ask
    }

    func frame(of window: TreeWindow) async throws -> Rect? {
        let id = window.number
        guard var frame = brain.frame(of: id) ?? told[id] else { return nil }
        if let ask = asks[id] { frame = CGRect(origin: ask.topLeft?.asCGPoint ?? frame.origin, size: ask.size ?? frame.size) }
        return Rect(frame)
    }

    private func knowledge() -> FramePlan.Knowledge {
        if let plan {
            for shown in plan.displays.flatMap(\.windows) where shown.source == .ask && brain.hasArrived(shown.window.number) { asks[shown.window.number] = nil }
        }
        var knowledge: FramePlan.Knowledge = [:]
        for (id, window) in tree.windows {
            var known = brain.known(id) ?? FramePlan.Known()
            if appearing.contains(id), known.sight != .returns { known.sight = .appears }
            known.seen = known.seen ?? told[id].map { Rect($0) }
            known.ask = asks[id]
            knowledge[window.windowId] = known
        }
        return knowledge
    }

    /// The end of every command and of every refresh.
    private func makeWish(isCommand: Bool, hasLostFocus: Bool = false) async {
        guard isOn, !mac.toldDisplays.isEmpty else { return }
        try? await enforceWorkspaceWindowModes()
        FramePlan.prepareDisplays()
        let shown = globalFocus.workspace
        if !shown.isVisible { _ = shown.workspaceMonitorInfo.setVisibleWorkspace(shown) } // R2
        conformWorkspaceLayouts()
        mac.main.spend(mac.pick(mac.habits.thinks))
        let known = knowledge(), plan = FramePlan.make(known, paused: false)
        _ = plan.store()
        for shown in plan.displays.flatMap(\.windows) {
            appearing.remove(shown.window.number)
            // A free window is made fullscreen only once
            if shown.source == .fullscreen, shown.window.isFloating { asks[shown.window.number] = FramePlan.Ask(topLeft: shown.topLeft, size: shown.size) }
        }
        for window in plan.displays.flatMap(\.stays) { appearing.remove(window.window.number) }
        self.plan = plan
        number += 1
        let focused = globalFocus.windowOrNil
        let target = focused.map { SwitchTarget.window($0.number) } ?? .desktop
        if isCommand || hasLostFocus { focusWanted = target }
        tell(.wish(.init(
            number: number, isCommand: isCommand, hasLostFocus: hasLostFocus, plan: plan, focus: target, focusApp: focused?.app.pid ?? 0,
            slides: mac.habits.covers != .none, outOfSight: Set(mac.spaces.keys),
            sizes: Dictionary(uniqueKeysWithValues: tree.windows.compactMap { id, window in
                (known[window.windowId]?.seen?.size ?? known[window.windowId]?.home?.size ?? window.lastFloatingSize).map { (id, $0) }
            }),
        )))
    }

    // MARK: - Commands

    private final class Command: @unchecked Sendable {
        let raw: String, number: Int
        /// Something newer has decided about the focus. This is what it was before.
        var focus: LiveFocus?
        var isReady = false
        init(_ raw: String, _ number: Int) { (self.raw, self.number) = (raw, number) }
        /// It doesn't matter to it what is in front.
        var picksWorkspace: Bool { raw.hasPrefix("workspace") }
    }

    private var commands: [Command] = []
    /// Everything the user does counts on, so that it is clear what came first.
    private var lastNumber = 0, newestCommand = 0

    private func nextNumber() -> Int {
        lastNumber += 1
        return lastNumber
    }

    func pressed(_ raw: String) async {
        guard isOn else { return }
        let command = Command(raw, nextNumber())
        if !raw.hasPrefix("list-") { newestCommand = command.number }
        commands.append(command)
        guard let app = mac.front else {
            command.isReady = true
            return await runCommands()
        }
        // What it says about the time before the command. One for a workspace no longer needs it
        askFront(app)
        let ready: @Sendable () -> Void = { [weak self, mac] in
            mac.main.post("command") {
                command.isReady = true
                await self?.runCommands()
            }
        }
        app.thread.run {
            _ = app.readMainWindow(limit: command.picksWorkspace ? .milliseconds(20) : .seconds(1))
            ready()
        }
        if command.picksWorkspace { mac.clock.after(20.ms) { if !command.isReady { ready() } } }
    }

    private func runCommands() async {
        while toFollow == nil {
            // In their order. Only one for a workspace doesn't wait for the others
            guard let index = commands.firstIndex(where: { $0.isReady && ($0 === commands[0] || $0.picksWorkspace) }) else { return }
            let command = commands.remove(at: index)
            guard isOn else { continue }
            for other in commands[..<index] { other.focus = other.focus ?? globalFocus }
            await run(command)
        }
    }

    private func run(_ command: Command) async {
        let newer = globalFocus
        if let focus = command.focus { _ = setFocus(to: focus.windowOrNil?.toLiveFocusOrNil() ?? focus.workspace.toLiveFocus()) }
        cutRefresh()
        willRun?(command.raw)
        await tree.run(command.raw)
        hasRun?(command.raw)
        if command.focus != nil {
            // The commands before the same click go on from here
            for other in commands where other.focus != nil { other.focus = globalFocus }
            _ = setFocus(to: newer.windowOrNil?.toLiveFocusOrNil() ?? newer.workspace.toLiveFocus())
        }
        await makeWish(isCommand: !command.raw.hasPrefix("list-") && command.focus == nil)
        cutRefresh()
        goOn()
    }

    private var toFollow: UInt32?

    /// The user went to this window.
    private func follow(_ window: UInt32) {
        guard let known = tree.windows[window], known.isBound else { return refresh(mac.windows[window].map { [$0.app.pid] }) }
        if toFollow == nil { mac.main.post("follow") { [self] in await follow() } }
        toFollow = window
    }

    private func follow() async {
        guard let window = toFollow.flatMap({ tree.windows[$0] }), window.isBound, isOn else {
            toFollow = nil
            refresh()
            return await runCommands()
        }
        toFollow = nil
        // Commands from before that keep the focus they had
        for command in commands where command.number < act?.number ?? 0 { command.focus = command.focus ?? globalFocus }
        _ = window.focusWindow()
        await refreshModel_nonCancellable()
        await makeWish(isCommand: true)
        cutRefresh()
        goOn()
        await runCommands()
    }

    func focuses(_ window: TreeWindow) { _ = window.focusWindow() }

    /// Our `close`: gone at once, then the app is asked.
    func closes(_ window: TreeWindow) {
        let fake = window.fake
        withdraw(fake.id)
        tree.remove(fake.id)
        tell(.closed(fake.id))
        fake.app.thread.run { _ = fake.app.pressClose(fake.id, limit: .seconds(1)) }
    }

    // MARK: - Refreshes

    private struct State { let place: FakeWindow.Place; let frame: CGRect }

    /// Nothing starts before: 100 ms after the last command.
    private var heldUntil: Micro = 0
    private var toAsk: Set<Int32> = []
    /// Since when.
    private var asked: [Int32: Micro] = [:]
    private var answers: [Int32: [UInt32: State]] = [:]
    private var wantsPass = false, isPassPosted = false
    private var alarm: MacClock.Event?
    /// Questions from before a command are cut short. The apps' threads look here too, which is safe because only one
    /// thread of the fake Mac runs at a time.
    private final class Round: @unchecked Sendable { var number = 0 }
    private let round = Round()

    /// Of this wire itself. The owner says of its own.
    private var openTimers = 0

    private func refresh(_ apps: Set<Int32>? = nil) {
        guard isOn else { return }
        toAsk.formUnion(apps ?? Set(mac.apps.filter { !$0.hasEnded }.map(\.pid)))
        wantsPass = true
        goOn()
    }

    private func cutRefresh() {
        round.number += 1
        toAsk = Set(mac.apps.filter { !$0.hasEnded }.map(\.pid))
        asked = [:]
        answers = [:]
        wantsPass = true
        heldUntil = now + 100.ms
    }

    private func goOn() {
        alarm?.cancel()
        alarm = nil
        guard isOn, !isLocked, wantsPass || !toAsk.isEmpty else { return }
        if now < heldUntil { return setAlarm(heldUntil) }
        for pid in toAsk.subtracting(asked.keys).sorted() { ask(pid) }
        guard wantsPass, !isPassPosted else { return }
        // An app that hasn't answered for a while no longer holds up the others
        if let next = asked.values.map({ $0 + 100.ms }).filter({ $0 > now }).min() { return setAlarm(next) }
        isPassPosted = true
        mac.main.post("refresh") { [self] in
            isPassPosted = false
            await pass()
        }
    }

    private func setAlarm(_ time: Micro) { alarm = mac.clock.at(time) { [self] in alarm = nil; mac.main.post("refresh?") { [self] in goOn() } } }

    private func ask(_ pid: Int32) {
        toAsk.remove(pid)
        guard let app = mac.app(pid) else { return }
        asked[pid] = now
        let round = round, number = round.number
        app.thread.run { [weak self, mac] in
            guard round.number == number else { return }
            var windows: [UInt32: State]?
            if case .answer(let ids) = app.readWindows(limit: .seconds(1)) {
                windows = [:]
                for id in ids {
                    guard round.number == number else { return }
                    if case .answer(let state) = app.readPlace(id, limit: .seconds(1)) { windows?[id] = State(place: state.place, frame: state.frame) }
                }
            }
            let answer = windows
            mac.main.post("windows") {
                guard let self, round.number == number else { return }
                self.asked[pid] = nil
                if let answer { self.answers[pid] = answer; self.wantsPass = true } else { self.asksAgain(pid) }
                self.goOn()
            }
        }
    }

    /// An app that said nothing is asked again a second later.
    private func asksAgain(_ pid: Int32) {
        openTimers += 1
        mac.clock.after(1000.ms) { [self] in
            openTimers -= 1
            mac.main.post("again") { [self] in refresh([pid]) }
        }
    }

    private func pass() async {
        guard isOn, !isLocked else { return }
        if now < heldUntil { return goOn() }
        wantsPass = false
        let answers = answers.sorted { $0.key < $1.key }
        self.answers = [:]
        await refreshModel_nonCancellable()
        let focused = globalFocus.windowOrNil?.number
        for window in tree.windows.values.sorted(by: { $0.number < $1.number }) where window.fake.app.hasEnded { forget(window.number) }
        for (pid, windows) in answers {
            for window in tree.windows.values.sorted(by: { $0.number < $1.number }) where window.fake.app.pid == pid && windows[window.number] == nil { forget(window.number) }
            for (id, state) in windows.sorted(by: { $0.key < $1.key }) {
                guard let fake = mac.windows[id], fake.place != .closed else { continue }
                told[id] = state.frame
                if tree.windows[id] == nil {
                    tree.add(fake)
                    appearing.insert(id)
                    if mac.front === fake.app, frontWindow == id { _ = tree.windows[id]?.focusWindow() }
                }
                let was = tree.windows[id]?.layoutReason
                await tree.sort(id, state.place, isHidden: fake.app.isHidden)
                if case .macos? = was, tree.windows[id]?.layoutReason == .standard { appearing.insert(id) }
            }
        }
        await refreshModel_nonCancellable()
        if frontWindow == nil, let app = mac.front, answers.contains(where: { $0.key == app.pid }) { askFront(app) } // It said nothing the first time
        let isFocusGone = focused.map { tree.windows[$0]?.layoutReason != .standard } ?? false
        await makeWish(isCommand: false, hasLostFocus: isFocusGone)
        if !toAsk.isEmpty { goOn() }
    }

    private func forget(_ window: UInt32) {
        withdraw(window)
        tree.remove(window)
        (asks[window], told[window], answeredAt[window]) = (nil, nil, nil)
        appearing.remove(window)
        tell(.closed(window))
    }

    // MARK: - What macOS says

    private enum Act {
        /// Nil: no window of an app, for example the Dock or the menu bar.
        case click(Int32?), key
    }

    /// What the user did last, other than a command.
    private var act: (what: Act, number: Int)?
    private var pressedWindow: UInt32?
    /// The window in front, as far as is known.
    private var frontWindow: UInt32?
    private var frontNumber = 0
    private var isLocked = false

    /// They went to this app after the newest command.
    private func isByUser(_ app: Int32?) -> Bool {
        guard let act, act.number > newestCommand else { return false }
        return switch act.what {
            case .key: true
            case .click(let clicked): clicked == nil || clicked == app
        }
    }

    func pressedCommandKey() {
        guard isOn else { return }
        act = (.key, nextNumber())
        tell(.commandKey)
    }

    func buttonDown(on window: UInt32?, of app: Int32?) {
        guard isOn else { return }
        // A press on a window that is on its way out was meant for the workspace before (F2)
        let isLate = window.map { id in plan?.hidden.contains { $0.window.number == id } ?? false } ?? false
        pressedWindow = window
        if !isLate { act = (.click(app), nextNumber()) }
        tell(.button(isDown: true))
        tell(.pressed(window: window, app: app, isLate: isLate))
    }

    func buttonUp() {
        guard isOn else { return }
        pressedWindow = nil
        if let held = currentlyManipulatedWithMouseWindowId {
            currentlyManipulatedWithMouseWindowId = nil
            // A free window that was dropped on another display belongs to the workspace there
            if let window = tree.windows[UInt32(held.rawId)], window.isFloating, let home = window.nodeWorkspace {
                let display = mac.display(of: window.fake)
                if let other = globalUnsortedMonitorInfos.first(where: { $0.monitorAppKitNsScreenScreensId == Int(display) })?.visibleWorkspace, other !== home {
                    window.bindAsFloatingWindow(to: other)
                    _ = window.focusWindow()
                }
            }
        }
        tell(.button(isDown: false))
        refresh()
    }

    func cameToFront(_ app: Int32?) {
        if hasQuit { return }
        frontNumber += 1
        // First the window that had the keys: if it is gone, what comes now is macOS's choice (F4)
        if let window = frontWindow, let list = mac.list.only([window]), list.isEmpty { noteClosed(window) }
        guard let app = app.flatMap(mac.app) else {
            frontWindow = nil
            return tell(.front(app: nil, window: nil, byUser: isByUser(nil)))
        }
        askFront(app)
    }

    /// Which of its windows has the keys. An answer that comes after another app is in front says nothing.
    private func askFront(_ app: FakeApp) {
        let number = frontNumber
        app.thread.run { [weak self, mac] in
            let window: UInt32? = if case .answer(let id) = app.readMainWindow(limit: .seconds(1)) { id } else { nil }
            mac.main.post("front window") {
                guard let self, self.frontNumber == number, mac.front === app, !self.hasQuit else { return }
                self.frontWindow = window
                self.tell(.front(app: app.pid, window: window, byUser: self.isByUser(app.pid)))
            }
        }
    }

    func moved(_ window: UInt32) {
        guard isOn, !isLocked else { return }
        if pressedWindow == window {
            if currentlyManipulatedWithMouseWindowId?.rawId != UInt64(window), let known = tree.windows[window] {
                currentlyManipulatedWithMouseWindowId = known.windowId
                mac.main.post("drag") { [self] in await makeWish(isCommand: false) }
            }
            return
        }
        // What we asked for is nobody's news
        if requests.values.contains(where: { $0.values.contains { $0.window == window } }) { return }
        if let time = answeredAt[window], now - time < 300.ms { return }
        look(at: [window])
        guard let app = mac.windows[window]?.app.pid else { return }
        openTimers += 1
        mac.clock.after(100.ms) { [self] in
            openTimers -= 1
            mac.main.post("moves") { [self] in refresh([app]) }
        }
    }

    func opened(_ window: UInt32, _ app: Int32) {
        guard isOn else { return }
        tell(.opened(window))
        refresh([app])
    }

    private func noteClosed(_ window: UInt32) {
        guard tree.windows[window] != nil else { return }
        withdraw(window)
        tell(.closed(window))
        if let app = mac.windows[window]?.app.pid { refresh([app]) }
    }

    func closed(_ window: UInt32, _ app: Int32) {
        if hasQuit { return }
        if brain.windows.contains(window) { noteClosed(window) } else { refresh([app]) }
    }

    func ended(_ app: Int32) {
        if hasQuit { return }
        for (id, window) in tree.windows.sorted(by: { $0.key < $1.key }) where window.fake.app.pid == app { tell(.closed(id)) }
        writers.removeValue(forKey: app)?.close()
        toAsk.remove(app)
        asked[app] = nil
        refresh([])
    }

    func left(_ window: UInt32, _ app: Int32) {
        if hasQuit { return }
        tell(.left(window, isFullscreen: mac.windows[window]?.place == .fullscreen))
        withdraw(window)
        refresh([app])
    }

    func back(_ window: UInt32, _ app: Int32) {
        if hasQuit { return }
        tell(.back(window))
        refresh([app])
    }

    func hidden(_ app: Int32) {
        if hasQuit { return }
        for (id, window) in tree.windows.sorted(by: { $0.key < $1.key }) where window.fake.app.pid == app {
            tell(.left(id, isFullscreen: false))
            withdraw(id)
        }
        refresh([app])
    }

    func unhidden(_ app: Int32) {
        if hasQuit { return }
        for (id, window) in tree.windows.sorted(by: { $0.key < $1.key }) where window.fake.app.pid == app { tell(.back(id)) }
        refresh([app])
    }

    func changedTab(_ old: UInt32, _ new: UInt32, _ app: Int32) {
        guard isOn, let fake = mac.windows[new], tree.windows[old] != nil else { return }
        withdraw(old)
        tree.replace(old, by: fake)
        (asks[new], told[new], asks[old], told[old]) = (asks[old], told[old], nil, nil)
        if frontWindow == old { frontWindow = new }
        tell(.tab(old: old, new: new))
        refresh([app])
    }

    // MARK: Displays, sleep, pause and quit

    func displaysChanged() {
        if hasQuit || mac.toldDisplays.isEmpty { return } // R1: the last list that had any counts
        tree.takeDisplays()
        tell(.displays(mac.toldDisplays))
        settle()
    }

    private var settled = 0

    /// `DisplayChanges`: 300 ms after the last notice.
    private func settle() {
        settled += 1
        openTimers += 1
        let number = settled
        mac.clock.after(300.ms) { [self] in
            openTimers -= 1
            mac.main.post("settled") { [self] in
                guard settled == number else { return }
                refresh()
                await pass() // Without waiting for the apps
            }
        }
    }

    func locked() {
        isLocked = true
        tell(.lock)
    }

    func woke() {
        isLocked = false
        tell(.wake)
        settle()
    }

    func pause() {
        guard isOn else { return }
        TrayMenuModel.shared.isEnabled = false
        commands = []
        toFollow = nil
        currentlyManipulatedWithMouseWindowId = nil
        tell(.pause)
    }

    func resume() async {
        guard !isOn, !hasQuit else { return }
        TrayMenuModel.shared.isEnabled = true
        tell(.resume)
        // Nobody was followed meanwhile. The user is where macOS says
        guard let app = mac.front else { return await goOnAfterPause(nil) }
        app.thread.run { [weak self, mac] in
            let window: UInt32? = if case .answer(let id) = app.readMainWindow(limit: .seconds(1)) { id } else { nil }
            mac.main.post("resume") { await self?.goOnAfterPause(window) }
        }
    }

    private func goOnAfterPause(_ window: UInt32?) async {
        guard isOn else { return }
        if let window { _ = tree.windows[window]?.focusWindow() }
        await makeWish(isCommand: true)
        cutRefresh()
        goOn()
    }

    /// The main thread waits for the writers, and nothing passes through it any more (W4).
    func quit() {
        if hasQuit { return }
        tell(.quit)
        hasQuit = true
        nonisolated(unsafe) var open = writers.count // Only one thread of the fake Mac runs at a time
        for writer in writers.values { writer.finish(within: .seconds(1)) { open -= 1 } }
        mac.main.block(atMost: 1100.ms) { open == 0 }
        mac.program = nil
        mac.main.forgetAll()
        for app in mac.apps { app.thread.finish() }
    }

    var waiting: [String] {
        if hasQuit { return [] }
        var open: [String] = isOn ? brain.waiting : []
        for (pid, requests) in requests.sorted(by: { $0.key < $1.key }) {
            for request in requests.sorted(by: { $0.key < $1.key }) { open.append("window \(request.value.window) of app \(pid) has no answer") }
        }
        for (pid, writer) in writers.sorted(by: { $0.key < $1.key }) where writer.owesFlag { open.append("app \(pid) has not got its flag back") }
        if raise != nil { open.append("a raise") }
        if toLook != nil { open.append("a look") }
        if toFollow != nil { open.append("a window to follow") }
        if openTimers > 0 { open.append("a timer") }
        if isOn, wantsPass { open.append("a refresh") }
        for command in commands { open.append("command \(command.raw)") }
        return open
    }
}
