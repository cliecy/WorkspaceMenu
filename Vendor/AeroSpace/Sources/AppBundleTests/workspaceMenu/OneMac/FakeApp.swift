import AppKit
import Common
import Foundation
@testable import AppBundle

/// A window on the fake Mac. Its app and the screen can be of different opinions about where it is.
final class FakeWindow: @unchecked Sendable {
    enum Place { case desktop, dock, fullscreen, behindTab, closed }

    let id: UInt32
    unowned let app: FakeApp
    /// Where its app says it is. It says so as soon as it was asked.
    fileprivate(set) var own: CGRect
    /// Where it is seen, and what the window list says.
    fileprivate(set) var shown: CGRect
    fileprivate(set) var place = Place.desktop
    /// When the last change that is on its way has reached the screen.
    fileprivate(set) var settles: Micro = 0
    /// A change by hand ends what is on its way.
    fileprivate var motion = 0
    fileprivate var isTold = false
    /// How many writes with an effect its app has handled.
    fileprivate(set) var positions = 0, sizes = 0
    /// Its line in the window list, as long as nothing about it changes.
    var row: (frame: CGRect, isOnScreen: Bool, row: [String: Any])?

    fileprivate init(_ id: UInt32, _ app: FakeApp, _ frame: CGRect) { (self.id, self.app, own, shown) = (id, app, frame, frame) }

    /// Also one that waits in a corner. Not while a native fullscreen Space is in front of its desktop.
    var isOnScreen: Bool { place == .desktop && !app.isHidden && (app.mac.spaces.isEmpty || app.mac.spaces[app.mac.display(of: self)] == nil) }
}

/// An app on the fake Mac: what it answers, how long it takes, and what it does with its windows. All requests go through
/// its one main thread, in order. A request that nobody waits for any more is carried out all the same.
final class FakeApp: AbstractApp, @unchecked Sendable {
    enum Cost {
        case steady(Micro)
        /// Now and then one request takes much longer.
        case spiky(Micro, Micro, oneIn: Int)
    }

    struct Traits {
        var cost = Cost.steady(0)
        /// It says yes, and this much later the window is seen there.
        var showsAfter = 0 ... 0
        /// On top of that for a size.
        var resizesAfter = 0 ... 0
        /// After a new size it draws and answers nobody.
        var draws: Micro = 0
        /// From being asked to come to the front until it is there.
        var comesAfter = 0 ... 0
        /// From being in front until the engine is told.
        var tellsAfter = 0 ... 0
        /// macOS stops its windows this far above the corner they are sent to.
        var lift: CGFloat = 0
        /// This much of its windows stays in sight in a corner.
        var sliver: CGSize?
        var smallest = CGSize.zero
        /// Sizes are whole numbers of these, as in a terminal.
        var cell: CGSize?
        var refusesSizes = false
        /// It puts a window this far from where it was asked to, for example out from under the menu bar.
        var shift = CGPoint.zero
        /// Another program switches the flag on this long after the app came to the front.
        var flagInFront: ClosedRange<Micro>?
        /// And this long after somebody switched it off.
        var flagAgainAfter: Micro?
        /// It answers with an error and does it all the same, as Electron with the flag.
        var errsOnFlag = false
        /// It hands the front to the next app once its last window has closed.
        var leavesWithLastWindow = true
    }

    let pid: Int32
    let name: String?
    let rawAppBundleId: String?
    let execPath: String? = nil
    let bundlePath: String? = nil
    unowned let mac: FakeMac
    let thread: FakeAppThread
    var traits: Traits
    var random: BenchRandom

    /// `AXEnhancedUserInterface`. While it is on, a window that is asked to move slides there.
    private(set) var flag: Bool
    /// What it would be if the engine had never touched it.
    private(set) var flagOfOthers: Bool
    /// The window that gets the keyboard when the app is in front.
    fileprivate(set) var mainWindow: FakeWindow?
    fileprivate(set) var isHidden = false
    private(set) var hasEnded = false
    /// This many requests from now on fail at once: nothing happens, and the app says so.
    var failures = 0
    /// This many requests to come to the front from now on have no effect.
    var ignoredActivations = 0
    /// Activations it was asked for that have not brought it to the front yet.
    fileprivate(set) var activationsUnderWay = 0

    private(set) var requests = 0
    /// Its main thread does something else until then.
    private var freeAt: Micro = 0
    private var hungUntil: Micro = 0

    private final class Request {
        let cost: Micro
        /// Nil if the app has ended.
        let handle: (_ isAlive: Bool) -> Void
        /// Whoever asked still waits for the answer.
        var goOn: (() -> Void)?
        init(_ cost: Micro, _ handle: @escaping (Bool) -> Void) { (self.cost, self.handle) = (cost, handle) }
    }

    private var backlog: [Request] = []
    private var isServing = false

    fileprivate init(_ name: String, pid: Int32, _ mac: FakeMac, _ traits: Traits, flag: Bool, random: BenchRandom) {
        (self.name, self.pid, self.mac, self.traits, self.flag, flagOfOthers, self.random) = (name, pid, mac, traits, flag, flag, random)
        rawAppBundleId = "fake.\(name)"
        thread = FakeAppThread(mac.clock, mac.main)
    }

    var windows: [FakeWindow] { mac.order.filter { $0.app === self } }
    var isHung: Bool { mac.clock.now < hungUntil }
    var openRequests: Int { backlog.count }

    func pick(_ range: ClosedRange<Micro>) -> Micro { range.lowerBound == range.upperBound ? range.lowerBound : random.number(range) }

    // MARK: One request

    private func nextCost() -> Micro {
        let usual: Micro
        switch traits.cost {
            case .steady(let time): usual = time
            case .spiky(let time, let spike, let count): usual = random.number(1 ... count) == 1 ? spike : time
        }
        return usual == 0 ? 0 : usual * random.number(90 ... 110) / 100
    }

    /// Called on the app's thread, which waits for the answer, but only so long.
    private func ask<T>(_ limit: Duration, _ handle: @escaping () -> AppReply<T>) -> AppReply<T> {
        let clock = mac.clock, limit = limit.micro, cost = nextCost()
        requests += 1
        if thread.isOver { return .gone }
        if hasEnded {
            thread.spend(50)
            return .refused
        }
        let end = max(clock.now, freeAt, hungUntil == .max ? 0 : hungUntil) + cost
        if backlog.isEmpty, hungUntil != .max, end - clock.now <= limit {
            // Nobody is before us
            freeAt = end
            thread.spend(end - clock.now)
            return hasEnded ? .refused : handle()
        }
        var reply: AppReply<T>?
        let request = Request(cost) { reply = $0 ? handle() : .refused }
        backlog.append(request)
        thread.wait { goOn in
            request.goOn = goOn
            clock.after(limit) {
                guard let goOn = request.goOn else { return }
                request.goOn = nil
                goOn()
            }
            serve()
        }
        return reply ?? .silent
    }

    /// Works off what waits, one after another.
    private func serve() {
        guard !isServing, let request = backlog.first, hungUntil != .max else { return }
        isServing = true
        mac.clock.at(max(mac.clock.now, freeAt, hungUntil) + request.cost) { [self] in
            isServing = false
            if isHung { return serve() } // It got stuck in the middle, and does it again
            guard !backlog.isEmpty else { return }
            backlog.removeFirst()
            finish(request, isAlive: true)
            serve()
        }
    }

    private func finish(_ request: Request, isAlive: Bool) {
        request.handle(isAlive)
        let goOn = request.goOn
        request.goOn = nil
        goOn?()
    }

    // MARK: What happens to it

    /// It answers nobody for this long, or until `wakesUp`.
    func hangs(for time: Micro? = nil) { hungUntil = time.map { max(hungUntil, mac.clock.now + $0) } ?? .max }

    func wakesUp() {
        guard isHung else { return }
        hungUntil = mac.clock.now
        serve()
    }

    fileprivate func ends() {
        hasEnded = true
        let open = backlog
        backlog = []
        for request in open { finish(request, isAlive: false) }
    }

    /// Another program, or macOS.
    func othersSetFlag(_ value: Bool) {
        if hasEnded { return }
        (flag, flagOfOthers) = (value, value)
    }

    fileprivate func isInFrontNow() {
        guard let delay = traits.flagInFront else { return }
        mac.clock.after(pick(delay)) { [self] in othersSetFlag(true) }
    }

    /// What becomes of a window that is asked for this frame, once everything has come to rest.
    func outcome(of asked: CGRect, for window: FakeWindow) -> CGRect {
        let size = traits.refusesSizes ? window.own.size : size(asked.size)
        return CGRect(origin: place(asked.origin, size), size: size)
    }

    func size(_ asked: CGSize) -> CGSize {
        var size = CGSize(width: max(asked.width, traits.smallest.width), height: max(asked.height, traits.smallest.height))
        if let cell = traits.cell {
            size.width = max(cell.width, (size.width / cell.width).rounded(.down) * cell.width)
            size.height = max(cell.height, (size.height / cell.height).rounded(.down) * cell.height)
        }
        return size
    }

    func place(_ asked: CGPoint, _ size: CGSize) -> CGPoint {
        guard mac.isOutOfSight(CGRect(origin: asked, size: size)) else { return CGPoint(x: asked.x + traits.shift.x, y: asked.y + traits.shift.y) }
        var place = CGPoint(x: asked.x, y: asked.y - traits.lift)
        if let sliver = traits.sliver, let area = mac.displays.first(where: { $0.area.insetBy(dx: -2, dy: -2).intersects(CGRect(origin: asked, size: size)) })?.area {
            place.x = asked.x > area.midX ? area.maxX - sliver.width : area.minX + sliver.width - size.width
            place.y = area.maxY - sliver.height
        }
        return place
    }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? { nil }

    // MARK: The windows it is asked about

    private func window(_ id: UInt32) -> FakeWindow? { mac.windows[id].flatMap { $0.place == .closed ? nil : $0 } }

    private func fails() -> Bool {
        if mac.isLocked { return true }
        guard failures > 0 else { return false }
        failures -= 1
        return true
    }

    func readMainWindow(limit: Duration) -> AppReply<UInt32?> { ask(limit) { [self] in fails() ? .refused : .answer(mainWindow?.id) } }

    /// Also those in the Dock and in Spaces of their own. Tabs that don't show are missing.
    func readWindows(limit: Duration) -> AppReply<[UInt32]> {
        ask(limit) { [self] in fails() ? .refused : .answer(mac.windows.values.filter { $0.app === self && $0.place != .closed && $0.place != .behindTab }.map(\.id).sorted()) }
    }

    func readPlace(_ id: UInt32, limit: Duration) -> AppReply<(place: FakeWindow.Place, frame: CGRect)> {
        ask(limit) { [self] in
            guard let window = window(id) else { return .gone }
            return fails() ? .refused : .answer((window.place, window.own))
        }
    }

    func pressClose(_ id: UInt32, limit: Duration) -> AppReply<Void> {
        ask(limit) { [self] in
            guard let window = window(id) else { return .gone }
            if fails() { return .refused }
            mac.close(window)
            return .answer(())
        }
    }
}

extension FakeApp: WriterApp {
    func readFlag(limit: Duration) -> AppReply<Bool> { ask(limit) { [self] in fails() ? .refused : .answer(flag) } }

    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> {
        ask(limit) { [self] in
            if fails() { return .refused }
            flag = value
            if !value, flagOfOthers, let delay = traits.flagAgainAfter { mac.clock.after(delay) { [self] in othersSetFlag(true) } }
            return traits.errsOnFlag ? .refused : .answer(())
        }
    }

    func readFrame(_ id: UInt32, limit: Duration) -> AppReply<CGRect> {
        ask(limit) { [self] in
            guard let window = window(id) else { return .gone }
            return fails() ? .refused : .answer(window.own)
        }
    }

    func setTopLeft(_ id: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        ask(limit) { [self] in
            guard let window = window(id) else { return .gone }
            if fails() { return .refused }
            let target = place(topLeft.asCGPoint, window.own.size)
            let distance = max(abs(window.own.minX - target.x), abs(window.own.minY - target.y))
            window.positions += 1
            mac.watcher?.wrote(window, .position(topLeft.asCGPoint))
            if distance == 0 { return .answer(()) }
            mac.move(window, to: CGRect(origin: target, size: window.own.size), after: pick(traits.showsAfter), slides: flag && distance >= 5)
            return .answer(())
        }
    }

    func setSize(_ id: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> {
        ask(limit) { [self] in
            guard let window = window(id) else { return .gone }
            if fails() || traits.refusesSizes { return .refused }
            let new = self.size(size)
            window.sizes += 1
            mac.watcher?.wrote(window, .size(size))
            if new == window.own.size { return .answer(()) }
            mac.move(window, to: CGRect(origin: window.own.origin, size: new), after: pick(traits.showsAfter) + pick(traits.resizesAfter), slides: false)
            freeAt = max(freeAt, mac.clock.now + traits.draws)
            return .answer(())
        }
    }

    func raise(_ id: UInt32, limit: Duration) -> AppReply<Void> {
        ask(limit) { [self] in
            guard let window = window(id) else { return .gone }
            if fails() { return .refused }
            mac.raise(window)
            return .answer(())
        }
    }
}

// MARK: - What the Mac does with windows and apps

extension FakeMac {
    static func text(_ frame: CGRect) -> String { "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))" }

    static let slide = 230.ms
    static let slideSteps = 14

    /// Before the run begins, or as a step of the person: see `FakeMac.open`.
    func makeApp(_ name: String, _ traits: FakeApp.Traits, flag: Bool) -> FakeApp {
        let app = FakeApp(name, pid: Int32(1000 + apps.count), self, traits, flag: flag, random: makeRandom())
        apps.append(app)
        return app
    }

    func makeWindow(_ app: FakeApp, _ frame: CGRect) -> FakeWindow {
        let window = FakeWindow(nextWindow(), app, frame)
        windows[window.id] = window
        order.append(window)
        if app.mainWindow == nil { app.mainWindow = window }
        return window
    }

    /// The app's own idea changes at once, the screen later. What is on its way arrives first.
    fileprivate func move(_ window: FakeWindow, to frame: CGRect, after delay: Micro, slides: Bool) {
        window.own = frame
        let start = max(clock.now + delay, window.settles), motion = window.motion
        window.settles = start + (slides ? Self.slide : 0)
        func show(_ frame: CGRect) {
            guard window.motion == motion, window.shown != frame else { return }
            window.shown = frame
            hasChanged(window)
        }
        if !slides {
            if start == clock.now { show(frame) } else { clock.at(start) { show(frame) } }
            return
        }
        clock.at(start) { [self] in
            let from = window.shown
            for step in 1 ... Self.slideSteps {
                clock.after(Self.slide * step / Self.slideSteps) { show(from.moved(to: frame, by: CGFloat(step) / CGFloat(Self.slideSteps))) }
            }
        }
    }

    /// Without any app being asked: a hand, the app itself, or macOS.
    func put(_ window: FakeWindow, at frame: CGRect) {
        window.motion += 1
        window.settles = clock.now
        window.own = frame
        guard window.shown != frame else { return }
        window.shown = frame
        hasChanged(window)
    }

    private func hasChanged(_ window: FakeWindow) {
        trace.add("window \(window.id) is seen at \(FakeMac.text(window.shown))\(isOutOfSight(window.shown) ? ", out of sight" : "")")
        watcher?.screenChanged()
        // The app tells everybody who listens that its window has moved
        if window.isTold { return }
        window.isTold = true
        clock.after(pick(500 ... 3.ms)) { [self] in
            window.isTold = false
            tell("moved") { $0.moved(window.id) }
        }
    }

    fileprivate func raise(_ window: FakeWindow) {
        let app = window.app
        app.mainWindow = window
        if let first = order.firstIndex(where: { $0.app === app }), let index = order.firstIndex(where: { $0 === window }), index != first {
            order.remove(at: index)
            order.insert(window, at: first)
            watcher?.screenChanged()
        }
        guard front === app else { return }
        order.removeAll { $0 === window }
        order.insert(window, at: 0)
        watcher?.keysChanged()
        tellFront()
    }

    // MARK: The front

    /// The window that gets what is typed.
    var keyWindow: FakeWindow? { front?.mainWindow.flatMap { $0.isOnScreen || $0.place == .fullscreen ? $0 : nil } }

    /// What the program asks macOS for. Only the app's own main window comes along.
    func activate(_ app: FakeApp) {
        if app.hasEnded { return }
        if app.ignoredActivations > 0 { return app.ignoredActivations -= 1 }
        app.activationsUnderWay += 1
        clock.after(app.pick(app.traits.comesAfter)) { [self] in
            app.activationsUnderWay -= 1
            comesToFront(app)
        }
    }

    /// No window has the keyboard, only the desktop of this display.
    func activateDesktop(of display: UInt32) {
        clock.after(pick(0 ... 2.ms)) { [self] in
            leavesSpace(of: display)
            comesToFront(nil)
        }
    }

    /// It is there now. `window` if a person has picked one.
    func comesToFront(_ app: FakeApp?, _ window: FakeWindow? = nil) {
        if app?.hasEnded == true { return }
        let before = (front, keyWindow?.id)
        front = app
        if let app {
            app.isHidden = false
            if let window { app.mainWindow = window }
            if let main = app.mainWindow {
                order.removeAll { $0 === main }
                order.insert(main, at: 0)
                if main.place == .fullscreen { spaces[display(of: main)] = main } else { leavesSpace(of: display(of: main)) }
            }
            app.isInFrontNow()
        }
        watcher?.screenChanged()
        if before.0 === app, before.1 == keyWindow?.id { return }
        trace.add("in front: \(app?.name ?? "the desktop"), window \(keyWindow.map { String($0.id) } ?? "none")")
        watcher?.keysChanged()
        tellFront()
    }

    private func tellFront() {
        let app = front, delay = pick(500 ... 3.ms) + (app.map { $0.pick($0.traits.tellsAfter) } ?? 0)
        clock.after(delay) { [self] in tell("front") { $0.cameToFront(app?.pid) } }
    }

    // MARK: Windows come and go

    /// A new window in front, as after Cmd-N or a click in the Dock.
    func open(_ app: FakeApp, _ frame: CGRect) -> FakeWindow {
        let window = makeWindow(app, frame)
        watcher?.screenChanged()
        clock.after(pick(1.ms ... 5.ms)) { [self] in tell("opened") { $0.opened(window.id, app.pid) } }
        comesToFront(app, window)
        return window
    }

    func close(_ window: FakeWindow) {
        guard window.place != .closed else { return }
        spaces = spaces.filter { $0.value !== window }
        window.place = .closed
        leaves(window) { $0.closed(window.id, window.app.pid) }
    }

    /// macOS slides back to the desktop.
    private func leavesSpace(of display: UInt32) {
        guard let space = spaces[display] else { return }
        clock.after(300.ms) { [self] in
            guard spaces[display] === space, keyWindow !== space else { return }
            spaces[display] = nil
            watcher?.screenChanged()
        }
    }

    /// All its windows go at once, and macOS shows another app.
    func quits(_ app: FakeApp) {
        if app.hasEnded { return }
        for window in app.windows { close(window) }
        app.ends()
        clock.after(pick(1.ms ... 10.ms)) { [self] in tell("ended") { $0.ended(app.pid) } }
    }

    /// Into the Dock, or into a Space of its own.
    func take(_ window: FakeWindow, to place: FakeWindow.Place) {
        guard window.place == .desktop else { return }
        let display = self.display(of: window)
        window.place = place
        if place == .fullscreen {
            spaces[display] = window
            watcher?.screenChanged()
            clock.after(pick(1.ms ... 20.ms)) { [self] in tell("left") { $0.left(window.id, window.app.pid) } }
        } else {
            leaves(window) { $0.left(window.id, window.app.pid) }
        }
    }

    func bringBack(_ window: FakeWindow, at frame: CGRect? = nil) {
        guard window.place == .dock || window.place == .fullscreen else { return }
        let wasFullscreen = window.place == .fullscreen
        spaces = spaces.filter { $0.value !== window }
        window.place = .desktop
        if let frame { put(window, at: frame) }
        watcher?.screenChanged()
        clock.after(pick(1.ms ... 5.ms)) { [self] in tell("back") { $0.back(window.id, window.app.pid) } }
        if !wasFullscreen || front === window.app { comesToFront(window.app, window) }
    }

    func hide(_ app: FakeApp) {
        if app.isHidden { return }
        app.isHidden = true
        watcher?.screenChanged()
        clock.after(pick(1.ms ... 5.ms)) { [self] in tell("hidden") { $0.hidden(app.pid) } }
        if front === app { picksNext(after: app) }
    }

    func unhide(_ app: FakeApp) {
        guard app.isHidden else { return }
        app.isHidden = false
        watcher?.screenChanged()
        clock.after(pick(1.ms ... 5.ms)) { [self] in tell("unhidden") { $0.unhidden(app.pid) } }
        comesToFront(app)
    }

    /// Another tab of the group shows in the same place. It has a number of its own.
    func changeTab(_ old: FakeWindow) -> FakeWindow {
        let new = makeWindow(old.app, old.own)
        new.shown = old.shown
        new.settles = old.settles
        order.removeAll { $0 === new }
        order[order.firstIndex { $0 === old }!] = new
        old.place = .behindTab
        if old.app.mainWindow === old { old.app.mainWindow = new }
        watcher?.screenChanged()
        clock.after(pick(1.ms ... 10.ms)) { [self] in tell("tab") { $0.changedTab(old.id, new.id, old.app.pid) } }
        return new
    }

    private func leaves(_ window: FakeWindow, _ news: @escaping @MainActor (any FakeMacProgram) -> Void) {
        let app = window.app, hadKeys = front === app && app.mainWindow === window
        order.removeAll { $0 === window && window.place == .closed }
        if app.mainWindow === window { app.mainWindow = nil }
        watcher?.screenChanged()
        if hadKeys { watcher?.keysChanged() }
        clock.after(pick(1.ms ... 5.ms)) { [self] in tell("left", news) }
        clock.after(pick(2.ms ... 50.ms)) { [self] in
            if app.mainWindow == nil { app.mainWindow = app.windows.first(where: \.isOnScreen) }
            guard hadKeys, front === app else { return }
            if app.mainWindow != nil { return comesToFront(app) }
            if app.hasEnded || app.traits.leavesWithLastWindow { picksNext(after: app) }
        }
    }

    /// macOS puts the app of the next window in front, also if that window waits in a corner.
    private func picksNext(after app: FakeApp) {
        clock.after(pick(2.ms ... 30.ms)) { [self] in
            guard front === app else { return }
            guard let next = order.first(where: { $0.app !== app && $0.isOnScreen }) else { return comesToFront(nil) }
            next.app.mainWindow = next
            comesToFront(next.app)
        }
    }
}

extension CGRect {
    fileprivate func moved(to other: CGRect, by part: CGFloat) -> CGRect {
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { part == 1 ? b : a + (b - a) * part }
        return CGRect(x: between(minX, other.minX), y: between(minY, other.minY), width: between(width, other.width), height: between(height, other.height))
    }
}
