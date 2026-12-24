import AppKit
import Common
@testable import AppBundle

/// What the judge asks. A finding is one thing that a person at this Mac could have seen, or that is wrong at rest.
enum Question: String, CaseIterable, Comparable {
    // While windows change
    case bare = "bare desktop"
    case slides = "a window slides, or is seen in a second place"
    case sizes = "a window changes its size in view"
    case oldOverNew = "an old window lies over a new one for long"
    case oldStays = "an old window stays for more than half a second"
    case keysLate = "the keys go to another window for more than 200 ms"
    case keysTaken = "the right window loses the keys again"
    case writes = "more writes than needed"
    case cover = "a cover stays for more than 4.5 s"
    // At rest
    case keysWrong = "the keys go to the wrong window for good"
    case keysHidden = "a window of a hidden workspace has the keys"
    case shown = "another workspace is shown than the one asked for"
    case homes = "a window is on another workspace than the person put it"
    case lost = "a window is on no workspace"
    case corner = "a window of a visible workspace is out of sight"
    case inView = "a window of a hidden workspace is in view"
    case place = "a window is not at its place"
    case flag = "an app has not got its flag back"
    case waiting = "something still waits"
    case model = "the engine's focus is not the window with the keys"
    // The program itself
    case blocked = "the main thread stands still for more than 100 ms"

    static func < (a: Question, b: Question) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

struct Finding: CustomStringConvertible {
    let question: Question
    /// When it began.
    let at: Micro
    let what: String
    /// An app involved hangs, fails, or takes more than 125 ms for one call. What is seen then can't be helped.
    var isExcused = false
    var description: String { "\(at / 1000) ms: \(question.rawValue): \(what)\(isExcused ? " (an app hangs)" : "")" }
}

/// Watches the fake screen and the keyboard at every moment, and knows what the person did. It knows nothing of the program
/// but its tree, which says which window is on which workspace and which one a command chose.
final class SwitchJudge: FakeMacWatcher, @unchecked Sendable {
    private let mac: FakeMac
    private let program: any SwitchUnderTest
    private(set) var findings: [Finding] = []
    private(set) var times = SwitchTimes()

    @MainActor init(_ mac: FakeMac, _ program: any SwitchUnderTest) {
        (self.mac, self.program) = (mac, program)
        screen = Self.look(at: mac)
        learn()
        mac.watcher = self
        program.hasRun = { [unowned self] in hasRun($0) }
        rests()
    }

    private func find(_ question: Question, at time: Micro? = nil, _ what: String, isExcused: Bool = false) {
        findings.append(Finding(question: question, at: time ?? mac.clock.now, what: what, isExcused: isExcused))
        mac.trace.add("FOUND: \(findings.last!)")
    }

    // MARK: - What the person wants

    enum Keys: Equatable {
        case window(UInt32)
        /// The desktop, because the workspace is empty.
        case desktop
        /// Some window of the current workspace. The tree says which one, once the command has run.
        case some
        /// Nobody can say: whatever the program makes of it.
        case open
    }

    private var homes: [UInt32: String] = [:]
    private var shown: [UInt32: String] = [:]
    private var display: [String: UInt32] = [:]
    private var current = "", previous = ""
    private var keys = Keys.open
    /// Displays have changed, so the program may have moved whole workspaces.
    private var isRearranged = false
    private var isPaused = false
    private var lastCommand: Micro = .min / 2
    private var pressed: [(raw: String, at: Micro)] = []

    /// Takes everything as it is.
    @MainActor private func learn() {
        homes = [:]
        display = [:]
        for workspace in Workspace.all {
            display[workspace.name] = UInt32(workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId)
            for window in workspace.allLeafWindowsRecursive { homes[window.number] = workspace.name }
        }
        shown = Dictionary(globalUnsortedMonitorInfos.map { (UInt32($0.monitorAppKitNsScreenScreensId), $0.visibleWorkspace.name) }) { $1 }
        current = globalFocus.workspace.name
        keys = globalFocus.windowOrNil.map { .window($0.number) } ?? .desktop
        isRearranged = false
    }

    private func goes(to workspace: String) {
        if workspace != current { (previous, current) = (current, workspace) }
        if let display = display[workspace] { shown[display] = workspace }
        noteWorkspace(workspace)
    }

    private func wants(_ keys: Keys) {
        self.keys = keys
        wantedSince = mac.clock.now
        hadKeys = false
        keysChanged()
    }

    /// A key of ours goes down.
    func presses(_ raw: String) {
        if isPaused { return }
        begins(isPlain: true)
        lastCommand = mac.clock.now
        pressed.append((raw, mac.clock.now))
        if raw.hasPrefix("list-") { return }
        // From now on the window before is no longer wanted
        piece?.commands += 1
        if !raw.hasPrefix("workspace"), !raw.hasPrefix("focus") { piece?.arranges += 1 }
    }

    /// Its body has run, in the order in which the keys were pressed.
    @MainActor private func hasRun(_ raw: String) {
        guard let command = pressed.first, command.raw == raw else { return }
        pressed.removeFirst()
        let words = raw.split(separator: " ").map(String.init), window: UInt32? = if case .window(let id) = keys { id } else { nil }
        switch words[0] {
            case "workspace":
                goes(to: words[1])
                keys = .some
            case "workspace-back-and-forth":
                if !previous.isEmpty { goes(to: previous) }
                keys = .some
            case "move-node-to-workspace":
                guard let window, let target = words.last else { break }
                homes[window] = target
                piece?.moved.insert(window)
                if display[target] == nil { display[target] = display[current] }
                if words.contains("--focus-follows-window") { goes(to: target) } else if target != current { keys = .some }
            case "focus-monitor":
                if let other = shown.first(where: { $0.value != current })?.value { goes(to: other); keys = .some }
            case "focus": if keys != .desktop { keys = .some }
            case "close":
                guard let window else { break }
                homes[window] = nil
                piece?.isPlain = false
                keys = .some
            case let word where word.hasPrefix("list"): return
            default: break
        }
        let focus = globalFocus
        if keys == .some { keys = focus.workspace.name == current ? focus.windowOrNil.map { .window($0.number) } ?? .desktop : .open }
        if focus.workspace.name != current { find(.shown, at: command.at, "after \(raw) the engine is on workspace \(focus.workspace.name), not \(current)") }
        if !pressed.isEmpty { return } // The next one counts
        wantedSince = command.at
        hadKeys = false
        keysChanged()
    }

    /// The person clicks this window, or picks its app in the Dock or with Cmd-Tab. Nil: something that isn't managed.
    func picks(_ window: UInt32?) {
        begins(isPlain: true)
        guard let window, let home = homes[window] else { return wants(.open) }
        goes(to: home)
        wants(.window(window))
    }

    /// An app comes to the front without the person.
    func comesByItself(_ window: UInt32?) {
        begins(isPlain: true)
        // For a second after a command nobody is followed
        if mac.clock.now - lastCommand < 1000.ms { return keysChanged() }
        picks(window)
    }

    /// A window opens, or comes back from the Dock.
    func opens(_ window: UInt32) {
        begins(isPlain: false)
        homes[window] = nil
        wants(.window(window))
    }

    /// Windows close, or go to the Dock. The workspace stays.
    func loses(_ windows: [UInt32]) {
        hides(windows)
        for window in windows { homes[window] = nil }
    }

    /// Their app is hidden.
    func hides(_ windows: [UInt32]) {
        begins(isPlain: false)
        if case .window(let window) = keys, windows.contains(window) { wants(.open) }
    }

    /// The person clicks a window that is on its way out. They are somewhere else already.
    func clicksLate() {
        begins(isPlain: true)
        piece?.isClickedLate = true
    }

    /// An app hangs, or does something wrong.
    func isDisturbedBy(_ app: FakeApp?) {
        hardUntilRest = true
        piece?.isHard = true
    }

    /// Around a second after a command, it is a matter of milliseconds whether an app that comes by itself is followed.
    var canSayWhoFollows: Bool { !(800.ms ... 1300.ms).contains(mac.clock.now - lastCommand) }

    func changesTab(_ old: UInt32, _ new: UInt32) {
        begins(isPlain: false)
        homes[new] = homes.removeValue(forKey: old)
        places[new] = places.removeValue(forKey: old)
        if keys == .window(old) { wants(.window(new)) }
    }

    /// The person drags it, or its app moves it. From now on that is its place.
    func moves(_ window: UInt32) {
        begins(isPlain: false)
        places[window] = nil
        piece?.moved.insert(window)
    }

    func displaysChange() {
        begins(isPlain: false)
        isRearranged = true
        places = [:]
    }

    /// Anything else that windows may answer to.
    func disturbs() { begins(isPlain: false) }

    func pauses() { begins(isPlain: false); isPaused = true; pressed = [] }
    func resumes() { begins(isPlain: false); isPaused = false }

    // MARK: - One piece, from rest to rest

    /// Everything from the first key to the next rest. A burst is one piece.
    private struct Piece {
        let since: Micro
        /// Only keys and clicks. Otherwise a hole can be nobody's fault.
        var isPlain: Bool
        var commands = 0
        /// Commands that change the frames of windows in view.
        var arranges = 0
        var workspaces: Set<String> = []
        var moved: Set<UInt32> = []
        var moments: [(from: Micro, to: Micro, screen: Screen)] = []
        var writes: [UInt32: (positions: Int, sizes: Int, useless: Int)] = [:]
        var isHard = false
        var isClickedLate = false
        var lastWish: Micro
    }

    private var piece: Piece?
    private var hardUntilRest = false
    /// Covered points of each workspace when it was last seen at rest.
    private var covered: [String: Grid] = [:]
    private var screenBefore: Screen?

    private func begins(isPlain: Bool) {
        let now = mac.clock.now
        if piece == nil {
            screenBefore = screen
            piece = Piece(since: now, isPlain: isPlain, lastWish: now)
            piece!.workspaces.formUnion(shown.values)
            screenSince = now
        }
        piece!.isPlain = piece!.isPlain && isPlain
        piece!.lastWish = now
        if hardUntilRest || mac.apps.contains(where: isHard) { piece!.isHard = true }
    }

    private func noteWorkspace(_ name: String) { piece?.workspaces.insert(name) }

    private func isHard(_ app: FakeApp) -> Bool {
        let cost = switch app.traits.cost {
            case .steady(let cost): cost
            case .spiky(_, let spike, _): spike
        }
        return app.isHung || app.failures > 0 || cost > 125.ms || app.ignoredActivations > 0
    }

    /// Nothing moves, nothing waits.
    @MainActor var isAtRest: Bool {
        mac.main.openJobs.isEmpty && program.waiting.isEmpty && pressed.isEmpty && !mac.isLocked && !mac.isInMissionControl
            && mac.windows.values.allSatisfy { $0.settles <= mac.clock.now }
            && mac.apps.allSatisfy { !$0.isHung && $0.openRequests == 0 && $0.activationsUnderWay == 0 && $0.thread.openJobs == 0 }
    }

    /// Between two steps. If everything is at rest, the piece is over.
    @MainActor func looksAround() { if piece != nil, isAtRest { rests() } }

    /// Everything is at rest, or at the end of a run should be.
    @MainActor func rests() {
        endMoment()
        if let piece { judge(piece) }
        piece = nil
        hardUntilRest = false
        judgeRest()
        for (display, name) in shown { covered[name] = screen.displays[display]?.grid }
    }

    // MARK: - The screen

    /// Points of the usable part of a display, one bit each.
    struct Grid: Equatable {
        static let columns = 64, lines = 36
        var bits = [UInt64](repeating: 0, count: lines)
        static let full = Grid(bits: [UInt64](repeating: .max, count: lines))

        mutating func add(_ frame: CGRect, in area: CGRect) {
            func range(_ from: CGFloat, _ to: CGFloat, _ start: CGFloat, _ length: CGFloat, _ count: Int) -> Range<Int> {
                let step = length / CGFloat(count)
                let first = max(0, Int(((from - start) / step - 0.5).rounded(.up))), last = min(count, Int(((to - start) / step - 0.5).rounded(.up)))
                return first ..< max(first, last)
            }
            let columns = range(frame.minX, frame.maxX, area.minX, area.width, Self.columns), lines = range(frame.minY, frame.maxY, area.minY, area.height, Self.lines)
            if columns.isEmpty { return }
            let mask = (columns.count == 64 ? .max : (UInt64(1) << UInt64(columns.count)) - 1) << UInt64(columns.lowerBound)
            for line in lines { bits[line] |= mask }
        }

        static func & (a: Grid, b: Grid) -> Grid { Grid(bits: zip(a.bits, b.bits).map(&)) }
        static prefix func ~ (a: Grid) -> Grid { Grid(bits: a.bits.map(~)) }
        /// The share of all points, in percent.
        var share: Int { bits.reduce(0) { $0 + $1.nonzeroBitCount } * 100 / (Self.columns * Self.lines) }
        /// Where they are, in words.
        var part: String {
            let used = bits.indices.filter { bits[$0] != 0 }, all = bits.reduce(0, |)
            guard let top = used.first, let bottom = used.last else { return "nowhere" }
            return "x \(all.trailingZeroBitCount * 100 / 64)–\((64 - all.leadingZeroBitCount) * 100 / 64) %, y \(top * 100 / 36)–\((bottom + 1) * 100 / 36) %"
        }
    }

    struct Screen {
        struct Display { var grid: Grid; var isCovered: Bool }
        struct Row { let window: UInt32; let frame: CGRect }
        var displays: [UInt32: Display] = [:]
        /// Front to back.
        var rows: [Row] = []
    }

    private var screen: Screen
    private var screenSince: Micro = 0

    private static func look(at mac: FakeMac) -> Screen {
        var screen = Screen()
        screen.rows = mac.order.filter(\.isOnScreen).map { Screen.Row(window: $0.id, frame: $0.shown) }
        for display in mac.displays {
            var grid = Grid()
            let isCovered = mac.covers[display.id] != nil || mac.spaces[display.id] != nil || mac.isLocked || mac.isInMissionControl
            if isCovered { grid = .full } else { for row in screen.rows { grid.add(row.frame, in: display.area) } }
            screen.displays[display.id] = Screen.Display(grid: grid, isCovered: isCovered)
        }
        return screen
    }

    func screenChanged() {
        endMoment()
        screen = Self.look(at: mac)
        for (id, cover) in mac.covers where mac.clock.now - cover.since > 4500.ms { find(.cover, at: cover.since, "on display \(id)") }
    }

    private func endMoment() {
        let now = mac.clock.now
        if now > screenSince { piece?.moments.append((screenSince, now, screen)) }
        screenSince = now
    }

    func wrote(_ window: FakeWindow, _ write: FakeMac.Write) {
        guard piece != nil else { return }
        var count = piece!.writes[window.id] ?? (0, 0, 0)
        switch write {
            case .position(let position):
                count.positions += 1
                if window.app.place(position, window.own.size) == window.own.origin { count.useless += 1 }
            case .size(let size):
                count.sizes += 1
                if window.app.size(size) == window.own.size { count.useless += 1 }
        }
        piece!.writes[window.id] = count
    }

    // MARK: - The keyboard

    private var wantedSince: Micro = 0
    /// The right window has had the keys since the person asked.
    private var hadKeys = false
    private var takenAt: Micro?

    private var isRight: Bool? {
        switch keys {
            case .window(let window): mac.keyWindow?.id == window
            case .desktop: mac.keyWindow == nil
            case .some, .open: nil
        }
    }

    func keysChanged() {
        guard let isRight, !isPaused, pressed.isEmpty else { return }
        let now = mac.clock.now
        if isRight {
            if !hadKeys { late(until: now) }
            if let takenAt, now > takenAt, piece?.isClickedLate != true { taken(from: takenAt, to: now) }
            hadKeys = true
            takenAt = nil
        } else if hadKeys, takenAt == nil {
            takenAt = now
        }
    }

    private func late(until now: Micro) {
        let time = now - wantedSince
        if piece?.commands == 1, piece?.isHard == false { times.keys.append(time) }
        if time > 200.ms { find(.keysLate, at: wantedSince, "\(time / 1000) ms, \(name(keys))", isExcused: piece?.isHard ?? false) }
    }

    private func taken(from: Micro, to: Micro?) {
        find(.keysTaken, at: from, "\(name(keys)), \(to.map { "back after \(($0 - from) / 1000) ms" } ?? "for good")", isExcused: piece?.isHard ?? false)
    }

    private func name(_ keys: Keys) -> String {
        switch keys {
            case .window(let window): "window \(window)"
            case .desktop: "the empty desktop"
            case .some: "some window"
            case .open: "anything"
        }
    }

    // MARK: - Judging a piece

    private func judge(_ piece: Piece) {
        let now = mac.clock.now
        if !piece.isPlain || isPaused { return }
        judgeBare(piece)
        judgeTracks(piece)
        for (window, writes) in piece.writes where writes.useless > 1 + piece.commands {
            find(.writes, at: piece.since, "window \(window): \(writes.positions) positions and \(writes.sizes) sizes, \(writes.useless) of them for nothing", isExcused: piece.isHard)
        }
        _ = now
    }

    private func judgeBare(_ piece: Piece) {
        for (display, state) in screen.displays {
            guard let before = screenBefore?.displays[display], !before.isCovered, !state.isCovered else { continue }
            var must = before.grid & state.grid
            for name in piece.workspaces where self.display[name] == display {
                guard let grid = covered[name] else { must = Grid(); break }
                must = must & grid
            }
            var total = 0, longest = 0, stretch = 0, worst = Grid(), began: Micro?
            for moment in piece.moments {
                guard let seen = moment.screen.displays[display] else { continue }
                let bare = must & ~seen.grid
                if bare.share < 2 { stretch = 0; continue }
                began = began ?? moment.from
                let time = moment.to - moment.from
                stretch += time
                total += time
                longest = max(longest, stretch)
                if bare.share > worst.share { worst = bare }
            }
            times.bare += total
            if longest > 2.ms { find(.bare, at: began, "\(longest / 1000) ms, \(worst.share) % of display \(display), \(worst.part)", isExcused: piece.isHard) }
        }
    }

    /// Follows every window through the piece: each time it comes into view it has to be at its place at once.
    private func judgeTracks(_ piece: Piece) {
        struct Track { var isInView: Bool; var frame: CGRect; var origins = 0; var sizes = 0; var since: Micro }
        var tracks: [UInt32: Track] = [:]
        let end = Dictionary(screen.rows.map { ($0.window, $0.frame) }) { $1 }
        var firstNew: Micro?, lastNew: Micro?, oldGone: Micro?, overlap = 0, worstOver = (time: 0, old: UInt32(0), new: UInt32(0), at: 0)
        let atStart = Set(screenBefore?.rows.filter { !mac.isOutOfSight($0.frame) }.map(\.window) ?? [])

        for moment in piece.moments {
            for row in moment.screen.rows where !piece.moved.contains(row.window) {
                let isInView = !mac.isOutOfSight(row.frame) && !isUnderCover(row.frame, moment.screen)
                guard let old = tracks[row.window] else {
                    tracks[row.window] = Track(isInView: isInView, frame: row.frame, since: moment.from)
                    continue
                }
                var track = old
                if isInView, old.isInView, moment.from > old.since {
                    if row.frame.origin != old.frame.origin { track.origins += 1 }
                    if row.frame.size != old.frame.size { track.sizes += 1 }
                }
                (track.isInView, track.frame, track.since) = (isInView, row.frame, moment.from)
                tracks[row.window] = track
            }
            // An old window over a new one that is there already
            let wanted = moment.screen.rows.filter { row in homes[row.window].map { shown.values.contains($0) } ?? false && end[row.window] == row.frame && !atStart.contains(row.window) }
            var isOver = false
            for new in wanted {
                guard !mac.isOutOfSight(new.frame), let index = moment.screen.rows.firstIndex(where: { $0.window == new.window }) else { continue }
                firstNew = firstNew ?? moment.from
                for old in moment.screen.rows[..<index] where homes[old.window].map({ !shown.values.contains($0) }) ?? false {
                    let part = old.frame.intersection(new.frame)
                    if part.isNull || part.width <= 20 || part.height <= 20 || mac.isOutOfSight(part) { continue }
                    isOver = true
                    if overlap >= worstOver.time { worstOver = (overlap + moment.to - moment.from, old.window, new.window, moment.from) }
                }
            }
            overlap = isOver ? overlap + moment.to - moment.from : 0
            if !wanted.isEmpty { lastNew = lastNew ?? (wanted.count == wantedAtEnd(end, atStart) ? moment.from : nil) }
            let old = moment.screen.rows.filter { row in homes[row.window].map { !shown.values.contains($0) } ?? false && !mac.isOutOfSight(row.frame) && !isUnderCover(row.frame, moment.screen) && atStart.contains(row.window) }
            if !old.isEmpty { oldGone = moment.to }
        }

        for (window, track) in tracks.sorted(by: { $0.key < $1.key }) {
            let isExcused = piece.isHard
            if track.origins > piece.arranges { find(.slides, at: piece.since, "window \(window) at \(track.origins + 1) places", isExcused: isExcused) }
            if track.sizes > piece.arranges { find(.sizes, at: piece.since, "window \(window) with \(track.sizes + 1) sizes", isExcused: isExcused) }
        }
        if worstOver.time > 100.ms { find(.oldOverNew, at: worstOver.at, "\(worstOver.time / 1000) ms, window \(worstOver.old) over window \(worstOver.new)", isExcused: piece.isHard) }
        if let oldGone, oldGone > piece.lastWish + 560.ms { find(.oldStays, at: piece.lastWish, "\((oldGone - piece.lastWish) / 1000) ms", isExcused: piece.isHard) }
        if piece.commands == 1, !piece.isHard, let firstNew {
            times.firstNew.append(firstNew - piece.since)
            if let lastNew { times.lastNew.append(lastNew - firstNew) }
            if let oldGone { times.oldGone.append(max(0, oldGone - firstNew)) }
        }
    }

    private func wantedAtEnd(_ end: [UInt32: CGRect], _ atStart: Set<UInt32>) -> Int {
        end.count { window, _ in homes[window].map { shown.values.contains($0) } ?? false && !atStart.contains(window) }
    }

    private func isUnderCover(_ frame: CGRect, _ screen: Screen) -> Bool {
        mac.displays.contains { screen.displays[$0.id]?.isCovered ?? false && $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
    }

    // MARK: - Judging the rest

    /// Where a free window was when everything was at rest and it was in view.
    private var places: [UInt32: CGRect] = [:]

    @MainActor private func judgeRest() {
        for app in mac.apps where !app.hasEnded && app.flag != app.flagOfOthers { find(.flag, app.name ?? "") }
        if program.hasQuit || isPaused {
            for window in mac.windows.values.sorted(by: { $0.id < $1.id }) where window.isOnScreen && homes[window.id] != nil && isAway(window) { find(.corner, "window \(window.id)") }
            return
        }
        if isRearranged || keys == .open { adopt() }
        judgeWindows()
        judgeFocus()
    }

    /// The person can't have known what the program makes of it. But the workspace they are on stays shown.
    @MainActor private func adopt() {
        let before = current
        learn()
        if current != before { find(.shown, "workspace \(current) has the focus instead of \(before)\(isRearranged ? ", after the displays changed" : "")") }
    }

    /// Only a sliver of it is left.
    private func isAway(_ window: FakeWindow) -> Bool {
        let sliver = window.app.traits.sliver ?? .zero
        return mac.displays.allSatisfy { display in
            let part = display.area.intersection(window.shown)
            return part.isNull || min(part.width, part.height) <= 2 || part.width <= sliver.width + 1 && part.height <= sliver.height + 1
        }
    }

    @MainActor private func judgeWindows() {
        let tree = Dictionary(Workspace.all.flatMap { workspace in workspace.allLeafWindowsRecursive.map { ($0.number, workspace) } }) { $1 }
        let slots = slots()
        for window in mac.windows.values.sorted(by: { $0.id < $1.id }) where window.isOnScreen {
            guard let workspace = tree[window.id] else { find(.lost, "window \(window.id)"); continue }
            if let home = homes[window.id], home != workspace.name { find(.homes, "window \(window.id) is on \(workspace.name), not \(home)") }
            homes[window.id] = workspace.name
            let isAway = isAway(window)
            guard workspace.isVisible else {
                if !isAway { find(.inView, "window \(window.id) of workspace \(workspace.name) at \(Self.text(window.shown))") }
                continue
            }
            if isAway { find(.corner, "window \(window.id) of workspace \(workspace.name) at \(Self.text(window.shown))"); continue }
            if let slot = slots[window.id] {
                if window.app.failures == 0, !window.shown.isAbout(window.app.outcome(of: slot, for: window)) { find(.place, "window \(window.id) is at \(Self.text(window.shown)), not \(Self.text(window.app.outcome(of: slot, for: window)))") }
            } else {
                if let place = places[window.id], !window.shown.isAbout(place) { find(.place, "free window \(window.id) is at \(Self.text(window.shown)), not \(Self.text(place))") }
                places[window.id] = window.shown
            }
        }
    }

    /// The layout of the visible workspaces, straight from the tree.
    @MainActor private func slots() -> [UInt32: CGRect] {
        let plan = FramePlan.make([:], paused: false)
        var slots: [UInt32: CGRect] = [:]
        for shown in plan.displays.flatMap(\.windows) where shown.source == .slot || shown.source == .fullscreen && !shown.window.isFloating {
            if let size = shown.size { slots[shown.window.number] = CGRect(origin: shown.topLeft.asCGPoint, size: size) }
        }
        return slots
    }

    @MainActor private func judgeFocus() {
        for (display, name) in shown {
            guard let info = globalUnsortedMonitorInfos.first(where: { $0.monitorAppKitNsScreenScreensId == Int(display) }) else { continue }
            if info.visibleWorkspace.name != name { find(.shown, "display \(display) shows \(info.visibleWorkspace.name), not \(name)") }
        }
        let key = mac.keyWindow
        if isRight == false { find(.keysWrong, "\(key.map { "window \($0.id)" } ?? "the desktop") has them, not \(name(keys))") }
        if let key, let workspace = Workspace.all.first(where: { $0.allLeafWindowsRecursive.contains { $0.number == key.id } }) {
            if !workspace.isVisible { find(.keysHidden, "window \(key.id) of workspace \(workspace.name)") }
            if globalFocus.windowOrNil?.number != key.id { find(.model, "the engine says \(globalFocus.windowOrNil.map { "window \($0.number)" } ?? "the desktop of \(globalFocus.workspace.name)"), macOS window \(key.id)") }
        } else if key == nil, let focused = globalFocus.windowOrNil {
            find(.model, "the engine says window \(focused.number), macOS the desktop")
        }
        if !globalFocus.workspace.isVisible { find(.shown, "workspace \(globalFocus.workspace.name) has the focus and is not shown") }
        takenAt = nil
        // Later pieces begin from what is, so that one fault is found once
        learn()
    }

    /// At the end of a run, long after the last step.
    @MainActor func ends() {
        if !isAtRest {
            let open = program.waiting + mac.main.openJobs.map { "job \($0)" } + mac.apps.filter { $0.thread.openJobs > 0 }.map { "thread of \($0.name ?? "")" }
            find(.waiting, open.isEmpty ? "windows are still moving" : open.joined(separator: ", "))
        }
        rests()
        if mac.main.longest.time > 100.ms { find(.blocked, at: mac.main.longest.at, "\(mac.main.longest.time / 1000) ms, \(mac.main.longest.what)") }
    }

    private static func text(_ frame: CGRect) -> String { FakeMac.text(frame) }
}

/// How long good switches take, in microseconds: one key, no app that hangs.
struct SwitchTimes {
    /// From the key to the first new window at its place, from there to the last one, and to the old ones being gone.
    var firstNew: [Micro] = [], lastNew: [Micro] = [], oldGone: [Micro] = []
    /// From the key until the right window has the keyboard.
    var keys: [Micro] = []
    var bare: Micro = 0

    static func += (a: inout SwitchTimes, b: SwitchTimes) {
        a.firstNew += b.firstNew
        a.lastNew += b.lastNew
        a.oldGone += b.oldGone
        a.keys += b.keys
        a.bare += b.bare
    }
}

extension CGRect {
    /// Rounding is not another place.
    fileprivate func isAbout(_ other: CGRect) -> Bool {
        abs(minX - other.minX) <= 1.5 && abs(minY - other.minY) <= 1.5 && abs(width - other.width) <= 1.5 && abs(height - other.height) <= 1.5
    }
}
