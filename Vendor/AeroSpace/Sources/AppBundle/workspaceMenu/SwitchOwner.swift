import CoreGraphics

/// WorkspaceMenu: the one place that decides what is shown, focused and hidden.
///
/// `step` is a pure function: what is known and what just happened in, what to do now out. It never waits, reads no clock
/// and knows neither apps nor the tree. Whoever calls it carries out the actions, in their order, and calls it again when
/// something happens. The order of a switch is: show, focus once the app has answered, hide once the new windows are seen.
/// Under a cover (pictures) all three go out together.
///
/// The fingers can hold a cover (`Event.hold`). Until they let go only the pictures move: no window on that display is asked for
/// anything, so whatever ends the hold, everything is still where it was.
///
/// Three rules carry everything else:
/// - Each window has at most one goal, and at most one open ask for it. A new wish changes goals, never a queue.
/// - An answer only says that an app is done. Where a window is, only the window list says.
/// - What an app is asked for has a limit of its own, so nothing waits for an app that hangs.
///
/// Frames have their origin at the top left, like Accessibility and the window list.
enum SwitchOwner {
    typealias WindowId = UInt32
    typealias AppId = Int32
    typealias DisplayId = UInt32
    /// Milliseconds on any clock that only goes forward.
    typealias Time = Int

    enum Limit {
        /// Apps with character cells round their sizes by this much at the most.
        static let nearly: CGFloat = 48
        /// After this the focus goes out although the app has not answered.
        static let focus = 100
        /// After this the old windows go although the new ones have not been seen.
        static let hide = 500
        /// A slide takes 212 to 258 ms. Nothing is judged earlier than this after an answer.
        static let rest = 300
        /// A window that slides can be at its place in one look and gone in the next. It must have been there this long.
        static let still = 16
        /// Between two looks while something waits for a window to be seen.
        static let look = 10
        /// Between two looks that the steps of a moving row ask for.
        static let pannedLook = 100
        /// How often a window is asked for the same goal: once, and twice more if it doesn't stay there.
        static let tries = 3
        /// So much of a hidden window may stay in view, if its app or macOS insists.
        static let sliver: CGFloat = 100
        /// The list may show the old size for this long after an app has said that it has the new one. Measured: 30 ms at
        /// most, unless the window slides.
        static let late = 50
        /// An app that refuses is mostly busy for a moment. So the next request waits this long, and twice as long after each.
        static let refused = 50
        /// A window grows into native fullscreen for less than this.
        static let fullscreen = 1500
        /// About 25 seconds in all.
        static let refusals = 10
        /// An app that hangs refuses nothing. It is asked until it wakes up, in the end every 6.4 seconds.
        static let silences = 8
        /// A window that stayed at its goal for this long may be asked that often again.
        static let stable = 2000
        /// If the list can't be read for this long after an answer, the answer has to do.
        static let blind = 2000
        /// For this long after our last request, an app we asked for may still come to the front late.
        static let echo = 1000
        /// If another window is still in front this long after our request, it is made once more.
        static let focusAgain = 500
        /// A window that opens, or comes back, is in the row before anyone hears that it has the focus. If its column is out
        /// of view, it waits this long where it is.
        static let opens = 300
        /// The cover gets 12 ms, and 100 more in case it hangs.
        static let coverAnswer = 112
        static let pauseAfterHungCover = 30000
        /// The same for a cover that the fingers want to hold. After that they move the windows themselves.
        static let holdAnswer = 50
        /// For so long nobody has said that the fingers are still there. Both the trackpad (10 s) and the pictures (10.5 s) give up before.
        static let hold = 11000
        /// Only a look tells that Mission Control has come up beneath the pictures, and nothing else asks for one while they are held.
        static let holdLook = 250
        /// No slides for this long after waking or a display change.
        static let calm = 2000
    }

    // MARK: - Wishes

    struct Display: Equatable {
        let id: DisplayId
        /// Without menu bar and Dock.
        var area: CGRect
    }

    enum Place: Equatable {
        case frame(CGRect)
        /// Where it was, or where the user leaves it: free windows, and any window under the mouse. To put a free window
        /// somewhere, one wish gives it a frame; that is then its own place.
        case ownPlace
        /// It is there, in sight, and stays: a free window that nothing was asked of. That is its own place from now on,
        /// on this display, even if more of it covers another one.
        case stays(CGRect)
    }

    struct Shown: Equatable {
        let window: WindowId
        let app: AppId
        let place: Place
    }

    struct Scene: Equatable {
        var workspace: String
        var windows: [Shown]
        /// A native fullscreen Space is in front of it, so nobody sees the order and the window list doesn't have it.
        var isOutOfSight = false
        /// Where each window of a scrolling workspace stands on its strip, in and out of view. Nil for other workspaces.
        var strip: [WindowId: CGRect]?

        /// How far the strip has moved sideways since `old`: what most of its windows have in common. The others were moved
        /// on the strip. Nil if it hasn't scrolled.
        func scroll(since old: [WindowId: CGRect]?) -> CGFloat? {
            guard let strip, let old else { return nil }
            var counts: [CGFloat: Int] = [:]
            for (id, frame) in strip { if let before = old[id] { counts[(frame.minX - before.minX).rounded(), default: 0] += 1 } }
            let most = counts.max { ($0.value, -abs($0.key), $0.key) < ($1.value, -abs($1.key), $1.key) }
            return most.flatMap { abs($0.key) > 1 ? $0.key : nil }
        }
    }

    enum Focus: Equatable {
        case window(WindowId)
        /// The keys belong to no window: the workspace is empty, also after its last window closed or moved away.
        case desktop
    }

    /// Everything that is wanted, not what changes. Windows that are in neither list are left alone.
    struct Wish: Equatable {
        /// Grows with every wish. A wish with a lower number than the last one is ignored.
        var number: Int
        var scenes: [DisplayId: Scene]
        var hidden: [WindowId: AppId]
        /// Nil if nobody asked for anything, as in a refresh. That also leaves the limits as they are.
        var focus: Focus?
        /// Pictures may cover a display that changes its workspace or scrolls.
        var slides = false
        /// The fingers had pictures of the row there, although nothing else slides (the soft style). They bring it to its place, and
        /// go before another workspace comes.
        var held: Set<DisplayId> = []
        /// The row on this display follows the fingers on the trackpad: no pictures there, and nothing waits for anything else.
        var panned: Set<DisplayId> = []
        /// The user did it, and it isn't only that something was heard.
        var isCommand = false
        /// The fingers have let go on this display, and this is where it goes. Also if that is where it was.
        var released: DisplayId?
    }

    // MARK: - Events and actions

    enum Answer: Equatable {
        /// The app took the position.
        case moved
        case done
        /// The same, with the frame the app named after it was asked for a size. If the window is seen with that size, nobody
        /// has to wait for the one it was asked for.
        case took(CGRect)
        /// The end of `park`, with the frame the app itself named right before.
        case parked(from: CGRect?)
        /// Refused or withdrawn: nothing is on its way any more, and there is no newer ask. Or its app doesn't have the window
        /// now. That is no end either: after `close` it can refuse to close it, and has it again a moment later.
        case failed
        /// The same, because its app doesn't answer at all.
        case silent
    }

    enum Event {
        case wish(Wish)
        /// For the ask with this number. The newest one always gets an end, or its app hangs.
        case answered(Int, Answer)
        /// Where windows are. Nil for a window: it isn't on screen. Left out: nobody looked, which must not
        /// happen to a known window after `Action.look`. Nil for all: the list can't be
        /// read, and that says nothing. Also after a notice that a window moved.
        case looked([WindowId: CGRect?]?)
        /// What macOS says is in front. Nil for windows that are not managed.
        case front(WindowId?)
        /// The user did this: a click, Cmd-Tab, the Dock. Nil if it isn't known what it leads to.
        case chosen(WindowId?)
        case timer
        case cover(DisplayId, number: Int, isUp: Bool)
        case lifted(DisplayId)
        /// Fingers move what this display shows. Once more every few seconds while they are there. `isScroll`: along its row, and
        /// not to another workspace.
        case hold(DisplayId, isScroll: Bool)
        /// They have let go or are lost, and nothing changes. Nil: on whichever display it is. If something changes,
        /// `Wish.released` says so instead.
        case release(DisplayId?)
        /// macOS shows another Space, and the pictures are of the one before.
        case spaceChanged
        case displays([Display])
        case lock
        /// Awake or unlocked.
        case wake
        case pause, resume, quit
        /// An app that refused may answer again. The limits for that count for nothing any more.
        case tryAgain
        /// The user wants these smaller than they once took. What they made of a goal before doesn't count any more.
        case askAnew(Set<WindowId>)
        case opened
        case closed(WindowId)
        /// Minimised, in native fullscreen, or its app is hidden. The next wish leaves it out.
        case away(WindowId)
        case tab(from: WindowId, to: WindowId)
    }

    enum Action: Equatable {
        /// Pictures over this display, from what it shows to the current wish. Answered by `Event.cover`.
        case cover(DisplayId, number: Int)
        /// Pictures of what this display shows, for the fingers to move. Answered by `Event.cover`.
        case hold(DisplayId, number: Int)
        /// Everything under the cover is in place. It goes when its slide is over.
        case land(DisplayId)
        case cancelCover(DisplayId)
        /// Position before size. The size is left out if the window has it, or won't take it.
        case ask(WindowId, CGRect, sizing: Bool, number: Int)
        case park(WindowId, on: DisplayId, number: Int)
        /// To be dropped if there is a newer one, or `dropFocus`, by the time the app gets to it.
        case focus(Focus, number: Int)
        case dropFocus
        case look
        /// Lay out again and send a new wish, always. `follow` is the window the user went to.
        case refresh(follow: WindowId?)
        /// Replaces the timer. Nil: none.
        case wake(at: Time?)
    }

    // MARK: - State

    enum Goal: Equatable {
        case at(CGRect)
        case hidden
    }

    struct Ask: Equatable {
        var number: Int
        /// Nil after waking: it may still be carried out, or be lost.
        var goal: Goal?
        var hasMoved = false
        /// The frame an app has when it is asked away is no place to come back to: it wasn't there yet.
        var isOnItsWay = false
        /// At its place, with its size, in a list that is newer than the answer, and it wasn't passing by.
        var isSeen = false
        var doneAt: Time?
        /// What the app made of the size. It may be late, or cut the size at the edge of a display, so one answer isn't
        /// remembered as the window's own size.
        var took: CGSize?
        /// The list has it at its place with a size nobody wanted, and that isn't only the list being late.
        var lacksSize = false
        /// The size is asked for once more at once, but only once. The ask stays the same with a new number, so nobody
        /// who waits for the window waits longer.
        var hasRepeated = false
        /// The place the app named with it, and where the window was before. An app that names another place than it was
        /// asked for, and is seen there, is there.
        var tookAt: CGPoint?
        var from: CGRect?
        /// It was being asked away when it was asked back. Until it has been seen away, seeing it in view says nothing: macOS may
        /// still show it where it was, and then it goes, and comes again.
        var leaving: Leaving?

        func mayStillLeave(_ now: Time) -> Bool { leaving?.until.map { now < $0 } ?? false }
    }

    struct Leaving: Equatable {
        /// Of the ask that sends it away. If its app does that only later, its answer still comes.
        let number: Int
        /// Then it has gone and come back between two looks. Nil while nobody knows whether the app has heard of it.
        var until: Time?
    }

    /// Where a window came to rest after it was asked for a goal.
    struct Rest: Equatable {
        let goal: Goal
        let at: CGRect
        /// It is the goal, or the same place twice. Then it is what the app makes of this goal.
        var isSure: Bool
    }

    struct Home: Equatable {
        var frame: CGRect
        var display: Display
    }

    struct Window {
        enum Wanted: Equatable { case shown(Place), hidden, nothing }

        let app: AppId
        /// Where it is shown, or was shown last.
        var display: DisplayId
        var wanted = Wanted.nothing
        var goal: Goal?
        var ask: Ask?
        var tries = 0
        /// In a row. They are no tries: the window wasn't asked.
        var refusals = 0
        var retryAt: Time?
        var seen: CGRect?
        /// Since when it has been seen there, whatever its size.
        var stillSince = 0
        /// Since when it has been at its goal.
        var reachedAt: Time?
        /// What it makes of its goals: another size, a place it insists on, or a sliver in view when it is hidden. One for
        /// each, as every visit asks for both. Commands don't change them.
        var rested: Rest?, restedAway: Rest?
        var settled: (goal: Goal, at: CGRect)? { rested.flatMap { $0.isSure ? ($0.goal, $0.at) : nil } }
        /// Its place while it is in view. Kept from the moment it is asked away until it is seen back.
        var home: Home?
        var homeSince = 0
        /// The last one that it had for more than a moment.
        var homeBefore: Home?
        var isFromHome = false
        /// Its app has said that it is back, and nobody could see it, for example behind a fullscreen Space.
        var isBackUnseen = false
        /// Moved, and not by us. The next wish says what it means.
        var isAdrift = false
        /// Asked for a size, and not seen since. Until then the seen size may be an old one.
        var isSizeOpen = false

        /// The size it was asked for last, with which asks, and what its app has answered to them that it has.
        var heard: (asked: CGSize, numbers: Set<Int>, took: CGSize?, isSure: Bool)?

        mutating func sizes(_ size: CGSize, _ number: Int) {
            if let heard, abs(heard.asked.width - size.width) <= 1, abs(heard.asked.height - size.height) <= 1 { self.heard!.numbers.insert(number) } else { heard = (size, [number], nil, false) }
        }

        /// A size can get lost, so an app that answers with quite another one is asked once more. Twice the same is its last word.
        mutating func hears(_ took: CGSize, _ number: Int) {
            guard let last = heard, last.numbers.contains(number) else { return }
            heard!.isSure = last.isSure || last.took.map { abs($0.width - took.width) <= 1 && abs($0.height - took.height) <= 1 } ?? false
            heard!.took = took
        }

        /// Its app has this size, or nearly, by its own words, or insists on another one. It needs no other request for it on the way to the next place. What is seen when the
        /// window has come to rest decides.
        func hasHeard(_ size: CGSize) -> Bool {
            guard let heard, let took = heard.took, abs(heard.asked.width - size.width) <= 1, abs(heard.asked.height - size.height) <= 1 else { return false }
            return heard.isSure || abs(took.width - size.width) <= Limit.nearly && abs(took.height - size.height) <= Limit.nearly
        }

        /// What its app is known to make of this size, wherever the window goes: a row that scrolls asks for a new place at every step.
        func sizeTaken(for asked: CGSize) -> CGSize? {
            guard let settled, case .at(let last) = settled.goal, abs(last.width - asked.width) <= 1, abs(last.height - asked.height) <= 1 else { return nil }
            return settled.at.size
        }
        /// It was asked away before anyone knew where it was, and this is the number of that ask. Its answer says so.
        var firstPark: Int?
        /// The list had it nowhere on screen while nothing was on its way: it is on another Space, or its app has taken it
        /// off the screen. It gets its place, but nobody waits to see it there.
        var isOffScreen = false
        /// It has just come into the row of a scrolling workspace, out of view. Until then it is not asked away.
        var opensUntil: Time?

        var isWanted: Bool { if case .shown = wanted { true } else { false } }

        mutating func moveHome(_ new: Home, _ now: Time) {
            if home == new { return }
            if now - homeSince > Limit.fullscreen { homeBefore = home }
            (home, homeSince) = (new, now)
        }

        mutating func rests(_ goal: Goal, at frame: CGRect, isRight: Bool = false) {
            let last = goal == .hidden ? restedAway : rested
            let rest = Rest(goal: goal, at: frame, isSure: isRight || last.map { $0.goal == goal && $0.at.isSame(frame) } ?? false)
            if goal == .hidden { restedAway = rest } else { rested = rest }
        }

        /// What it was asked for when it came to rest here.
        func asked(for frame: CGRect) -> CGRect? {
            guard let rested, rested.at.isSame(frame), case .at(let asked) = rested.goal else { return nil }
            return asked
        }

        mutating func forgetTries() { (tries, refusals, retryAt) = (0, 0, nil) }
    }

    struct Cover {
        enum Phase {
            case asked, up, changing, landing
            /// For the fingers: asked, and up.
            case holding, held
        }
        var phase = Phase.asked
        var number: Int
        var askedAt: Time
        /// `Stage.version` it was asked for.
        var version: Int
        /// The workspace stays the same.
        var isScroll = false
        /// The fingers have left the pictures anywhere, and no answer since says that they are on their way from there. Taken away now,
        /// everything would jump.
        var isAnywhere = false
    }

    struct Stage {
        var display: Display
        var scene: Scene?
        var version = 0
        /// The newest command that changed it.
        var since: Time
        /// There was a look since then.
        var isFresh = false
        /// `Wish.panned`
        var isPanned = false
        var cover: Cover?
        /// One that lands may be gone before the next window has moved, so it hides nothing any more.
        var phase: Cover.Phase? { cover?.phase == .landing ? nil : cover?.phase }
        var isOutOfSight: Bool { scene?.isOutOfSight ?? false }
        /// The fingers have it, or are about to.
        var isHeld: Bool { phase == .holding || phase == .held }
    }

    struct Echo {
        enum From: Equatable {
            /// We asked for it.
            case app(AppId), desktop
            /// What macOS picks after the window in front went.
            case anyApp
        }

        let from: From
        let until: Time
    }

    struct OwedFocus {
        let target: Focus
        var since: Time
        var sentAt: Time?
        var isConfirmed = false
        var tries = 0
        var isSent: Bool { sentAt != nil }
    }

    struct State {
        var windows: [WindowId: Window] = [:]
        var stages: [Stage]
        var wish = 0
        /// A refresh was started. What it wants may differ, so nothing is hidden before.
        var awaitsWish = false
        var focus: OwedFocus?
        /// What macOS said last.
        var front: WindowId?
        /// The last request may not have been carried out yet.
        var isFocusOpen = false
        /// What may still come to the front, but not because the user wants it.
        var echoes: [Echo] = []
        var chosenUntil: Time?
        var isPaused = false, isLocked = false, hasQuit = false
        /// No list yet since the start, waking or a display change.
        var hasLooked = false
        var isBlind = false
        var lastLook = 0
        var noCoverUntil = 0
        var timer: Time?
        var lastNumber = 0

        init(displays: [Display], now: Time) { stages = displays.map { Stage(display: $0, since: now) } }
    }

    /// It has to be hidden, and is. One that still waits for its turn is not.
    static func isAway(_ id: WindowId, _ state: State) -> Bool {
        state.windows[id].map { $0.goal == .hidden && $0.seen != nil && Step(state: state, now: 0).isReached($0) } ?? false
    }

    static func step(_ state: State, _ event: Event, now: Time) -> (State, [Action]) {
        var step = Step(state: state, now: now)
        guard !state.hasQuit else { return (state, []) }
        step.take(event)
        step.act()
        return (step.state, step.actions)
    }
}

// MARK: - What an event changes

private struct Step {
    typealias Owner = SwitchOwner
    typealias Limit = SwitchOwner.Limit

    var state: Owner.State
    let now: Owner.Time
    var actions: [Owner.Action] = []
    private var needsLook = false
    private var needsRefresh = false
    private var follow: Owner.WindowId?

    init(state: Owner.State, now: Owner.Time) {
        self.state = state
        self.now = now
    }

    mutating func take(_ event: Owner.Event) {
        switch event {
            case .wish(let wish): take(wish)
            case .answered(let number, let answer): take(answer, number)
            case .looked(let frames): look(frames)
            case .front(let window): front(window)
            case .chosen(let window):
                release(nil)
                if let window, state.windows[window] != nil { state.front = window; follow(window) } else { state.chosenUntil = now + Limit.echo }
            case .timer: state.timer = nil
            case .cover(let display, let number, let isUp): cover(display, number, isUp)
            case .lifted(let display):
                guard let index = stage(display), let cover = state.stages[index].cover else { break }
                switch cover.phase {
                    case .asked, .changing: state.stages[index].cover!.phase = .asked // The one before
                    case .holding: break // The same
                    case .up, .landing, .held: state.stages[index].cover = nil
                }
            case .hold(let display, let isScroll): hold(display, isScroll)
            case .release(let display): release(display)
            case .spaceChanged: cancelCovers { $0.isHeld }
            case .displays(let displays):
                cancelCovers()
                state.stages = displays.map { display in
                    var stage = state.stages.first { $0.display.id == display.id } ?? Owner.Stage(display: display, since: now)
                    stage.display = display
                    return stage
                }
                for id in state.windows.keys where stage(state.windows[id]!.display) == nil { state.windows[id]!.display = displays.first?.id ?? 0 }
                startOver()
            case .lock:
                cancelCovers()
                state.isLocked = true
            case .wake:
                cancelCovers()
                state.isLocked = false
                startOver()
            case .pause:
                state.isPaused = true
                bringOut()
            case .resume:
                guard state.isPaused else { break }
                state.isPaused = false
                restartLimits()
                needsRefresh = true
            case .quit:
                state.hasQuit = true
                bringOut()
            case .tryAgain:
                for id in state.windows.keys { state.windows[id]!.forgetTries() }
                restartLimits()
            case .askAnew(let windows):
                for id in windows {
                    state.windows[id]?.rested?.isSure = false
                    state.windows[id]?.forgetTries()
                }
            case .opened: (needsRefresh, needsLook) = (true, true)
            case .closed(let window):
                state.windows[window] = nil
                left(window)
            case .away(let window):
                if !state.isPaused { state.windows[window]?.wanted = .nothing }
                state.windows[window]?.ask = nil
                state.windows[window]?.seen = nil
                state.windows[window]?.isOffScreen = false
                forgetFullscreenHome(window)
                left(window)
            case .tab(let old, let new):
                guard let window = state.windows.removeValue(forKey: old) else { break }
                state.windows[new] = window
                if state.front == old { state.front = new }
                if let focus = state.focus, focus.target == .window(old) {
                    state.focus = Owner.OwedFocus(target: .window(new), since: focus.since, sentAt: focus.sentAt, isConfirmed: focus.isConfirmed, tries: focus.tries)
                }
        }
    }

    /// It was seen growing on its way into native fullscreen. That is no place to come back to.
    private mutating func forgetFullscreenHome(_ id: Owner.WindowId) {
        guard let window = state.windows[id], let home = window.home, let before = window.homeBefore, now - window.homeSince <= Limit.fullscreen else { return }
        let area = home.display.area
        if home.frame.width >= area.width * 0.9, home.frame.height >= area.height * 0.9 { state.windows[id]!.home = before }
    }

    private mutating func take(_ wish: Owner.Wish) {
        guard wish.number > state.wish else { return }
        state.wish = wish.number
        state.awaitsWish = false
        guard !state.isPaused else { return }
        let isCommand = wish.focus != nil
        for id in state.windows.keys {
            state.windows[id]!.wanted = .nothing
            state.windows[id]!.isAdrift = false
            if isCommand { state.windows[id]!.forgetTries() }
        }
        let known = Set(state.windows.keys)
        for (id, app) in wish.hidden {
            state.windows[id, default: Owner.Window(app: app, display: state.stages.first?.display.id ?? 0)].wanted = .hidden
        }
        // It has waited long enough, came into view, or the user went on
        let isAnotherFocus = wish.isCommand && wish.focus != state.focus?.target
        let opening = Set(state.windows.filter { $0.value.opensUntil.map { now < $0 } ?? false }.keys)
        for (id, window) in state.windows where window.opensUntil != nil {
            let isInRow = state.stages.contains { stage in
                guard let scene = wish.scenes[stage.display.id], scene.workspace == stage.scene?.workspace else { return false }
                return scene.strip?[id] != nil
            }
            if !opening.contains(id) || isAnotherFocus || wish.hidden[id] == nil || !isInRow { state.windows[id]!.opensUntil = nil }
        }
        for index in state.stages.indices {
            var stage = state.stages[index]
            guard let scene = wish.scenes[stage.display.id] else { continue }
            stage.isPanned = wish.panned.contains(stage.display.id)
            state.stages[index].isPanned = stage.isPanned
            if stage.isPanned, stage.cover != nil {
                stage.cover = nil
                state.stages[index].cover = nil
                actions.append(.cancelCover(stage.display.id))
            }
            for shown in scene.windows {
                state.windows[shown.window, default: Owner.Window(app: shown.app, display: stage.display.id)].wanted = .shown(shown.place)
                state.windows[shown.window]!.display = stage.display.id
                if case .stays(let frame) = shown.place {
                    // The plan only knows where it is seen, and that may be what its app made of its place
                    let window = state.windows[shown.window]!
                    state.windows[shown.window]!.moveHome(Owner.Home(frame: window.asked(for: frame) ?? frame, display: stage.display), now)
                    state.windows[shown.window]!.isFromHome = false
                    // It was seen before the owner knew it
                    if state.windows[shown.window]!.seen == nil { state.windows[shown.window]!.seen = frame }
                }
            }
            let isSwitch = stage.scene.map { $0.workspace != scene.workspace } ?? false, oldStrip = isSwitch ? nil : stage.scene?.strip
            // The windows of the row that were not in it before
            let new = Set((oldStrip == nil ? nil : scene.strip)?.keys.filter { oldStrip![$0] == nil } ?? [])
            for id in new where wish.hidden[id] != nil && (!known.contains(id) || !wish.isCommand) && !(state.windows[id]!.seen.map(isHidden) ?? false) {
                state.windows[id]!.opensUntil = now + Limit.opens
            }
            // Pictures would hide the fullscreen Space
            if stage.isHeld, scene.isOutOfSight {
                stage.cover = nil
                state.stages[index].cover = nil
                actions.append(.cancelCover(stage.display.id))
            }
            guard scene.isOther(than: stage.scene) else {
                state.stages[index].scene?.strip = scene.strip
                // A command ends it as well, although only the keys go to another window
                if wish.released == stage.display.id || wish.isCommand { release(stage.display.id) }
                continue
            }
            // There is no picture of a window that was just born, and one that comes from elsewhere has no way on this strip.
            // So everything stands at its new place at once
            let hasNew = oldStrip != nil && scene.windows.contains { scene.strip?[$0.window] != nil && (new.contains($0.window) || opening.contains($0.window)) }
            let isScroll = !isSwitch && !hasNew && scene.scroll(since: oldStrip) != nil
            if isSwitch, wish.held.contains(stage.display.id), stage.cover != nil {
                stage.cover = nil
                actions.append(.cancelCover(stage.display.id))
            }
            if isSwitch { stage.cover?.isScroll = false }
            stage.scene = scene
            stage.version += 1
            if isCommand || isSwitch || isScroll {
                stage.since = now
                stage.isFresh = false
            }
            if hasNew, let cover = stage.cover, cover.isScroll, !stage.isHeld, !cover.isAnywhere {
                stage.cover = nil
                actions.append(.cancelCover(stage.display.id))
            }
            switch stage.phase {
                case nil, .landing: if isSwitch || isScroll, wish.slides || isScroll && wish.held.contains(stage.display.id), !stage.isPanned, !scene.isOutOfSight, !state.isLocked, now >= state.noCoverUntil {
                    askCover(&stage, .asked, isScroll: isScroll)
                }
                case .up: askCover(&stage, .changing, isScroll: stage.cover!.isScroll)
                case .holding, .held: letGo(&stage)
                case .asked, .changing: break // Again when it has answered
            }
            state.stages[index] = stage
        }
        if let target = wish.focus {
            owe(target)
        } else if let front = state.front, !known.contains(front), let window = state.windows[front] {
            // It came to the front before anyone knew it. If it is in view, it keeps the keys
            if window.isWanted { follow(front) } else { state.front = nil; self.front(front) }
        }
        looksSoon()
    }

    /// A row that moves with its windows wishes at every refresh, and each look reads the whole window list on the main thread. The last
    /// place of each window is looked at in any case (`nextLook`).
    private mutating func looksSoon() {
        if state.stages.contains(where: \.isPanned), now < state.lastLook + Limit.pannedLook { return }
        needsLook = true
    }

    private mutating func take(_ answer: Owner.Answer, _ number: Int) {
        // Also if the ask is over, because the window went away meanwhile: nothing else says where it was
        if answer != .moved, let id = state.windows.first(where: { $0.value.firstPark == number })?.key {
            if case .parked(let from?) = answer, state.windows[id]!.home == nil, !isHidden(from) { state.windows[id]!.home = home(from, state.windows[id]!.display) }
            state.windows[id]!.firstPark = nil
        }
        guard let id = state.windows.first(where: { $0.value.ask?.number == number })?.key else {
            // The answer of a slow app is for a step of the way before this one
            if case .took(let frame) = answer, let id = state.windows.first(where: { $0.value.heard?.numbers.contains(number) ?? false })?.key {
                state.windows[id]!.hears(frame.size, number)
            }
            looksSoon() // Too late, but the window may have moved
            switch answer {
                case .moved, .done, .took, .parked:
                    for id in state.windows.keys where state.windows[id]!.ask?.leaving?.number == number { state.windows[id]!.ask!.leaving!.until = now + Limit.rest }
                case .failed, .silent: break
            }
            return
        }
        // It may be there already, and the old windows go only after that
        if isAwaited(state.windows[id]!) { needsLook = true }
        switch answer {
            case .moved: state.windows[id]!.ask!.hasMoved = true
            case .took(let frame):
                state.windows[id]!.ask!.hasMoved = true
                state.windows[id]!.ask!.doneAt = now
                (state.windows[id]!.ask!.took, state.windows[id]!.ask!.tookAt) = (frame.size, frame.origin)
                state.windows[id]!.hears(frame.size, number)
            case .done:
                state.windows[id]!.ask!.hasMoved = true
                state.windows[id]!.ask!.doneAt = now
            case .parked(let from):
                state.windows[id]!.ask!.hasMoved = true
                state.windows[id]!.ask!.doneAt = now
                // Newer than any list: it may have been dragged right before. An app that always ends up a little beside
                // its place says that one, and with it the window would creep at each visit
                if let from, !state.windows[id]!.ask!.isOnItsWay, !isHidden(from) { state.windows[id]!.home = home(state.windows[id]!.asked(for: from) ?? from, state.windows[id]!.display) }
            case .failed, .silent:
                var window = state.windows[id]!
                // It takes its place each time and refuses the rest. Where it is seen decides, as after any other answer
                if window.ask!.hasMoved, window.refusals >= Limit.refusals / 4 {
                    window.ask!.doneAt = now
                    return state.windows[id] = window
                }
                // Nobody knows where it was, but it is still there
                if window.ask?.goal == .hidden, window.home == nil, !(window.seen.map(isHidden) ?? false) {
                    window.isFromHome = false
                    window.home = window.seen.flatMap { home($0, window.display) }
                }
                // A repeat was no try, so there is nothing to take back. Else an app that refuses each of them is asked for ever
                if window.ask?.hasRepeated != true { window.tries = max(0, window.tries - 1) }
                window.ask = nil
                window.refusals = min(window.refusals + 1, answer == .silent ? Limit.silences : .max)
                window.retryAt = now + Limit.refused << (window.refusals - 1)
                return state.windows[id] = window
        }
        // The place alone is no end: the size may still be refused
        if answer != .moved { (state.windows[id]!.refusals, state.windows[id]!.retryAt) = (0, nil) }
        if state.isBlind { state.windows[id]!.seen = nil } // It was seen before that
    }

    /// Everything is unknown, and macOS may have moved it: every window goes back to its place. The last wish was made for
    /// another Mac, so nothing happens before the next one. Paused, only windows that aren't out yet go anywhere: the others
    /// are the user's, who may have moved them.
    private mutating func startOver() {
        for id in state.windows.keys {
            var window = state.windows[id]!
            let isOut = state.isPaused && window.ask == nil && !window.isFromHome
            if !state.isPaused || isOut { window.wanted = .nothing }
            window.isFromHome = window.isFromHome || window.home != nil && !isOut
            window.ask = window.ask.map { Owner.Ask(number: $0.number, goal: nil, isOnItsWay: true) }
            (window.seen, window.reachedAt, window.isOffScreen) = (nil, nil, false)
            // It may make something else of its goals now. But if it is still there, that is not its own place
            window.rested?.isSure = false
            window.restedAway = nil
            window.forgetTries()
            window.isAdrift = false
            state.windows[id] = window
        }
        restartLimits()
        state.focus?.since = now
        // Whoever came to the front meanwhile did so by itself
        if let focus = state.focus, let front = state.front, focus.target != .window(front) { state.focus = Owner.OwedFocus(target: focus.target, since: now) }
        state.hasLooked = false
        state.noCoverUntil = max(state.noCoverUntil, now + Limit.calm)
        needsLook = true
        needsRefresh = true
    }

    private mutating func restartLimits() {
        for index in state.stages.indices { (state.stages[index].since, state.stages[index].isFresh) = (now, false) }
    }

    /// Pause and quit: every window to its own place, also one that was minimised in the corner.
    private mutating func bringOut() {
        cancelCovers()
        dropFocus()
        for id in state.windows.keys where state.windows[id]!.wanted != .nothing || state.windows[id]!.isFromHome {
            state.windows[id]!.wanted = .shown(.ownPlace)
            state.windows[id]!.isAdrift = false
            state.windows[id]!.forgetTries()
        }
    }

    // MARK: Focus

    private mutating func owe(_ target: Owner.Focus) {
        let isInFront = state.front.map { target == .window($0) } ?? false
        state.chosenUntil = nil
        if let focus = state.focus, focus.target == target, !focus.isSent, !focus.isConfirmed, !isInFront { return }
        dropFocus() // The new one may have to wait, and an app that wakes up must not take the old one meanwhile
        state.focus = Owner.OwedFocus(target: target, since: now, isConfirmed: isInFront)
    }

    private mutating func dropFocus() {
        if state.isFocusOpen { actions.append(.dropFocus) }
        state.isFocusOpen = false
        state.focus = nil
    }

    private mutating func follow(_ window: Owner.WindowId) {
        guard !state.isPaused, !state.isLocked else { return }
        let isNew = state.focus?.target != .window(window)
        owe(.window(window))
        if isNew { needsRefresh = true; follow = window }
    }

    private mutating func front(_ window: Owner.WindowId?) {
        guard window != state.front else { return }
        state.front = window
        guard !state.isPaused else { return }
        let app = window.flatMap { state.windows[$0]?.app }
        if window != nil, app == nil { return }
        let echo = app.map { Owner.Echo.From.app($0) } ?? .desktop
        state.echoes.removeAll { now > $0.until }
        let wasChosen = state.chosenUntil.map { now <= $0 } ?? false

        if let focus = state.focus, focus.target == window.map({ .window($0) }) ?? .desktop {
            state.focus!.isConfirmed = true
            if focus.isSent { state.isFocusOpen = false }
            state.chosenUntil = nil
            // If the user was faster, ours is still to come
            if !wasChosen, let index = state.echoes.firstIndex(where: { $0.from == echo }) { state.echoes.remove(at: index) }
        } else if !wasChosen, isLate(window) || state.echoes.contains(where: { $0.from == echo || $0.from == .anyApp && window != nil }) {
            // If it can be either, the other one may still come
            let isEither = state.echoes.contains { $0.from == echo } && state.echoes.contains { $0.from == .anyApp }
            if !isEither, !isLate(window), let index = state.echoes.firstIndex(where: { $0.from == echo || $0.from == .anyApp }) { state.echoes.remove(at: index) }
            if let focus = state.focus { state.focus = Owner.OwedFocus(target: focus.target, since: focus.since) }
        } else if let window {
            release(nil)
            follow(window)
        }
    }

    /// A link, a script or a slow app right after a command: without a click or key it doesn't show another workspace.
    private func isLate(_ window: Owner.WindowId?) -> Bool {
        guard let window, state.windows[window]?.wanted == .hidden, let focus = state.focus else { return false }
        return now <= focus.since + Limit.echo
    }

    /// macOS now brings something else to the front. That is nobody's wish.
    private mutating func left(_ window: Owner.WindowId) {
        if state.front == window {
            state.front = nil
            state.echoes.append(Owner.Echo(from: .anyApp, until: now + Limit.echo))
        }
        if state.focus?.target == .window(window) { dropFocus() }
        needsRefresh = true
    }

    // MARK: Cover

    private func stage(_ display: Owner.DisplayId) -> Int? { state.stages.firstIndex { $0.display.id == display } }

    private mutating func askCover(_ stage: inout Owner.Stage, _ phase: Owner.Cover.Phase, isScroll: Bool) {
        state.lastNumber += 1
        stage.cover = Owner.Cover(phase: phase, number: state.lastNumber, askedAt: now, version: stage.version, isScroll: isScroll, isAnywhere: stage.phase == .held || stage.cover?.isAnywhere ?? false)
        actions.append(.cover(stage.display.id, number: state.lastNumber))
    }

    private mutating func cover(_ display: Owner.DisplayId, _ number: Int, _ isUp: Bool) {
        guard let index = stage(display), let cover = state.stages[index].cover else {
            if isUp { actions.append(.cancelCover(display)) } // Nobody waits for it any more
            return
        }
        guard cover.number == number else { return }
        state.stages[index].cover!.isAnywhere = false
        if cover.phase == .holding {
            state.stages[index].cover = isUp ? cover : nil
            state.stages[index].cover?.phase = .held
        } else if !isUp {
            state.stages[index].cover = nil
        } else if cover.version < state.stages[index].version {
            var stage = state.stages[index]
            askCover(&stage, .changing, isScroll: cover.isScroll)
            state.stages[index] = stage
        } else {
            state.stages[index].cover!.phase = .up
        }
    }

    /// Not over a change that is still on its way to its first picture: that one was asked for by a key.
    private mutating func hold(_ display: Owner.DisplayId, _ isScroll: Bool) {
        guard let index = stage(display), !state.isLocked, !state.isPaused else { return }
        var stage = state.stages[index]
        if stage.isHeld {
            if stage.phase == .held { state.stages[index].cover!.askedAt = now }
            return
        }
        guard stage.phase == nil || stage.phase == .up, stage.scene != nil, !stage.isOutOfSight, now >= state.noCoverUntil else { return }
        state.lastNumber += 1
        stage.cover = Owner.Cover(phase: .holding, number: state.lastNumber, askedAt: now, version: stage.version, isScroll: isScroll)
        state.stages[index] = stage
        actions.append(.hold(display, number: state.lastNumber))
    }

    private mutating func release(_ display: Owner.DisplayId?) {
        for index in state.stages.indices where state.stages[index].isHeld && display.map({ $0 == state.stages[index].display.id }) ?? true {
            var stage = state.stages[index]
            stage.version += 1
            letGo(&stage)
            state.stages[index] = stage
        }
    }

    /// The pictures go to the current scene, also if that is the one they came from: they are anywhere now. The windows have as much
    /// time for their places as after a key.
    private mutating func letGo(_ stage: inout Owner.Stage) {
        (stage.since, stage.isFresh) = (now, false)
        // Not up yet: as soon as they are, they are asked for again
        if stage.phase == .holding { (stage.cover!.phase, stage.cover!.askedAt) = (.asked, now) } else { askCover(&stage, .changing, isScroll: stage.cover!.isScroll) }
    }

    private mutating func cancelCovers(_ which: (Owner.Stage) -> Bool = { _ in true }) {
        for index in state.stages.indices where state.stages[index].cover != nil && which(state.stages[index]) {
            state.stages[index].cover = nil
            actions.append(.cancelCover(state.stages[index].display.id))
        }
    }

    // MARK: - Where windows are

    private func isHidden(_ frame: CGRect) -> Bool {
        state.stages.allSatisfy {
            let visible = $0.display.area.intersection(frame)
            return visible.isNull || visible.width <= 2 || visible.height <= 2
        }
    }

    /// macOS keeps this much of some windows in view. More of it is no way to be hidden, however often it happens.
    private func isSliver(_ frame: CGRect) -> Bool {
        state.stages.allSatisfy {
            let visible = $0.display.area.intersection(frame)
            return visible.isNull || min(visible.width, visible.height) <= Limit.sliver
        }
    }

    private mutating func look(_ frames: [Owner.WindowId: CGRect?]?) {
        state.lastLook = now
        // No picture may hide Mission Control, and without a list nobody knows when the windows beneath are there
        if frames == nil { cancelCovers() }
        state.hasLooked = true
        state.isBlind = frames == nil
        setGoals()
        for index in state.stages.indices { state.stages[index].isFresh = true }
        for id in state.windows.keys {
            var window = state.windows[id]!
            let before = window.seen
            if let frames {
                guard let seen = frames[id] else { continue }
                window.seen = seen
            } else {
                guard let ask = window.ask, let doneAt = ask.doneAt, now >= doneAt + Limit.blind else { continue }
                window.seen = if case .at(let frame) = ask.goal { frame } else { nil }
            }
            let hadAsk = window.ask != nil
            see(&window, before)
            if hadAsk, window.ask == nil { window.isSizeOpen = false }
            if window.seen != nil { window.isOffScreen = false } else if frames != nil, window.ask == nil, window.wanted != .nothing { window.isOffScreen = true }
            state.windows[id] = window
        }
    }

    private mutating func see(_ window: inout Owner.Window, _ before: CGRect?) {
        let inView = window.seen.flatMap { isHidden($0) ? nil : $0 }
        if window.seen != nil { window.isBackUnseen = false }
        if window.seen != nil, inView == nil { (window.isFromHome, window.isAdrift) = (true, false) }
        if window.seen != nil, inView == nil { window.ask?.leaving = nil }
        if !window.isWanted, let inView, let place = home(inView, nil) { window.display = place.display.id } // The one it covers

        if let before, let seen = window.seen, before.isAt(seen, 1, 1) {} else { window.stillSince = now }
        var isRight = false
        if let ask = window.ask, ask.hasMoved, case .at(let frame) = ask.goal {
            // The place it insisted on the last time will do
            let known = window.sizeTaken(for: frame.size).map { CGRect(origin: frame.origin, size: $0) }
            let isThere = inView.map { inView in
                inView.isAt(frame) && (inView.hasSize(of: frame) || known.map(inView.hasSize) ?? false) || window.settled?.goal == ask.goal && inView.isSame(window.settled!.at)
            } ?? false
            let isAsTaken = inView.map { inView in inView.isAt(frame) && ask.took.map { inView.hasSize(of: CGRect(origin: frame.origin, size: $0)) } ?? false } ?? false
            let isWhereItSays = inView.map { inView in
                guard let took = ask.took, let at = ask.tookAt else { return false }
                let named = CGRect(origin: at, size: took)
                return inView.isAt(named) && inView.hasSize(of: named) && !(ask.from?.isAt(named) ?? false)
            } ?? false
            window.ask!.isSeen = !ask.mayStillLeave(now) && (isThere || isAsTaken || isWhereItSays) && now - window.stillSince >= Limit.still
            window.ask!.lacksSize = !isThere && inView?.isAt(frame) ?? false && ask.doneAt.map { hasTakenAnother(window) || now - $0 >= late(window) } ?? false
            isRight = isThere
        }
        if let ask = window.ask, let doneAt = ask.doneAt {
            let isAtRest = now - doneAt >= Limit.rest
            if ask.isSeen && isRight || isAtRest || ask.goal == .hidden && inView == nil {
                window.ask = nil
                if case .at(let frame) = ask.goal, let inView {
                    // A size can get lost, so it is asked for twice
                    window.rests(.at(frame), at: inView, isRight: isRight || inView.isAt(frame) && (inView.hasSize(of: frame) || window.tries > 1))
                    // Its own place stays the one it was asked for, whatever it made of it. Else each visit moves it further
                    if ask.goal == window.goal, window.rested!.isSure {
                        window.isFromHome = false
                        if let home = home(frame, window.display) { window.moveHome(home, now) }
                    }
                } else if ask.goal == .hidden, let inView, isSliver(inView) {
                    window.rests(.hidden, at: inView)
                } else if case .at = ask.goal, window.seen == nil {
                    window.isBackUnseen = true
                }
            }
        }

        if window.ask == nil, let inView {
            if window.goal != nil, window.goal != .hidden, isReached(window) { window.isFromHome = false }
            if !window.isFromHome {
                let hasMoved = before.map { !$0.isSame(inView) } ?? true
                // Nobody asked it to go there, so it is the user's or the app's choice
                if hasMoved, !(window.home?.frame.isSame(inView) ?? false), let home = home(window.asked(for: inView) ?? inView, window.display) { window.moveHome(home, now) }
                window.goal = goal(window)
                if window.goal != nil, window.goal != .hidden, !isReached(window), before != nil, hasMoved {
                    window.isAdrift = true
                    needsRefresh = needsRefresh || !state.isPaused
                }
            }
        }

        if window.ask == nil, isReached(window) {
            window.reachedAt = window.reachedAt ?? now
        } else if let since = window.reachedAt {
            window.reachedAt = nil
            if now - since >= Limit.stable { window.tries = 0 }
        }
    }

    /// A window that hangs over the edge belongs where its middle is, as in the plan, although more of it may show on a taller
    /// display beside it. Without its own display it is about what it covers, and there the largest part counts.
    private func home(_ frame: CGRect, _ own: Owner.DisplayId?) -> Owner.Home? {
        func shared(_ stage: Owner.Stage) -> CGFloat {
            let part = stage.display.area.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        let its = own.flatMap { own in
            state.stages.first { $0.display.area.contains(middle) } ?? state.stages.first { $0.display.id == own && shared($0) > 0 }
        }
        return (its ?? state.stages.max { shared($0) < shared($1) }).map { Owner.Home(frame: frame, display: $0.display) }
    }

    /// At its goal, or at what it made of it.
    fileprivate func isReached(_ window: Owner.Window) -> Bool {
        guard let goal = window.goal else { return true }
        if let settled = window.settled, settled.goal == goal, let seen = window.seen, seen.isSame(settled.at) { return true }
        switch goal {
            case .at(let frame): return window.seen?.isSame(frame) ?? false
            // Not on screen isn't hidden: behind a native fullscreen Space nothing is, and it comes back with the desktop
            case .hidden:
                if let away = window.restedAway, away.isSure, let seen = window.seen, seen.isSame(away.at) { return true }
                return window.seen.map(isHidden) ?? (window.isFromHome && !window.isBackUnseen)
        }
    }

    /// Answered and seen at its place. Only this lets old windows go before their limit.
    private func hasArrived(_ window: Owner.Window) -> Bool {
        guard case .at(let frame) = window.goal, !window.isOffScreen else { return true }
        if window.ask?.mayStillLeave(now) ?? false { return false }
        // It came to rest a little beside its place once. It is asked again, but nobody has to wait for that. On its way elsewhere, it may only
        // be seen there still
        if window.ask.map({ $0.goal == window.goal && $0.hasMoved }) ?? true, let rested = window.rested, rested.goal == window.goal, rested.at.isAt(frame, 50, 50), window.seen?.isSame(rested.at) ?? false { return true }
        guard let ask = window.ask else { return isReached(window) || window.seen?.isAt(frame) ?? false }
        return ask.goal == window.goal && ask.isSeen
    }

    private func goal(_ window: Owner.Window) -> Owner.Goal? {
        switch window.wanted {
            case .nothing: return nil
            case .hidden: return .hidden
            case .shown(.frame(let frame)): return stage(window.display) == nil ? nil : .at(frame) // Its display is gone
            case .shown(.ownPlace), .shown(.stays):
                guard state.hasLooked || state.hasQuit, let display = (state.stages.first { $0.display.id == window.display } ?? state.stages.first)?.display else { return nil }
                guard let home = window.home else {
                    // Asked away before anyone saw it. Its app is about to say where it was
                    if let ask = window.ask, ask.goal == .hidden, ask.doneAt == nil, !state.hasQuit { return nil }
                    // Parked before anyone saw where it was
                    guard window.isFromHome || state.hasQuit else { return nil }
                    let size = window.seen?.size ?? CGSize(width: display.area.width / 2, height: display.area.height / 2)
                    return .at(CGRect(x: display.area.midX - size.width / 2, y: display.area.midY - size.height / 2, width: size.width, height: size.height))
                }
                return .at(home.frame(on: display))
        }
    }

    // MARK: - What to do now

    mutating func act() {
        if needsRefresh, !state.isPaused { state.awaitsWish = true }
        if !state.isLocked || state.hasQuit {
            setGoals()
            endCovers()
            var order = state.windows.keys.sorted()
            if case .window(let id) = state.focus?.target, let index = order.firstIndex(of: id) { order.insert(order.remove(at: index), at: 0) }
            for id in order where state.windows[id]!.goal != .hidden { ask(id) }
            sendFocus()
            // The next wish may want one of them
            if !state.awaitsWish { for id in order where state.windows[id]!.goal == .hidden { ask(id) } }
            land()
        }
        if state.hasQuit {
            if state.timer != nil { actions.append(.wake(at: nil)); state.timer = nil }
            return
        }
        let nextLook = nextLook
        if needsLook || nextLook.map({ $0 <= now }) ?? false, !state.isLocked {
            actions.append(.look)
            state.lastLook = now
        }
        if needsRefresh, !state.isPaused { actions.append(.refresh(follow: follow)) }
        let next = state.isLocked ? nil : nextTime
        if next != state.timer {
            actions.append(.wake(at: next))
            state.timer = next
        }
    }

    private mutating func setGoals() {
        for id in state.windows.keys {
            let window = state.windows[id]!, goal = goal(window)
            guard goal != window.goal else { continue }
            (state.windows[id]!.goal, state.windows[id]!.reachedAt) = (goal, nil)
            state.windows[id]!.forgetTries()
            // Also if it is hidden again before it gets there
            if case .at(let frame) = goal, window.home == nil || window.wanted == .shown(.frame(frame)), let index = stage(window.display) {
                state.windows[id]!.home = Owner.Home(frame: frame, display: state.stages[index].display)
            }
        }
    }

    private mutating func endCovers() {
        for index in state.stages.indices {
            guard let cover = state.stages[index].cover else { continue }
            let limit: Owner.Time? = switch cover.phase {
                case .asked, .changing: Limit.coverAnswer
                case .holding: Limit.holdAnswer
                case .held: Limit.hold
                case .up, .landing: nil
            }
            guard let limit, now >= cover.askedAt + limit else { continue }
            if cover.phase == .held { release(state.stages[index].display.id); continue } // Lost, and it goes home
            if cover.phase == .asked || cover.phase == .changing { state.noCoverUntil = now + Limit.pauseAfterHungCover }
            // The windows get to their places beneath it, and then it goes
            if cover.isAnywhere { state.stages[index].cover!.phase = .up; continue }
            state.stages[index].cover = nil
            actions.append(.cancelCover(state.stages[index].display.id))
        }
    }

    private func needsAsk(_ window: Owner.Window) -> Bool {
        guard let goal = window.goal else { return false }
        if let ask = window.ask { return ask.goal != goal || ask.lacksSize && mayRepeat(window) }
        return mayAskAgain(window) && window.retryAt.map { now >= $0 } ?? true
    }

    private func mayAskAgain(_ window: Owner.Window) -> Bool {
        window.goal != nil && window.ask == nil && !isReached(window) && !window.isAdrift && window.tries < (window.isOffScreen ? 1 : Limit.tries) && window.refusals < Limit.refusals
    }

    /// Only the first time a window is asked for this goal. After that it is the app's choice.
    private func mayRepeat(_ window: Owner.Window) -> Bool { window.ask?.hasRepeated == false && window.tries <= 1 }

    private func mayGo(_ window: Owner.Window) -> Bool {
        guard let index = stage(window.display) else { return true }
        let stage = state.stages[index]
        if stage.isOutOfSight { return true }
        if stage.phase == .asked || stage.isHeld { return false }
        if window.goal != .hidden { return true }
        if isOpening(window) { return false }
        if stage.isPanned { return true } // The others move on, and it would lie over them
        // Asked for, but not in view yet: away before anyone sees it
        if let ask = window.ask, !ask.hasMoved, window.seen.map(isHidden) ?? !state.isBlind { return true }
        if now >= stage.since + Limit.hide { return true }
        return stage.isFresh && (stage.phase != nil || state.windows.values.allSatisfy { $0.display != window.display || hasArrived($0) })
    }

    private func isOpening(_ window: Owner.Window) -> Bool { window.wanted == .hidden && window.opensUntil.map { now < $0 } ?? false }

    private mutating func ask(_ id: Owner.WindowId) {
        var window = state.windows[id]!
        guard let goal = window.goal, needsAsk(window), mayGo(window) || state.hasQuit else { return }
        state.lastNumber += 1
        if case .at(let frame) = goal, window.ask?.goal == goal {
            (window.isSizeOpen, window.heard) = (true, nil)
            (window.ask!.number, window.ask!.hasRepeated) = (state.lastNumber, true)
            actions.append(.ask(id, frame, sizing: true, number: state.lastNumber))
            return state.windows[id] = window
        }
        var isOnItsWay = false
        switch goal {
            case .at(let frame):
                let sizes = [frame.size] + (window.sizeTaken(for: frame.size).map { [$0] } ?? [])
                let hasSize = window.seen.map { seen in sizes.contains { abs(seen.width - $0.width) <= 1 && abs(seen.height - $0.height) <= 1 } } ?? false
                window.isSizeOpen = window.isSizeOpen || !hasSize
                if window.ask == nil { window.heard = nil }
                let isKnown = window.ask != nil && window.hasHeard(frame.size)
                if window.isSizeOpen, !isKnown { window.sizes(frame.size, state.lastNumber) }
                actions.append(.ask(id, frame, sizing: window.isSizeOpen && !isKnown, number: state.lastNumber))
            case .hidden:
                // Also if it was given a place and hasn't been asked to go there yet
                let isHome = window.home.flatMap { home in window.seen.map { $0.isAt(home.frame) && $0.hasSize(of: home.frame) } } ?? true
                isOnItsWay = window.isFromHome || window.ask != nil || !isHome
                (window.isFromHome, window.isBackUnseen, window.heard) = (true, false, nil)
                if window.home == nil { window.firstPark = state.lastNumber }
                actions.append(.park(id, on: window.display, number: state.lastNumber))
        }
        var leaving: Owner.Leaving?
        if goal != .hidden, let old = window.ask, !(window.seen.map(isHidden) ?? true) {
            leaving = old.goal == .hidden ? Owner.Leaving(number: old.number, until: old.hasMoved ? (old.doneAt ?? now) + Limit.rest : nil) : old.leaving
        }
        window.ask = Owner.Ask(number: state.lastNumber, goal: goal, isOnItsWay: isOnItsWay, from: window.seen, leaving: leaving)
        window.tries += 1
        state.windows[id] = window
    }

    private mutating func sendFocus() {
        guard let focus = state.focus, let at = dueTime(focus), canSend(focus), !focus.isSent || now >= at else { return }
        state.focus!.sentAt = now
        state.focus!.tries += 1
        state.isFocusOpen = true
        state.lastNumber += 1
        let from: Owner.Echo.From = if case .window(let id) = focus.target, let app = state.windows[id]?.app { .app(app) } else { .desktop }
        state.echoes.removeAll { now > $0.until }
        state.echoes.append(Owner.Echo(from: from, until: now + Limit.echo))
        actions.append(.focus(focus.target, number: state.lastNumber))
    }

    private func canSend(_ focus: Owner.OwedFocus) -> Bool {
        guard case .window(let id) = focus.target, let window = state.windows[id] else { return true }
        let stage = stage(window.display).map { state.stages[$0] }
        if stage?.phase == .asked || stage?.isHeld ?? false { return false }
        return stage?.phase != nil || stage?.isOutOfSight ?? false || window.ask?.hasMoved ?? (window.goal != nil && hasArrived(window)) || now >= focus.since + Limit.focus
    }

    /// When it goes out at the latest. Nil if there is nothing more to do for it.
    private func dueTime(_ focus: Owner.OwedFocus) -> Owner.Time? {
        if focus.isConfirmed { return nil }
        guard let sentAt = focus.sentAt else { return focus.since + Limit.focus }
        // Nobody but a window that was opened there can want the keys of the empty desktop
        if focus.target == .desktop { return nil }
        // A dialog or another window that isn't managed may have the keys on purpose
        guard focus.tries < 2, let front = state.front, state.windows[front] != nil else { return nil }
        return sentAt + Limit.focusAgain
    }

    /// Windows a cover or the old windows wait for.
    private func isAwaited(_ window: Owner.Window) -> Bool {
        guard let index = stage(window.display), !state.stages[index].isOutOfSight else { return false }
        switch state.stages[index].phase {
            case .up, .changing: return !(window.goal == .hidden ? isReached(window) || isOpening(window) : hasArrived(window)) // As `land`
            case .asked, .holding, .held: return false
            case nil, .landing: return !hasArrived(window) && hasOldWindows(window.display) && now < state.stages[index].since + Limit.hide
        }
    }

    private func hasOldWindows(_ display: Owner.DisplayId) -> Bool {
        state.windows.values.contains { $0.display == display && $0.goal == .hidden && needsAsk($0) && !isOpening($0) }
    }

    private mutating func land() {
        for index in state.stages.indices {
            let stage = state.stages[index]
            guard stage.cover?.phase == .up else { continue }
            let isDone = stage.isFresh && state.windows.values.allSatisfy { $0.display != stage.display.id || ($0.goal == .hidden ? isReached($0) || isOpening($0) : hasArrived($0)) }
            // Still pictures while the user types are worse than an old window
            guard isDone || now >= stage.since + Limit.hide else { continue }
            state.stages[index].cover!.phase = .landing
            actions.append(.land(stage.display.id))
        }
    }

    // MARK: Time

    /// Often while something waits to see a window, else once when it must be at rest.
    private var nextLook: Owner.Time? {
        let held = state.stages.contains { $0.phase == .held } ? state.lastLook + Limit.holdLook : nil
        return ([held] + state.windows.values.map { window in
            guard let doneAt = window.ask?.doneAt else { return nil }
            guard isAwaited(window) else {
                // Its size seems wrong. If it was only late, this look takes the place of the one at rest
                if mayRepeat(window) {
                    // The app says so. It was too early if the size was cut, and that is over when the list has the window at
                    // its new place, up to 80 ms after the position. So at 10, 20, 40, 80 and 160 ms, at most
                    let since = max(0, state.lastLook - doneAt)
                    if hasTakenAnother(window) { if since < Limit.rest / 2 { return doneAt + max(Limit.look, since * 2) } }
                    else if state.lastLook < doneAt + late(window), case .at(let frame) = window.ask!.goal, let seen = window.seen, state.lastLook < doneAt || !seen.isAt(frame) || !seen.hasSize(of: frame) { return doneAt + late(window) }
                }
                // If the next wish wants it back, only having seen it away tells that it has gone. So at 20, 40, 80 and 160 ms, at most
                if window.goal == .hidden, window.ask!.goal == .hidden, window.seen.map({ !isHidden($0) }) ?? false {
                    let since = max(0, state.lastLook - doneAt)
                    if since < Limit.rest / 2 { return doneAt + max(2 * Limit.look, since * 2) }
                }
                return max(doneAt, state.lastLook) + Limit.rest
            }
            if window.ask!.mayStillLeave(now) { return state.lastLook + Limit.look }
            // It is there, and only has to stay
            if case .at(let frame) = window.goal, let seen = window.seen, seen.isAt(frame), now < window.stillSince + Limit.still { return window.stillSince + Limit.still }
            return state.lastLook + Limit.look
        }).compactMap { $0 }.min()
    }

    /// How long the list may show another size than the app says it has. macOS cuts one only at the edge of a display that the window
    /// has just left. Everywhere else the app is only slow to draw, also when it comes out of the corner of its own display.
    private func late(_ window: Owner.Window) -> Owner.Time {
        guard let from = window.ask?.from, case .at(let frame) = window.ask?.goal, let new = home(frame, nil)?.display,
              state.stages.allSatisfy({ $0.display.id == new.id || !$0.display.area.intersects(from) }), new.area.intersects(from) else { return Limit.late }
        return Limit.rest
    }

    private func hasTakenAnother(_ window: Owner.Window) -> Bool {
        guard let ask = window.ask, let took = ask.took, case .at(let frame) = ask.goal, window.settled?.goal != ask.goal else { return false }
        return !CGRect(origin: frame.origin, size: took).hasSize(of: frame)
    }

    private var nextTime: Owner.Time? {
        var times = [nextLook].compactMap { $0 }
        times += state.windows.values.compactMap { $0.wanted == .hidden ? $0.opensUntil : nil }
        times += state.windows.values.compactMap { mayAskAgain($0) ? $0.retryAt : nil }
        if let focus = state.focus, let at = dueTime(focus) { times.append(at) }
        for stage in state.stages {
            switch stage.phase {
                case .asked, .changing: times.append(stage.cover!.askedAt + Limit.coverAnswer)
                case .holding: times.append(stage.cover!.askedAt + Limit.holdAnswer)
                case .held: times.append(stage.cover!.askedAt + Limit.hold)
                case .up: times.append(stage.since + Limit.hide)
                case nil, .landing: if hasOldWindows(stage.display.id) { times.append(stage.since + Limit.hide) }
            }
        }
        return times.filter { $0 > now }.min()
    }
}

extension SwitchOwner.Scene {
    /// Where a window stays is no news: it is there.
    fileprivate func isOther(than old: SwitchOwner.Scene?) -> Bool {
        guard let old, old.workspace == workspace, old.isOutOfSight == isOutOfSight, old.windows.count == windows.count else { return true }
        return zip(windows, old.windows).contains { new, old in
            if case .stays = new.place, case .stays = old.place { return new.window != old.window || new.app != old.app }
            return new != old
        }
    }
}

extension SwitchOwner.Home {
    /// The same place on another display, or on this one after it changed.
    func frame(on other: SwitchOwner.Display) -> CGRect {
        let old = display.area, new = other.area
        if display.id == other.id, old == new || new.contains(frame) { return frame }
        func moved(_ start: CGFloat, _ length: CGFloat, _ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat)) -> CGFloat {
            let wanted = to.0 + (start - from.0) / from.1 * to.1
            return max(to.0, min(wanted, to.0 + to.1 - length))
        }
        return CGRect(x: moved(frame.minX, frame.width, (old.minX, old.width), (new.minX, new.width)),
                      y: moved(frame.minY, frame.height, (old.minY, old.height), (new.minY, new.height)),
                      width: frame.width, height: frame.height)
    }
}

extension CGRect {
    // Apps round, and some keep a distance from the menu bar
    fileprivate func isAt(_ other: CGRect, _ x: CGFloat = 3, _ y: CGFloat = 12) -> Bool { abs(minX - other.minX) <= x && abs(minY - other.minY) <= y }
    fileprivate func hasSize(of other: CGRect) -> Bool { abs(width - other.width) <= 3 && abs(height - other.height) <= 12 }
    fileprivate func isSame(_ other: CGRect) -> Bool {
        abs(minX - other.minX) <= 1 && abs(minY - other.minY) <= 1 && abs(width - other.width) <= 1 && abs(height - other.height) <= 1
    }
}
