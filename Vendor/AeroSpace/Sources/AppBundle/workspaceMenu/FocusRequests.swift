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
/// - A read that was asked for before the last decision is out of date (`reported`).
struct FocusRequests {
    struct Target: Hashable, Sendable {
        let window: OpaqueWindowId
        let pid: Int32
    }

    enum State { case waiting, sent, confirmed }

    struct Request {
        /// Nil is an empty desktop. There is nothing to ask macOS for, so it is confirmed from the start.
        let target: Target?
        fileprivate(set) var number: Int
        fileprivate(set) var state: State
        /// macOS wouldn't show a window in a native fullscreen Space, or leave one, without raising the window.
        var raises = false
        /// The app comes to the front only after its window has moved.
        var waitsForFrame = false
        /// The user clicked the window. The app isn't asked for anything, and the model follows once macOS confirms it.
        fileprivate(set) var isClick = false
        fileprivate(set) var firstSent: ContinuousClock.Instant?
        fileprivate(set) var lastSent: ContinuousClock.Instant?
        /// It was sent once more. The next time macOS says otherwise, macOS is right.
        fileprivate(set) var isRepeated = false
        /// Its time is up. The next report settles it.
        fileprivate(set) var isDue = false
    }

    enum Action: Equatable {
        /// Take back what was sent to an app that hasn't got to it yet.
        case withdraw
        case send(OpaqueWindowId, raise: Bool)
        /// Call `due` with this number at this time.
        case check(Int, at: ContinuousClock.Instant)
        /// macOS is right: this is the focus now.
        case follow(OpaqueWindowId?)
    }

    /// How long an app that was asked for earlier can still come to the front by itself.
    static let lateness: Duration = .milliseconds(1000)
    static let patience: Duration = .milliseconds(500)

    private(set) var newest: Request?
    /// What macOS reported last, as far as it was believed.
    private(set) var lastKnown: OpaqueWindowId?
    /// Another app has come to the front since.
    private var hasLeft = false
    /// The last decision was a command's, not macOS's or a click.
    private(set) var isDecidedByCommand = false
    private var count = 0
    /// The command or read that made the last decision, and when it did.
    private var decidedBy = 0
    private var decidedAt = 0
    private var leftAt = 0
    /// The newest read that counted.
    private(set) var lastRead = 0
    private var lastCheck = 0
    /// Sent, and the app hasn't come to the front since. Oldest first.
    private var onTheWay: [Target] = []
    /// In front although the newest request is for another window: from before it, or late. No news until it is settled.
    private var outOfDate: Set<Target> = []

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
        isDecidedByCommand = true
    }

    /// A command has changed the focus in the model and not asked macOS yet.
    var isUnasked: Bool { decidedAt > newest?.number ?? leftAt }

    /// The model has its focus here now. Replaces the request before it.
    mutating func asked(_ target: Target?, raises: Bool = false, waitsForFrame: Bool = false, now: ContinuousClock.Instant) -> [Action] {
        let number = nextNumber()
        if let newest, newest.target == target, !raises, !newest.isClick || newest.state == .confirmed,
           newest.state != .confirmed || isInFront(target?.window) || target == nil
        {
            self.newest?.number = number // Under way already, or there
            if target == nil { self.newest?.lastSent = now }
            return []
        }
        var request = Request(target: target, number: number, state: target == nil ? .confirmed : .waiting, raises: raises, waitsForFrame: waitsForFrame)
        if target == nil { request.lastSent = now }
        newest = request
        return [.withdraw]
    }

    /// The window can have the focus now. Does nothing if the request is no longer the newest, or was sent.
    mutating func send(_ number: Int, now: ContinuousClock.Instant) -> [Action] {
        guard let newest, newest.number == number, newest.state == .waiting else { return [] }
        return sendNewest(now)
    }

    private mutating func sendNewest(_ now: ContinuousClock.Instant) -> [Action] {
        guard var request = newest, let target = request.target else { return [] }
        request.state = .sent
        request.firstSent = request.firstSent ?? now
        request.lastSent = now
        newest = request
        onTheWay.append(target)
        return [.send(target.window, raise: request.raises), check(at: now + Self.patience)]
    }

    private mutating func check(at time: ContinuousClock.Instant) -> Action {
        newest?.isDue = false
        lastCheck = nextNumber()
        return .check(lastCheck, at: time)
    }

    /// Nobody asks for a window now: macOS chooses the next one by itself.
    mutating func leaveToMacOS() {
        newest = nil
        leftAt = nextNumber()
        outOfDate = []
    }

    // MARK: macOS

    func isInFront(_ window: OpaqueWindowId?) -> Bool { window == lastKnown && !hasLeft }

    /// macOS has nothing new to say if this is in front.
    func isNews(_ window: Target) -> Bool { window.window != lastKnown && !outOfDate.contains(window) }

    /// The focused window of the app in front. `read` is the number from when that was asked for.
    mutating func reported(_ window: Target?, read: Int, now: ContinuousClock.Instant) -> [Action] {
        guard read > decidedAt else {
            // In front before the last decision. It can stay there until the next app comes
            if let window, isUnasked || newest.map({ $0.state != .confirmed }) == true { outOfDate.insert(window) }
            return []
        }
        guard read > lastRead else { return [] }
        lastRead = read
        hasLeft = false

        if let newest, let window, newest.target == window {
            lastKnown = window.window
            self.newest?.state = .confirmed
            outOfDate = []
            return newest.isClick && newest.state != .confirmed ? follow(window, read, now) : []
        }
        // The window before it, until the app has come: not late, just still there
        let isStillThere = newest?.state != .confirmed && window?.window == lastKnown
        if !isStillThere, let window, let index = onTheWay.firstIndex(of: window), isRecent(now) { return late(index, now) }
        if let window, isNews(window) { return follow(window, read, now) }

        guard let newest, newest.state != .confirmed else {
            lastKnown = window?.window
            return []
        }
        guard newest.isDue else { return [] } // Not there yet
        if !newest.isRepeated {
            self.newest?.isRepeated = true
            return sendNewest(now)
        }
        if let sent = newest.firstSent, now < sent + Self.lateness { return [check(at: sent + Self.lateness)] }
        // Should the app come after all, that is news
        onTheWay.removeAll { $0 == newest.target }
        if window == nil { leaveToMacOS() }
        lastKnown = window?.window
        return window.map { follow($0, read, now) } ?? []
    }

    private mutating func follow(_ window: Target, _ read: Int, _ now: ContinuousClock.Instant) -> [Action] {
        lastKnown = window.window
        outOfDate = []
        decidedBy = max(decidedBy, read)
        decidedAt = nextNumber()
        isDecidedByCommand = false
        var request = Request(target: window, number: nextNumber(), state: .confirmed)
        request.firstSent = now
        request.lastSent = now
        newest = request
        return [.follow(window.window)]
    }

    /// macOS says that an app came to the front. Unlike a read, this doesn't wait for the app.
    mutating func cameToFront(pid: Int32, now: ContinuousClock.Instant) -> [Action] {
        if let newest, let target = newest.target, target.pid == pid, newest.state == .sent {
            if let index = onTheWay.firstIndex(of: target) { onTheWay.remove(at: index) }
            // From here on, the window before it would be news
            lastKnown = target.window
            hasLeft = false
            return []
        }
        if let index = onTheWay.firstIndex(where: { $0.pid == pid }), isRecent(now) { return late(index, now) }
        // By itself, or the user chose it
        outOfDate = outOfDate.filter { $0.pid != pid }
        hasLeft = true
        return []
    }

    private func isRecent(_ now: ContinuousClock.Instant) -> Bool { now <= (newest?.lastSent ?? now) + Self.lateness }

    /// An app that an earlier request asked for has come to the front only now, on top of the newest one's.
    private mutating func late(_ index: Int, _ now: ContinuousClock.Instant) -> [Action] {
        let window = onTheWay.remove(at: index)
        guard let newest, newest.target != nil else {
            lastKnown = window.window // Nothing to put in front of it on an empty desktop
            return []
        }
        outOfDate.insert(window)
        if newest.state == .waiting || isUnasked { return [] }
        self.newest?.isRepeated = true
        return sendNewest(now)
    }

    /// The time from `Action.check` has come. True if macOS has to be asked where the focus is.
    mutating func due(_ check: Int) -> Bool {
        guard check == lastCheck, newest?.state == .sent else { return false }
        newest?.isDue = true
        return true
    }

    // MARK: The user

    /// The mouse went down on this window. Nil is anything that isn't a window of ours, such as the Dock.
    mutating func clicked(_ window: Target?, now: ContinuousClock.Instant) -> [Action] {
        guard let window else {
            // Whatever comes to the front next may be what was clicked
            onTheWay = []
            outOfDate = []
            newest?.isRepeated = true
            return []
        }
        let isThere = window.window == lastKnown && (newest == nil || newest?.state == .confirmed)
        if !isUnasked, isThere || newest?.target == window { return [] }
        decidedBy = nextNumber()
        decidedAt = decidedBy
        isDecidedByCommand = false
        var request = Request(target: window, number: nextNumber(), state: .sent)
        request.isClick = true
        request.isRepeated = true
        request.firstSent = now
        request.lastSent = now
        newest = request
        return [.withdraw, check(at: now + Self.patience)]
    }
}
