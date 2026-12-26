import AppKit
import Common
import Foundation
@testable import AppBundle

/// What macOS tells the program under test. Everything arrives on the main thread, a little after it happened. What an app says
/// goes to `FakeApp.listener`.
@MainActor
protocol FakeMacProgram: AnyObject {
    /// A shortcut of ours.
    func pressed(_ command: String)
    /// Command went down or up at this time, without a shortcut of ours.
    func commandChanged(isDown: Bool, at time: Micro)
    /// The left button. `window`: what lies on top at the pointer.
    func buttonDown(on window: UInt32?, isMenu: Bool)
    /// The same on the wallpaper, or an icon there.
    func wallpaperDown()
    func buttonUp()
    /// What `NSWorkspace` says, about this app if it is about one.
    func workspace(_ notice: Notification.Name, _ app: Int32?)
    /// `FakeMac.toldDisplays` is new, or macOS says it once more.
    func displaysChanged()
    func locked()
    /// The program's own invisible window has the keyboard: the empty desktop.
    func desktopGotKeyboard()
}

/// Hears of everything on the fake Mac at the moment it happens. Must not change anything.
protocol FakeMacWatcher: AnyObject {
    /// Some window, the order of windows, a cover or a display is not as before.
    func screenChanged()
    /// Another window has the keyboard.
    func keysChanged()
    func wrote(_ window: FakeWindow, _ write: FakeMac.Write)
    /// Not by the person.
    func pointerWasPut(at point: CGPoint)
    /// macOS has put another app in front, and that looks as if the person had chosen it.
    func mayBeChosen()
}

/// What happened in one run, to read afterwards.
final class MacTrace: @unchecked Sendable {
    var isOn = false
    private var lines: [String] = []
    fileprivate unowned let clock: MacClock

    fileprivate init(_ clock: MacClock) { self.clock = clock }

    func add(_ line: @autoclosure () -> String) {
        if isOn { lines.append("\(clock.now / 1000).\(clock.now / 100 % 10) ms  \(line())") }
    }

    var text: String { lines.joined(separator: "\n") }
}

/// A pretend Mac: displays, apps, windows, what is in front, the window list, covers, and other programs. It knows nothing
/// of the program under test. What people and other programs do to it is in `MacStep`.
final class FakeMac: @unchecked Sendable {
    enum Write { case position(CGPoint), size(CGSize) }

    struct Display: Equatable {
        let id: UInt32
        /// From the top left, as the window list counts.
        var frame: CGRect
        /// Without the menu bar and the Dock.
        var area: CGRect

        init(_ id: UInt32, _ frame: CGRect, menuBar: CGFloat = 25, dock: BenchDisplay.Dock = .none) {
            self.id = id
            self.frame = frame
            let side: CGFloat = 80
            area = CGRect(x: frame.minX + (dock == .left ? side : 0), y: frame.minY + menuBar,
                          width: frame.width - (dock == .left || dock == .right ? side : 0), height: frame.height - menuBar - (dock == .bottom ? side : 0))
        }

        func moved(by dx: CGFloat) -> Display {
            var display = self
            (display.frame, display.area) = (frame.offsetBy(dx: dx, dy: 0), area.offsetBy(dx: dx, dy: 0))
            return display
        }

        static let wide = Display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        static let right = Display(2, CGRect(x: 1920, y: 0, width: 1600, height: 900))
        /// A notebook, and beside it a display that stands upright and ends above the lower corner of the first one.
        static let desk = [Display(1, CGRect(x: 0, y: 0, width: 1512, height: 982), menuBar: 33), Display(2, CGRect(x: 1512, y: -1080, width: 1080, height: 1920), menuBar: 30)]
    }

    /// The limits of everything that differs from one Mac to the next.
    struct Habits {
        /// From a display change until the engine's list of displays has it.
        var tellsDisplaysAfter = 0 ... 0
        /// It says so in several steps, and also that the Mac has woken up. The last one comes this much later.
        var repeatsAfter = 0 ... 0
        /// A window that waits in a corner is brought back into sight after waking, this often out of a hundred.
        var pullsAfterWaking = 0
        /// To read all windows on the main thread. Only some of them takes a third of that.
        var readsList: ClosedRange<Micro> = 0 ... 0
        /// How long the engine works on the main thread for one plan.
        var thinks: ClosedRange<Micro> = 0 ... 0
        /// The program's own invisible window takes the keyboard this long after it was told to.
        var programComesAfter = 0 ... 0
        /// macOS loses it that the program's window is to have the keyboard, for this long after the program has begun to ask.
        /// Seen on a real Mac in one of five switches to an empty workspace.
        var losesProgramFor: Micro = 0
        /// macOS takes the call that `OwnFront` makes first. If not, only the old ways are left.
        var takesUserRequests = true
        /// Until other programs hear that an app is hidden. Its windows are gone at once, and macOS has the next app in front before
        /// that. On a real Mac more than 80 ms.
        var tellsHiddenAfter: Micro = 0
        /// Its windows go off the screen this much later than the app hides. On a real Mac the next app can be in front before that.
        var hidesWindowsAfter: Micro = 0
        /// Once a tab has closed, its app says so at once, and the window list has it for this much longer instead of the next one. On real
        /// Macs it is 5 to 70 ms.
        var swapsTabsAfter: Micro = 0
        /// A closed window that is no tab fades. Its app no longer has it, the window list has it on the screen for this much longer, and
        /// then off the screen until the app quits. On the hosted Macs about 230 ms.
        var fadesFor: Micro?
        /// The window list has a new window this much later than its app says that it has the keyboard. Nobody has measured that.
        var listsNewAfter: Micro = 0
        /// The setting `automatically-unhide-macos-hidden-apps`.
        var unhidesApps = false
        /// Until an app says that a window is in the Dock. It is off the screen as soon as it begins to go there. On a real Mac 330 ms.
        var tellsMinimisedAfter: Micro = 0
        /// A window has gone, and its app puts the next one in front once more this much later, also over another app: when the first one
        /// has arrived in the Dock, for example.
        var takesKeysAgainAfter: Micro?
        /// And nobody is told that.
        var takesKeysUnheard = false
        /// How long Command stays down with a key like Cmd-W. Nil is somebody who does all that with the pointer.
        var holdsCommandFor: Micro?
        /// Another program closes, hides and quits, and nobody presses or clicks anything.
        var isDoneByProgram = false
        /// The engine's own shortcuts are with Command, too, and it stays down this long. Nil: they are with Option.
        var holdsCommandForShortcuts: Micro?
        /// Command stays down from one shortcut to the next one: Cmd-W, and then only Tab.
        var keepsCommand = false
        /// Whoever asks when a key went down last gets no better answer than this. Measured on macOS 27.2.1: it is renewed about every half second, and
        /// then it names the beginning of the half second in which the key fell. So for up to that long it is still the one before, and the key
        /// always seems to have gone down too early. 0: always the last key.
        var looksAtKeysEvery: Micro = 500.ms
        /// "Displays have separate Spaces". On: macOS shows a window only on the display that has most of it. Off: on every display
        /// that it touches, and one in native fullscreen takes them all. Nil is how the seeds up to 30,000 were counted: every display
        /// shows what touches it, and the engine is told that they have separate Spaces.
        var hasSeparateSpaces: Bool?
        /// How long a desktop slides aside for a window in native fullscreen, and back again. On a real Mac about 450 ms.
        var slidesSpacesFor: Micro = 0
        var covers = Covers.none
        /// The soft style, which people have who never chose one: a scrolling row glides to its new place. Otherwise it stands there at once.
        var glides = false
        /// What they have told macOS.
        var reducesMotion = false
        /// The configuration lets the pointer follow the focus: to the middle of another display, or of another window.
        var pointerFollows = PointerFollows.nothing
        /// `focus-follows-mouse.enabled`: the window that the pointer comes into gets the keys.
        var focusFollowsPointer = false
        /// The person has allowed the program to record the screen.
        var allowsPictures = false
        /// The fingers move pictures of a row, and its windows stand still until they let go. Needs pictures: `covers`.
        var swipesPictures = false
        /// While three fingers lie on the trackpad they do the rest with the other hand, or press the trackpad with them. Otherwise they lift them first, except for
        /// a shortcut of ours.
        var keepsFingers = false
        /// A program draws a frame around each window, as people with tiles like to have it. It is no app, and its windows lie right above the
        /// others.
        var drawsFrames = false
        /// "Click wallpaper to reveal desktop", as every Mac has it since macOS 14: a click on the wallpaper moves all windows aside, until an app
        /// comes to the front or somebody clicks the wallpaper once more.
        var revealsDesktop = false
        /// Workspaces that the configuration binds to a display (`workspace-to-monitor-force-assignment`): while it is there they show on no other.
        var binds: [String: UInt32] = [:]
        /// "Always open this app on workspace 3": a rule for the new windows of an app, by its name.
        var sends: [String: String] = [:]
        var coversAfter = 8.ms ... 16.ms
    }

    enum Covers { case none, works, saysPlain, neverAnswers }
    enum PointerFollows { case nothing, display, window }

    let clock = MacClock()
    let trace: MacTrace
    let main: FakeMain
    var habits = Habits()
    private(set) var displays: [Display]
    /// What the engine's own list of displays says. It can be a little behind.
    private(set) var toldDisplays: [Display]
    var apps: [FakeApp] = []
    var windows: [UInt32: FakeWindow] = [:]
    /// Front to back, also those that wait in a corner.
    var order: [FakeWindow] = []
    /// The same as macOS draws them: first by their levels.
    var stacked: [FakeWindow] {
        if order.allSatisfy({ $0.level == 0 }) { return order }
        return Set(order.map(\.level)).sorted(by: >).flatMap { level in order.filter { $0.level == level } }
    }
    var front: FakeApp?
    /// The program's own invisible window has the keyboard. Otherwise, with no app in front, it is the Finder.
    var isProgramInFront = false
    /// When the program began to ask for the keyboard, and when it asked last.
    var programAsked: (first: Micro, last: Micro) = (.min / 2, .min / 2)
    /// The process that is in front as far as the program has heard. It hears in the order in which things happened.
    var toldFront = FakeMac.finder
    var frontToTell = FakeMac.finder
    var frontToldAt: Micro = 0
    static let finder: Int32 = 500
    /// The file of the program that outlives a crash of it.
    let owedFlags = OwedFlags(file: nil)
    /// Windows in native fullscreen whose Space is in front of the desktop, by display.
    var spaces: [UInt32: FakeWindow] = [:] {
        didSet {
            spacesChangedAt = clock.now
            for display in displays.map(\.id) where (oldValue[display] == nil) != (spaces[display] == nil) { beginsSlide(of: display, isBack: spaces[display] == nil) }
        }
    }
    private(set) var spacesChangedAt: Micro = -9_000_000
    private(set) var isLocked = false
    /// The left button and the pointer.
    private(set) var hand = (isDown: false, at: CGPoint.zero)
    /// Hears of it at once, as anybody who asks for the state of the mouse.
    var handMoves: ((_ isDown: Bool, _ at: CGPoint) -> Void)?
    /// The keyboard, for anybody who asks: whether Command is held, and when a key went down last. macOS doesn't say which one.
    private(set) var keyboard: (isCommandDown: Bool, keyAt: Micro?) = (false, nil)
    /// The last keys, as long as macOS can still name one of them.
    private var keyTimes: [Micro] = []
    /// When macOS looks at them for the first time.
    private let firstLook: Micro
    /// What `CGEventSource.secondsSinceLastEventType` goes by. See `Habits.looksAtKeysEvery`.
    var toldKeyAt: Micro? {
        let every = habits.looksAtKeysEvery
        if every == 0 { return keyboard.keyAt }
        func look(before time: Micro) -> Micro { time - ((time - firstLook) % every + every) % every }
        return keyTimes.last { [last = look(before: clock.now)] in $0 < last }.map(look)
    }
    private var commandPresses = 0
    weak var program: (any FakeMacProgram)?
    weak var watcher: (any FakeMacWatcher)?
    private var random: BenchRandom
    private var lastWindow: UInt32 = 0

    init(_ displays: [Display], seed: UInt64) {
        (self.displays, toldDisplays) = (displays, displays)
        main = FakeMain(clock)
        trace = MacTrace(clock)
        random = BenchRandom(seed: seed)
        firstLook = Micro(((seed &+ 1) &* 0x9E37_79B9_7F4A_7C15) >> 34) % 500.ms // Its own number, so that nothing else changes with it
    }

    func pick(_ range: ClosedRange<Micro>) -> Micro { range.lowerBound == range.upperBound ? range.lowerBound : random.number(range) }
    /// An app draws its own numbers, so that one more request to it changes nothing for the others.
    func makeRandom() -> BenchRandom { BenchRandom(seed: random.next()) }

    func nextWindow() -> UInt32 {
        lastWindow += 1
        return lastWindow
    }

    func app(_ pid: Int32) -> FakeApp? { apps.first { $0.pid == pid } }

    func tell(_ what: String, _ news: @escaping @MainActor (any FakeMacProgram) -> Void) {
        main.post(what) { [weak self] in if let program = self?.program { news(program) } }
    }

    func moveHand(to point: CGPoint? = nil, isDown: Bool) {
        if isDown { touchedAt = clock.now }
        hand = (isDown, point ?? hand.at)
        handMovedAt = clock.now
        handMoves?(hand.isDown, hand.at)
    }

    /// The pointer never leaves the displays.
    func onDisplays(_ point: CGPoint) -> CGPoint {
        func nearest(_ frame: CGRect) -> CGPoint { CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1)) }
        func away(_ frame: CGRect) -> CGFloat { hypot(nearest(frame).x - point.x, nearest(frame).y - point.y) }
        return displays.map(\.frame).min { away($0) < away($1) }.map(nearest) ?? point
    }

    /// When the person moved the pointer last, or pressed the button.
    private(set) var handMovedAt = Micro.min / 2

    /// A program puts it somewhere else. The button stays as it is.
    func putPointer(at point: CGPoint) {
        trace.add("the program puts the pointer at \(Int(point.x)),\(Int(point.y))")
        hand.at = point
        handMoves?(hand.isDown, hand.at)
        watcher?.pointerWasPut(at: point)
    }

    func pressKey() {
        (keyboard.keyAt, touchedAt) = (clock.now, clock.now)
        if keyTimes.count > 60 { keyTimes.removeFirst(30) }
        keyTimes.append(clock.now)
    }
    /// The last key or click, and the last shortcut of the program: the only keys that it gets itself.
    private(set) var touchedAt = Micro.min / 2, shortcutAt = Micro.min / 2
    func pressedShortcut() { shortcutAt = clock.now }
    /// A button of the mouse that a program keeps for itself.
    func touches() { touchedAt = clock.now }

    /// Command, and soon after it another key.
    @MainActor func pressCommand(holdingFor time: Micro) {
        commandPresses += 1
        if !habits.keepsCommand || !keyboard.isCommandDown {
            letGoOfCommand()
            changeCommand(isDown: true)
        }
        pass(40.ms)
        pressKey()
        if time == 0 { return letGoOfCommand() }
        later(time) { [self, commandPresses] in if commandPresses == self.commandPresses { letGoOfCommand() } }
    }

    func letGoOfCommand() { if keyboard.isCommandDown { changeCommand(isDown: false) } }

    /// When Command went down and up last.
    private(set) var commandDownAt: Micro = .min / 2, commandUpAt: Micro?
    /// The app that macOS has put in front after one that has ended, and when the last window of that one closed.
    var picked: (pid: Int32, closedAt: Micro)?

    private func changeCommand(isDown: Bool) {
        keyboard.isCommandDown = isDown
        if isDown { (commandDownAt, commandUpAt) = (clock.now, nil) } else { commandUpAt = clock.now }
        tell(isDown ? "Command down" : "Command up") { [time = clock.now] in $0.commandChanged(isDown: isDown, at: time) }
    }

    /// What macOS, the apps and the person are about to do or say. The Mac isn't at rest before.
    private(set) var underWay = 0

    func later(_ delay: Micro, _ body: @escaping () -> Void) {
        underWay += 1
        clock.after(delay) { [self] in
            underWay -= 1
            body()
        }
    }

    // MARK: Time

    /// Lets everything happen that is due until then.
    @MainActor func run(until end: Micro) {
        var isOver = false, jobs = 0, last = clock.now
        clock.at(end) { isOver = true }
        while !isOver {
            if main.wantsTurn, !isRestless {
                main.runNext()
                jobs = clock.now == last ? jobs + 1 : 0
                last = clock.now
                // One job asks for the next, for ever
                if jobs > 20000 { isRestless = true }
            } else {
                clock.fire()
            }
        }
    }

    /// The main thread had so much to do that time stood still. Nothing runs there any more.
    private(set) var isRestless = false

    @MainActor func pass(_ time: Micro) { run(until: clock.now + time) }

    // MARK: What is where

    /// The displays that show the part of this frame that is on them.
    func displays(showing frame: CGRect) -> [Display] {
        if habits.hasSeparateSpaces != true { return displays }
        let most = display(with: frame)
        return displays.filter { $0.id == most }
    }

    /// The displays that slide aside together for a window in native fullscreen.
    func displays(sliding with: UInt32) -> [UInt32] { habits.hasSeparateSpaces == false ? displays.map(\.id) : [with] }

    /// At most two points of it are in the usable part of any display. Beside a Dock at the side there can be more.
    func isOutOfSight(_ frame: CGRect) -> Bool {
        displays(showing: frame).allSatisfy { display in
            let part = display.area.intersection(frame)
            return part.isNull || min(part.width, part.height) <= 2
        }
    }

    /// macOS leaves at least 40 points of a window in view that hangs over a side edge.
    func keptInSight(_ place: CGPoint, _ size: CGSize) -> CGPoint {
        let frame = CGRect(origin: place, size: size)
        func shown(_ display: Display) -> CGRect { display.frame.intersection(frame) }
        guard let display = displays.max(by: { shown($0).width < shown($1).width }), !shown(display).isNull, shown(display).width < min(40, size.width) else { return place }
        return CGPoint(x: frame.midX > display.frame.midX ? display.frame.maxX - 40 : display.frame.minX + 40 - size.width, y: place.y)
    }

    /// The display that has most of it, or is next to it.
    func display(of window: FakeWindow) -> UInt32 { display(with: window.own) }

    func display(with frame: CGRect) -> UInt32 {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        func distance(_ display: Display) -> CGFloat {
            let part = display.frame.intersection(frame)
            if !part.isNull, part.width * part.height > 0 { return -part.width * part.height }
            return max(display.frame.minX - center.x, center.x - display.frame.maxX, 0) + max(display.frame.minY - center.y, center.y - display.frame.maxY, 0)
        }
        return displays.min { distance($0) < distance($1) }?.id ?? 0
    }

    /// The window on top at this point, as a click finds it.
    func window(at point: CGPoint) -> FakeWindow? {
        stacked.first { window in window.isOnScreen && window.shown.contains(point) && displays(showing: window.shown).contains { $0.frame.contains(point) } }
    }

    /// A point where this window can be clicked: one that no other window covers.
    func openPoint(of window: FakeWindow) -> CGPoint? {
        openPoint(of: window, ([(0.5, 0.5), (0.5, 0.02), (0.1, 0.1), (0.9, 0.1), (0.1, 0.9), (0.9, 0.9)] as [(CGFloat, CGFloat)]).map { x, y in
            CGPoint(x: window.shown.minX + window.shown.width * x, y: window.shown.minY + window.shown.height * y)
        })
    }

    /// Where the hand can take it to move it: its title bar.
    func openHandle(of window: FakeWindow) -> CGPoint? {
        openPoint(of: window, ([0.5, 0.3, 0.7, 0.15, 0.85] as [CGFloat]).map { CGPoint(x: window.shown.minX + window.shown.width * $0, y: window.shown.minY + 10) })
    }

    /// Where the hand can take its right edge, or the lower one.
    func openEdge(of window: FakeWindow, isRight: Bool) -> CGPoint? {
        let frame = window.shown
        return openPoint(of: window, ([0.5, 0.3, 0.7, 0.15, 0.85] as [CGFloat]).map {
            isRight ? CGPoint(x: frame.maxX - 3, y: frame.minY + frame.height * $0) : CGPoint(x: frame.minX + frame.width * $0, y: frame.maxY - 3)
        })
    }

    /// Where the wallpaper of this display shows, and somebody can click it.
    func openWallpaper(of display: Display) -> CGPoint? {
        let top = max(display.area.minY, display.frame.minY + 30), area = CGRect(x: display.area.minX, y: top, width: display.area.width, height: display.area.maxY - top).insetBy(dx: 2, dy: 2)
        let steps = [0.5, 0, 1, 0.25, 0.75, 0.1, 0.9] as [CGFloat]
        return steps.flatMap { y in steps.map { x in CGPoint(x: area.minX + area.width * x, y: area.minY + area.height * y) } }.first { window(at: $0) == nil && rowView(at: $0) == nil }
    }

    private func openPoint(of window: FakeWindow, _ points: [CGPoint]) -> CGPoint? {
        window.isOnScreen ? points.first { point in displays.contains { $0.area.contains(point) } && self.window(at: point) === window } : nil
    }

    // MARK: Displays

    /// Displays come, go or change. macOS moves the windows of one that went, each a little later and with the size that it
    /// has by then. An empty list means that it lists none for the moment: nothing moves.
    func setDisplays(_ new: [Display]) {
        func bring(_ window: FakeWindow, to place: CGPoint, after delay: Micro) {
            if window.own.origin == place { return }
            later(delay) { [self] in put(window, at: CGRect(origin: place, size: window.own.size)) }
        }
        let old = displays
        displays = new
        if !new.isEmpty {
            for window in order where window.place != .closed {
                guard let home = old.first(where: { $0.frame.contains(CGPoint(x: window.own.minX, y: window.own.minY)) }) else { continue }
                if let same = new.first(where: { $0.id == home.id }) {
                    if same.frame.origin == home.frame.origin, same.frame.size == home.frame.size { continue }
                    // It keeps its place on its display. If the display became smaller it is pushed back into view
                    var frame = window.own.offsetBy(dx: same.frame.minX - home.frame.minX, dy: same.frame.minY - home.frame.minY)
                    if !same.frame.contains(frame.origin) { frame.origin = CGPoint(x: same.area.maxX - min(frame.width, same.area.width), y: same.area.minY + 40) }
                    bring(window, to: frame.origin, after: same.frame.size == home.frame.size ? 0 : pick(0 ... 300.ms))
                } else {
                    let first = new[0].area
                    let place = CGPoint(x: max(first.minX, min(first.minX + window.own.minX - home.frame.minX, first.maxX - window.own.width)),
                                        y: max(first.minY, min(first.minY + window.own.minY - home.frame.minY, first.maxY - 40)))
                    bring(window, to: place, after: pick(0 ... 300.ms))
                }
            }
        }
        for id in covers.keys where !new.contains(where: { $0.id == id }) { covers[id] = nil }
        // The Space of a window in native fullscreen goes to a display that is left, but not to the front there
        if !new.isEmpty { for id in spaces.keys where !new.contains(where: { $0.id == id }) { spaces[id] = nil } }
        watcher?.screenChanged()
        later(pick(habits.tellsDisplaysAfter)) { [self] in
            main.post("displays") { [self] in
                toldDisplays = displays
                program?.displaysChanged()
            }
            repeats("displays") { $0.displaysChanged() }
        }
    }

    private func repeats(_ what: String, _ news: @escaping @MainActor (any FakeMacProgram) -> Void) {
        if habits.repeatsAfter.upperBound == 0 { return }
        for _ in 0 ..< pick(1 ... 2) { later(pick(habits.repeatsAfter)) { [self] in tell(what, news) } }
    }

    // MARK: Lock and sleep

    func lock() {
        if isLocked { return }
        isLocked = true
        watcher?.screenChanged()
        tell("locked") { $0.locked() }
    }

    /// Some windows that waited in a corner are brought into sight, some of them only later.
    func wake() {
        guard isLocked else { return }
        isLocked = false
        for window in order where window.isOnScreen && isOutOfSight(window.own) && pick(1 ... 100) <= habits.pullsAfterWaking {
            later(pick(0 ... 1500.ms)) { [self] in pullBack(window) }
        }
        watcher?.screenChanged()
        later(pick(1.ms ... 30.ms)) { [self] in
            tell("woke") { $0.workspace(NSWorkspace.didWakeNotification, nil) }
            repeats("woke") { $0.workspace(NSWorkspace.screensDidWakeNotification, nil) }
        }
    }

    /// Where it has put them.
    private(set) var pulled: [UInt32: CGRect] = [:]

    func pullBack(_ window: FakeWindow) {
        guard window.isOnScreen, isOutOfSight(window.own), let area = displays.first?.area else { return }
        let frame = CGRect(origin: CGPoint(x: max(area.minX, area.maxX - window.own.width - 60), y: area.minY + 60), size: window.own.size)
        pulled[window.id] = frame
        put(window, at: frame)
    }

    // MARK: Mission Control

    /// How large windows are drawn, over the milliseconds since it began: run5-qq.txt, 02:09:53, the window of Muse.
    private static let shrinks: [(at: Double, by: CGFloat)] = zip(
        [0, 25, 43, 61, 78, 99, 117, 135, 161, 187, 209, 228, 251, 268, 288, 310, 327, 344, 410, 467],
        [1346, 1103, 941, 770, 662, 578, 514, 467, 418, 381, 369, 359, 355, 351, 349, 347, 346, 345, 344, 344],
    ).map { ($0, CGFloat($1) / 1446) }
    /// And while they grow back: 02:09:56, QQ and WeChat. The first part was not recorded and is the beginning backwards.
    private static let grows: [(at: Double, by: CGFloat)] = zip(
        [0, 60, 110, 150, 185, 215, 245, 270, 290, 310, 327, 344, 364, 384, 403, 444, 460, 479],
        [344, 369, 418, 514, 662, 941, 1103, 1346, 1435, 1438, 1440, 1441, 1443, 1444, 1445, 1446.5, 1446.5, 1446],
    ).map { ($0, CGFloat($1) / 1446) }

    private var missionControl: (beganAt: Micro, endedAt: Micro?)?

    func beginsMissionControl() {
        if missionControl?.endedAt == nil, missionControl != nil { return }
        missionControl = (clock.now, nil)
        watcher?.screenChanged()
    }

    func endsMissionControl() {
        guard let since = missionControl, since.endedAt == nil else { return }
        missionControl = (since.beganAt, clock.now)
        later(Self.grows.last!.at.ms + 1) { [self] in
            guard missionControl?.endedAt != nil else { return }
            missionControl = nil
            missionControlEndedAt = clock.now
            watcher?.screenChanged()
        }
    }

    var isInMissionControl: Bool { missionControl != nil || reveal != nil }
    private(set) var missionControlEndedAt: Micro?

    /// Every window slides to the nearest side of its display, as large as it is, and a strip of it stays in view. Its app goes on naming the place
    /// that it gave the window. Not recorded on a real Mac: whether the window list says where the windows are seen, as in Mission Control, or where
    /// they were. Here it says where they are seen, which is the harder one for the engine.
    private var reveal: (beganAt: Micro, endedAt: Micro?)?
    static let revealTime = 350.ms

    var isDesktopRevealed: Bool { reveal != nil && reveal?.endedAt == nil }

    /// Somebody has clicked the wallpaper.
    func revealsOrReturns() {
        guard habits.revealsDesktop else { return }
        if isDesktopRevealed { return endsReveal() }
        reveal = (clock.now, nil)
        trace.add("the desktop is revealed")
        watcher?.screenChanged()
    }

    func endsReveal() {
        guard isDesktopRevealed, let since = reveal else { return }
        reveal = (since.beganAt, clock.now)
        trace.add("the windows come back from the sides")
        later(Self.revealTime) { [self] in
            guard reveal?.endedAt != nil else { return }
            reveal = nil
            missionControlEndedAt = clock.now
            watcher?.screenChanged()
        }
    }

    /// How far it is from its place now.
    private func way(_ window: FakeWindow) -> CGFloat {
        guard let reveal, window.place == .desktop, !isOutOfSight(window.own), let screen = displays.first(where: { $0.id == display(of: window) })?.frame else { return 0 }
        let whole = window.shown.midX < screen.midX ? screen.minX + 12 - window.shown.maxX : screen.maxX - 12 - window.shown.minX
        let part = min(1, CGFloat(clock.now - (reveal.endedAt ?? reveal.beganAt)) / CGFloat(Self.revealTime))
        return (whole * (reveal.endedAt == nil ? part : 1 - part)).rounded()
    }

    private var scale: CGFloat {
        guard let missionControl else { return 1 }
        let (steps, time) = missionControl.endedAt.map { (Self.grows, clock.now - $0) } ?? (Self.shrinks, clock.now - missionControl.beganAt)
        return steps.last { $0.at.ms <= time }?.by ?? 1
    }

    private func drawn(_ window: FakeWindow) -> CGRect {
        let scale = scale
        if scale == 1 { return window.shown.offsetBy(dx: way(window) - aside(window), dy: 0) }
        // Each goes to a place of its own in the middle, and is there when it is as small as it gets
        let part = min(1, (1 - scale) / (1 - 344 / 1446)), index = CGFloat(window.id % 9)
        let place = CGPoint(x: 80 + 380 * (index.truncatingRemainder(dividingBy: 3)), y: 110 + 240 * (index / 3).rounded(.down))
        return CGRect(x: (window.shown.minX + (place.x - window.shown.minX) * part).rounded(), y: (window.shown.minY + (place.y - window.shown.minY) * part).rounded(),
                      width: (window.shown.width * scale).rounded(), height: (window.shown.height * scale).rounded())
    }

    // MARK: Desktops that slide

    /// As recorded on a real Mac, five times in and out: the window list has all windows of the desktop on the way, also those that
    /// wait in a corner, by the width of the display. Those that were in view aren't in it until the end, and neither is the one that
    /// has the Space.
    private var slides: [UInt32: (since: Micro, isBack: Bool)] = [:]

    private func beginsSlide(of display: UInt32, isBack: Bool) {
        if habits.slidesSpacesFor == 0 { return }
        let since = clock.now
        slides[display] = (since, isBack)
        trace.add("the desktop of display \(display) slides \(isBack ? "back" : "aside")")
        later(habits.slidesSpacesFor) { [self] in if slides[display]?.since == since { slides[display] = nil } }
    }

    private func slide(of window: FakeWindow) -> (since: Micro, isBack: Bool)? {
        slides.isEmpty || window.place != .desktop && window.place != .fullscreen ? nil : slides[display(of: window)]
    }

    /// How far to the left of its place its desktop is.
    private func aside(_ window: FakeWindow) -> CGFloat {
        guard let slide = slide(of: window), let width = displays.first(where: { $0.id == display(of: window) })?.frame.width else { return 0 }
        let time = CGFloat(clock.now - slide.since) / CGFloat(habits.slidesSpacesFor)
        return (width * (slide.isBack ? pow(1 - time, 3) : time * time * (3 - 2 * time))).rounded()
    }

    // MARK: The window list

    private func isListed(_ window: FakeWindow) -> Bool {
        if slide(of: window) == nil { return window.stillSeen ?? window.isOnScreen }
        return window.place == .desktop && !window.app.isHidden && isOutOfSight(window.own)
    }

    var isListReadable = true
    /// The program may use Accessibility. If not, every app gives the same error at once, and it says nothing about the app.
    var isPermitted = true

    /// As `CGWindowListCopyWindowInfo` gives it: whole points, and no mark at all for a window that isn't on screen. It
    /// takes its time on the main thread, and shows how things were in the middle of that.
    @MainActor var list: WindowListSource {
        func read(share: Int = 1, _ rows: @escaping () -> [[String: Any]]) -> [[String: Any]]? {
            let time = pick(habits.readsList) / share
            if time > 0 { main.spend(time / 2) }
            let rows = isListReadable ? rows() : nil
            if time > 0 { main.spend(time - time / 2) }
            return rows
        }
        return WindowListSource(
            onScreen: { [self] in read { [self] in barRows + stacked.filter(isListed).flatMap { above($0) + [row($0)] } + viewRows } },
            only: { [self] ids in read(share: 3) { [self] in ids.compactMap { id -> [String: Any]? in
                if id >= Self.frames { return order.filter(isListed).lazy.flatMap(above).first { $0[kCGWindowNumber as String] as? Int == Int(id) } }
                return windows[id].flatMap { $0.place != .closed || $0.stillSeen != nil ? row($0) : nil }
            } } },
            displays: { [self] in displays.map(\.frame) },
            now: { [self] in clock.instant },
        )
    }

    // MARK: What lies on a window

    /// The numbers of the windows that are no windows for Accessibility. Those of the windows that they lie on are added.
    static let frames: UInt32 = 920_000, bubbles: UInt32 = 930_000
    /// Windows that show a bubble, and until when: a download of a browser, a question whether a page may do something, the words that a field
    /// suggests. It is a window of the app right above the other one, it never has the keys, and Accessibility names no window for it.
    private(set) var bubbles: [UInt32: Micro] = [:]

    func showsBubble(over window: FakeWindow, for time: Micro) {
        let until = clock.now + time
        bubbles[window.id] = until
        trace.add("window \(window.id) shows a bubble")
        later(time) { [self] in
            guard bubbles[window.id] == until else { return }
            bubbles[window.id] = nil
            trace.add("the bubble of window \(window.id) goes")
        }
    }

    func bubble(over window: FakeWindow) -> CGRect? {
        guard bubbles[window.id] != nil, isListed(window), !isOutOfSight(window.own) else { return nil }
        let frame = drawn(window)
        return CGRect(x: frame.maxX - min(360, frame.width), y: frame.minY + min(70, frame.height / 2), width: min(340, frame.width), height: 190)
    }

    private func above(_ window: FakeWindow) -> [[String: Any]] {
        (habits.drawsFrames ? [Self.row(Self.frames + window.id, 90, layer: 0, drawn(window).insetBy(dx: -4, dy: -4), "borders")] : [])
            + (bubble(over: window).map { [Self.row(Self.bubbles + window.id, window.app.pid, layer: 0, $0, window.app.name)] } ?? [])
    }

    private func row(_ window: FakeWindow) -> [String: Any] {
        let frame = drawn(window), isOnScreen = isListed(window)
        if let known = window.row, known.frame == frame, known.isOnScreen == isOnScreen { return known.row }
        var row = Self.row(window.id, window.app.pid, layer: window.level, frame, window.app.name)
        if !isOnScreen { row[kCGWindowIsOnscreen as String] = nil }
        window.row = (frame, isOnScreen, row)
        return row
    }

    private static func row(_ id: UInt32, _ pid: Int32, layer: Int, _ frame: CGRect, _ owner: String) -> [String: Any] {
        [
            kCGWindowNumber as String: Int(id), kCGWindowOwnerPID as String: Int(pid), kCGWindowLayer as String: layer,
            kCGWindowBounds as String: frame.integral.dictionaryRepresentation, kCGWindowOwnerName as String: owner, kCGWindowIsOnscreen as String: true,
        ]
    }

    /// The menu bar is always there. In Mission Control the strip of Spaces lies along the top.
    private var barRows: [[String: Any]] {
        displays.filter { habits.hasSeparateSpaces != false || $0.id == displays[0].id }
            .map { Self.row(900_000 + $0.id, 88, layer: 24, CGRect(x: $0.frame.minX, y: $0.frame.minY, width: $0.frame.width, height: 25), "Window Server") }
            + (missionControl == nil ? [] : displays.map {
                Self.row(910_000 + $0.id, 89, layer: 18, CGRect(x: $0.frame.minX, y: $0.frame.minY, width: $0.frame.width, height: 120), "WindowManager")
            })
    }

    // MARK: Covers

    struct Cover {
        let since: Micro
        /// Its pictures stand still from then on.
        var stillAt: Micro
        /// Of the question that it is the answer to.
        var number: Int
    }

    /// Displays that show pictures instead of windows.
    private(set) var covers: [UInt32: Cover] = [:]
    static let coverSlide = 300.ms

    private var lastCover = 0

    /// `answer` comes once for every request, unless the host hangs.
    func cover(_ asked: Set<UInt32>, _ answer: @escaping @MainActor (_ isUp: Bool) -> Void) {
        guard habits.covers != .neverAnswers else { return }
        lastCover += 1
        let number = lastCover
        later(pick(habits.coversAfter)) { [self] in
            let isUp = habits.covers == .works && !isLocked && program != nil
            for display in asked where isUp && displays.contains(where: { $0.id == display }) {
                covers[display] = Cover(since: rowShifts[display] == nil ? covers[display]?.since ?? clock.now : clock.now, stillAt: clock.now + Self.coverSlide, number: number)
                rowShifts[display] = nil
                trace.add("pictures cover display \(display)")
            }
            if isUp { watcher?.screenChanged() }
            main.post("cover") { answer(isUp) }
        }
    }

    /// The fingers have pictures of a row, by display: how far right of its place it is drawn. Nil: they have none, or have let go of them.
    private(set) var rowShifts: [UInt32: CGFloat] = [:]

    func movesPictures(of display: UInt32, to shift: CGFloat?) {
        if rowShifts[display] == shift { return }
        if shift == nil || rowShifts[display] == nil { trace.add(shift == nil ? "the fingers let go of the pictures on display \(display)" : "the fingers have pictures on display \(display)") }
        rowShifts[display] = shift
        if shift == nil, covers[display] != nil { covers[display] = Cover(since: clock.now, stillAt: clock.now, number: covers[display]!.number) }
        watcher?.screenChanged()
    }

    /// The pictures beside a scrolling row, by the windows that they show.
    private(set) var rowViews: [UInt32: RowView] = [:]

    func showRowViews(_ views: [RowView]) {
        let new = Dictionary(views.map { ($0.window, $0) }) { $1 }
        if new == rowViews { return }
        for (window, view) in new.sorted(by: { $0.key < $1.key }) where rowViews[window]?.part != view.part { trace.add("a picture of window \(window) is up at \(Self.text(view.part))") }
        for window in rowViews.keys.sorted() where new[window] == nil { trace.add("the picture of window \(window) goes") }
        rowViews = new
        watcher?.screenChanged()
    }

    /// Below all others, as a window of ours.
    private var viewRows: [[String: Any]] {
        rowViews.values.sorted { $0.window < $1.window }.map { Self.row(RowView.numbers + $0.window, myPid, layer: -20, $0.part, "WorkspaceMenu") }
    }

    /// The process has ended, and its pictures go with it.
    func programEnds() {
        program = nil
        showRowViews([])
        for display in covers.keys.sorted() { uncover(display) }
    }

    @discardableResult
    func uncover(_ display: UInt32) -> Bool {
        guard covers.removeValue(forKey: display) != nil else { return false }
        rowShifts[display] = nil
        trace.add("the pictures over display \(display) go")
        watcher?.screenChanged()
        return true
    }
}
