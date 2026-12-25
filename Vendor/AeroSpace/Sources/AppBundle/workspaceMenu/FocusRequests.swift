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
/// A window that comes to the front is followed, or it is an echo of an earlier request. In this order:
/// 1. The window with the keyboard has just closed, so macOS picked this one. It isn't followed to another workspace.
/// 2. The user has chosen it since the last command: a click, the Dock, Cmd-Tab. It is followed at once.
/// 3. Its app was asked for earlier and hadn't come yet, or it would take the focus to another workspace within a second
///    of the last command. That is an echo. The model stays, and the newest window is sent for once more.
/// 4. Anything else is followed.
struct FocusRequests {
    struct Target: Hashable, Sendable {
        let window: OpaqueWindowId
        let pid: Int32
        /// An empty workspace. Our invisible window has the keyboard there, so that no key reaches a hidden window.
        static let desktop = Target(window: OpaqueWindowId(.max), pid: myPid)
        fileprivate static func anyWindow(ofApp pid: Int32) -> Target { Target(window: OpaqueWindowId(0), pid: pid) }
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
        /// It was sent once more because it hadn't come.
        fileprivate(set) var isRepeated = false
        /// How often it was sent again because an app that nobody had asked for came on top.
        fileprivate(set) var echoes = 0
        /// macOS picks the window. See `leaveToMacOS`.
        fileprivate(set) var isLeft = false
        /// Its time is up. The next report settles it.
        fileprivate(set) var isDue = false
    }

    /// What has the keyboard, as the focused window of the app in front.
    enum Report: Equatable {
        /// `isElsewhere`: it is on another workspace than the focus.
        case window(Target, isElsewhere: Bool)
        /// A popup, a sheet or the like. It says that its app is in front, and nothing else.
        case popup(pid: Int32)
        case nothing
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
    /// Two apps that both want to be in front must not be asked for ever.
    private static let mostEchoes = 3

    /// The app in front and its window, as macOS said last. The window is nil until a read after the app came.
    private struct Front {
        var pid: Int32
        var window: OpaqueWindowId?
        /// The window that was in front before the app came.
        var before: OpaqueWindowId?
        /// The number and time of the report.
        var number: Int
        var time: ContinuousClock.Instant
        /// It was an echo. The window that a read then finds is no news.
        var isEcho = false
    }

    private enum Choice {
        case app(Int32)
        /// A click on the Dock, the menu bar, a notification: whatever comes next.
        case any
        /// Command brings any app, with Tab for example. Control and Option belong to launchers but also to quick
        /// shortcuts of ours, so they don't explain an app that was asked for earlier.
        case key(isCommand: Bool)
    }

    private(set) var newest: Request?
    /// When a command last asked for the focus. Nil once macOS or the user has chosen and nothing is on its way any more.
    private(set) var askedAt: ContinuousClock.Instant?
    private var front: Front?
    /// Nothing of ours has the keyboard, for example the desktop or a panel. `front` is what had it before.
    private var isBlank = false
    private var choice: Choice?
    /// When the window with the keyboard closed.
    private var endedAt: ContinuousClock.Instant?
    private var count = 0
    /// The command or read that made the last decision, and when it did.
    private var decidedBy = 0
    private var decidedAt = 0
    private var lastRead = 0
    private var lastCheck = 0
    /// Sent, and the app hasn't come to the front since, as far as anybody can tell. Oldest first.
    private(set) var onTheWay: [Target] = []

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
        choice = nil
        endedAt = nil
        if front?.window == nil { front?.isEcho = true } // It was there before
    }

    /// The model has a new focus, and macOS wasn't asked for it yet.
    var isUnasked: Bool { decidedAt > newest?.number ?? 0 }

    /// The model has its focus here now. Replaces the request before it.
    mutating func asked(_ target: Target, raises: Bool = false, waitsForFrame: Bool = false, now: ContinuousClock.Instant) -> [Action] {
        let number = nextNumber()
        if !isRecent(now) { onTheWay = [] } // They don't come any more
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
        onTheWay.append(target)
        return [.send(target.window, raise: request.raises || request.isRepeated), check(at: now + Self.patience)]
    }

    private mutating func check(at time: ContinuousClock.Instant) -> Action {
        newest?.isDue = false
        lastCheck = nextNumber()
        return .check(lastCheck, at: time)
    }

    // MARK: macOS

    /// The window has the keyboard, as far as macOS has said.
    func isInFront(_ window: OpaqueWindowId) -> Bool { window == front?.window && !isBlank }

    /// A read that a command has overtaken names the window that was in front when its key was pressed.
    func isFromBefore(_ window: Target, read: Int) -> Bool { read < decidedAt && !isOnTheWay(window) }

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
            // Our window got the keyboard only because another one of ours has closed
            case .window(.desktop, isElsewhere: true) where newest?.target != .desktop && !onTheWay.contains(.desktop):
                return heardNothing(read, now)
            case .window(let window, let isElsewhere):
                if let front, read < front.number, front.pid != window.pid { // Another app has come since
                    guard newest?.app == window.pid, read > decidedAt else { return [] }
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
                return found(window, isElsewhere, read, now)
            case .popup(let pid):
                guard let newest, newest.state == .sent, !newest.isClick else { return [] }
                if newest.app == pid { self.newest?.state = .confirmed }
                if newest.target?.pid == pid {
                    self.newest?.state = .confirmed
                    onTheWay.removeAll { $0.pid == pid }
                } else if newest.isDue {
                    self.newest?.state = .missed // Raising a window now would close it
                }
                return []
            case .nothing:
                return heardNothing(read, now)
        }
    }

    /// The app that the user has chosen says which window it has. Another app may have come and gone since, and answered
    /// first.
    private func isAnswer(_ report: Report, _ read: Int) -> Bool {
        if case .window(let window, _) = report { newest?.app == window.pid && read > decidedAt } else { false }
    }

    private mutating func heardNothing(_ read: Int, _ now: ContinuousClock.Instant) -> [Action] {
        if read > decidedAt {
            isBlank = true
            if newest?.app != nil { newest?.state = .confirmed } // An app without a window of ours
        }
        return missed(now)
    }

    private mutating func put(_ window: Target, _ read: Int, _ now: ContinuousClock.Instant, isEcho: Bool = false) {
        front = Front(pid: window.pid, window: window.window, number: read, time: now, isEcho: isEcho)
        isBlank = false
    }

    private mutating func found(_ window: Target, _ isElsewhere: Bool, _ read: Int, _ now: ContinuousClock.Instant) -> [Action] {
        // When its app came, if that was heard before the read
        let time = front.flatMap { $0.pid == window.pid && $0.window == nil ? $0.time : nil } ?? now
        let isNews = isNews(window) || isBlank && isChosen(window, isDebt: false)
        if let newest, newest.target == window {
            if isNews, !isChosen(window, isDebt: true) { hasCome(window) } // What was sent for it can still come later
            put(window, read, now)
            self.newest?.state = .confirmed
            return newest.isClick && newest.state != .confirmed ? follow(window, read) : []
        }
        guard isNews else {
            isBlank = false
            if front?.window == nil { hasCome(window) }
            front?.window = window.window
            // It was taken for granted
            if let newest, newest.target != nil, newest.state == .confirmed { return echo(now) }
            return missed(now)
        }
        put(window, read, now)
        if let endedAt, now < endedAt + Self.lateness, !isChosen(window, isDebt: true) {
            guard isElsewhere else { return follow(window, read) }
            self.endedAt = nil
            decidedAt = nextNumber() // What is left on the workspace has to be asked for
            return []
        }
        let isDebt = isOnTheWay(window) && isRecent(time)
        if newest?.app == window.pid || isChosen(window, isDebt: isDebt) { return follow(window, read) }
        hasCome(window)
        if isDebt, newest != nil { return echo(now, isDebt: true) }
        if isUnasked { return echo(now) }
        guard let newest else { return follow(window, read) }
        if newest.state != .confirmed, newest.target?.pid == window.pid { return missed(now) } // The app is there, its window isn't yet
        if isElsewhere, isRecent(time) { return echo(now) }
        return follow(window, read)
    }

    /// One that was sent for twice can also come twice.
    private mutating func hasCome(_ window: Target) {
        let index = onTheWay.firstIndex(of: window) ?? onTheWay.firstIndex(of: .anyWindow(ofApp: window.pid))
        if let index { onTheWay.remove(at: index) }
    }

    private func isOnTheWay(_ window: Target) -> Bool { onTheWay.contains { $0 == window || $0 == .anyWindow(ofApp: window.pid) } }

    /// The user has done something since that can bring an app to the front.
    private var isChoiceOpen: Bool {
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

    /// Within a second of the last command. What macOS or the user chose can be left at any time.
    private func isRecent(_ time: ContinuousClock.Instant) -> Bool { askedAt.map { time <= $0 + Self.lateness } ?? false }

    private mutating func follow(_ window: Target, _ read: Int) -> [Action] {
        // The user chose the app earlier than it said which window it has
        if newest?.app != window.pid { decidedBy = max(decidedBy, read) }
        decidedAt = nextNumber()
        choice = nil
        endedAt = nil
        if onTheWay.isEmpty { askedAt = nil }
        newest = Request(target: window, number: nextNumber(), state: .confirmed)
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
            onTheWay.append(.anyWindow(ofApp: app))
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
        if newest.isRepeated || newest.target == .desktop { // Nothing there could be raised
            self.newest?.state = .missed
            return []
        }
        self.newest?.isRepeated = true
        return sendNewest(now)
    }

    /// These apps refused us and answer again, or nil if it may be any. Nobody else would ask for a window that hasn't come, and
    /// another one of its app may have the keyboard meanwhile, out of sight.
    mutating func tryAgain(_ apps: Set<Int32>?, now: ContinuousClock.Instant) -> [Action] {
        guard let newest, newest.state == .missed, !isUnasked, let target = newest.target, apps?.contains(target.pid) != false else { return [] }
        self.newest?.isRepeated = false
        askedAt = now
        return sendNewest(now)
    }

    /// macOS says that an app came to the front. Unlike a read, this doesn't wait for the app.
    mutating func cameToFront(pid: Int32, now: ContinuousClock.Instant) -> [Action] {
        if front?.pid == pid, !isBlank || !isChosen(.anyWindow(ofApp: pid), isDebt: true) {
            isBlank = false // Back from the desktop or a panel
            return []
        }
        front = Front(pid: pid, before: front?.window ?? front?.before, number: nextNumber(), time: now)
        isBlank = false
        if let newest, newest.app == pid, !isChoiceOpen { return [] }
        if let newest, let target = newest.target, target.pid == pid, newest.state == .sent || newest.state == .missed {
            return newest.isClick ? follow(target, decidedBy) : [] // A read says which window it has
        }
        // A read says which window it is. Only then is it no longer on the way
        let isDebt = isRecent(now) && onTheWay.contains { $0.pid == pid }
        if isChosen(.anyWindow(ofApp: pid), isDebt: isDebt) {
            decidedBy = nextNumber()
            decidedAt = decidedBy
            choice = .app(pid)
            newest = Request(target: nil, number: nextNumber(), state: .sent, app: pid)
            return [.withdraw]
        }
        guard isDebt, endedAt == nil, newest != nil else { return [] }
        return echo(now, isDebt: true)
    }

    /// The time from `Action.check` has come. Nil if macOS has to be asked where the focus is.
    mutating func due(_ check: Int, now: ContinuousClock.Instant) -> [Action]? {
        guard check == lastCheck, let newest, newest.state == .sent else { return [] }
        self.newest?.isDue = true
        // Another app is in front, which may not answer
        if !newest.isClick, let front, front.pid != newest.target?.pid { return missed(now) }
        return nil
    }

    // MARK: Windows that end

    /// The window that had the keyboard, if `report` would take the focus from it to another workspace. If it has closed,
    /// that has to be said with `ended` before `reported`: then macOS chose the next one, and not the user.
    func leaves(_ report: Report, read: Int, now: ContinuousClock.Instant) -> OpaqueWindowId? {
        guard case .window(let window, isElsewhere: true) = report, endedAt == nil, let last = lastKeyboard, last != window.window, last != Target.desktop.window else { return nil }
        var copy = self
        return copy.reported(report, read: read, now: now).contains(.follow(window.window)) ? last : nil
    }

    /// The window that had the keyboard before the app that came to the front last.
    private var lastKeyboard: OpaqueWindowId? { front?.window ?? front?.before ?? newest?.target?.window }

    /// The window closed, was minimized or hidden. True if it had the keyboard or was to have it, so that another one has
    /// to get it.
    mutating func ended(_ window: OpaqueWindowId, now: ContinuousClock.Instant) -> Bool {
        let hadKeyboard = window == lastKeyboard || window == newest?.target?.window && newest?.state == .confirmed
        guard hadKeyboard || window == newest?.target?.window else { return false }
        if hadKeyboard, endedAt == nil {
            endedAt = now
            choice = nil
        }
        return true
    }

    /// Another tab shows in the place of this one. An app that was asked for the old one comes with the new one.
    mutating func replaced(_ old: OpaqueWindowId, by new: Target) {
        onTheWay = onTheWay.map { $0.window == old ? new : $0 }
    }

    /// The window with the keyboard closed, and its app picks the next one by itself.
    mutating func leaveToMacOS() {
        askedAt = nil
        newest = Request(target: nil, number: nextNumber(), state: .confirmed, isLeft: true)
    }

    /// macOS has it too. A new tab that landed on an empty workspace is in focus there only for want of another window.
    func isSettled(on window: OpaqueWindowId) -> Bool {
        newest.map { $0.isLeft || $0.state == .confirmed && ($0.app != nil || $0.target?.window == window) } ?? true
    }

    /// The focus of the model is asked for, or needn't be.
    func isAskedFor(_ focus: OpaqueWindowId) -> Bool {
        if isUnasked { return false }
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
        fresh.onTheWay = onTheWay
        self = fresh
    }

    // MARK: The user

    /// The mouse went down on this window. Nil is anything that isn't a window of ours, such as the Dock.
    mutating func clicked(_ window: Target?, now: ContinuousClock.Instant) -> [Action] {
        guard let window else { choice = .any; return [] }
        choice = .app(window.pid)
        endedAt = nil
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
        onTheWay.append(window)
        choice = nil
        return true
    }

    /// Command, Control or Option went down.
    mutating func pressed(isCommand: Bool) {
        switch choice {
            case .app, nil, .key: choice = .key(isCommand: isCommand)
            case .any: break
        }
    }

    /// The keys belong to a shortcut of ours.
    mutating func usedShortcut() {
        if case .key = choice { choice = nil }
    }
}
