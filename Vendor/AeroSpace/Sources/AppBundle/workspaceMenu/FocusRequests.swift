import Common
import Foundation

/// WorkspaceMenu: decides who gets the focus. There is one request for the whole app: the newest. What macOS reports is
/// held against it, because an app can come to the front long after it was asked, when the user has already gone on.
///
/// This only decides. Everything that has to be done comes back as actions, which `FocusOwner` carries out, and the time
/// comes in. It knows nothing about the tree.
///
/// Commands and focus reads get their number when they start, and decisions when they are made, all from one count. So:
/// - A command that started before the one that made the last decision no longer decides (`isOverruled`).
/// - A read that was asked for before the last decision can't change it (`reported`).
///
/// The one rule for a window that comes to the front: what the user can have done is followed, and the rest is undone. Then
/// the model stays, and the newest window is sent for once more. In order:
/// 1. The user has chosen it since the last command: a click, the Dock, Cmd-Tab. It is followed at once.
/// 2. Its app was asked for earlier and hadn't come yet. It is late.
/// 3. The newest request is still on its way, and nobody has asked for this window. It is taken for late too.
/// 4. Within a second of the last command nobody has pressed a key or clicked, and it would change the workspace. The app came
///    by itself. Not if the window has just opened or has a Space of its own: a swipe says nothing.
/// 5. Anything else is followed.
///
/// Before all that comes what macOS picks by itself, because the window with the keyboard has just ended (`End`). That
/// isn't followed to another workspace.
struct FocusRequests {
    struct Target: Hashable, Sendable {
        let window: OpaqueWindowId
        let pid: Int32
        /// An empty workspace. Our invisible window has the keyboard there, so that no key reaches a hidden window.
        static let desktop = Target(window: OpaqueWindowId(.max), pid: myPid)
        static func anyWindow(ofApp pid: Int32) -> Target { Target(window: OpaqueWindowId(0), pid: pid) }
    }

    enum State {
        case waiting, sent, confirmed
        /// Asked for twice, and it hasn't come. The model stays with it, and it can still come.
        case missed
    }

    struct Request {
        /// Nil while only the app is known, or if macOS picks the window (`app`, `isLeft`).
        let target: Target?
        fileprivate(set) var number: Int
        fileprivate(set) var state: State
        /// macOS wouldn't show a window in a native fullscreen Space, or leave one, without raising the window.
        var raises = false
        /// The app comes to the front only after its window has moved.
        var waitsForFrame = false
        /// The user clicked the window. The app isn't asked for anything, and the model follows once macOS confirms it.
        fileprivate(set) var isClick = false
        /// The user brought this app to the front, with Cmd-Tab for example. The model follows once the app has said
        /// which window it has. There is no target until then.
        fileprivate(set) var app: Int32?
        /// The model has gone where macOS was already.
        fileprivate(set) var isFollowed = false
        /// It was sent once more because it hadn't come.
        fileprivate(set) var isRepeated = false
        /// How often the empty desktop was sent for once more because it hadn't come.
        fileprivate(set) var desktopTries = 0
        /// How often it was sent again because an app that nobody had asked for came on top.
        fileprivate(set) var echoes = 0
        /// macOS picks the window. See `leaveToMacOS`.
        fileprivate(set) var isLeft = false
        /// It keeps the keys because no window is left here. Any that comes has to be asked for.
        fileprivate(set) var isOnEmptyWorkspace = false
        /// A command has closed the window with the keyboard, and it is still on the screen.
        fileprivate(set) var isClosing = false
        /// Its time is up. The next report settles it.
        fileprivate(set) var isDue = false
    }

    /// What has the keyboard, as the focused window of the app in front.
    enum Report: Equatable {
        /// `isElsewhere`: it is on another workspace than the focus. `isNew`: it wasn't there yet at the newest request.
        /// `hasSpace`: it is in native fullscreen.
        case window(Target, isElsewhere: Bool, isNew: Bool = false, hasSpace: Bool = false)
        /// A popup, a sheet or the like. It says that its app is in front, and nothing else.
        case popup(pid: Int32)
        case nothing

        var window: Target? { if case .window(let window, _, _, _) = self { window } else { nil } }
    }

    enum Action: Equatable {
        /// Take back what was sent to an app that hasn't got to it yet.
        case withdraw
        case send(OpaqueWindowId, raise: Bool)
        /// Bring the app to the front with the window it has.
        case activate(pid: Int32)
        /// Call `due` with this number at this time.
        case check(Int, at: ContinuousClock.Instant)
        /// This is the focus now.
        case follow(OpaqueWindowId)
    }

    /// How long an app that was asked for earlier can still come to the front by itself.
    static let lateness: Duration = .milliseconds(1000)
    static let patience: Duration = .milliseconds(500)
    /// The same for the empty desktop, for each time that it is asked for. Until our own app is in front, the keys go to a window
    /// that is hidden, and nothing is raised by asking again.
    static let desktopPatience: [Duration] = [.milliseconds(100), .milliseconds(150), .milliseconds(250), .milliseconds(250)]
    /// Two apps that both want to be in front must not be asked for ever.
    private static let mostEchoes = 3

    /// The app in front and its window, as macOS said last. The window is nil until a read after the app came.
    private struct Front {
        var pid: Int32
        var window: OpaqueWindowId?
        /// The window that was in front before the app came.
        var before: Target?
        /// The number and time of the report.
        var number: Int
        var time: ContinuousClock.Instant
        /// It was an echo. The window that a read then finds is no news.
        var isEcho = false
        /// A popup of it has the keyboard. When that closes, its app goes on with another window by itself.
        var hasPopup = false
        /// A click brought it. An earlier request for it can still come.
        var isClicked = false
        /// Control or Option went down before it came, as for a launcher. That chooses no window.
        var isByLauncherKey = false
        /// Command was held, and a key had gone down with it: ⌘W, for example, and no ⌘Tab. Or it was the same from a menu.
        var isByShortcut = false
        /// ⌘H can have brought it: see `leftOnScreen`. A quick ⌘H looks like ⌘Tab, so Command says nothing about that.
        var isByItself = false
        /// No key has gone down since the window with the keyboard ended.
        var isWithoutKey = false
        /// The app that was in front until then.
        var from: Int32?
        /// `from` is hidden, so this one is the pick of macOS, however late it says which window it has.
        var isPicked = false
        /// The app that was in front, if its window had left the screen already when this one came. See `leftIsHidden`.
        var left: Int32?
        /// It was asked for earlier, and either it comes only now or ⌘H is hiding what was in front. See `leftStays`.
        var isUndecided = false

        var target: Target? { window.map { Target(window: $0, pid: pid) } }
    }

    /// The window with the keyboard ended, and nobody has chosen anything since. macOS goes on by itself: with another
    /// window of the same app, or with another app if this one has quit or was hidden. As long as the app is there, only
    /// the user can have brought another one to the front.
    private struct End {
        let pid: Int32
        /// Nil if its app was hidden.
        var window: OpaqueWindowId?
        let time: ContinuousClock.Instant
        var isAppGone: Bool
    }

    private enum Choice {
        case app(Int32)
        /// A click on the Dock, the menu bar, a notification: whatever comes next. `isMenu`: in a menu, and that can be "Hide".
        case any(isMenu: Bool)
        /// Command brings any app, with Tab for example. Control and Option belong to launchers but also to quick
        /// shortcuts of ours, so they don't explain an app that was asked for earlier.
        case key(isCommand: Bool)
    }

    private(set) var newest: Request?
    /// The last window that was followed came to the front because the user did something, as far as anybody can tell.
    private(set) var isUsersChoice = false
    /// The user has done something since the window with the keyboard went, or has chosen an app that hasn't said its window yet.
    var isGoingOn: Bool {
        hasActedSinceEnd || hasNewChoice && choice != nil || newest?.app != nil && newest?.state == .sent
    }
    /// The focus is on a window that nobody has chosen, and the user has done nothing since.
    var isPickedForUser: Bool { !isUsersChoice && !isUnasked && choice == nil && newest?.isFollowed == true }
    /// When a command last asked for the focus. Nil once macOS or the user has chosen and nothing is on its way any more.
    private(set) var askedAt: ContinuousClock.Instant?
    private var front: Front?
    /// Since when nothing of ours has the keyboard, for example because a panel has it. `front` is what had it before.
    private var blankSince: ContinuousClock.Instant?
    private var isBlank: Bool { blankSince != nil }
    private var choice: Choice?
    /// The number of the key or click of `choice`. A command that began before it takes nothing from it, however late it decides.
    private var chosenAt = 0
    /// The user has clicked since the last command, also in the window that has the focus: on a link, for example.
    private var hasClicked = false
    /// When Command last went down or up. ⌘` picks another window of the app in front.
    private var commandAt: ContinuousClock.Instant?
    /// Since when an app may still be the one chosen with Command: the app that came first was also on its way by itself.
    private var commandSince: ContinuousClock.Instant?
    private var end: End? { didSet { if let end { lastEndAt = end.time } } }
    /// The window that had the keyboard last has ended, and that is known.
    var isEndHeard: Bool { heardEnd.map { $0 == lastKeyboard } ?? false }
    /// Also once `end` has been answered.
    private(set) var lastEndAt: ContinuousClock.Instant?
    /// This window had the keyboard, and the engine has heard that it ended. What the user does after that is a new choice.
    private var heardEnd: Target?
    /// The user has pressed Command or clicked after that window had gone. That isn't the Command of ⌘W, but may be the one of ⌘Tab.
    private var hasActedSinceEnd = false
    /// The window of `left` had gone when `instead` came, and Command was heard before that. It counts as ⌘Tab until macOS says that `left` was
    /// hidden: then it was ⌘H. Other apps can have come by then.
    private var doubt: (left: Int32, instead: Int32, at: ContinuousClock.Instant)?
    /// `choice` is from then, and what macOS picked meanwhile has come.
    private var hasNewChoice = false
    private var count = 0
    /// The command or read that made the last decision, and when it did.
    private var decidedBy = 0
    private var decidedAt = 0
    private var lastRead = 0
    private var lastCheck = 0
    /// A window that was followed although nobody has chosen it, and what was asked for until then. It may turn out to be
    /// another tab of a window that would not have been followed. See `replaced`.
    private var unexplained: (window: OpaqueWindowId, instead: Request)?
    /// Sent, and the app hasn't come to the front since, as far as anybody can tell. Oldest first.
    var onTheWay: [Target] { sent.map(\.target) }
    private var sent: [Sent] = []

    private struct Sent {
        var target: Target
        let at: ContinuousClock.Instant
        /// It was asked for by another way as well (`insisted`). If the first way was enough, macOS says nothing about this one.
        var isSecond = false
        /// After that it doesn't come any more. Nil: a second after the last command, see `isRecent`.
        var until: ContinuousClock.Instant?
        init(_ target: Target, at: ContinuousClock.Instant, isSecond: Bool = false) {
            (self.target, self.at, self.isSecond) = (target, at, isSecond)
        }
    }

    private mutating func forgetLate(_ now: ContinuousClock.Instant) { sent.removeAll { $0.until.map { $0 < now } ?? false } }

    mutating func nextNumber() -> Int {
        count += 1
        return count
    }

    // MARK: Commands

    /// A newer command, click or report has decided since this command started.
    func isOverruled(_ command: Int) -> Bool { command < decidedBy }

    /// The command changes the focus in the model. What it asks macOS for follows with `asked`.
    mutating func decided(by command: Int) {
        guard !isOverruled(command) else { return }
        decidedBy = command
        decidedAt = nextNumber()
        if chosenAt < command { (choice, hasClicked, commandSince) = (nil, false, nil) }
        end = nil
        if front?.window == nil { front?.isEcho = true } // It was there before
    }

    /// The model has a new focus, and macOS wasn't asked for it yet.
    var isUnasked: Bool { decidedAt > newest?.number ?? 0 }

    /// The model has its focus here now. Replaces the request before it.
    mutating func asked(_ target: Target, raises: Bool = false, waitsForFrame: Bool = false, now: ContinuousClock.Instant) -> [Action] {
        let number = nextNumber()
        if unexplained?.window != target.window { unexplained = nil } // Otherwise a command has found it here and has left it there
        forgetLate(now)
        if !isRecent(now) { sent = [] } // They don't come any more
        if let newest, newest.target == target, !raises, newest.state == .waiting || newest.state == .sent && !newest.isClick {
            self.newest?.number = number
            askedAt = now
            return []
        }
        // An app that still has another window to raise doesn't say when it does
        let isThere = !raises && isInFront(target.window) && !onTheWay.contains { $0 != target && $0.pid == target.pid }
        newest = Request(target: target, number: number, state: isThere ? .confirmed : .waiting, raises: raises, waitsForFrame: waitsForFrame)
        askedAt = now
        return [.withdraw]
    }

    /// The window can have the focus now. Does nothing if the request is no longer the newest, or was sent.
    mutating func send(_ number: Int, now: ContinuousClock.Instant) -> [Action] {
        guard let newest, newest.number == number, newest.state == .waiting else { return [] }
        askedAt = now
        return sendNewest(now)
    }

    private mutating func sendNewest(_ now: ContinuousClock.Instant) -> [Action] {
        guard let request = newest, let target = request.target else { return [] }
        newest?.state = .sent
        sent.append(Sent(target, at: now))
        return [.send(target.window, raise: request.raises || request.isRepeated), check(at: now + (target == .desktop ? Self.desktopPatience[request.desktopTries] : Self.patience))]
    }

    private mutating func check(at time: ContinuousClock.Instant) -> Action {
        newest?.isDue = false
        lastCheck = nextNumber()
        return .check(lastCheck, at: time)
    }

    // MARK: macOS

    var appInFront: Int32? { front?.pid }

    /// The window was asked for, and its app hasn't come since.
    func isComing(_ window: Target) -> Bool {
        guard let newest, newest.target == window, newest.state == .waiting || newest.state == .sent else { return false }
        return front.map { $0.pid != window.pid || $0.number < newest.number } ?? true
    }

    /// The window has the keyboard, as far as macOS has said.
    func isInFront(_ window: OpaqueWindowId) -> Bool { window == front?.window && !isBlank }

    /// It has been asked for or will be, and that brings it on top of the others. False once it is there, or if macOS refuses.
    func isToRaise(_ window: Target) -> Bool {
        if let newest, newest.target == window, !isUnasked { return newest.state == .waiting || newest.state == .sent }
        return !isInFront(window.window)
    }

    /// A read that a command has overtaken names the window that was in front when its key was pressed.
    func isFromBefore(_ window: Target, read: Int) -> Bool { read < decidedAt && !isOnTheWay(window) }

    /// The user pressed a key that has been overruled since, and only now does the app in front say that this is its window.
    /// True if the user was in it, and not where the focus was then (`isElsewhere`: it is on another workspace than that).
    /// `atKey`: the rules when the key was pressed. If they take the answer for an echo, the window was there only because a
    /// request hadn't been carried out yet.
    func wasInFront(_ window: Target, isElsewhere: Bool, read: Int, _ atKey: FocusRequests, at time: ContinuousClock.Instant) -> Bool {
        guard isNews(window) else { return false }
        if let front, front.pid == window.pid, front.window == nil, front.number > read { return false } // It came after the key
        if let newest, newest.number > read, newest.target == window || newest.app == window.pid { return false }
        var rules = atKey
        return rules.reported(.window(window, isElsewhere: isElsewhere), read: rules.nextNumber(), now: time).contains(.follow(window.window))
    }

    /// The window isn't known to be in front yet.
    func isNews(_ window: Target) -> Bool {
        guard let front, front.pid == window.pid else { return true }
        return front.window.map { $0 != window.window } ?? !front.isEcho
    }

    /// `read` is the number from when macOS was asked.
    mutating func reported(_ report: Report, read: Int, now: ContinuousClock.Instant) -> [Action] {
        guard read > lastRead || isAnswer(report, read) else { return [] }
        lastRead = max(lastRead, read)
        switch report {
            // Our window got the keyboard only because another one of ours has closed, our settings for example. The user
            // doesn't see it, so the window of the model has to be asked for, unless it was and hasn't come
            case .window(.desktop, isElsewhere: true, _, _) where newest?.target != .desktop && !onTheWay.contains(.desktop):
                let isNew = read > decidedAt
                let actions = heardNothing(read, now)
                if isNew, newest.map({ $0.state == .confirmed }) ?? true { decidedAt = nextNumber() }
                return actions
            case .window(let window, let isElsewhere, let isNew, let hasSpace):
                if let front, read < front.number, front.pid != window.pid { // Another app has come since
                    guard newest?.app == window.pid, read > decidedAt else { return [] }
                    if recentEnd(now)?.isAppGone == true { // macOS has picked it. What is left on the workspace has to be asked for
                        choice = nil
                        decidedAt = nextNumber()
                        return []
                    }
                    let followed = follow(window, read)
                    newest?.state = .sent // `echo` has asked its app to come back
                    return followed + [check(at: now + Self.patience)]
                }
                if read < decidedAt {
                    // From before the last decision. Unless its app came once more since, it is no news
                    if let front, front.window == nil, !front.isEcho { return [] }
                    put(window, read, now, isEcho: true)
                    return []
                }
                return found(window, isElsewhere, isNew, hasSpace, read, now)
            case .popup(let pid):
                if front?.pid == pid { front?.hasPopup = true }
                guard let newest, newest.state == .sent, !newest.isClick else { return [] }
                if newest.app == pid { // That is what the user has chosen, and no other window of it
                    self.newest?.state = .confirmed
                    if case .app = choice { choice = nil }
                }
                if newest.target?.pid == pid {
                    self.newest?.state = .confirmed
                    sent.removeAll { $0.target.pid == pid }
                } else if newest.isDue {
                    self.newest?.state = .missed // Raising a window now would close it
                }
                return []
            case .nothing:
                return heardNothing(read, now)
        }
    }

    /// A window of the app in front that was above everything has closed, and the app didn't say in time that it had the keyboard.
    /// As after `Report.popup`, macOS picks the next window. Not if the user went to the app itself.
    mutating func overlayClosed(pid: Int32) {
        guard front?.pid == pid else { return }
        front?.hasPopup = true
        if front?.isByLauncherKey == true, case .app(pid) = choice {
            choice = nil
            newest?.state = .confirmed
        }
    }

    /// The app that the user has chosen says which window it has. Another app may have come and gone since, and answered
    /// first.
    private func isAnswer(_ report: Report, _ read: Int) -> Bool {
        if case .window(let window, _, _, _) = report { newest?.app == window.pid && read > decidedAt } else { false }
    }

    private mutating func heardNothing(_ read: Int, _ now: ContinuousClock.Instant) -> [Action] {
        if read > decidedAt {
            blankSince = blankSince ?? now
            if newest?.app != nil { newest?.state = .confirmed } // An app without a window of ours
        }
        return missed(now)
    }

    private mutating func put(_ window: Target, _ read: Int, _ now: ContinuousClock.Instant, isEcho: Bool = false) {
        front = Front(pid: window.pid, window: window.window, number: read, time: now, isEcho: isEcho)
        heardEnd = nil
        hasActedSinceEnd = false
        blankSince = nil
    }

    private mutating func found(_ window: Target, _ isElsewhere: Bool, _ isNew: Bool, _ hasSpace: Bool, _ read: Int, _ now: ContinuousClock.Instant) -> [Action] {
        // When its app came, if that was heard before the read
        let time = front.flatMap { $0.pid == window.pid && $0.window == nil ? $0.time : nil } ?? now
        forgetLate(time)
        let isByLauncherKey = front?.pid == window.pid && front?.isByLauncherKey == true
        let isByShortcut = front?.pid == window.pid && front?.isByShortcut == true
        let isWithoutKey = front?.pid == window.pid && front?.isWithoutKey == true
        let isAfterPopup = front.map { $0.pid == window.pid && $0.hasPopup } ?? false
        let isNews = isNews(window) || isBlank && isChosen(window, isDebt: false)
        if let newest, newest.target == window {
            if isNews, front?.isClicked != true, !isChosen(window, isDebt: true) { hasCome(window, time) } // What was sent for it can still come later
            put(window, read, now)
            self.newest?.state = .confirmed
            return newest.isClick && newest.state != .confirmed ? follow(window, read) : []
        }
        guard isNews else {
            blankSince = nil
            if front?.window == nil { hasCome(window, time) }
            front?.window = window.window
            // It had gone and is back, after a lock for example. macOS was to say what is in front, and that is still this one
            if let newest, newest.isLeft, !newest.isOnEmptyWorkspace, !newest.isClosing, !isElsewhere { return follow(window, read, isChosen: false) }
            // It was taken for granted
            if let newest, newest.target != nil, newest.state == .confirmed { return echo(now) }
            return missed(now)
        }
        let isPicked = front.map { $0.pid == window.pid && $0.isPicked } ?? false
        let newChoice = hasActedSinceEnd || isPicked ? choice : nil
        put(window, read, now)
        if isPicked && !isClickOpen || isPickedByMacOS(window, time, isByLauncherKey, isByShortcut, isWithoutKey) || isAfterPopup && !isChosen(window, isDebt: true) {
            if !isElsewhere {
                // The model has gone on to a window of another app, and that was asked for. What the app of the closed one shows
                // meanwhile is no news. A new window is
                if !isNew, let end, let newest, let target = newest.target, target.pid != end.pid, target.pid != window.pid, newest.state != .missed {
                    return newest.state == .confirmed ? echo(now) : missed(now)
                }
                let actions = follow(window, read, isChosen: false)
                choice = newChoice // The app of it is still to come
                hasNewChoice = newChoice != nil
                return actions
            }
            if end?.pid != window.pid { end = nil } // Otherwise its app can come once more, when the first one is in the Dock for example
            choice = newChoice
            hasNewChoice = newChoice != nil
            decidedAt = nextNumber() // What is left on the workspace has to be asked for
            return []
        }
        if newest?.isClosing == true, !isChosen(window, isDebt: true) { return [] } // The model has gone on, and is asked for when it has closed
        let isDebt = isOnTheWay(window) && isRecent(time)
        if newest?.app == window.pid || isChosen(window, isDebt: isDebt) { return follow(window, read) }
        hasCome(window, time)
        if isDebt, newest != nil { return echo(now, isDebt: true) }
        if isUnasked { return echo(now) }
        guard let newest else { return follow(window, read, isChosen: false) }
        // The app is there, its window isn't yet. One that opened here since is no answer: the user has gone on
        if newest.state != .confirmed, newest.target?.pid == window.pid, !isNew || isElsewhere { return missed(now) }
        if isElsewhere, newest.state == .waiting || newest.state == .sent { return echo(now) }
        if isElsewhere, !isNew, !hasSpace, !hasClicked, newest.state == .confirmed, newest.target != nil, isRecent(time) { return echo(now) }
        let actions = follow(window, read, isChosen: false)
        unexplained = (window.window, newest)
        return actions
    }

    /// Some apps hand over to the next one when their last window has closed, and stay. Nobody presses a key as soon as that.
    private static let handOver: Duration = .milliseconds(100)

    /// `time`: when its app came. `isByLauncherKey`: after a key other than Command. `isWithoutKey`: no key has gone down since the end, so
    /// the person can't have chosen it, however late that is heard.
    private func isPickedByMacOS(_ window: Target, _ time: ContinuousClock.Instant, _ isByLauncherKey: Bool, _ isByShortcut: Bool, _ isWithoutKey: Bool) -> Bool {
        guard let end = recentEnd(time) else { return false }
        if end.isAppGone || end.pid == window.pid { return true }
        if isClickOpen || time > end.time + Self.handOver && !isWithoutKey { return false }
        guard case .app(window.pid) = choice else { return true }
        // Chosen with a click or with Command and Tab
        if !isByLauncherKey { return false }
        // The next app can come before anybody hears that the window has closed. Then the key was ⌘W, and no launcher's
        return time >= end.time || isByShortcut
    }

    private func recentEnd(_ now: ContinuousClock.Instant) -> End? { end.flatMap { now < $0.time + Self.lateness ? $0 : nil } }

    /// Two windows can close within a second, with Command kept down for both. Each of them has an end of its own.
    private func isNextEnd(_ window: Target, _ now: ContinuousClock.Instant) -> Bool {
        recentEnd(now).map { $0.window != nil && $0.window != window.window } ?? true
    }

    /// The app has been asked to come once more, by another way. Both can bring it, and between them the user may go on.
    mutating func insisted(pid: Int32, now: ContinuousClock.Instant) {
        sent.append(Sent(onTheWay.last { $0.pid == pid } ?? .anyWindow(ofApp: pid), at: now, isSecond: true))
    }

    private static let secondWay: Duration = .milliseconds(100)

    /// One that was sent for twice can also come twice. By now it is known how long the app takes, and the second time takes no longer.
    /// `time`: when it came.
    private mutating func hasCome(_ window: Target, _ time: ContinuousClock.Instant) {
        let index = onTheWay.firstIndex(of: window) ?? onTheWay.firstIndex(of: .anyWindow(ofApp: window.pid))
        guard let index else { return }
        let first = sent.remove(at: index)
        for index in sent.indices where sent[index].isSecond && sent[index].target.pid == window.pid {
            sent[index].until = sent[index].at + (time - first.at) + Self.secondWay
        }
    }

    private func isOnTheWay(_ window: Target) -> Bool { onTheWay.contains { $0 == window || $0 == .anyWindow(ofApp: window.pid) } }

    private var isClickOpen: Bool { if case .any = choice { true } else { false } }

    /// The user has done something since that can bring an app to the front.
    var isChoiceOpen: Bool {
        switch choice {
            case .key, .any: true
            case .app, nil: false
        }
    }

    private func isChosen(_ window: Target, isDebt: Bool) -> Bool {
        if isDebt, window.pid == Target.desktop.pid { return false } // Nobody can choose the empty desktop
        return switch choice {
            // A click means one window. Another one of the app that was asked for earlier is still late
            case .app(let pid): pid == window.pid && (!isDebt || newest?.app == pid || newest?.target == window || window == .anyWindow(ofApp: pid))
            case .any: true
            case .key(let isCommand): isCommand || !isDebt
            case nil: false
        }
    }

    /// Within a second of the last command. An app that was asked for before it can still be late.
    func isRecent(_ time: ContinuousClock.Instant) -> Bool { askedAt.map { time <= $0 + Self.lateness } ?? false }

    /// `isChosen`: by the user. A window that came by itself takes nothing from a command whose key was pressed before that and
    /// that still waits: the key is the last thing that the user did.
    private mutating func follow(_ window: Target, _ read: Int, isChosen: Bool = true) -> [Action] {
        // The user chose the app earlier than it said which window it has
        if isChosen, newest?.app != window.pid { decidedBy = max(decidedBy, read) }
        isUsersChoice = isChosen
        decidedAt = nextNumber()
        // A click in the Dock since the one that this answers is newer
        if !(isClickOpen && newest?.isClick == true && newest?.target == window) { choice = nil }
        end = nil
        unexplained = nil
        if onTheWay.isEmpty { askedAt = nil }
        newest = Request(target: window, number: nextNumber(), state: .confirmed, isFollowed: true)
        return [.withdraw, .follow(window.window)]
    }

    /// An earlier request has come to the front only now, on top of the newest one.
    private mutating func echo(_ now: ContinuousClock.Instant, isDebt: Bool = false) -> [Action] {
        front?.isEcho = true
        if let request = newest, let app = request.app {
            if !isDebt {
                if request.echoes == Self.mostEchoes { return [] }
                newest?.echoes += 1
            }
            newest?.state = .sent
            sent.append(Sent(.anyWindow(ofApp: app), at: now))
            return [.activate(pid: app)]
        }
        guard let newest, let target = newest.target, newest.state != .waiting, !isUnasked else { return [] }
        // The late app covers the click
        let followed = newest.isClick && newest.state != .confirmed ? follow(target, decidedBy) : []
        if !isDebt {
            if newest.echoes == Self.mostEchoes { // Once more after a while
                self.newest?.state = .sent
                return [check(at: now + Self.patience)]
            }
            self.newest?.echoes += 1
        }
        return followed + sendNewest(now)
    }

    /// The newest request isn't in front.
    private mutating func missed(_ now: ContinuousClock.Instant) -> [Action] {
        guard let newest, newest.state == .sent, newest.isDue else { return [] }
        if newest.isClick {
            // The app didn't take it, as with Command held. The model never left its window
            self.newest = nil
            decidedAt = nextNumber()
            return []
        }
        if newest.target == .desktop, newest.desktopTries + 1 < Self.desktopPatience.count, !isClickOpen {
            self.newest?.desktopTries += 1
            return sendNewest(now)
        }
        if newest.isRepeated || newest.target == .desktop {
            self.newest?.state = .missed
            return []
        }
        self.newest?.isRepeated = true
        return sendNewest(now)
    }

    /// These apps refused us and answer again, or nil if it may be any. Nobody else would ask for a window that hasn't come, and
    /// another one may have the keyboard meanwhile, out of sight. What was sent lately may have been refused as well.
    ///
    /// Nil if macOS has to be asked first where the focus is, as with `due`.
    mutating func tryAgain(_ apps: Set<Int32>?, now: ContinuousClock.Instant) -> [Action]? {
        // The app in front may only have refused to say what it has. If that is the same as before, it is no news
        if let front, apps?.contains(front.pid) != false { blankSince = nil }
        guard let newest, newest.state == .missed || newest.state == .sent, !isUnasked,
              let pid = newest.app ?? newest.target?.pid, apps?.contains(pid) != false else { return [] }
        // Another app has come since, such as System Settings from our panel, where nobody hears the click. The next read follows it
        if let front, front.pid != pid, front.number > newest.number, !front.isEcho {
            self.newest?.state = .missed // It is no longer under way, and a command has to ask anew
            return []
        }
        if newest.isClick || newest.app != nil { return [] } // The user is there, and the next read says in which window
        forgetLate(now)
        if !isRecent(now) { sent = [] } // As `asked`
        self.newest?.isRepeated = false
        askedAt = now
        if isChoiceOpen { // Perhaps in a window that nobody knows yet. If the keyboard is where it was, the read asks for ours
            if front?.window == nil { front?.isEcho = false }
            self.newest?.state = .sent
            self.newest?.isDue = true
            return nil
        }
        return sendNewest(now)
    }

    /// macOS says that an app came to the front. Unlike a read, this doesn't wait for the app. `isLeftHidden`: the app that
    /// was in front before is hidden by now.
    ///
    /// `isLeftAccessory`: it has no icon in the Dock. Launchers hide as soon as they are left, and what comes then is chosen.
    ///
    /// `isLeftOffScreen`: macOS doesn't say so yet, but its window has gone from the screen.
    ///
    /// `isLeftGone`: the window with the keyboard no longer exists. If nobody has heard that yet, it closed just now, and macOS has
    /// brought this app instead of it. Command says nothing then: it was the one of ⌘W.
    ///
    /// `isByShortcut`: Command is still held, and a key has gone down with it. macOS changes the app for ⌘Tab only when Command is
    /// let go, so this was a shortcut of the app in front. The app can still open something with it.
    mutating func cameToFront(pid: Int32, isLeftHidden: Bool = false, isLeftAccessory: Bool = false, isLeftOffScreen: Bool = false, isLeftGone: Bool = false, isByShortcut: Bool = false, isWithoutKey: Bool = false, now: ContinuousClock.Instant) -> [Action] {
        if isWithoutKey { nobodyPressed() }
        if isByShortcut {
            commandSince = nil
            if case .key = choice { choice = .key(isCommand: false) }
        }
        forgetLate(now)
        if isLeftGone, !isClickOpen, let last = lastKeyboard, last != .desktop, heardEnd != last {
            heardEnd = last
            end = End(pid: last.pid, window: last.window, time: now, isAppGone: false)
            switch choice {
                case .app(let chosen) where chosen != last.pid: break // With a click
                default: choice = nil
            }
        }
        if front?.pid == pid, !isBlank || !isChosen(.anyWindow(ofApp: pid), isDebt: true) {
            blankSince = nil // Back from the desktop or a panel
            return []
        }
        // Cmd-H: macOS goes on with this one. A click on the Dock with Option held hides the app too, but chooses this one
        let isByMenu = if case .any(isMenu: true) = choice { true } else { false }, isByDock = isClickOpen && !isByMenu
        let isPicked = isLeftHidden && front != nil && !isByDock
        if isPicked, let left = front?.pid {
            end = End(pid: left, time: now, isAppGone: true)
            choice = nil
            if newest?.target?.pid == left { newest?.state = .confirmed } // It was there, and nobody waits for it any more
        }
        let left = isLeftOffScreen && !isLeftHidden && !isByDock ? front?.pid : nil
        let isByItself = switch choice {
            case nil: true
            case .app(let chosen): chosen != pid
            case .key: isByShortcut || !isLeftAccessory && !hasActedSinceEnd
            case .any: isByMenu
        }
        let from = front?.pid
        // An app that was asked for one of its windows and hasn't said yet which one it has can only have had that one
        let asked = front?.window == nil && newest?.target?.pid == from && newest?.target != .desktop ? newest?.target : nil
        front = Front(pid: pid, before: asked ?? lastFront, number: nextNumber(), time: now)
        front?.from = from
        front?.isPicked = isPicked
        front?.left = left
        front?.isByShortcut = isByShortcut || isByMenu
        front?.isByItself = isByItself
        front?.isWithoutKey = isWithoutKey
        blankSince = nil
        if let newest, newest.app == pid, !isChoiceOpen { return [] }
        if let newest, let target = newest.target, target.pid == pid, newest.state == .sent || newest.state == .missed {
            guard newest.isClick else { return [] } // A read says which window it has
            front?.isClicked = true
            return follow(target, decidedBy)
        }
        // A read says which window it is. Only then is it no longer on the way
        let isDebt = isRecent(now) && onTheWay.contains { $0.pid == pid }
        if isChosen(.anyWindow(ofApp: pid), isDebt: isDebt) || !isDebt && commandSince.map({ now < $0 + Self.lateness }) == true {
            if case .key(isCommand: true) = choice, isDebt { commandSince = now } else { commandSince = nil }
            decidedBy = nextNumber()
            decidedAt = decidedBy
            doubt = if case .key = choice { left.map { ($0, pid, now) } } else { nil }
            if case .key(isCommand: false) = choice { front?.isByLauncherKey = true }
            choice = .app(pid)
            newest = Request(target: nil, number: nextNumber(), state: .sent, app: pid)
            return [.withdraw]
        }
        // What it is about shows with the read. Asking for the window that has gone would show a hidden app again
        guard isDebt, recentEnd(now) == nil, newest != nil, left == nil || newest?.target?.pid != left else { return [] }
        if front?.isByShortcut == true, let before = front?.before, newest?.target?.pid == before.pid {
            front?.isUndecided = true
            return []
        }
        return echo(now, isDebt: true)
    }

    /// The window that had the keyboard before an app came that was asked for earlier. If that window goes now, it was ⌘H, and
    /// asking for it would show its app again.
    var undecided: Target? { front.flatMap { $0.isUndecided ? $0.before : nil } }

    /// It hasn't gone, so the app is just late.
    mutating func leftStays(_ window: Target, now: ContinuousClock.Instant) -> [Action] {
        guard undecided == window else { return [] }
        front?.isUndecided = false
        return recentEnd(now) == nil ? echo(now, isDebt: true) : []
    }

    /// The focus is on an empty workspace, and the desktop was asked for.
    var restsOnDesktop: Bool { newest?.target == .desktop && !isUnasked }

    /// The window that had the keyboard before the app of this report came by itself, if the report would take the focus from it to
    /// another workspace or ask for it. With ⌘H macOS can bring the next app a few milliseconds before the windows of the hidden one go.
    func leftOnScreen(_ report: Report, read: Int, now: ContinuousClock.Instant) -> Target? {
        guard case .window(let window, _, _, let hasSpace) = report, let front, front.pid == window.pid, front.isByItself, front.left == nil, recentEnd(now) == nil, !hasSpace,
              let from = front.from, from != window.pid, from != Target.desktop.pid, front.isUndecided || isFollowed(report, read, now) else { return nil }
        // It can have gone before it said which window it has
        return front.before.flatMap { $0.pid == from ? $0 : nil } ?? .anyWindow(ofApp: from)
    }

    /// The app in front.
    var isByShortcut: Bool { front?.isByShortcut == true }
    /// And that instead of this one.
    func isByItself(after pid: Int32) -> Bool { front?.isByItself == true && front?.from == pid }

    /// By now it has gone.
    mutating func leftHasGone(_ pid: Int32) { if front?.from == pid { front?.left = pid } }

    /// macOS says that this app was hidden a moment ago. The one that came instead of it hasn't said yet which window it has, and by
    /// then the hidden one can be back.
    ///
    /// True if an app counted as chosen that wasn't. What has the focus in the model has to be asked for then.
    mutating func hid(_ pid: Int32, now: ContinuousClock.Instant) -> Bool {
        if let doubt = doubt(at: now), doubt.left == pid {
            self.doubt = nil
            guard newest?.app == doubt.instead, newest?.state == .sent, !hasActedSinceEnd else { return false }
            newest?.state = .confirmed
            if case .app(doubt.instead) = choice { choice = nil }
            if front?.pid == doubt.instead { front?.isPicked = true }
            end = End(pid: pid, time: now, isAppGone: true)
            return true
        }
        hidLast(pid, now: now)
        return false
    }

    private func doubt(at now: ContinuousClock.Instant) -> (left: Int32, instead: Int32, at: ContinuousClock.Instant)? { doubt.flatMap { now < $0.at + Self.regret ? $0 : nil } }
    /// The app that may have been hidden before this one came, if nobody knows yet.
    func doubtedLeft(before pid: Int32, now: ContinuousClock.Instant) -> Int32? { doubt(at: now).flatMap { $0.instead == pid ? $0.left : nil } }

    private mutating func hidLast(_ pid: Int32, now: ContinuousClock.Instant) {
        guard let front, front.isByItself, front.from == pid, front.window == nil, !front.isPicked, now < front.time + Self.regret else { return }
        self.front?.left = pid
        leftIsHidden(pid, now: now)
    }

    /// How long after an app has come it can turn out that it came only because the one before it was hidden.
    static let regret: Duration = .milliseconds(500)

    /// The same, whatever is reported.
    var leftOfFront: Int32? { front?.left }

    /// The app whose window had left the screen before the one of this report came, as long as nobody knows why.
    func leftOffScreen(_ report: Report) -> Int32? {
        guard case .window(let window, _, _, _) = report, let front, front.pid == window.pid else { return nil }
        return front.left
    }

    /// It is hidden: that was ⌘H. macOS says so up to 0.2 s after the windows have gone, and has brought the next app by then.
    /// Nobody has chosen that one.
    mutating func leftIsHidden(_ pid: Int32, now: ContinuousClock.Instant) {
        guard front?.left == pid else { return }
        front?.left = nil
        front?.isPicked = true
        end = End(pid: pid, time: now, isAppGone: true)
        if !hasActedSinceEnd { choice = nil } // Otherwise the next Command is down already
        if newest?.target?.pid == pid || newest?.app == front?.pid { newest?.state = .confirmed }
    }

    /// The same, when another window has been followed already. The focus has gone back from it.
    mutating func leftWasHidden(_ pid: Int32, now: ContinuousClock.Instant) {
        if choice == nil { end = End(pid: pid, time: now, isAppGone: true) } else { hasNewChoice = true } // The user is about to go on
        unexplained = nil
        decidedAt = nextNumber()
    }

    /// Its window went for another reason: another desktop of Mission Control, for example.
    mutating func leftIsNotHidden(_ pid: Int32) { if front?.left == pid { front?.left = nil } }

    /// The window with the keyboard has gone, and the user presses Command or clicks only now.
    mutating func actsAfterEnd() {
        heardEnd = lastKeyboard
        hasActedSinceEnd = true
    }

    /// The window in front, as macOS said last.
    var windowInFront: Target? { front?.target }

    /// The time from `Action.check` has come. Nil if macOS has to be asked where the focus is.
    mutating func due(_ check: Int, now: ContinuousClock.Instant) -> [Action]? {
        guard check == lastCheck, let newest, newest.state == .sent else { return [] }
        self.newest?.isDue = true
        // Another app is in front, which may not answer
        if !newest.isClick, let front, front.pid != newest.target?.pid { return missed(now) }
        return nil
    }

    // MARK: Windows that end

    /// The window that had the keyboard, if `report` would take the focus from it to another workspace. If it has ended,
    /// that has to be said with `ended` before `reported`: then macOS may have chosen the next one, and not the user.
    func leaves(_ report: Report, read: Int, now: ContinuousClock.Instant) -> Target? {
        guard let last = lastKeyboard, isNextEnd(last, now), last.window != report.window?.window, last != .desktop, isFollowed(report, read, now) else { return nil }
        return last
    }

    /// The app that was in front between that window and the app of `report`.
    func appBetween(_ last: Target, _ report: Report) -> Int32? {
        guard case .window(let window, _, _, _) = report, let front, window.pid != last.pid else { return nil }
        let before = front.pid == window.pid ? front.from : front.pid
        return before == last.pid ? nil : before
    }

    /// The app of the window that has just ended, if it matters for `report` whether it has quit. It often closes its
    /// windows first. See `quit`.
    func waitsForQuit(_ report: Report, read: Int, now: ContinuousClock.Instant) -> Int32? {
        guard let end = recentEnd(now), !end.isAppGone, isFollowed(report, read, now) else { return nil }
        return end.pid
    }

    mutating func quit(pid: Int32) {
        if end?.pid == pid { end?.isAppGone = true }
    }

    private func isFollowed(_ report: Report, _ read: Int, _ now: ContinuousClock.Instant) -> Bool {
        guard case .window(let window, isElsewhere: true, _, _) = report else { return false }
        var copy = self
        return copy.reported(report, read: read, now: now).contains(.follow(window.window))
    }

    private var lastFront: Target? { front?.target ?? front?.before }
    /// The window that had the keyboard before the app that came to the front last. If that app was asked for one of its windows and
    /// hasn't said yet which one it has, it is the one that was asked for.
    var lastKeyboard: Target? {
        if let front, front.window == nil, let target = newest?.target, target.pid == front.pid, target != .desktop { return target }
        return lastFront ?? newest?.target
    }

    /// The window closed, was minimized or hidden. True if it owes the focus: it had the keyboard or was to have it, so
    /// that another one has to get it.
    ///
    /// `isAppGone`: its app has quit or is hidden. `inFront`: the app that macOS names as the one in front. If that is
    /// another one, the keyboard isn't ours to give away: the user chose that app, or types into a password dialog.
    mutating func ended(_ window: Target, isAppGone: Bool, inFront: Int32?, now: ContinuousClock.Instant) -> Bool {
        let isTarget = newest?.target == window
        let isAwaited = isTarget && newest?.state != .confirmed && newest?.isClick == false
        guard window == lastKeyboard || isTarget else { return false }
        if isAwaited, window != lastKeyboard { return true }
        let isNews = heardEnd != window // Otherwise the user can have chosen something since
        if window == lastKeyboard { heardEnd = window }
        let isElsewhere = inFront.map { $0 != window.pid } ?? false
        let isRecent = now < (front.flatMap { $0.pid != window.pid ? $0.time : nil } ?? blankSince ?? now) + Self.lateness
        if isNextEnd(window, now), !isElsewhere || isRecent {
            end = End(pid: window.pid, window: window.window, time: now, isAppGone: isAppGone)
            // Command can still be held from Cmd-W, and then Tab follows. It says nothing about an app that was asked for
            switch choice {
                case _ where !isNews: break
                case .key: choice = .key(isCommand: false)
                case .app(let pid) where pid != window.pid: break
                case .app, .any, nil: choice = nil
            }
        }
        if isAwaited || !isElsewhere || isAppGone && isRecent { return true }
        if isTarget { leaveToMacOS() } // Not over a newer request
        return false
    }

    /// Another tab shows in the place of this one. An app that was asked for the old one comes with the new one.
    ///
    /// True if the new one was followed and would not have been, had it been known as this one: it is late, or on another
    /// workspace (`isElsewhere`) while the newest request was still on its way. The focus goes back then.
    mutating func replaced(_ old: OpaqueWindowId, by new: Target, isElsewhere: Bool) -> Bool {
        let isLate = onTheWay.contains { $0.window == old }
        for index in sent.indices where sent[index].target.window == old { sent[index].target = new }
        guard let unexplained, unexplained.window == new.window, unexplained.instead.target?.window != old, newest?.target == new,
              isLate || isElsewhere && unexplained.instead.state != .confirmed && unexplained.instead.state != .missed else { return false }
        if isLate, let index = sent.firstIndex(where: { $0.target == new }) { sent.remove(at: index) }
        self.unexplained = nil
        decidedAt = nextNumber()
        return true
    }

    /// The window with the keyboard closed, and its app picks the next one by itself.
    mutating func leaveToMacOS(isOnEmptyWorkspace: Bool = false, isClosing: Bool = false) {
        askedAt = nil
        newest = Request(target: nil, number: nextNumber(), state: .confirmed, isLeft: true, isOnEmptyWorkspace: isOnEmptyWorkspace, isClosing: isClosing)
    }

    /// macOS has it too. A new tab that landed on an empty workspace is in focus there only for want of another window.
    func isSettled(on window: OpaqueWindowId) -> Bool {
        newest.map { $0.isLeft || $0.state == .confirmed && ($0.app != nil || $0.target?.window == window) } ?? true
    }

    /// This window has the keyboard, and nothing speaks for another one. So a command needn't wait for its app to say it again.
    ///
    /// Not while Command is held or was until a moment ago: ⌘` picks another window of the app, and nobody hears of that.
    func isSure(of window: OpaqueWindowId, isCommandDown: Bool, now: ContinuousClock.Instant) -> Bool {
        isInFront(window) && !isUnasked && newest?.state == .confirmed && isSettled(on: window)
            && !isCommandDown && !(commandAt.map { now < $0 + Self.lateness } ?? false)
    }

    /// The focus of the model is asked for, or needn't be.
    func isAskedFor(_ focus: OpaqueWindowId) -> Bool {
        if isUnasked { return false }
        if newest?.isOnEmptyWorkspace == true { return focus == Target.desktop.window }
        guard let newest, !newest.isLeft, newest.app == nil, !newest.isClick || newest.state == .confirmed else { return true }
        return newest.target?.window == focus
    }

    /// After a pause, what macOS says next is followed. An app that was asked for before it can still be late.
    mutating func resumed() {
        var fresh = FocusRequests()
        fresh.count = count
        fresh.lastRead = lastRead
        fresh.decidedBy = decidedBy
        fresh.askedAt = askedAt
        fresh.sent = sent
        self = fresh
    }

    // MARK: The user

    /// The mouse went down on this window. Nil is anything that isn't a window of ours, such as the Dock or a menu.
    mutating func clicked(_ window: Target?, isMenu: Bool = false, now: ContinuousClock.Instant) -> [Action] {
        end = nil
        unexplained = nil
        commandSince = nil
        hasClicked = true
        chosenAt = nextNumber()
        guard let window else { choice = .any(isMenu: isMenu); return [] }
        choice = .app(window.pid)
        decidedBy = nextNumber() // Also over a command that still waits, if the window has the focus already
        if !isUnasked, newest?.target == window { return [] }
        decidedAt = decidedBy
        newest = Request(target: window, number: nextNumber(), state: .sent, isClick: true)
        return [.withdraw, check(at: now + Self.patience)]
    }

    /// The mouse went down on a window that the last command is hiding. The hand was still on its way, and the click was
    /// meant for what is there now.
    mutating func isMisplaced(_ window: Target, now: ContinuousClock.Instant) -> Bool {
        guard isRecent(now) else { return false }
        sent.append(Sent(window, at: now))
        choice = nil
        return true
    }

    /// Command, Control or Option went down.
    mutating func pressed(isCommand: Bool) {
        commandSince = nil
        hasNewChoice = false
        if isCommand { end = nil }
        chosenAt = nextNumber()
        switch choice {
            case .app, nil, .key: choice = .key(isCommand: isCommand)
            case .any: break
        }
    }

    /// What was heard of modifiers chooses no app.
    private mutating func nobodyPressed() {
        commandSince = nil
        if case .key = choice { choice = nil }
    }

    /// Command went down or up.
    mutating func commandChanged(at time: ContinuousClock.Instant) { commandAt = time }

    /// The keys belong to a shortcut of ours.
    mutating func usedShortcut() {
        commandSince = nil
        if case .key = choice { choice = nil }
    }
}
