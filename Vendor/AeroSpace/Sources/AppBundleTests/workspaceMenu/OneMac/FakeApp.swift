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
    /// It slides there by itself until then.
    fileprivate var slide: (target: CGPoint, end: Micro)?
    /// What its app is about to say about it.
    fileprivate var unsaid: Set<String> = []
    /// Where it was before native fullscreen.
    fileprivate var frameBefore: CGRect?
    /// Tabs of one window have the same number here. Each tab is a window of its own, and one of them shows.
    fileprivate var group: UInt32
    /// Its app lists it already, and the screen doesn't have it yet.
    fileprivate var isOpening = false
    /// "Open…", or the settings of an app: Accessibility calls it a dialog.
    fileprivate(set) var isDialog = false
    /// It has no close button: "Open…" and "Save as…" of macOS have none. And Accessibility may call it something that isn't a window at all.
    var hasNoCloseButton = false, isNoWindow = false
    /// Above the windows of lower levels, whichever was used last: 3 is one that somebody keeps on top, 8 a file dialog or an alert.
    var level = 0 { didSet { row = nil } }
    /// The display that it left a moment ago, as far as macOS cuts its sizes there.
    fileprivate var left: (display: CGRect, until: Micro)?
    /// The size that its app believes it has, if that isn't true.
    fileprivate(set) var claims: CGSize?
    /// How many writes with an effect its app has handled.
    fileprivate(set) var positions = 0, sizes = 0
    /// When it last slid because another program had switched the flag on right after somebody had looked.
    fileprivate(set) var surprisedAt: Micro?
    /// What the window list says until it has heard of a change.
    fileprivate(set) var stillSeen: Bool?
    /// Its app says from then on that it is in the Dock.
    fileprivate var dockToldAt: Micro = 0
    var isKnownInDock: Bool { place == .dock && app.mac.clock.now >= dockToldAt }
    /// Its line in the window list, as long as nothing about it changes.
    var row: (frame: CGRect, isOnScreen: Bool, row: [String: Any])?

    fileprivate init(_ id: UInt32, _ app: FakeApp, _ frame: CGRect) { (self.id, self.app, own, shown, group) = (id, app, frame, frame, id) }

    /// Also one that waits in a corner. The desktop doesn't show while a native fullscreen Space is in front of it.
    var isOnScreen: Bool { isOnShownSpace && (!app.isHidden || app.isStillSeen) && !isOpening }

    /// Also while a native fullscreen Space is in front of the desktop.
    var isOnDesktop: Bool { place == .desktop && (!app.isHidden || app.isStillSeen) && !isOpening }

    fileprivate var isOnShownSpace: Bool {
        switch place {
            case .desktop: app.mac.spaces.isEmpty || app.mac.spaces[app.mac.display(of: self)] == nil
            case .fullscreen: app.mac.spaces.values.contains { $0 === self }
            case .dock, .behindTab, .closed: false
        }
    }
}

/// An app on the fake Mac: what it answers, how long it takes, and what it does with its windows. All requests go through
/// its one main thread, in order. A request that nobody waits for any more is carried out all the same.
final class FakeApp: @unchecked Sendable {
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
        /// From being in front until the program is told. For one that comes late there is `comesAfter`.
        var tellsAfter = 0 ... 0
        /// macOS stops its windows this far above the corner they are sent to.
        var lift: CGFloat = 0
        /// This much of its windows stays in sight in a corner.
        var sliver: CGSize?
        var smallest = CGSize.zero
        /// Sizes are whole numbers of these, as in a terminal.
        var cell: CGSize?
        var refusesSizes = false
        /// macOS gives no picture of its windows.
        var refusesPictures = false
        /// It puts a window this far from where it was asked to, for example out from under the menu bar.
        var shift = CGPoint.zero
        /// Another program switches the flag on this long after the app came to the front.
        var flagInFront: ClosedRange<Micro>?
        /// And this long after somebody switched it off.
        var flagAgainAfter: Micro?
        /// It answers with an error and does it all the same, as Electron with the flag.
        var errsOnFlag = false
        /// It ends this long after its last window has closed, as System Settings and the calculator do. All others stay in front without one: macOS shows
        /// another app by itself only if the one in front has ended or is hidden (measured on macOS 26, 60 of 60).
        var endsWithLastWindow: ClosedRange<Micro>?
        /// From listing a new window until it is on the screen and has the keyboard.
        var opensAfter = 0 ... 0
        /// This long after a window has come from another display, macOS cuts its size where that display ends. The app says that
        /// it has the size it was asked for (BASE/w10-w.md: 955 asked, 741 on the screen).
        var cutsSizesFor: Micro = 0
        /// Nobody has ever seen this one, not even the person: a panel for later, for example. Only the window list has it.
        var hasHiddenWindow = false
        /// "Do you want to save?": its windows stay when somebody presses their close button.
        var asksBeforeClosing = false
    }

    let pid: Int32
    let name: String
    unowned let mac: FakeMac
    /// The program's thread for it.
    private(set) var thread: FakeAppThread
    /// Whoever wants to know what happens in it. `notice` is a name of Accessibility.
    var listener: ((_ notice: String, _ window: UInt32) -> Void)?
    var traits: Traits
    var random: BenchRandom

    /// `AXEnhancedUserInterface`. While it is on, a window that is asked to move slides there.
    private(set) var flag: Bool
    /// What it would be if the engine had never touched it.
    private(set) var flagOfOthers: Bool
    private var othersSetFlagAt: Micro = -1
    /// Somebody asked for the flag, or set it: when, and how many requests there had been.
    private var flagKnown: (at: Micro, requests: Int) = (-1, 0)
    /// The window that gets the keyboard when the app is in front.
    fileprivate(set) var mainWindow: FakeWindow?
    fileprivate(set) var isHidden = false
    /// It is hidden, and its windows haven't gone yet.
    fileprivate(set) var isStillSeen = false
    /// Other programs hear of it later. That it shows again they know at once.
    var isKnownToBeHidden: Bool { isHidden && isToldHidden }
    fileprivate var isToldHidden = false
    fileprivate var hiddenToldAt: Micro = 0
    private(set) var hasEnded = false
    /// When a window of it closed last.
    fileprivate(set) var closedAt: Micro?
    /// macOS has said so.
    fileprivate(set) var isKnownToHaveEnded = false
    /// This many requests from now on fail at once: nothing happens, and the app says so.
    var failures = 0
    /// This many requests to come to the front from now on have no effect.
    var ignoredActivations = 0
    /// When it was asked to come to the front, and hasn't since.
    fileprivate(set) var expected: [Micro] = []

    private(set) var requests = 0
    /// Its main thread does something else until then.
    private var freeAt: Micro = 0
    private var hungUntil: Micro = 0
    /// It has just been started: until then macOS has nobody to ask, and says so at once, and until then the app is busy with itself.
    private var deafUntil: Micro = 0, isUpAt: Micro = 0
    var isStarting: Bool { isHung && mac.clock.now < isUpAt }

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
        thread = FakeAppThread(mac.clock, mac.main)
    }

    /// The program has gone, and nobody asks or listens any more. What it was asked before it still carries out.
    /// A program that crashes can't give the flag back. The next one has to.
    func isLeft() {
        thread.finish()
        thread = FakeAppThread(mac.clock, mac.main)
        listener = nil
    }

    var windows: [FakeWindow] { mac.order.filter { $0.app === self && $0.place != .closed } }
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

    /// The longest that this many requests take. One of them can be a slow one.
    func need(_ requests: Int) -> Micro {
        switch traits.cost {
            case .steady(let time): requests * time * 11 / 10
            case .spiky(let time, let spike, _): (requests * time + spike) * 11 / 10
        }
    }

    /// Called on the app's thread, which waits for the answer, but only so long.
    private func ask<T>(_ limit: Duration, _ what: @autoclosure () -> String, _ handle: @escaping () -> AppReply<T>) -> AppReply<T> {
        let clock = mac.clock, limit = limit.micro, cost = nextCost()
        requests += 1
        mac.trace.add("  \(name) is asked: \(what())")
        if thread.isOver { return .gone }
        if hasEnded || clock.now < deafUntil {
            thread.spend(50)
            return hasEnded ? .refused : .silent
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

    /// `AXFrontmost`: the app comes to the front by itself once it gets to it, and macOS refuses it nothing. Nobody waits for the answer.
    func comesForward() {
        if hasEnded { return }
        expected.append(mac.clock.now)
        backlog.append(Request(nextCost()) { [self] isAlive in
            if isAlive { mac.comesSoon(self) }
        })
        serve()
    }

    // MARK: What it says

    /// It tells whoever listens. While it hangs, nobody hears anything.
    fileprivate func says(_ notice: String, about window: FakeWindow) {
        if !window.unsaid.insert(notice).inserted { return }
        mac.later(mac.pick(500 ... 3.ms)) { [self] in sayNow(notice, window) }
    }

    private func sayNow(_ notice: String, _ window: FakeWindow) {
        if hungUntil == .max { return unsaid.append { [self] in sayNow(notice, window) } }
        if isHung { return mac.later(hungUntil - mac.clock.now) { [self] in sayNow(notice, window) } }
        window.unsaid.remove(notice)
        if !hasEnded { listener?(notice, window.id) }
    }

    private var unsaid: [() -> Void] = []

    // MARK: What happens to it

    /// It answers nobody for this long, or until `wakesUp`.
    func hangs(for time: Micro? = nil) { hungUntil = time.map { max(hungUntil, mac.clock.now + $0) } ?? .max }

    /// Nil if it ran from the beginning.
    private(set) var startedAt: Micro?

    fileprivate func startsUp(for time: Micro) {
        hangs(for: time)
        (startedAt, deafUntil, isUpAt) = (mac.clock.now, mac.clock.now + time / 3, mac.clock.now + time)
    }

    func wakesUp() {
        guard isHung else { return }
        hungUntil = mac.clock.now
        serve()
        let unsaid = unsaid
        self.unsaid = []
        for say in unsaid { say() }
    }

    /// The main window of the app, as the app has it. When another tab comes to the front, real apps say only that the main window has
    /// changed (AppKit, Finder and Terminal on macOS 26 and 27).
    fileprivate func becomes(_ window: FakeWindow?, isOtherTab: Bool = false) {
        if mainWindow === window { return }
        mainWindow = window
        if let window { says(isOtherTab ? kAXMainWindowChangedNotification : kAXFocusedWindowChangedNotification, about: window) }
    }

    fileprivate func ends() {
        hasEnded = true
        let open = backlog
        backlog = []
        for request in open { finish(request, isAlive: false) }
    }

    /// Another program, or macOS. Its request waits in the same queue as everybody's, also behind those we gave up on.
    func othersSetFlag(_ value: Bool) {
        if hasEnded { return }
        backlog.append(Request(nextCost()) { [self] isAlive in
            if isAlive { (flag, flagOfOthers, othersSetFlagAt) = (value, value, mac.clock.now) }
        })
        serve()
    }

    /// It was asked to come to the front and hasn't yet. One that ignores that never does.
    var isExpected: Bool { expected.contains { mac.clock.now - $0 < 1300.ms } }

    fileprivate func hasCome() { if !expected.isEmpty { expected.removeFirst() } }

    fileprivate func isInFrontNow() {
        hasCome()
        guard let delay = traits.flagInFront else { return }
        mac.later(pick(delay)) { [self] in othersSetFlag(true) }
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
        // Without any display there is no corner either
        guard !mac.displays.isEmpty, mac.isOutOfSight(CGRect(origin: asked, size: size)) else { return mac.keptInSight(CGPoint(x: asked.x + traits.shift.x, y: asked.y + traits.shift.y), size) }
        var place = CGPoint(x: asked.x, y: asked.y - traits.lift)
        if let sliver = traits.sliver, let area = mac.displays.first(where: { $0.area.insetBy(dx: -2, dy: -2).intersects(CGRect(origin: asked, size: size)) })?.area {
            place.x = asked.x > area.midX ? area.maxX - sliver.width : area.minX + sliver.width - size.width
            place.y = area.maxY - sliver.height
        }
        return place
    }

    // MARK: The windows it is asked about

    private func window(_ id: UInt32) -> FakeWindow? { mac.windows[id].flatMap { $0.place == .closed ? nil : $0 } }

    private func fails() -> Bool {
        if mac.isLocked || !mac.isPermitted { return true }
        guard failures > 0 else { return false }
        failures -= 1
        return true
    }

    /// macOS asks the app whose window is there.
    /// The first thing that anybody asks, and each request to be told of something.
    func readRole(limit: Duration) -> AppReply<Bool> { ask(limit, "who are you?") { [self] in fails() ? .refused : .answer(true) } }
    func readAtPointer(limit: Duration) -> AppReply<Bool> { ask(limit, "what is at the pointer?") { [self] in fails() ? .refused : .answer(true) } }
    func readMainWindow(limit: Duration) -> AppReply<UInt32?> { ask(limit, "main window?") { [self] in fails() ? .refused : .answer(mainWindow?.id) } }

    /// Also those in the Dock. Tabs that don't show are missing, and so is everything on a Space that doesn't show.
    func readWindows(limit: Duration) -> AppReply<[UInt32]> {
        ask(limit, "windows?") { [self] in fails() ? .refused : .answer(mac.windows.values.filter { $0.app === self && ($0.place == .dock || $0.isOnShownSpace) }.map(\.id).sorted()) }
    }

    /// Any question about one window.
    func readPlace(_ id: UInt32, limit: Duration) -> AppReply<(place: FakeWindow.Place, frame: CGRect)> {
        ask(limit, "about \(id)?") { [self] in
            guard let window = window(id) else { return .gone }
            return fails() ? .refused : .answer((window.place == .dock && !window.isKnownInDock ? .desktop : window.place, window.own))
        }
    }

    func pressClose(_ id: UInt32, limit: Duration) -> AppReply<Void> {
        ask(limit, "close \(id)") { [self] in
            guard let window = window(id) else { return .gone }
            if fails() || window.hasNoCloseButton { return .refused }
            if !traits.asksBeforeClosing { mac.close(window) }
            return .answer(())
        }
    }
}

extension FakeApp: WriterApp {
    func readFlag(limit: Duration) -> AppReply<Bool> {
        ask(limit, "flag?") { [self] in
            flagKnown = (mac.clock.now, requests)
            return fails() ? .refused : .answer(flag)
        }
    }

    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> {
        ask(limit, "flag \(value ? "on" : "off")") { [self] in
            if fails() { return .refused }
            flag = value
            flagKnown = (mac.clock.now, requests)
            if !value, flagOfOthers, let delay = traits.flagAgainAfter { mac.later(delay) { [self] in othersSetFlag(true) } }
            return traits.errsOnFlag ? .refused : .answer(())
        }
    }

    func readFrame(_ id: UInt32, limit: Duration) -> AppReply<CGRect> {
        ask(limit, "frame of \(id)?") { [self] in
            guard let window = window(id) else { return .gone }
            return fails() ? .refused : .answer(CGRect(origin: window.own.origin, size: window.claims ?? window.own.size))
        }
    }

    func setTopLeft(_ id: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        ask(limit, "\(id) to \(Int(topLeft.x)),\(Int(topLeft.y))") { [self] in
            guard let window = window(id) else { return .gone }
            if fails() { return .refused }
            let target = place(topLeft.asCGPoint, window.own.size)
            let distance = max(abs(window.own.minX - target.x), abs(window.own.minY - target.y))
            window.positions += 1
            mac.watcher?.wrote(window, .position(topLeft.asCGPoint))
            if distance == 0 { return .answer(()) }
            if flag, distance >= 5, othersSetFlagAt >= flagKnown.at, requests - flagKnown.requests <= 1 { window.surprisedAt = mac.clock.now }
            let before = mac.display(of: window)
            mac.move(window, to: CGRect(origin: target, size: window.own.size), after: pick(traits.showsAfter), slides: flag && distance >= 5)
            if traits.cutsSizesFor > 0, mac.display(of: window) != before, let left = mac.displays.first(where: { $0.id == before })?.frame { window.left = (left, mac.clock.now + traits.cutsSizesFor) }
            return .answer(())
        }
    }

    func setSize(_ id: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> {
        ask(limit, "\(id) to \(Int(size.width))x\(Int(size.height))") { [self] in
            guard let window = window(id) else { return .gone }
            if fails() || traits.refusesSizes { return .refused }
            var new = self.size(size)
            window.claims = nil
            if let left = window.left, mac.clock.now < left.until {
                let whole = new
                // As seen on a real one it takes away a part, not the whole window
                if window.own.minX < left.display.maxX { new.width = min(new.width, max(left.display.maxX - window.own.minX, whole.width / 2)) }
                if window.own.minY < left.display.maxY { new.height = min(new.height, max(left.display.maxY - window.own.minY, whole.height / 2)) }
                if new != whole { window.claims = whole }
            }
            window.sizes += 1
            mac.watcher?.wrote(window, .size(size))
            if new == window.own.size { return .answer(()) }
            mac.move(window, to: CGRect(origin: window.own.origin, size: new), after: pick(traits.showsAfter) + pick(traits.resizesAfter), slides: false)
            freeAt = max(freeAt, mac.clock.now + traits.draws)
            return .answer(())
        }
    }

    func raise(_ id: UInt32, limit: Duration) -> AppReply<Void> {
        ask(limit, "raise \(id)") { [self] in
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
        // No app opens one that is smaller than it lets it become
        let window = FakeWindow(nextWindow(), app, CGRect(origin: frame.origin, size: app.size(frame.size)))
        windows[window.id] = window
        order.append(window)
        if app.mainWindow == nil { app.mainWindow = window }
        return window
    }

    /// The app's own idea changes at once, the screen later. What is on its way arrives first. But nothing ends a slide (AppWriter.swift):
    /// a place asked for meanwhile is taken at once, and the next step of the slide takes it away again. It ends where it was going.
    fileprivate func move(_ window: FakeWindow, to frame: CGRect, after delay: Micro, slides: Bool) {
        if window.place == .fullscreen { return }
        let motion = window.motion
        func show(_ frame: CGRect) {
            guard window.motion == motion, window.shown != frame else { return }
            hasChanged(window, to: frame)
        }
        if let slide = window.slide, clock.now < slide.end {
            let isSize = frame.size != window.own.size
            window.own = frame
            if !isSize { return show(CGRect(origin: frame.origin, size: window.shown.size)) }
            window.settles = max(window.settles, clock.now + delay)
            clock.at(clock.now + delay) { show(CGRect(origin: window.shown.origin, size: frame.size)) }
            return
        }
        let start = max(clock.now + delay, window.settles)
        if !slides {
            window.own = frame
            window.settles = start
            if start == clock.now { show(frame) } else { clock.at(start) { show(frame) } }
            return
        }
        window.settles = start + Self.slide
        window.slide = (frame.origin, window.settles)
        var from = window.shown
        clock.at(start) { from = window.shown }
        // All steps now: what is asked for later arrives later, also if that is at the same time as the last step
        for step in 1 ... Self.slideSteps {
            clock.at(start + Self.slide * step / Self.slideSteps) {
                guard window.motion == motion else { return }
                // Only its place. A size that was asked for later may be there already
                window.own.origin = step == Self.slideSteps ? frame.origin : from.moved(to: frame, by: CGFloat(step) / CGFloat(Self.slideSteps)).origin
                show(CGRect(origin: window.own.origin, size: window.shown.size))
            }
        }
    }

    /// Without any app being asked: a hand, the app itself, or macOS.
    func put(_ window: FakeWindow, at frame: CGRect) {
        window.motion += 1
        window.settles = clock.now
        window.slide = nil
        window.own = frame
        guard window.shown != frame else { return }
        hasChanged(window, to: frame)
    }

    private func hasChanged(_ window: FakeWindow, to frame: CGRect) {
        let before = window.shown
        window.shown = frame
        trace.add("window \(window.id) is seen at \(FakeMac.text(window.shown))\(isOutOfSight(window.shown) ? ", out of sight" : "")")
        watcher?.screenChanged()
        if before.origin != frame.origin { window.app.says(kAXMovedNotification, about: window) }
        if before.size != frame.size { window.app.says(kAXResizedNotification, about: window) }
    }

    fileprivate func raise(_ window: FakeWindow) {
        let app = window.app
        if window.place == .dock || window.place == .behindTab { return }
        trace.add("window \(window.id) is raised")
        app.becomes(window)
        if let first = order.firstIndex(where: { $0.app === app }), let index = order.firstIndex(where: { $0 === window }), index != first {
            order.remove(at: index)
            order.insert(window, at: first)
            watcher?.screenChanged()
        }
        guard front === app else { return }
        order.removeAll { $0 === window }
        order.insert(window, at: 0)
        shows(window)
        watcher?.keysChanged()
    }

    // MARK: The front

    /// The window that gets what is typed.
    var keyWindow: FakeWindow? { front?.mainWindow.flatMap { $0.isOnScreen ? $0 : nil } }

    /// What the program asks macOS for. Only the app's own main window comes along. macOS may refuse it, see `FakeApp.comesForward`.
    func activate(_ app: FakeApp) {
        if app.hasEnded { return }
        app.expected.append(clock.now)
        if app.ignoredActivations > 0 {
            trace.add("\(app.name) ignores that it is to come to the front")
            return app.ignoredActivations -= 1
        }
        comesSoon(app)
    }

    /// One that is in front already stays there, and nothing happens later. But if another one is on its way, nobody knows which
    /// of the two macOS brings last.
    fileprivate func comesSoon(_ app: FakeApp) {
        let delay = app.pick(app.traits.comesAfter)
        if front === app, keyWindow != nil, !apps.contains(where: { $0 !== app && $0.isExpected }) { return app.hasCome() }
        later(delay) { [self] in comesToFront(app) }
    }

    /// The program's own invisible window takes the keyboard. It is on the desktop of this display.
    /// `asUser`: as if a click had asked. Else macOS drops it if the person has pressed a key or clicked since the last shortcut of ours.
    func activateProgram(on display: UInt32, asUser: Bool) {
        if !asUser, shortcutAt < touchedAt { return trace.add("macOS rejects an expired request for our invisible window") }
        if clock.now - programAsked.last > 300.ms { programAsked.first = clock.now }
        programAsked.last = clock.now
        if clock.now - programAsked.first < habits.losesProgramFor { return trace.add("macOS loses that our invisible window is to come") }
        later(pick(habits.programComesAfter)) { [self] in
            leavesSpace(of: display)
            comesToFront(nil, isProgram: true)
            tell("our invisible window") { [self] in if isProgramInFront { $0.desktopGotKeyboard() } }
        }
    }

    /// It is there now. `window` if a person has picked one. Without an app it is the program's own invisible window, or the Finder.
    func comesToFront(_ app: FakeApp?, _ window: FakeWindow? = nil, isProgram: Bool = false) {
        if app?.hasEnded == true { return }
        let before = (front, keyWindow?.id)
        front = app
        isProgramInFront = app == nil && isProgram
        if app != nil { endsReveal() }
        if let app {
            if app.isHidden { shows(app) }
            if let window { app.becomes(window) } else if app.mainWindow == nil { app.becomes(app.windows.first(where: \.isOnScreen)) }
            if let main = app.mainWindow {
                order.removeAll { $0 === main }
                order.insert(main, at: 0)
                shows(main)
            }
            app.isInFrontNow()
        }
        watcher?.screenChanged()
        tellFront()
        if before.0 === app, before.1 == keyWindow?.id { return }
        trace.add("in front: \(app?.name ?? (isProgram ? "the empty desktop" : "the Finder")), window \(keyWindow.map { String($0.id) } ?? "none")")
        watcher?.keysChanged()
    }

    /// macOS has put this app in front itself, because the one before has ended. The window closed while Command was down, and Command went up right before the
    /// program hears of the app: that looks like Cmd-Tab, and nobody can tell them apart.
    private func looksChosen(_ pid: Int32) -> Bool {
        guard let picked, picked.pid == pid else { return false }
        self.picked = nil
        guard let commandUpAt, !keyboard.isCommandDown else { return false }
        return commandDownAt - 10.ms <= picked.closedAt && picked.closedAt <= commandUpAt + 10.ms && clock.now - commandUpAt <= 110.ms
    }

    private func tellFront() {
        let app = front, pid = app?.pid ?? (isProgramInFront ? myPid : Self.finder)
        if pid == frontToTell { return }
        frontToTell = pid
        frontToldAt = max(frontToldAt, clock.now + pick(500 ... 3.ms) + (app.map { $0.pick($0.traits.tellsAfter) } ?? 0))
        later(frontToldAt - clock.now) { [self] in
            main.post("in front: \(app?.name ?? String(pid))") { [self] in
                toldFront = pid
                if looksChosen(pid) { watcher?.mayBeChosen() }
                program?.workspace(NSWorkspace.didActivateApplicationNotification, pid)
            }
        }
    }

    /// The Space that this window is on.
    private func shows(_ window: FakeWindow) {
        let display = display(of: window)
        guard window.place == .fullscreen else { return leavesSpace(of: display) }
        if spaces[display] === window { return }
        spaces.merge(displays(sliding: display).map { ($0, window) }) { $1 }
        watcher?.screenChanged()
        watcher?.keysChanged()
        tellSpaces()
    }

    private func tellSpaces() {
        later(pick(1.ms ... 30.ms) + habits.slidesSpacesFor) { [self] in tell("another Space") { $0.workspace(NSWorkspace.activeSpaceDidChangeNotification, nil) } }
    }

    // MARK: Windows come and go

    /// A new window in front, as after Cmd-N or a click in the Dock.
    func open(_ app: FakeApp, _ frame: CGRect, isDialog: Bool = false) -> FakeWindow {
        let window = makeWindow(app, frame), delay = app.pick(app.traits.opensAfter)
        (window.isOpening, window.isDialog) = (true, isDialog)
        // It has the keyboard once it shows, also if it is the only one, and only then its app says so
        if app.mainWindow === window { app.mainWindow = nil }
        app.says(kAXWindowCreatedNotification, about: window)
        func show() {
            window.isOpening = false
            if window.place != .desktop || app.hasEnded { return }
            if habits.listsNewAfter > 0 {
                window.stillSeen = false
                later(habits.listsNewAfter) { window.stillSeen = nil }
            }
            watcher?.screenChanged()
            comesToFront(app, window)
        }
        if delay == 0 { show() } else { later(delay, show) }
        return window
    }

    /// Somebody has started an app that didn't run, and here it is: in front, and without a window. For this long it answers nobody. Then macOS says that
    /// it has started.
    func launch(_ traits: FakeApp.Traits, flag: Bool, isBusyFor time: Micro) -> FakeApp {
        let app = makeApp("app\(apps.count)", traits, flag: flag)
        app.startsUp(for: time)
        later(time + pick(500 ... 3.ms)) { [self] in
            if !app.hasEnded { tell("has started: \(app.name)") { $0.workspace(NSWorkspace.didLaunchApplicationNotification, app.pid) } }
        }
        comesToFront(app)
        return app
    }

    /// The first window of an app that has been started and is no longer in front. It opens behind the one with the keys.
    func openBehind(_ app: FakeApp, _ frame: CGRect) -> FakeWindow {
        let window = makeWindow(app, frame)
        order.removeAll { $0 === window }
        order.insert(window, at: order.firstIndex { $0 === keyWindow }.map { $0 + 1 } ?? 0)
        app.says(kAXWindowCreatedNotification, about: window)
        if app.mainWindow === window { app.mainWindow = nil }
        app.becomes(window)
        trace.add("window \(window.id) of \(app.name) opens behind the others")
        watcher?.screenChanged()
        return window
    }

    func close(_ window: FakeWindow) {
        guard window.place != .closed else { return }
        if window.place == .desktop, let next = tabAfter(window) {
            next.place = .desktop
            window.place = .closed
            if habits.swapsTabsAfter > 0 {
                (window.stillSeen, next.stillSeen) = (true, false)
                later(habits.swapsTabsAfter) { [self] in
                    (window.stillSeen, next.stillSeen) = (nil, nil)
                    watcher?.screenChanged()
                }
            }
            shows(next, insteadOf: window)
            return window.app.says(kAXUIElementDestroyedNotification, about: window)
        }
        leavesSpaces(window)
        window.place = .closed
        window.app.closedAt = clock.now
        fades(window)
        window.app.says(kAXUIElementDestroyedNotification, about: window)
        leaves(window)
        if let after = window.app.traits.endsWithLastWindow, !window.app.hasEnded {
            later(window.app.pick(after)) { [self] in
                if !windows.values.contains(where: { $0.app === window.app && $0.place != .closed }) { quits(window.app) }
            }
        }
    }

    private func fades(_ window: FakeWindow) {
        guard let time = habits.fadesFor else { return }
        window.stillSeen = true
        later(time) { [self] in
            order.removeAll { $0 === window && window.place == .closed }
            if window.stillSeen == nil { return }
            window.stillSeen = false
            watcher?.screenChanged()
        }
    }

    /// macOS slides back to the desktop.
    private func leavesSpace(of display: UInt32) {
        guard let space = spaces[display] else { return }
        later(300.ms) { [self] in
            guard spaces[display] === space, keyWindow !== space else { return }
            leavesSpaces(space)
        }
    }

    private func leavesSpaces(_ window: FakeWindow) {
        guard spaces.values.contains(where: { $0 === window }) else { return }
        spaces = spaces.filter { $0.value !== window }
        watcher?.screenChanged()
        watcher?.keysChanged()
        tellSpaces()
    }

    /// All its windows go at once, and macOS shows another app.
    func quits(_ app: FakeApp) {
        if app.hasEnded { return }
        let hadWindows = !app.windows.isEmpty
        for tab in windows.values where tab.app === app && tab.place == .behindTab { tab.place = .closed }
        for window in app.windows { close(window) }
        for window in windows.values where window.app === app { window.stillSeen = nil } // Nothing fades then
        app.ends()
        if app.windows.isEmpty, app.mainWindow == nil, front === app, !hadWindows { picksNext(after: app) } // No window of it says so
        later(pick(1.ms ... 10.ms)) { [self] in
            main.post("ended") { [self] in
                app.isKnownToHaveEnded = true
                program?.workspace(NSWorkspace.didTerminateApplicationNotification, app.pid)
            }
        }
    }

    /// Into the Dock, or into a Space of its own.
    func take(_ window: FakeWindow, to place: FakeWindow.Place) {
        guard window.place == .desktop else { return }
        let display = self.display(of: window)
        if place == .fullscreen, let area = displays.first(where: { $0.id == display })?.frame {
            window.frameBefore = window.own
            window.place = place
            spaces.merge(displays(sliding: display).map { ($0, window) }) { $1 }
            put(window, at: area)
            watcher?.screenChanged()
            tellSpaces()
        } else {
            window.place = place
            window.dockToldAt = clock.now + habits.tellsMinimisedAfter
            if window.isKnownInDock { window.app.says(kAXWindowMiniaturizedNotification, about: window) } else {
                later(habits.tellsMinimisedAfter) { if window.isKnownInDock { window.app.says(kAXWindowMiniaturizedNotification, about: window) } }
            }
            leaves(window)
        }
    }

    func bringBack(_ window: FakeWindow, at frame: CGRect? = nil) {
        guard window.place == .dock || window.place == .fullscreen else { return }
        let wasFullscreen = window.place == .fullscreen
        window.place = .desktop
        if wasFullscreen { leavesSpaces(window) } else { window.app.says(kAXWindowDeminiaturizedNotification, about: window) }
        if let frame = frame ?? window.frameBefore { put(window, at: frame) }
        window.frameBefore = nil
        watcher?.screenChanged()
        if !wasFullscreen || front === window.app { comesToFront(window.app, window) }
    }

    func hide(_ app: FakeApp) {
        if app.isHidden { return }
        app.isHidden = true
        if habits.hidesWindowsAfter > 0 {
            app.isStillSeen = true
            later(habits.hidesWindowsAfter) { [self] in
                app.isStillSeen = false
                watcher?.screenChanged()
            }
        }
        watcher?.screenChanged()
        tellHidden(app)
        if front === app {
            watcher?.keysChanged()
            picksNext(after: app)
        }
    }

    func unhide(_ app: FakeApp) { if app.isHidden { comesToFront(app) } }

    /// `NSRunningApplication.unhide`: its windows are back, and the app in front stays there.
    func unhideInPlace(_ app: FakeApp) {
        later(pick(1.ms ... 5.ms)) { [self] in
            guard app.isHidden, !app.hasEnded else { return }
            shows(app)
            watcher?.screenChanged()
        }
    }

    /// After waking up, the window list has none of the windows for this long, and then has them one after the other. Nobody has measured
    /// that. `NativeTabsTest` says so.
    func listsNone(for time: Micro, apart: Micro = 0) {
        let windows = windows.values.filter { $0.place == .desktop }.sorted { $0.id < $1.id }
        for (number, window) in windows.enumerated() {
            window.stillSeen = false
            later(time + number * apart) { [self] in
                window.stillSeen = nil
                watcher?.screenChanged()
            }
        }
        watcher?.screenChanged()
    }

    private func shows(_ app: FakeApp) {
        app.isHidden = false
        tellHidden(app)
    }

    /// In the order in which it happens.
    private func tellHidden(_ app: FakeApp) {
        let isHidden = app.isHidden
        app.hiddenToldAt = max(app.hiddenToldAt, clock.now + pick(1.ms ... 5.ms) + (isHidden ? habits.tellsHiddenAfter : 0))
        later(app.hiddenToldAt - clock.now) { [self] in
            main.post(isHidden ? "hidden" : "unhidden") { [self] in
                app.isToldHidden = isHidden
                program?.workspace(isHidden ? NSWorkspace.didHideApplicationNotification : NSWorkspace.didUnhideApplicationNotification, app.pid)
            }
        }
    }

    /// Another tab shows in the same place: the last one that was there before, or a new one.
    func changeTab(_ old: FakeWindow, isNew: Bool) -> FakeWindow {
        let known = isNew ? nil : tabAfter(old), new = known ?? makeWindow(old.app, old.shown)
        (new.place, new.group, old.place) = (.desktop, old.group, .behindTab)
        if new.level != old.level { new.level = old.level }
        shows(new, insteadOf: old)
        if known == nil { old.app.says(kAXWindowCreatedNotification, about: new) }
        return new
    }

    /// What the window's tab bar has.
    func tabsCount(_ id: UInt32) -> Int { windows[id].map { window in windows.values.count { $0.group == window.group && $0.place != .closed } } ?? 0 }

    /// The tab that shows once this one is closed.
    func tabAfter(_ window: FakeWindow) -> FakeWindow? {
        let others = windows.values.filter { $0 !== window && $0.group == window.group && $0.place != .closed }
        return others.first { $0.place != .behindTab } ?? others.max { $0.id < $1.id }
    }

    /// The window of the tabs is one thing on the screen. What is on its way for it arrives for the tab that shows.
    private func shows(_ new: FakeWindow, insteadOf old: FakeWindow) {
        new.motion += 1
        let slide = old.slide.flatMap { clock.now < $0.end ? $0 : nil }, target = CGRect(origin: slide?.target ?? old.own.origin, size: old.own.size)
        (new.own, new.shown, new.settles, new.slide) = (old.shown, old.shown, 0, nil)
        if target != old.shown { move(new, to: target, after: max(0, old.settles - clock.now), slides: false) }
        order.removeAll { $0 === new }
        order[order.firstIndex { $0 === old }!] = new
        if old.app.mainWindow === old { old.app.becomes(new, isOtherTab: old.place != .closed) }
        watcher?.screenChanged()
        watcher?.keysChanged()
    }

    private func leaves(_ window: FakeWindow) {
        let app = window.app, hadKeys = front === app && app.mainWindow === window
        // While it fades, the list has it where it was
        if window.stillSeen != true { order.removeAll { $0 === window && window.place == .closed } }
        if app.mainWindow === window { app.mainWindow = nil }
        watcher?.screenChanged()
        if hadKeys { watcher?.keysChanged() }
        later(pick(2.ms ... 50.ms)) { [self] in
            if app.mainWindow == nil { app.becomes(app.windows.first(where: \.isOnScreen)) }
            guard hadKeys, front === app else { return }
            if app.mainWindow != nil {
                if let again = habits.takesKeysAgainAfter {
                    later(again) { [self] in
                        if front != nil { return }
                        if habits.takesKeysUnheard { (frontToTell, toldFront) = (app.pid, app.pid) }
                        comesToFront(app)
                    }
                }
                return comesToFront(app)
            }
            if app.hasEnded { picksNext(after: app) }
        }
    }

    /// macOS puts the app of the next window in front, also if that window waits in a corner. Without one it is the Finder.
    private func picksNext(after app: FakeApp) {
        later(pick(2.ms ... 30.ms)) { [self] in
            guard front === app else { return }
            if app.hasEnded, let closedAt = app.closedAt { picked = (order.first { $0.app !== app && $0.isOnScreen }?.app.pid ?? Self.finder, closedAt) }
            guard let next = order.first(where: { $0.app !== app && $0.isOnScreen }) else { return comesToFront(nil) }
            comesToFront(next.app, next)
        }
    }
}

extension CGRect {
    fileprivate func moved(to other: CGRect, by part: CGFloat) -> CGRect {
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { part == 1 ? b : a + (b - a) * part }
        return CGRect(x: between(minX, other.minX), y: between(minY, other.minY), width: between(width, other.width), height: between(height, other.height))
    }
}
