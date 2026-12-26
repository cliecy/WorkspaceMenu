import Common
import CoreGraphics
import Foundation

/// WorkspaceMenu: decides which apps are asked for their windows, and when a pass brings the tree up to date.
///
/// Two things happen after a request. The apps it is about are asked, each on its own, so an app that is slow holds up only
/// itself. Then a pass takes the answers, changes the tree and lays the windows out. Both merge: an app has one open
/// question and at most one more waiting, and one pass runs while at most one waits.
///
/// A pass can still wait for an app: the one in front says where the focus is, and a new window has to be read. What the
/// user looks at doesn't wait for that. When an app comes to the front or the displays change, there is a look at once: a
/// pass that takes nothing along, beside whatever else runs. It has nothing to lose, so a newer look or a command replaces
/// it.
///
/// Only a command cuts what runs. It can change what the apps have just said, so afterwards all of them are asked again.
/// Events never cut anything, so however many come, a full scan ends. Nothing is dropped when something is cut: what was
/// asked and what a pass had taken go back to what is still to do.
///
/// Commands can also come one after another for ever: a key held down, or a script. So what they put off has a latest
/// moment. From then on no command holds it up or cuts it until a pass has ended.
///
/// macOS says in several steps that displays have come or gone, and can leave one out for a moment. Nothing starts until the last
/// step, and a pass that runs is cut: what the display showed would go to another one. Commands go on.
///
/// This only decides. What has to be done comes back as actions, which `RefreshOwner` carries out, and the time comes in. It
/// knows nothing about the tree.
struct RefreshRequests {
    typealias Instant = ContinuousClock.Instant

    enum Subject: Hashable {
        /// It has news: it may have opened or closed a window.
        case app(pid_t)
        /// The app itself has no news. But it came to the front, or the last look left something open.
        case again(pid_t)
        /// It moved or changed its size, so it may be in the wrong place, or in native fullscreen. Windows that move are
        /// collected for a moment, and their apps aren't asked for anything else.
        case window(OpaqueWindowId, of: pid_t)
        /// They changed, or the Mac woke up.
        case displays
        case everything
        /// No app has news. The pass still asks where the focus is.
        case layout
        /// Something else is in front now, and it shows without waiting for anything.
        case look
    }

    enum Time {
        case now
        /// This long after the first request for the same.
        case after(Duration)
        /// This long after the last request for the same.
        case afterQuiet(Duration)
    }

    private struct Question {
        let asked: Instant
        let hasNews: Bool
    }

    struct Answer: Equatable {
        let asked: Instant
        /// The app itself had said that something changed. Otherwise it was only asked with the others.
        let hasNews: Bool
        let windows: AppWindows
    }

    /// What a pass takes with it.
    struct Work: Equatable {
        var answers: [pid_t: Answer] = [:]
        /// Windows to look at although their app wasn't asked for its list.
        var windows: [OpaqueWindowId: pid_t] = [:]
    }

    /// What a pass could not settle, by app.
    struct Unsettled: Equatable {
        /// It has a window in doubt (`WindowDoubts`), or one that it said nothing about.
        var inDoubt: Set<pid_t> = []
        /// Not everything could be read.
        var unread: Set<pid_t> = []
    }

    enum Action: Equatable {
        case ask(pid_t)
        case pass(Work)
        case look
    }

    /// How long an answer that changes nothing waits for those of other apps.
    static let patience: Duration = .milliseconds(100)
    static let collectMoves: Duration = .milliseconds(100)
    /// From one look at a window in doubt to the next.
    static let secondLook: Duration = .milliseconds(100)
    /// After the last command. The apps are still moving their windows, and with a key held down the next one is on its way.
    static let afterCommand: Duration = .milliseconds(100)
    /// A command that takes longer than this no longer holds anything up.
    static let longestCommand: Duration = .seconds(1)
    /// The latest moment for an app with news, however many commands come.
    static let latestNews: Duration = .milliseconds(150)
    /// And for the scan that every command asks for.
    static let latestScan: Duration = .seconds(2)
    /// An app that can't be read is asked again after 100 ms, then after twice as long each time: for about half a minute.
    static let tries = 8

    private var everything = false
    /// Not only because of a command.
    private var hasNewsFromAll = false
    /// To ask, and whether the app has news.
    private var apps: [pid_t: Bool] = [:]
    private var windows: [OpaqueWindowId: pid_t] = [:]
    private var movesBy: Instant?
    /// A pass is wanted. It waits for apps until then at the latest.
    private var passBy: Instant?
    private var later: [Subject: Instant] = [:]
    /// Not answered yet.
    private var questions: [pid_t: Question] = [:]
    /// For the next pass. These apps are asked again only after it has taken them, unless they have news.
    private var answers: [pid_t: Answer] = [:]
    private(set) var isPassRunning = false
    private var wantsLook = false
    /// How often an app could not be read in a row.
    private var failures: [pid_t: Int] = [:]
    private var commands = 0
    /// Nothing but a look starts before, unless it is overdue.
    private var heldUntil: Instant?
    private var newsBy: Instant?
    private var scanBy: Instant?
    private(set) var isOverdue = false
    /// Displays have come or gone, and there may be more to come.
    private(set) var isBetweenDisplays = false

    // MARK: Requests

    mutating func request(_ subject: Subject, _ time: Time = .now, now: Instant) {
        switch time {
            case .now: add(subject, now)
            case .after(let time): later[subject] = min(later[subject] ?? now + time, now + time)
            case .afterQuiet(let time): later[subject] = now + time
        }
    }

    private mutating func add(_ subject: Subject, _ now: Instant) {
        if hasNews(subject) { newsBy = newsBy ?? now + Self.latestNews }
        switch subject {
            case .app(let pid): add(pid, hasNews: true) // Its answer wants the pass
            case .again(let pid): add(pid, hasNews: false)
            case .window(let id, of: let pid): windows[id] = pid; movesBy = movesBy ?? now + Self.collectMoves
            case .displays:
                failures = [:] // For a moment after unlocking, no app can be read
                add(.everything, now)
                wantsLook = true // The windows can go to the displays without what the apps say
            case .everything: (everything, hasNewsFromAll) = (true, true); wantPass(now)
            case .layout: wantPass(now)
            case .look: wantsLook = true
        }
    }

    private mutating func add(_ pid: pid_t, hasNews: Bool) { apps[pid] = apps[pid] == true || hasNews }

    private func hasNews(_ subject: Subject) -> Bool {
        switch subject {
            case .app, .window, .displays, .everything: true
            case .again, .layout, .look: false
        }
    }

    private mutating func wantPass(_ now: Instant) { passBy = min(passBy ?? now + Self.patience, now + Self.patience) }

    // MARK: Commands

    // Whoever carries out the actions stops the pass and all questions both times if this says so, and a look when a command
    // begins.

    mutating func commandBegan(now: Instant) -> Bool {
        commands += 1
        heldUntil = now + Self.longestCommand
        return askAllAgain(now)
    }

    mutating func commandEnded(now: Instant) -> Bool {
        commands -= 1
        if commands == 0 { heldUntil = now + Self.afterCommand }
        return askAllAgain(now)
    }

    private mutating func askAllAgain(_ now: Instant) -> Bool {
        scanBy = scanBy ?? now + Self.latestScan
        everything = true
        wantPass(now)
        if isOverdue { return false }
        for (pid, question) in questions { add(pid, hasNews: question.hasNews) }
        for (pid, answer) in answers { add(pid, hasNews: answer.hasNews) }
        questions = [:]
        answers = [:]
        if apps.values.contains(true) { newsBy = newsBy ?? now + Self.latestNews }
        return true
    }

    // MARK: What starts now

    /// Call it after everything that happens, and at `due`. `haveDisplaysMoved`: they aren't where the tree has them.
    mutating func next(now: Instant, haveDisplaysMoved: () -> Bool = { false }, allApps: () -> Set<pid_t>) -> [Action] {
        for (subject, time) in later where time <= now {
            later[subject] = nil
            add(subject, now)
        }
        isBetweenDisplays = later[.displays] != nil && haveDisplaysMoved()
        if isBetweenDisplays { return [] }
        // First, so that it asks an app for the focus before that app reads its windows. The same goes for the pass below
        let looks = wantsLook ? [Action.look] : []
        wantsLook = false
        let isHeld = heldUntil.map { now < $0 } ?? false
        let isScanDue = scanBy.map { $0 <= now } ?? false
        if isHeld, !isOverdue {
            guard isScanDue || newsBy.map({ $0 <= now }) ?? false else { return looks }
            isOverdue = true
            passBy = now + Self.patience
        }
        if heldUntil != nil, !isHeld {
            heldUntil = nil
            if passBy != nil, !isOverdue { passBy = now + Self.patience }
        }
        if let movesBy, movesBy <= now { self.movesBy = nil; wantPass(now) }
        if everything, !isHeld || isScanDue || hasNewsFromAll {
            everything = false
            hasNewsFromAll = false
            scanBy = nil
            for pid in allApps() { add(pid, hasNews: false) }
        }
        let asks = ask(now)
        guard let passBy, !isPassRunning, now >= passBy || !isWaiting(now) else { return looks + asks }
        let work = Work(answers: answers, windows: windows)
        self.passBy = nil
        movesBy = nil
        answers = [:]
        windows = [:]
        isPassRunning = true
        return looks + [.pass(work)] + asks + ask(now)
    }

    private mutating func ask(_ now: Instant) -> [Action] {
        let free = apps.filter { questions[$0.key] == nil && ($0.value || answers[$0.key] == nil) }.keys.sorted()
        for pid in free { questions[pid] = Question(asked: now, hasNews: apps.removeValue(forKey: pid) == true) }
        return free.map(Action.ask)
    }

    /// An app that hasn't answered for a while no longer holds up the others.
    private func isWaiting(_ now: Instant) -> Bool { questions.values.contains { now < $0.asked + Self.patience } }

    /// When `next` has something to do again, if nothing happens before.
    var due: Instant? {
        var times = Array(later.values)
        if isBetweenDisplays { return times.min() }
        if let heldUntil, !isOverdue { return (times + [heldUntil, newsBy, scanBy].compactMap { $0 }).min() }
        if let heldUntil { times.append(heldUntil) }
        if isOverdue, let scanBy { times.append(scanBy) }
        if let movesBy { times.append(movesBy) }
        if let passBy, !isPassRunning { times.append(min(passBy, (questions.values.map(\.asked).max() ?? passBy) + Self.patience)) }
        return times.min()
    }

    // MARK: What came of it

    /// `changesTree`: a window has to come into the tree or go. Then the pass waits for no other app.
    mutating func answered(_ pid: pid_t, _ windows: AppWindows, changesTree: Bool, now: Instant) {
        guard let question = questions.removeValue(forKey: pid) else { return }
        if windows == .silent { return failed(pid, hasNews: question.hasNews, now) }
        let hasNews = question.hasNews || answers[pid]?.hasNews == true
        answers[pid] = Answer(asked: question.asked, hasNews: hasNews, windows: windows)
        if changesTree { passBy = now } else { wantPass(now) }
    }

    /// Nil if a command cut it short.
    mutating func passEnded(_ work: Work, _ unsettled: Unsettled?, now: Instant) {
        isPassRunning = false
        if unsettled != nil, isOverdue || heldUntil == nil {
            // An app was slow. No command may cut it now, or drop what it has said in the meantime
            isOverdue = isOverdue && (questions.values.contains(where: \.hasNews) || answers.values.contains(where: \.hasNews))
            let isMore = apps.values.contains(true) || answers.values.contains(where: \.hasNews) || hasNewsFromAll || !windows.isEmpty
            newsBy = isMore ? now + Self.latestNews : nil
        }
        guard let unsettled else {
            for (pid, answer) in work.answers { add(pid, hasNews: answer.hasNews) }
            windows.merge(work.windows) { new, _ in new }
            return wantPass(now)
        }
        for pid in work.answers.keys where !unsettled.unread.contains(pid) { failures[pid] = nil }
        for pid in unsettled.unread { failed(pid, hasNews: work.answers[pid]?.hasNews == true, now) }
        for pid in unsettled.inDoubt { request(.again(pid), .after(Self.secondLook), now: now) }
    }

    private mutating func failed(_ pid: pid_t, hasNews: Bool, _ now: Instant) {
        let failures = failures[pid, default: 0]
        guard failures < Self.tries else { return }
        self.failures[pid] = failures + 1
        request(hasNews ? .app(pid) : .again(pid), .after(Self.secondLook * (1 << failures)), now: now)
    }
}

/// What an app says about its windows.
enum AppWindows: Equatable, Sendable {
    /// `missing` are windows of the tree that it no longer has. `unread` could not be read, so nothing is known about them.
    case has([OpaqueWindowId: WindowLifeStatus], missing: Set<OpaqueWindowId> = [], unread: Set<OpaqueWindowId> = [])
    /// It didn't answer, or can't be asked yet. That says nothing about its windows.
    case silent
    case quit

    var namesNone: Bool { if case .has([:], _, _) = self { true } else { false } }

    /// Not if the window came into the tree only after the app was asked. If it has closed since, the app has to be asked again
    /// to say so.
    func isAbout(_ id: OpaqueWindowId) -> Bool {
        switch self {
            case .has(let has, let missing, let unread): has[id] != nil || missing.contains(id) || unread.contains(id)
            case .silent, .quit: true
        }
    }
}

/// Which windows an app has, by what it answers. By their CGWindowIDs.
struct WindowReading<Element> {
    private(set) var there: [UInt32: Element] = [:]
    private(set) var missing: [UInt32: Element] = [:]
    /// The app lists them but doesn't answer for them, or it isn't the time to ask. kCGNullWindowID if it doesn't even say which
    /// window it is.
    private(set) var unread: Set<UInt32> = []

    /// `known` are the windows it had so far, and `listed` those in its list now. The list leaves out windows on another
    /// Space, but they still answer. `add` gives nil for a window that can't be managed.
    init<Listed>(
        known: [UInt32: Element],
        listed: [(id: UInt32, window: Listed)],
        inTree: Set<UInt32>,
        answers: (Element) throws -> AxResult<UInt32>,
        add: (UInt32, Listed) throws -> ResOrTimeout<Element?>,
    ) rethrows {
        for (id, window) in known.sorted(by: { $0.key < $1.key }) { // In one order, so that a run can be repeated
            switch try answers(window) {
                case .succ, .timeout: there[id] = window
                case .fail: missing[id] = window
            }
        }
        for (id, window) in listed where there[id] == nil {
            switch try id == kCGNullWindowID ? .timeout : add(id, window) {
                case .succ(let window?): there[id] = window
                case .succ(nil) where !inTree.contains(id): continue
                case .succ(nil), .timeout: unread.insert(id)
            }
            missing[id] = nil
        }
    }
}

/// Windows of the tree that may be gone. One look doesn't settle that: an app can leave out a window by mistake, and one that
/// was told to close a window needs a moment for it, or refuses.
struct WindowDoubts {
    enum Finding: Equatable {
        case there
        /// It counts as closed but keeps its place, in case it is still there after all.
        case out
        case gone
        /// Nothing new.
        case unknown
    }

    private struct Doubt {
        /// It is gone if an answer lacks it that was asked for from then on. Nil until one lacks it.
        var goneFrom: ContinuousClock.Instant?
        /// It is there if an answer has it that was asked for from then on.
        let thereFrom: ContinuousClock.Instant
        var isOut: Bool
    }

    /// How long an app has to close a window. Then it has refused.
    static let closeTime: Duration = .milliseconds(300)

    private var doubts: [OpaqueWindowId: Doubt] = [:]

    func contains(_ id: OpaqueWindowId) -> Bool { doubts[id] != nil }

    /// Its app was told to close it.
    mutating func closing(_ id: OpaqueWindowId, now: ContinuousClock.Instant) {
        doubts[id] = Doubt(thereFrom: now + Self.closeTime, isOut: true)
    }

    /// It has left the tree.
    mutating func removed(_ id: OpaqueWindowId) { doubts[id] = nil }

    /// A window goes when it is missing at two looks in a row. If its app had news, it counts as closed from the first one
    /// on: the windows next to it take its space without waiting. If the app was only asked with the others, nothing
    /// happens until then.
    mutating func find(_ id: OpaqueWindowId, in answer: RefreshRequests.Answer, now: ContinuousClock.Instant) -> Finding {
        switch answer.windows {
            case .silent: return .unknown
            case .quit: return .gone
            case .has(let windows, _, _) where windows[id] != nil:
                if let doubt = doubts[id], answer.asked < doubt.thereFrom {
                    doubts[id]?.goneFrom = nil
                    return doubt.isOut ? .out : .unknown
                }
                doubts[id] = nil
                return .there
            case .has(_, let missing, _):
                guard missing.contains(id) else { return .unknown }
                var doubt = doubts[id] ?? Doubt(thereFrom: answer.asked, isOut: false)
                if let goneFrom = doubt.goneFrom, answer.asked >= goneFrom { return .gone }
                doubt.goneFrom = doubt.goneFrom ?? now + RefreshRequests.secondLook
                doubt.isOut = doubt.isOut || answer.hasNews
                doubts[id] = doubt
                return doubt.isOut ? .out : .unknown
        }
    }
}
