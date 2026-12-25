@testable import AppBundle
import CoreGraphics

/// A made-up Mac around `SwitchOwner.step`: apps, macOS, the pictures, a user and a small tree. Time is its own, in
/// milliseconds, so everything happens in the same order on every machine. The engine's real session is not in here, that
/// is what `PassBench` is for.
///
///     let world = SwitchWorld()
///     let old = world.window(on: "1"), new = world.window(on: "2")
///     world.start("1")
///     world.app(of: new).delay = 150
///     world.switchTo("2")
///     world.settle()
///     #expect(world.happened(.seen(new), .parked(old)))
final class SwitchWorld {
    typealias Owner = SwitchOwner
    typealias WindowId = SwitchOwner.WindowId
    typealias DisplayId = SwitchOwner.DisplayId

    // MARK: Log

    enum Entry: Equatable {
        case command(String), wish(Int)
        // The owner
        case asked(WindowId), parked(WindowId), askedFocus(WindowId?), covers(DisplayId), holds(DisplayId), lands(DisplayId), cancels(DisplayId), refresh
        // Apps and macOS
        case moved(WindowId), took(WindowId), failed(WindowId), front(WindowId?), pulled(WindowId)
        /// First list with the window at its place after it was asked for.
        case seen(WindowId)
        case covered(DisplayId), plain(DisplayId), lifted(DisplayId)
    }

    private(set) var log: [(at: Int, what: Entry)] = []
    private func note(_ entry: Entry) { log.append((now, entry)) }
    func clearLog() { log = [] }
    var text: String { log.map { "\($0.at) ms: \($0.what)" }.joined(separator: "\n") }
    func count(_ entry: Entry) -> Int { log.count { $0.what == entry } }
    func time(_ entry: Entry) -> Int? { log.first { $0.what == entry }?.at }
    func lastTime(_ entry: Entry) -> Int? { log.last { $0.what == entry }?.at }
    /// Each one after the one before it.
    func happened(_ entries: Entry...) -> Bool {
        var rest = log[...]
        for entry in entries {
            guard let index = rest.firstIndex(where: { $0.what == entry }) else { return false }
            rest = rest[(index + 1)...]
        }
        return true
    }

    /// What went wrong on the way, seen from the real places.
    private(set) var faults: [String] = []
    private func fault(_ text: String) { if faults.count < 20 { faults.append("\(now) ms: \(text)") } }

    // MARK: Clock

    private(set) var now = 0
    private var events: [(at: Int, order: Int, run: () -> Void)] = []
    private var order = 0

    func after(_ time: Int, _ run: @escaping () -> Void) {
        order += 1
        events.append((now + max(0, time), order, run))
    }

    /// Runs what is due in this time.
    func pass(_ time: Int) {
        let end = now + time
        while let index = events.indices.min(by: { (events[$0].at, events[$0].order) < (events[$1].at, events[$1].order) }), events[index].at <= end {
            let event = events.remove(at: index)
            now = event.at
            event.run()
        }
        now = end
    }

    /// Until nothing happens any more. False if it never ends.
    @discardableResult
    func settle(limit: Int = 60000) -> Bool {
        let end = now + limit
        while let next = events.map(\.at).min(), next <= end { pass(next - now) }
        return events.isEmpty
    }

    // MARK: Apps and windows

    final class App {
        let id: Owner.AppId
        /// For each call it answers.
        var delay = 5
        var failures = 0
        /// A move is a slide of this length, while the app says at once that it is there.
        var slide = 0
        /// From the moment it takes the request until it is in front. Nothing stops it then.
        var comesToFrontAfter = 1
        /// The focus waits behind its other work, as with several displays or windows.
        var queuesFocus = false
        var smallestWidth: CGFloat = 0
        /// It says that it has the new size, and draws it this much later.
        var sizeLag = 0
        /// Every place it is asked for ends up this far to the right.
        var shift: CGFloat = 0
        /// The same for its height. A list of 12 pt is still the place it was asked for.
        var drop: CGFloat = 0
        /// Its sizes are whole character cells of this width.
        var cell: CGFloat = 0
        /// So many sizes it answers with an error, after it has taken the place. Parked, the error is the same.
        var sizeErrors = 0
        /// macOS keeps this much more of its parked windows in view.
        var sliver: CGFloat = 0
        /// For this long after it has come to another display, its size is cut at the edge of the old one.
        var cutsFor = 0
        /// The list has it at the old place for so long after it has come to another display, and nobody tells of it then.
        var showsAfter = 0
        /// It only says that it is done, whatever it made of the size. Else it says which size it has.
        var claimsItsSize = true
        /// So many sizes it says yes to and forgets.
        var lostSizes = 0
        /// So many requests to come to the front get lost.
        var lostFocus = 0
        /// Parked windows of real apps sit this far above the corner they were asked for.
        var parkedHeight: CGFloat = 31
        /// It says yes and goes back to its place when parked.
        var refusesParking = false
        var hangs = false { didSet { if !hangs { let all = stuck; stuck = []; all.forEach { $0() } } } }
        /// It hangs, nobody waits longer than `delay`, and what it was asked for is lost.
        var isSilent = false
        fileprivate var stuck: [() -> Void] = []
        fileprivate var jobs: [Job] = []
        fileprivate var isBusy = false
        fileprivate enum Job: Equatable { case frame(WindowId), focus(WindowId, Int) }
        fileprivate init(_ id: Owner.AppId) { self.id = id }
    }

    struct Window {
        let app: App
        var workspace: String
        var isFree: Bool
        var isAway = false
        /// Where a free window belongs: where it was at the start, or where the user put it.
        var place: CGRect?
        fileprivate var from: CGRect, to: CGRect, start = 0, slide = 0
        fileprivate var open: (number: Int, frame: CGRect?, sizing: Bool, display: DisplayId)?
        fileprivate var target: CGRect?
        /// It still counts as being there.
        fileprivate var old: (display: CGRect, until: Int)?
        fileprivate var shown: (frame: CGRect, until: Int)?
    }

    private(set) var windows: [WindowId: Window] = [:]
    private(set) var apps: [App] = []
    private var lastWindow: WindowId = 100
    /// Which tab took the place of which.
    private var tabs: [WindowId: WindowId] = [:]

    func frame(_ id: WindowId) -> CGRect {
        let window = windows[id]!
        guard now < window.start + window.slide else { return window.to }
        let part = max(0, CGFloat(now - window.start) / CGFloat(window.slide))
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        return CGRect(x: between(window.from.minX, window.to.minX), y: between(window.from.minY, window.to.minY), width: window.to.width, height: window.to.height)
    }

    func isHidden(_ id: WindowId) -> Bool {
        displays.allSatisfy {
            let part = $0.area.intersection(frame(id))
            return part.isNull || part.width <= 2 || part.height <= 2
        }
    }

    func app(of window: WindowId) -> App { windows[window]!.app }

    func newApp() -> App {
        apps.append(App(Owner.AppId(apps.count + 1)))
        return apps.last!
    }

    @discardableResult
    func window(on workspace: String, app: App? = nil, free: Bool = false) -> WindowId {
        lastWindow += 1
        let area = displays.first { $0.id == display(of: workspace) }!.area
        let frame = CGRect(x: area.minX + 200 + CGFloat(lastWindow % 7) * 30, y: 100 + CGFloat(lastWindow % 5) * 20, width: 700, height: 500)
        windows[lastWindow] = Window(app: app ?? newApp(), workspace: workspace, isFree: free, place: free && !isBlind ? frame : nil, from: frame, to: frame)
        order(of: workspace) { $0.append(lastWindow) }
        return lastWindow
    }

    private func move(_ id: WindowId, _ frame: CGRect, slide: Int = 0) {
        guard windows[id] != nil else { return }
        windows[id]!.from = self.frame(id)
        windows[id]!.to = frame
        windows[id]!.start = now
        windows[id]!.slide = slide
        moved.insert(id)
        if slide > 0 { after(slide) { [self] in noticeMove() } }
        noticeMove()
    }

    /// Before the start: what an engine that crashed left behind.
    func isFoundInTheCorner(_ id: WindowId) {
        let window = windows[id]!
        windows[id]!.to.origin = corner(window.to.size, display(of: window.workspace), window.app)
        windows[id]!.place = nil
    }

    private var willLook = false
    /// Apps tell about each move, whoever caused it.
    private func noticeMove() {
        guard !willLook, !hasQuit else { return }
        willLook = true
        after(3) { [self] in willLook = false; look() }
    }

    // MARK: Apps at work

    private func handleNext(_ app: App) {
        guard !app.isBusy, !app.jobs.isEmpty else { return }
        let job = app.jobs.removeFirst()
        app.isBusy = true
        func finish() { app.isBusy = false; handleNext(app) }
        switch job {
            case .focus(let window, let number):
                // The last chance to drop it
                after(0) { [self] in answer(app) { [self] in if number == newestFocus, windows[tabs[window] ?? window] != nil { activate(tabs[window] ?? window) }; finish() } }
            case .frame(let asked):
                var id: WindowId { tabs[asked] ?? asked }
                guard let ask = windows[id]?.open else { return finish() }
                windows[id]!.open = nil
                after(app.delay) { [self] in answer(app) { [self] in
                    guard windows[id] != nil else { return finish() }
                    if ask.number == withdrawn { return finish() }
                    if app.isSilent {
                        note(.failed(id))
                        feed(.answered(ask.number, .silent))
                        return finish()
                    }
                    if app.failures > 0 || isLocked {
                        app.failures = max(0, app.failures - 1)
                        note(.failed(id))
                        feed(.answered(ask.number, .failed))
                        return finish()
                    }
                    let size = windows[id]!.to.size, before = windows[id]!.to
                    let isRefused = ask.frame == nil && app.refusesParking
                    strayed.remove(id)
                    let left = displays.max { shared($0, id) < shared($1, id) }?.area
                    if !isRefused { move(id, CGRect(origin: ask.frame.map { CGPoint(x: $0.minX + app.shift, y: $0.minY + app.drop) } ?? corner(size, ask.display, app), size: size), slide: app.slide) }
                    if let left, left != displays.max(by: { shared($0, id) < shared($1, id) })?.area { (windows[id]!.old, windows[id]!.shown) = ((left, now + app.cutsFor), (before, now + app.showsAfter)) }
                    note(.moved(id))
                    feed(.answered(ask.number, .moved))
                    if app.sizeErrors > 0 {
                        app.sizeErrors -= 1
                        note(.failed(id))
                        feed(.answered(ask.number, .failed))
                        return finish()
                    }
                    guard ask.sizing, let frame = ask.frame else {
                        note(.took(id))
                        feed(.answered(ask.number, ask.frame == nil ? .parked(from: before) : .done))
                        return finish()
                    }
                    after(app.delay) { [self] in answer(app) { [self] in
                        if app.lostSizes > 0, windows[id] != nil {
                            app.lostSizes -= 1
                            note(.took(id))
                            feed(.answered(ask.number, .done))
                        } else if windows[id] != nil {
                            var size = CGSize(width: max(frame.width, app.smallestWidth), height: frame.height)
                            if app.cell > 0 { size.width = (size.width / app.cell).rounded(.down) * app.cell }
                            if let old = windows[id]!.old, now < old.until {
                                let origin = windows[id]!.to.origin
                                if origin.x < old.display.maxX { size.width = min(size.width, old.display.maxX - origin.x) }
                                if origin.y < old.display.maxY { size.height = min(size.height, old.display.maxY - origin.y) }
                            }
                            after(app.sizeLag) { [self] in
                                guard windows[id] != nil else { return }
                                windows[id]!.to.size = size
                                moved.insert(id)
                                noticeMove()
                            }
                            note(.took(id))
                            feed(.answered(ask.number, app.claimsItsSize ? .done : .took(CGRect(origin: windows[id]!.to.origin, size: size))))
                        }
                        finish()
                    } }
                } }
        }
    }

    private func answer(_ app: App, _ run: @escaping () -> Void) { if app.hangs { app.stuck.append(run) } else { run() } }

    private func corner(_ size: CGSize, _ display: DisplayId, _ app: App) -> CGPoint {
        let area = (displays.first { $0.id == display } ?? displays[0]).area
        let isLeft = displays.contains { $0.area.minX >= area.maxX } // The neighbour is on the right
        return CGPoint(x: isLeft ? area.minX + 1 + app.sliver - size.width : area.maxX - 1 - app.sliver, y: area.maxY - app.parkedHeight)
    }

    private var newestFocus = 0
    private(set) var front: WindowId?
    /// The invisible window has the keys. Without it and without a window in front, they may go anywhere.
    private(set) var isDesktopHeld = false

    private func activate(_ window: WindowId) {
        if app(of: tabs[window] ?? window).lostFocus > 0 { return app(of: tabs[window] ?? window).lostFocus -= 1 }
        after(app(of: tabs[window] ?? window).comesToFrontAfter) { [self] in comesToFront(window) }
    }

    private func comesToFront(_ asked: WindowId?) {
        let window = asked.map { tabs[$0] ?? $0 }
        if let window, windows[window] == nil || windows[window]!.isAway { return }
        guard front != window else { return }
        front = window
        if window != nil { isDesktopHeld = false }
        note(.front(window))
        feed(.front(window))
    }

    // MARK: macOS

    static let main = Owner.Display(id: 1, area: CGRect(x: 0, y: 25, width: 1600, height: 1000))
    static let second = Owner.Display(id: 2, area: CGRect(x: 1600, y: 0, width: 1400, height: 900))
    private(set) var displays: [Owner.Display]
    private(set) var isLocked = false
    /// The list can't be read.
    var isBlind = false
    /// Mission Control: every window is reported small, and `WindowSight` doesn't pass such a list on.
    var isScaled = false { didSet { noticeMove() } }

    private func look() {
        guard !hasQuit else { return }
        if isBlind || isScaled { return feed(.looked(nil)) }
        moved = moved.filter { id in windows[id]?.shown.map { now < $0.until } ?? false } // The list doesn't have those yet
        var frames: [WindowId: CGRect?] = [:]
        for (id, window) in windows {
            if window.isAway { frames[id] = .some(nil); continue }
            let frame = window.shown.flatMap { now < $0.until ? $0.frame : nil } ?? frame(id)
            frames[id] = frame
            if let target = window.target, isNear(frame, target) { windows[id]!.target = nil; note(.seen(id)) }
        }
        feed(.looked(frames))
    }

    private func isNear(_ frame: CGRect, _ other: CGRect) -> Bool { abs(frame.minX - other.minX) <= 3 && abs(frame.minY - other.minY) <= 12 }

    // MARK: Pictures

    enum Pictures { case none, covers(after: Int), plain, hang }
    var pictures = Pictures.none
    private var covers: [DisplayId: (number: Int, since: Int)] = [:]
    /// Displays whose first cover has not answered.
    private var awaited: [DisplayId: Int] = [:]
    func isCovered(_ display: DisplayId) -> Bool { covers[display] != nil }
    /// The fingers have the pictures there, or wait for them.
    private(set) var held: Set<DisplayId> = []
    private(set) var longestCover = 0

    private func cover(_ display: DisplayId, _ number: Int, isHold: Bool = false) {
        note(isHold ? .holds(display) : .covers(display))
        if isHold { held.insert(display) } else if held.remove(display) != nil { covers[display]?.since = now }
        if covers[display] == nil { awaited[display] = number }
        func answer(_ isUp: Bool) {
            if hasQuit { return }
            if awaited[display] == number { awaited[display] = nil }
            if isUp { covers[display] = (number, covers[display]?.since ?? now) } else { covers[display] = nil; held.remove(display) }
            note(isUp ? .covered(display) : .plain(display))
            feed(.cover(display, number: number, isUp: isUp))
        }
        switch pictures {
            case .none, .plain: after(1) { answer(false) }
            case .covers(let time): after(time) { answer(true) }
            case .hang: break
        }
    }

    private func uncover(_ display: DisplayId) {
        let isHeld = held.remove(display) != nil
        guard let cover = covers.removeValue(forKey: display), !isHeld else { return }
        longestCover = max(longestCover, now - max(cover.since, changedAt[display, default: 0]))
    }

    /// The pictures give up by themselves.
    func losesCover(_ display: DisplayId) {
        guard covers[display] != nil else { return }
        uncover(display)
        note(.lifted(display))
        feed(.lifted(display))
    }

    // MARK: The owner

    private(set) var state: Owner.State
    private var inbox: [Owner.Event] = []
    private var isFeeding = false
    private var timer = 0
    private(set) var hasQuit = false
    private var steps = (at: 0, count: 0)
    private(set) var looks = 0

    /// One event at a time, in order, like the main thread.
    func feed(_ event: Owner.Event) {
        inbox.append(event)
        guard !isFeeding else { return }
        isFeeding = true
        while !inbox.isEmpty {
            steps = steps.at == now ? (now, steps.count + 1) : (now, 1)
            if steps.count == 2000 { fault("it goes round in circles"); inbox = []; events = []; break }
            let (next, actions) = Owner.step(state, inbox.removeFirst(), now: now)
            state = next
            actions.forEach(perform)
        }
        isFeeding = false
    }

    private func perform(_ action: Owner.Action) {
        switch action {
            case .cover(let display, let number): cover(display, number)
            case .hold(let display, let number): cover(display, number, isHold: true)
            case .land(let display):
                note(.lands(display))
                guard let cover = covers[display] else { break }
                after(max(0, cover.since + 250 - now)) { [self] in
                    if covers[display]?.number == cover.number { losesCover(display) }
                }
            case .cancelCover(let display):
                note(.cancels(display))
                awaited[display] = nil
                uncover(display)
            case .ask(let id, let frame, let sizing, let number):
                note(.asked(id))
                if held.contains(displayOf(id)) { fault("window \(id) is asked for a place while the fingers hold it") }
                if isHiding(frame) { fault("window \(id) is sent out of view") }
                send(id, (number, frame, sizing, displayOf(id)))
                windows[id]?.target = frame
            case .park(let id, let display, let number):
                note(.parked(id))
                if held.contains(display) { fault("window \(id) is parked while the fingers hold the display") }
                checkPark(id)
                send(id, (number, nil, false, display))
                windows[id]?.target = nil
            case .focus(let target, let number):
                newestFocus = number
                switch target {
                    case .desktop: note(.askedFocus(nil)); after(1) { [self] in isDesktopHeld = number == newestFocus || isDesktopHeld; if number == newestFocus { comesToFront(nil) } }
                    case .window(let id):
                        note(.askedFocus(id))
                        guard let app = windows[id]?.app else { break }
                        checkFocus(id)
                        if app.queuesFocus { app.jobs.append(.focus(id, number)); handleNext(app) } else { activate(id) }
                }
            case .dropFocus: newestFocus = 0
            case .look:
                looks += 1
                look()
            case .refresh(let window): note(.refresh); refresh(follow: window)
            case .wake(let time):
                timer += 1
                let mine = timer
                guard let time else { break }
                if time <= now { fault("a timer in the past") }
                after(time - now) { [self] in if timer == mine { feed(.timer) } }
        }
    }

    private func send(_ id: WindowId, _ ask: (Int, CGRect?, Bool, DisplayId)) {
        guard let window = windows[id] else { return }
        // Only what the app has not begun is replaced
        if window.open == nil { window.app.jobs.append(.frame(id)) }
        windows[id]!.open = ask
        handleNext(window.app)
    }

    /// The writer takes back what the app has not done yet.
    func withdraw(_ id: WindowId) {
        withdrawn = state.windows[id]?.ask?.number
        guard let withdrawn else { return }
        note(.failed(id))
        feed(.answered(withdrawn, .failed))
    }

    private var withdrawn: Int?

    private func isHiding(_ frame: CGRect) -> Bool { displays.allSatisfy { let part = $0.area.intersection(frame); return part.isNull || part.width <= 2 || part.height <= 2 } }

    // MARK: Checks on the way

    /// Moved by themselves, and not where they were asked to be since.
    private var strayed: Set<WindowId> = []
    /// Moved by anyone since the last list.
    private var moved: Set<WindowId> = []

    /// The last command that changed a display, or a wake or display change.
    private var changedAt: [DisplayId: Int] = [:]
    private var focusAskedAt = 0
    private var lastTarget: WindowId?

    private func displayOf(_ id: WindowId) -> DisplayId { visible.first { $0.value == windows[id]?.workspace }?.key ?? 1 }

    private func shared(_ display: Owner.Display, _ id: WindowId) -> CGFloat {
        let part = display.area.intersection(frame(id))
        return part.isNull ? 0 : part.width * part.height
    }

    /// An old window goes only when nothing is missing on its display.
    private func checkPark(_ id: WindowId) {
        guard !isBlind, !state.isBlind, !moved.contains(id), let window = windows[id], now >= window.start + window.slide, !isHidden(id), let display = displays.max(by: { shared($0, id) < shared($1, id) })?.id else { return }
        if isShown(id) { fault("window \(id) is parked, but wanted") }
        if state.windows[id]?.seen == nil { return } // Nobody has seen it yet, so it goes at once
        if awaited[display] != nil { fault("window \(id) is parked before the cover") }
        if covers[display] != nil || now >= changedAt[display, default: 0] + Owner.Limit.hide { return }
        for (other, frame) in frames(on: display) where !strayed.contains(other) && !isNear(self.frame(other), frame) {
            // It has come to rest a little beside its place once. It is asked again, but nobody waits for that
            if let rested = state.windows[other]?.rested, rested.goal == .at(frame), isNear(self.frame(other), rested.at), abs(rested.at.minX - frame.minX) <= 50, abs(rested.at.minY - frame.minY) <= 50 { continue }
            fault("window \(id) goes although \(other) is missing")
        }
    }

    /// The keys go to a window that isn't there only when its app is too slow.
    private func checkFocus(_ id: WindowId) {
        let display = displayOf(id)
        if awaited[display] != nil { fault("focus before the cover") }
        if held.contains(display) { fault("focus while the fingers hold the display") }
        if isBlind || state.isBlind || covers[display] != nil || strayed.contains(id) || now >= focusAskedAt + Owner.Limit.focus { return }
        if let frame = frames(on: display).first(where: { $0.0 == id })?.1, !isNear(windows[id]!.to, frame) { fault("focus before \(id) has moved") }
    }

    private func frames(on display: DisplayId) -> [(WindowId, CGRect)] {
        guard let workspace = visible[display], let area = displays.first(where: { $0.id == display })?.area else { return [] }
        return layout(workspace, area).compactMap { shown in if case .frame(let frame) = shown.place { (shown.window, frame) } else { nil } }
    }

    // MARK: The tree

    private(set) var workspaces: [String: [WindowId]] = [:]
    private(set) var visible: [DisplayId: String] = [:]
    /// The workspace and window with the focus.
    private(set) var workspace = "1"
    private(set) var focused: [String: WindowId] = [:]
    private var last = "1"
    private(set) var wishes = 0
    private(set) var isPaused = false

    init(displays: [Owner.Display] = [SwitchWorld.main]) {
        self.displays = displays
        state = Owner.State(displays: displays, now: 0)
    }

    /// Workspaces that show two columns and keep the others parked.
    var strips: Set<String> = []

    /// In view by the plan. A visible workspace can have windows that aren't.
    func isShown(_ id: WindowId) -> Bool {
        displays.contains { display in layout(visible[display.id]!, display.area).contains { $0.window == id } }
    }

    /// Only for one wish. After that the place is the window's own.
    private var arranged: [WindowId: CGRect] = [:]

    /// The user has a free window of the workspace put somewhere.
    func arrange(_ id: WindowId, x: CGFloat) {
        guard takesCommands, let window = windows[id], window.isFree, isShown(id), let area = displays.first(where: { $0.id == displayOf(id) })?.area else { return }
        let frame = CGRect(x: area.minX + x, y: area.minY + 130, width: 640, height: 480)
        note(.command("arrange \(id)"))
        arranged = [id: frame]
        windows[id]!.place = isBlind ? nil : frame
        wish(isCommand: true)
        arranged = [:]
    }

    private func order(of workspace: String, _ change: (inout [WindowId]) -> Void) { change(&workspaces[workspace, default: []]) }

    /// Workspaces 3 and up live on the second display while there is one.
    func display(of workspace: String) -> DisplayId { displays.count > 1 && Int(workspace)! >= 3 ? 2 : 1 }

    private func layout(_ workspace: String, _ area: CGRect) -> [Owner.Shown] {
        let present = (workspaces[workspace] ?? []).filter { !windows[$0]!.isAway }
        let tiled = present.filter { !windows[$0]!.isFree }
        var columns = tiled
        if strips.contains(workspace), tiled.count > 2 {
            let index = focused[workspace].flatMap(tiled.firstIndex) ?? 0
            let first = min(max(0, index - 1), tiled.count - 2)
            columns = Array(tiled[first ..< first + 2])
        }
        let width = area.width / CGFloat(max(1, columns.count))
        return present.filter { columns.contains($0) || windows[$0]!.isFree }.map { id in
            let place: Owner.Place = columns.firstIndex(of: id).map { .frame(CGRect(x: area.minX + CGFloat($0) * width, y: area.minY, width: width, height: area.height)) } ?? stays(id, area) ?? .ownPlace
            return Owner.Shown(window: id, app: windows[id]!.app.id, place: arranged[id].map { .frame($0) } ?? place)
        }
    }

    /// As the plan has it for a free window in view on its display: it stays where it is seen, or where it is on its way to.
    private func stays(_ id: WindowId, _ area: CGRect) -> Owner.Place? {
        guard let it = state.windows[id], !it.isFromHome, it.goal != .hidden, var frame = it.seen else { return nil }
        if it.ask != nil, case .at(let asked) = it.goal { frame = asked }
        return area.contains(CGPoint(x: frame.midX, y: frame.midY)) ? .stays(frame) : nil
    }

    /// The window of the workspace that has the focus, or the first one that can.
    var focusedWindow: WindowId? {
        let present = (workspaces[workspace] ?? []).filter { !windows[$0]!.isAway }
        return focused[workspace].flatMap { present.contains($0) ? $0 : nil } ?? present.first
    }

    /// Fingers begin to swipe. Or they are still there.
    func hold(_ display: DisplayId = 1) {
        guard !hasQuit else { return }
        note(.command("fingers on \(display)"))
        feed(.hold(display, isScroll: false))
    }

    /// They let go: at another workspace, or at the one they came from (nil).
    func letGo(at name: String? = nil, on display: DisplayId = 1) {
        guard !hasQuit, takesCommands else { return }
        note(.command("fingers off \(display), \(name ?? "home")"))
        if held.contains(display) { changedAt[display] = now }
        if let name { go(to: name) }
        wish(isCommand: name != nil, released: display)
        if name != nil { noteAsked() }
    }

    private func wish(isCommand: Bool, released: DisplayId? = nil) {
        guard !hasQuit else { return }
        wishes += 1
        focused[workspace] = focusedWindow
        var hidden: [WindowId: Owner.AppId] = [:]
        for (id, window) in windows where !window.isAway && !isShown(id) { hidden[id] = window.app.id }
        let scenes = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, Owner.Scene(workspace: visible[$0.id]!, windows: layout(visible[$0.id]!, $0.area))) })
        let window = focusedWindow
        if isCommand {
            // The same request again gets no new limit
            if window != lastTarget { (focusAskedAt, lastTarget) = (now, window) }
            for (display, scene) in scenes where state.stages.first(where: { $0.display.id == display })?.scene != scene { changedAt[display] = now }
        }
        note(.wish(wishes))
        let canSlide = if case .none = pictures { false } else { true }
        feed(.wish(Owner.Wish(number: wishes, scenes: scenes, hidden: hidden, focus: isCommand ? window.map { .window($0) } ?? .desktop : nil, slides: canSlide, isCommand: isCommand && released == nil, released: released)))
    }

    private var openedInFront: WindowId?

    private func refresh(follow window: WindowId?) {
        if let window, windows[window] != nil {
            go(to: windows[window]!.workspace)
            focused[workspace] = window
            wish(isCommand: true)
        } else {
            // The tree gives a new window that is in front the focus of its workspace
            if let new = openedInFront, new == front, windows[new]?.workspace == workspace { focused[workspace] = new }
            openedInFront = nil
            // The window with the focus went: its neighbour gets it
            let isGone = focused[workspace].map { windows[$0]?.isAway ?? true } ?? false
            wish(isCommand: isGone)
        }
    }

    private func go(to name: String) {
        if name != workspace { last = workspace }
        workspace = name
        visible[display(of: name)] = name
    }

    // MARK: The user

    /// What the user asked for last. It must be true in the end.
    private(set) var asked: (workspace: String, window: WindowId?) = ("1", nil)
    private func noteAsked() { asked = (workspace, focusedWindow) }
    private var takesCommands: Bool { !isLocked && !hasQuit && !isPaused }

    func start(_ workspace: String) {
        visible = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.id == 1 ? "1" : "3") })
        go(to: workspace)
        wish(isCommand: true)
        noteAsked()
        settle()
        clearLog()
    }

    func switchTo(_ name: String) {
        guard takesCommands else { return }
        note(.command("workspace \(name)"))
        go(to: name)
        wish(isCommand: true)
        noteAsked()
    }

    func switchBack() { switchTo(last) }

    func focusNext() {
        let present = (workspaces[workspace] ?? []).filter { !windows[$0]!.isAway }
        guard takesCommands, let window = focusedWindow, let index = present.firstIndex(of: window) else { return }
        focused[workspace] = present[(index + 1) % present.count]
        note(.command("focus next"))
        wish(isCommand: true)
        noteAsked()
    }

    func swap() {
        guard takesCommands, (workspaces[workspace]?.count ?? 0) > 1 else { return }
        note(.command("swap"))
        order(of: workspace) { $0.swapAt(0, 1) }
        wish(isCommand: true)
        noteAsked()
    }

    func moveWindow(to name: String, follow: Bool) {
        guard takesCommands, let window = focusedWindow, name != workspace else { return }
        note(.command("move \(window) to \(name)"))
        order(of: workspace) { $0.removeAll { $0 == window } }
        order(of: name) { $0.append(window) }
        windows[window]!.workspace = name
        if let place = windows[window]!.place { // To the same place on the other display
            let old = displays.first { $0.id == display(of: workspace) }!, new = displays.first { $0.id == display(of: name) }!
            windows[window]!.place = Owner.Home(frame: place, display: old).frame(on: new)
        }
        focused[name] = window
        if follow { go(to: name) }
        wish(isCommand: true)
        noteAsked()
    }

    private func wants(_ window: WindowId) {
        go(to: windows[window]!.workspace)
        focused[workspace] = window
        noteAsked()
        // The tree itself hears of it from the owner
        go(to: treeBefore.workspace)
        (visible, focused, last) = (treeBefore.visible, treeBefore.focused, treeBefore.last)
    }

    private var treeBefore: (workspace: String, visible: [DisplayId: String], focused: [String: WindowId], last: String) = ("1", [:], [:], "1")

    /// A click on a window in view.
    func click(_ window: WindowId) {
        guard !isLocked, !hasQuit, windows[window]?.isAway == false, !isHidden(window) else { return }
        note(.command("click \(window)"))
        treeBefore = (workspace, visible, focused, last)
        if !isPaused { wants(window) }
        front = window
        isDesktopHeld = false
        feed(.chosen(window))
        feed(.front(window))
    }

    /// Cmd-Tab, the Dock or a link: macOS has already brought it to the front.
    func bringsToFront(_ window: WindowId, isKnown: Bool) {
        guard !isLocked, !hasQuit, windows[window]?.isAway == false, front != window else { return }
        note(.command("Cmd-Tab \(window)"))
        treeBefore = (workspace, visible, focused, last)
        if !isPaused { wants(window) }
        // While its app may still come to the front because of us, only a hint tells the two apart
        let isLate = state.echoes.contains { now <= $0.until } || state.focus.map { now <= $0.since + Owner.Limit.echo } ?? false
        if isKnown || isLate { feed(.chosen(nil)) }
        comesToFront(window)
    }

    /// Nobody clicked or pressed anything: a link, a script, or an app that likes to be in front. That is followed, but
    /// not right after a command.
    func activatesItself(_ window: WindowId, always: Bool = false) {
        let isRecent = state.focus.map { now <= $0.since + Owner.Limit.echo } ?? false
        guard !isLocked, !hasQuit, !isPaused, windows[window]?.isAway == false, isHidden(window), !isShown(window), isRecent || always else { return }
        note(.command("\(window) activates itself"))
        comesToFront(window)
    }

    /// `isFrontFirst`: macOS says that it is in front before the engine knows the window, and nobody saw a click or key.
    func open(on name: String, app: App, free: Bool = false, isFrontFirst: Bool = false) -> WindowId? {
        guard !isLocked, !hasQuit else { return nil }
        let id = window(on: name, app: app, free: free)
        let isRecent = state.focus.map { now <= $0.since + Owner.Limit.echo } ?? false
        if isFrontFirst, name == workspace || isRecent && !isShown(id) { // Elsewhere: a rule sends it there
            note(.command("open \(id)"))
            treeBefore = (workspace, visible, focused, last)
            if !isPaused, name == workspace { wants(id); openedInFront = id }
            comesToFront(id)
        }
        feed(.opened)
        if name == workspace, !isFrontFirst { bringsToFront(id, isKnown: true) }
        return id
    }

    func close(_ id: WindowId) {
        guard let window = windows[id] else { return }
        note(.command("close \(id)"))
        order(of: window.workspace) { $0.removeAll { $0 == id } }
        windows[id] = nil
        left(id) { feed(.closed(id)) }
    }

    /// Minimised, native fullscreen, or a hidden app.
    func leave(_ id: WindowId) {
        guard windows[id]?.isAway == false else { return }
        note(.command("\(id) leaves"))
        windows[id]!.isAway = true
        left(id) { feed(.away(id)) }
    }

    private func left(_ id: WindowId, _ tell: () -> Void) {
        let wasFront = front == id
        if wasFront { front = nil }
        let wasAsked = asked.window == id
        tell()
        if wasAsked || !isPaused, asked.workspace == workspace { asked.window = focusedWindow }
        guard wasFront, !isLocked else { return }
        // macOS picks some other app by itself
        let others = windows.filter { !$0.value.isAway }.keys.sorted()
        if !others.isEmpty { let next = others[Int(id) % others.count]; after(2) { [self] in if front == nil { comesToFront(next) } } }
    }

    func comesBack(_ id: WindowId) {
        guard windows[id]?.isAway == true, !isLocked, !hasQuit else { return }
        note(.command("\(id) comes back"))
        windows[id]!.isAway = false
        feed(.opened)
        bringsToFront(id, isKnown: true)
    }

    func changesTab(_ id: WindowId) -> WindowId? {
        guard let window = windows[id], !window.isAway else { return nil }
        lastWindow += 1
        let new = lastWindow
        // The group has one place, so what the old tab was asked for still counts
        for (old, tab) in tabs where tab == id { tabs[old] = new }
        tabs[id] = new
        windows[id] = nil
        windows[new] = window
        order(of: window.workspace) { $0 = $0.map { $0 == id ? new : $0 } }
        for (name, focus) in focused where focus == id { focused[name] = new }
        if asked.window == id { asked.window = new }
        if lastTarget == id { lastTarget = new }
        if front == id { front = new }
        if strayed.remove(id) != nil { strayed.insert(new) }
        if moved.remove(id) != nil { moved.insert(new) }
        feed(.tab(from: id, to: new))
        if !isPaused { wish(isCommand: false) }
        return new
    }

    /// The user drags a free window.
    func drag(_ id: WindowId, by offset: CGFloat) {
        pass(5)
        guard let window = windows[id], window.isFree, isShown(id), !strayed.contains(id), window.target == nil, state.windows[id]?.ask == nil, !window.app.isBusy, !isHidden(id), !isLocked, let area = displays.first(where: { $0.area.contains(frame(id)) })?.area else { return }
        var frame = window.to
        frame.origin.x = max(area.minX, min(frame.minX + offset, area.maxX - frame.width))
        note(.command("drag \(id)"))
        windows[id]!.place = isBlind ? nil : frame
        move(id, frame)
        pass(5)
    }

    /// The app does that, or a write that was on its way.
    func movesItself(_ id: WindowId, to frame: CGRect) {
        guard windows[id]?.isAway == false else { return }
        note(.pulled(id))
        strayed.insert(id)
        move(id, frame)
    }

    func pause() {
        guard takesCommands else { return }
        note(.command("pause"))
        isPaused = true
        feed(.pause)
    }

    func resume() {
        guard isPaused, !hasQuit else { return }
        note(.command("resume"))
        isPaused = false
        if isBlind { for id in windows.keys where state.windows[id] == nil { windows[id]!.place = nil } } // Never seen by anyone
        feed(.resume)
        wish(isCommand: true)
        noteAsked()
    }

    func lock() {
        guard !isLocked, !hasQuit else { return }
        pass(5) // Nobody drags a window and locks at the same moment
        note(.command("lock"))
        isLocked = true
        feed(.lock)
    }

    func wake() {
        guard !hasQuit else { return }
        pass(5)
        note(.command("wake"))
        isLocked = false
        for display in displays { changedAt[display.id] = now }
        focusAskedAt = now
        feed(.wake)
    }

    /// Nobody can help an app that takes nothing while its last frame is sent.
    func quit() {
        guard !hasQuit, !isLocked else { return }
        for app in apps { app.failures = 0 }
        note(.command("quit"))
        feed(.quit)
        hasQuit = true
        for display in displays { uncover(display.id) }
    }

    func setDisplays(_ new: [Owner.Display]) {
        guard new != displays, !hasQuit else { return }
        note(.command("\(new.count) displays"))
        displays = new
        for id in windows.keys.sorted() where !new.contains(where: { $0.area.intersects(frame(id)) }) {
            move(id, CGRect(origin: CGPoint(x: 40, y: 60), size: windows[id]!.to.size)) // macOS saves what is outside
        }
        let old = visible
        visible = [:]
        for display in new {
            let isAtHome = old[display.id].map { self.display(of: $0) == display.id } ?? false
            visible[display.id] = isAtHome ? old[display.id]! : display.id == 1 ? "1" : "3"
            changedAt[display.id] = now
        }
        visible[display(of: workspace)] = workspace
        for id in windows.keys { windows[id]!.place = nil } // Mapped to the new display. `SwitchOwnerTest` checks how
        focusAskedAt = now
        feed(.displays(new))
    }

    // MARK: Checks at the end

    /// What must be true when nothing moves any more.
    func check() -> [String] {
        var found = faults
        func add(_ text: String) { found.append("end: \(text)") }
        if !events.isEmpty { add("something still waits") }
        if state.timer != nil { add("a timer is left") }
        if let focus = state.focus, !focus.isSent, !focus.isConfirmed { add("a focus is left") }
        if state.stages.contains(where: { $0.cover != nil }) || !covers.isEmpty { add("a cover is left") }
        if longestCover > Owner.Limit.coverAnswer + Owner.Limit.hide + 250 { add("a cover was up for \(longestCover) ms") }
        for (id, window) in windows.sorted(by: { $0.key < $1.key }) where !window.isAway {
            let isInView = !isHidden(id)
            if hasQuit || isPaused {
                if !isInView { add("window \(id) is left in the corner") }
                continue
            }
            if state.windows[id]?.ask != nil { add("window \(id) is still asked for something") }
            guard isShown(id) else {
                // After three tries in a short time it is left alone until the next command
                if isInView, !window.app.refusesParking, state.windows[id]?.tries ?? 0 < Owner.Limit.tries { add("window \(id) is in view, but not wanted") }
                continue
            }
            if !isInView { add("window \(id) is in the corner, but wanted") }
            if let place = window.place, !isNear(window.to, place) { add("free window \(id) is at \(window.to), not at \(place)") }
        }
        if hasQuit || isPaused { return found }
        for display in displays {
            for (id, frame) in frames(on: display.id) where !isNear(windows[id]!.to, frame) || abs(windows[id]!.to.width - max(frame.width, windows[id]!.app.smallestWidth)) > 3 {
                add("window \(id) is at \(windows[id]!.to), not at \(frame)")
            }
        }
        if workspace != asked.workspace { add("workspace \(workspace), but \(asked.workspace) was asked for") }
        if focusedWindow != asked.window { add("focus on \(String(describing: focusedWindow)), but \(String(describing: asked.window)) was asked for") }
        if focusedWindow == nil, !isDesktopHeld { add("nobody holds the keys for the empty workspace") }
        if front != focusedWindow { add("the keys go to \(String(describing: front)), not to \(String(describing: focusedWindow))") }
        return found
    }
}
