import AppKit
import Common
@testable import AppBundle

/// What the judge asks. A finding is one thing that a person at this Mac could have seen, or that is wrong at rest.
enum Question: String, CaseIterable, Comparable {
    // While windows change
    case bare = "bare desktop"
    case slides = "a window slides, or is seen in a second place"
    case sizes = "a window changes its size in view"
    case flashes = "a window that nobody asked for comes into view"
    case oldOverNew = "an old window still lies over the new ones"
    case oldStays = "an old window stays for more than half a second"
    case keysLate = "the keys come late"
    case keysTaken = "the right window loses the keys for more than half a second"
    case writes = "more writes than needed"
    case cover = "a cover stays for more than 4.5 s"
    // At rest
    case keysWrong = "the keys go to the wrong window for good"
    case keysHidden = "a window of a hidden workspace has the keys"
    case shown = "another workspace is shown than the one asked for"
    case unhidden = "an app that the person has hidden shows again by itself"
    case homes = "a window is on another workspace than the person put it"
    case direction = "a direction key leads to another window or display than the rule says"
    case closes = "another window is told to close than the one that the person had in front"
    case closesNone = "`close` closes nothing, and nothing had changed for a while"
    case quits = "an app quits with `close`, and it still had another window or tab"
    case quitsNot = "an app goes on without a window after `close --quit-if-last-window`"
    case lost = "a window is on no workspace"
    case corner = "a window of a visible workspace is out of sight"
    case inView = "a window of a hidden workspace is in view"
    case place = "a window is not at its place"
    case hole = "a tile is kept for a window that isn't there"
    case strip = "the columns of a scrolling workspace don't stand right"
    case order = "a tile has another place among the others than before"
    case stays = "a size that the person has set is gone"
    case flag = "an app has not got its flag back"
    case waiting = "something still waits"
    case busy = "the engine goes on working although nothing happens"
    case model = "the engine's focus is not the window with the keys"
    // Rows
    case fingers = "a scrolling row doesn't go with the fingers"
    case beside = "a column is seen on the display beside its own"
    case empty = "a part of a scrolling row is empty, although a column is out of view"
    case glides = "a scrolling row doesn't glide to its new place"
    case picture = "a picture beside a scrolling row is up where it must not be, or shows something that isn't so"
    // The program itself
    case blocked = "the main thread stands still for more than 100 ms"
    case restart = "something isn't as it was before the program started again"
    case pointer = "the pointer doesn't follow the focus as the configuration says"

    static func < (a: Question, b: Question) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

struct Finding: CustomStringConvertible {
    let question: Question
    /// When it began.
    let at: Micro
    let what: String
    /// An app involved hangs, fails, or is so slow that nobody can wait for it. What is seen then can't be helped.
    var isExcused = false
    var description: String { "\(at / 1000) ms: \(question.rawValue): \(what)\(isExcused ? " (an app hangs)" : "")" }
}

/// Watches the fake screen and the keyboard at every moment, and knows what the person did. It knows nothing of the program
/// but its tree, which says which window is on which workspace and which one a command chose.
final class SwitchJudge: FakeMacWatcher, @unchecked Sendable {
    /// What decision3.md allows, on top of what the apps themselves need.
    private enum Limit {
        static let keys = 130.ms, over = 130.ms, old = 500.ms
        /// A look at the window list, and the main thread's own work.
        static let slack = 60.ms
    }

    private let mac: FakeMac
    private let program: any SwitchUnderTest
    private let directions: DirectionJudge
    private let fingers: PanJudge
    private var shapes = ShapeJudge()
    private(set) var findings: [Finding] = []
    private(set) var times = SwitchTimes()

    /// `lastCommand` is when the last key of ours was pressed. `visited`: the workspaces that the person has been on so far, in order.
    @MainActor init(_ mac: FakeMac, _ program: any SwitchUnderTest, _ covered: [String: Grid], lastCommand: Micro, visited: [String] = []) {
        (self.mac, self.program, self.covered, self.lastCommand) = (mac, program, covered, lastCommand)
        directions = DirectionJudge(mac)
        fingers = PanJudge(mac)
        screen = Self.look(at: mac)
        key = (mac.keyWindow?.id, mac.clock.now)
        fronts = [key]
        for workspace in Workspace.all { for window in workspace.windowsByRecency.reversed() { directions.uses(window.number, on: nil) } }
        for name in visited { directions.uses(nil, on: Workspace.all.first { $0.name == name }.map(Self.display)) }
        learn()
        previous = prevFocusedWorkspace?.name
        mac.watcher = self
        program.willRun = { [unowned self] in willRun($0, $1) }
        program.hasRun = { [unowned self] in hasRun($0, $1) }
        program.hasIgnored = { [unowned self] in hasIgnored($0) }
        program.closes = { [unowned self] id in
            guard let window = mac.windows[id], window.place != .closed else { return }
            closing.append(id)
            toldToClose[id] = mac.clock.now
            others[id] = mac.windows.values.filter { $0.app === window.app && $0 !== window && $0.place != .closed }.map(\.id).sorted()
        }
        directions.tab = { [unowned self] in tab(of: $0) }
        rests()
    }

    private func find(_ question: Question, at time: Micro? = nil, _ what: String, isExcused: Bool = false) {
        findings.append(Finding(question: question, at: time ?? mac.clock.now, what: what, isExcused: isExcused))
        mac.trace.add("FOUND: \(findings.last!)")
    }

    static func isClose(_ raw: String) -> Bool { raw.split(separator: " ").first == "close" }
    /// What its app still had when a command closed this window.
    private var others: [UInt32: [UInt32]] = [:]

    // MARK: - What the person wants

    enum Keys: Equatable {
        case window(UInt32)
        /// The desktop, because the workspace is empty.
        case desktop
        /// Something that isn't managed, because the person went there: the password dialog of another program, for example.
        case other
        /// Some window of the current workspace. The tree says which one, once the command has run.
        case some
        /// Nobody can say: whatever the program makes of it.
        case open
    }

    private var homes: [UInt32: String] = [:]
    /// Where a new window came up, if the person was there for sure. The program may need long to find out what it is, and by then they can have gone on.
    private var cameOn: [UInt32: String] = [:]
    /// When they did what the judge is working through.
    private var doneAt: Micro = 0
    private var shown: [UInt32: String] = [:]
    private var display: [String: UInt32] = [:]
    private var current = "" {
        didSet {
            if current != oldValue { tellWish(isOtherWorkspace: true); isPutThere = true }
            if isRearranged { hadFocus.insert(current) }
        }
    }
    /// Nil: nobody can say.
    private var previous: String?
    private var keys = Keys.open { didSet { if keys != oldValue { tellWish() } } }
    private func tellWish(isOtherWorkspace: Bool = false) {
        mac.trace.add("  the person wants workspace \(current), was on \(previous ?? "any") before, keys: \(keys)")
        var window: UInt32? = if case .window(let id) = keys { id } else { nil }
        // Which one gets the keys there comes right behind. The one from before is not used once more
        if isOtherWorkspace, let id = window, homes[id] != current { window = nil }
        directions.uses(window, on: display[window.flatMap { homes[$0] } ?? current])
    }
    /// Displays have changed, so the program may have moved whole workspaces.
    private var isRearranged = false
    /// While it was paused the program followed nobody. Now it begins where macOS is.
    private var isJustResumed = false
    /// A key was pressed at the same moment as something else happened.
    private var isAnyonesGuess = false
    /// The person has picked an app, and something else came before the program can have heard of it. Whether the workspace of
    /// that app is shown on its display is a matter of milliseconds.
    private var isOtherDisplayOpen = false
    private var isPaused = false
    /// Columns of a scrolling workspace that are out of view, as of the last rest.
    private var parked: Set<UInt32> = []
    /// The tab that shows now in the place of this one.
    private var tabs: [UInt32: UInt32] = [:]
    /// Closed or in the Dock, and the program may not know it yet.
    private var gone: Set<UInt32> = []

    private struct Act {
        enum What {
            case command(String)
            /// To this window, which was on this workspace then. Nil: an app without one.
            case goes(UInt32?, from: String?)
            /// To something that isn't managed.
            case leaves
            /// To what another display shows.
            case visits(String)
            /// This window opened in front of them.
            case opens(UInt32)
            /// They let it go on a display that showed this workspace. Nil: a command was still busy, and only the program can say
            /// what the display shows when it comes to this.
            case drops(UInt32, on: String?)
        }

        let what: What
        let at: Micro
        /// Which press it was.
        var press: Int?
        /// When this key was pressed, an app had just come to the front, or was about to, and the program couldn't know it yet. Or a
        /// window had just opened, and the person can't have meant that one yet.
        var isBlind = false
        /// A command about the window in front has to ask that app first, and waits for the command before it.
        var need: Micro = 0
        /// What had the focus right after the body of a command, and when that was. Until then nobody knows what it does.
        var result: (workspace: String, window: UInt32?, at: Micro)?
        /// The windows that it has sent to another workspace, as the tree says.
        var sent: [UInt32] = []
        /// The window that had the keys on the screen when the key was pressed, and the one that their hands went to last.
        var seen: UInt32?
        var chosen: UInt32?
        /// That one was in a corner. They press for what they see, and the program says which window has the focus there.
        var isSeenAway = false
        /// Presses of `close` with nothing else in between have the same number.
        var row = 0
        /// Nothing had happened for so long that the program must know what is in front.
        var isCalm = false
        /// They had clicked the wallpaper before that, and the Finder had the keys.
        var isOnWallpaper = false
        /// They looked at an app in native fullscreen.
        var isInFullscreen = false
        /// This command has told these to close.
        var closed: [UInt32] = []
        /// How things were right before a command with a direction. Then the display that has the focus, the one of the window that had it,
        /// and the windows that the command has sent to another workspace.
        var look: DirectionJudge.Look?
        var arrived: UInt32?, home: UInt32?
        var went: [UInt32: String] = [:]
        var isOver: Bool { if case .command = what { result != nil } else { true } }
        var isPick: Bool { if case .goes = what { true } else { false } }
    }

    /// What the person did, in order. What they did last counts, also if the body of an earlier command runs later.
    private var acts: [Act] = []
    /// The last command that went from one window to another.
    private var step: (before: UInt32, after: UInt32, at: Micro)?
    private var lastCommand: Micro
    /// When the body of the last command ran that is about a window.
    private var lastRun: Micro = 0
    private var lastPick: Micro = 0, lastSurprise: Micro = 0
    /// The last command goes to a workspace, and so always sends for something. Others may leave the keys where they are.
    private var hasLastGone = false
    private var openedAt: [UInt32: Micro] = [:]

    /// Takes everything as it is.
    @MainActor private func learn() {
        homes = [:]
        display = [:]
        for workspace in Workspace.all {
            display[workspace.name] = Self.display(of: workspace)
            for window in workspace.allLeafWindowsRecursive { homes[window.number] = workspace.name }
        }
        shown = Dictionary(globalUnsortedMonitorInfos.map { (UInt32($0.monitorAppKitNsScreenScreensId), $0.visibleWorkspace.name) }) { $1 }
        adoptWorkspace()
        keys = globalFocus.windowOrNil.map { .window($0.number) } ?? .desktop
        // If macOS has another one, that is found once, and the person goes on from there
        if let key = mac.keyWindow?.id, homes[key] != nil { keys = .window(key) }
        (isRearranged, isJustResumed, isAnyonesGuess, isOtherDisplayOpen) = (false, false, false, false)
    }

    /// Only the engine can say which one it is. Then nobody can say which one was before it.
    @MainActor private func adoptWorkspace() {
        let workspace = globalFocus.workspace.name
        if workspace != current { previous = nil }
        current = workspace
    }

    @MainActor private static func display(of workspace: Workspace) -> UInt32 { UInt32(workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId) }

    @MainActor private func goes(to workspace: String) {
        if workspace != current {
            // They have seen it here, so it stays here
            for (window, home) in cameOn where home == current && homes[window] == nil && doneAt - openedAt[window, default: doneAt] >= 300.ms { homes[window] = home }
            (previous, current) = (current, workspace)
        }
        // One that is empty opens where the focus is. The tree knows
        if let known = Workspace.all.first(where: { $0.name == workspace }) { display[workspace] = Self.display(of: known) }
        if let display = display[workspace] { shown[display] = workspace } else { comes = workspace }
        piece?.workspaces.insert(workspace)
    }

    /// The first window of this workspace is on its way to it, by a rule of theirs. The tree doesn't have it before that.
    private var comes: String?

    @MainActor private func looksForWorkspace() {
        guard let workspace = comes, let known = Workspace.all.first(where: { $0.name == workspace }) else { return }
        comes = nil
        display[workspace] = Self.display(of: known)
        if workspace == current { shown[Self.display(of: known)] = workspace }
    }

    private func wants(_ keys: Keys, since: Micro, need: Micro = 0) {
        let isNew = keys != self.keys
        self.keys = keys
        if isNew || isRight == false {
            wantedSince = max(since, unlockedAt)
            needBefore = need + (mac.spaces.isEmpty ? 0 : 300.ms)
            hadKeys = false
            takenAt = nil
        }
        judgeKeys()
    }

    /// Something new, right after an app was picked.
    private func overtakesPick() {
        guard lastPick > lastCommand, mac.clock.now - lastPick < 400.ms + (mac.front?.need(3) ?? 0) else { return }
        isOtherDisplayOpen = true
        previous = nil
    }

    /// What the person picked last can be seen. They may have done that in the Dock, and before the program shows its workspace
    /// they can't know which window it is.
    private var picked: UInt32?
    private var isPickInView: Bool { picked.flatMap { mac.windows[$0] }.map { $0.place != .desktop || !isAway($0) } ?? true }

    private var pressCount = 0

    /// A key of ours goes down. The number is for `willRun` and `hasRun`: a later one can run before this one.
    @discardableResult @MainActor func presses(_ raw: String) -> Int? {
        if isPaused || !mac.isPermitted { return nil } // Without the permission the program refuses it
        pressCount += 1
        if !raw.hasPrefix("list-") { isPutThere = true }
        begins(isPlain: true)
        overtakesPick()
        // One that is just starting may answer nothing for a while, and the program waits a moment for it
        let need = raw.hasPrefix("workspace") ? 0 : (acts.last { !$0.isOver }?.need ?? 0) + (mac.front.map(need) ?? 0) + (mac.front?.isStarting == true ? 200.ms : 0)
        let isBlind = mac.frontToTell != mac.toldFront || mac.clock.now - lastSurprise < 300.ms || mac.clock.now < heardAt || lastPick > lastCommand && (isRight == false || !isPickInView)
        if !Self.isClose(raw) { chosen = nil }
        acts.append(Act(what: .command(raw), at: mac.clock.now, isBlind: isBlind, need: need, seen: mac.keyWindow?.id, chosen: chosen, isSeenAway: mac.keyWindow.map(isAway) ?? false, row: row, isCalm: !isBlind && mac.clock.now - lastStep > 1500.ms + 10 * need))
        acts[acts.count - 1].press = pressCount
        if raw.hasPrefix("list-") { return pressCount }
        acts[acts.count - 1].isOnWallpaper = isOnWallpaper
        acts[acts.count - 1].isInFullscreen = mac.keyWindow.map { key in mac.spaces.values.contains { $0 === key } } ?? false
        isOnWallpaper = false
        // Until macOS says that an app is hidden, the program takes its windows for there, and may ask for one
        for app in mac.apps where app.isHidden && !app.isKnownToBeHidden { hidden[app.pid] = nil }
        lastCommand = mac.clock.now
        piece?.waits = need
        piece?.commands += 1
        piece?.lastCommand = raw
        // Some layouts and a maximized window follow the focus
        let isFocus = raw.hasPrefix("workspace") || raw.hasPrefix("focus")
        hasLastGone = raw.hasPrefix("workspace") || raw.hasPrefix("focus-monitor")
        if !isFocus || followsFocus { piece?.arranges += 1 }
        return pressCount
    }

    /// The press whose command this is. One that came from outside has no number, and then it is the first of these that waits.
    private func open(_ raw: String, _ press: Int?) -> [Int] {
        let open = acts.indices.filter { if case .command(raw) = acts[$0].what { acts[$0].result == nil } else { false } }
        return press.map { press in open.filter { acts[$0].press == press } } ?? open
    }

    /// Windows change their places when another one gets the focus.
    @MainActor private var followsFocus: Bool {
        func isStack(_ tiles: TilingContainer) -> Bool { tiles.layout == .accordion && tiles.children.count > 2 || tiles.children.contains { ($0 as? TilingContainer).map(isStack) ?? false } }
        return Workspace.all.contains { $0.isVisible && ($0.scrolls || isStack($0.rootTilingContainer)) || $0.allLeafWindowsRecursive.contains(where: \.isFullscreen) }
    }

    @MainActor private func willRun(_ raw: String, _ press: Int?) {
        adoptsFocus(for: raw)
        guard let index = open(raw, press).first, let display = display[current],
              let workspace = Workspace.all.first(where: { $0.name == current }) else { return }
        let window: UInt32? = if case .window(let id) = keys { id } else { nil }
        // One that has opened, and its app hasn't said anything about it yet
        let trees = inTrees(), known = Set(trees.map(\.window))
        // A new one can be there already, and nobody has seen it get the keys yet
        let isEmpty = keys == .desktop && mac.keyWindow == nil && !trees.contains { $0.workspace === workspace }
        let isKnown = index == 0 && !acts[0].isBlind && (window != nil || isEmpty) && !isRearranged
            && !openedAt.keys.contains { mac.windows[$0]?.isOnDesktop == true && !known.contains(tab(of: $0)) } && !isJustResumed && !isAnyonesGuess
            && !mac.apps.contains { $0.isHidden && !$0.isKnownToBeHidden } && mac.clock.now - lastLoss > 1000.ms
            && !toldToClose.contains { mac.clock.now - $0.value < 3000.ms && mac.windows[$0.key]?.isOnDesktop == true }
            && mac.clock.now - mac.spacesChangedAt > 1000.ms // A window goes into native fullscreen, and nobody has said so yet
            && window.map { mac.clock.now - tabAt[$0, default: -9000.ms] > 1500.ms || Window.get(byId: OpaqueWindowId(UInt64($0)))?.nodeWorkspace != nil } ?? true
            && window.map { mac.windows[$0].map { $0.isOnScreen && ($0.place == .desktop || mac.spaces[display] === $0) } ?? false } ?? true
        // Their keys before that have run, and nobody can see yet what came of it. Then it is for the window that the program has now
        if index > 0, let there = Workspace.all.first(where: { $0 === globalFocus.workspace }) {
            acts[index].look = directions.looks(raw, globalFocus.windowOrNil?.number, on: there, Self.display(of: there), isKnown: false)
        } else {
            acts[index].look = directions.looks(raw, window, on: workspace, display, isKnown: isKnown)
        }
    }

    /// If the judge can't say which window has the focus, it is the one that the engine takes it to be.
    @MainActor private func adoptsFocus(for raw: String) {
        guard keys == .open || keys == .other, !raw.hasPrefix("list-"), case .command(raw)? = acts.first?.what else { return }
        if Self.isClose(raw), acts[0].seen == nil { return } // The app in front has no window. Then it closes nothing, and changes nothing
        if isRearranged || isJustResumed { adoptWorkspace() }
        if globalFocus.workspace.name == current { (keys, wantedSince, hadKeys, takenAt) = (keys(of: globalFocus.windowOrNil?.number), mac.clock.now, false, nil) }
    }

    private var ranAt: Micro?
    /// Told to close by the command that runs.
    private var closing: [UInt32] = []
    /// When any command told it that. Until its app has answered, one can see it, and for the next command it has gone.
    private var toldToClose: [UInt32: Micro] = [:]
    /// When this tab came to the front.
    private var tabAt: [UInt32: Micro] = [:]
    /// The window that they have clicked, opened or changed the tab of, until their next command.
    private var chosen: UInt32?
    private var row = 0
    /// When something last happened on this Mac, apart from waiting.
    var lastStep: Micro = 0
    /// What has closed in each row.
    private var closedInRow: [Int: [UInt32]] = [:]

    /// The person does something. `closes`: with ⌘W, for example.
    func acts(closes window: UInt32? = nil, isClose: Bool = false) {
        if let window { closedInRow[row, default: []].append(window) } else if !isClose { row += 1 }
    }

    /// The windows in the trees, each as the tab that shows now. The one before that can be there too, and doesn't count.
    @MainActor private func inTrees() -> [(window: UInt32, workspace: Workspace)] {
        let all = Workspace.all.flatMap { workspace in workspace.allLeafWindowsRecursive.map { ($0.number, workspace) } }, numbers = Set(all.map(\.0))
        return all.compactMap { number, workspace in
            let now = tab(of: number)
            return now != number && numbers.contains(now) ? nil : (now, workspace)
        }
    }

    /// The body of a command has run.
    @MainActor private func hasRun(_ raw: String, _ press: Int?) {
        ranAt = mac.clock.now
        guard let index = open(raw, press).first else { return }
        acts[index].result = (globalFocus.workspace.name, globalFocus.windowOrNil?.number, mac.clock.now)
        learnColumns()
        (acts[index].closed, closing) = (closing, [])
        if raw.hasPrefix("move-node-to-workspace"), let target = Workspace.all.first(where: { $0.name == raw.split(separator: " ").last.map(String.init) }) {
            acts[index].sent = inTrees().filter { $0.workspace === target }.map(\.window).filter { homes[$0] != target.name }
        }
        if let look = acts[index].look {
            acts[index].arrived = Self.display(of: globalFocus.workspace)
            let own = look.window.map(tab)
            for (window, workspace) in inTrees() {
                if window == own { acts[index].home = Self.display(of: workspace) }
                // `swap` sends another one back
                if window == own || look.command.name == "swap" && workspace.name == look.workspace, let home = homes[window], home != workspace.name { acts[index].went[window] = workspace.name }
            }
        }
        goOn()
    }

    /// While it is paused, and for a moment after it was told to go on, keys go to the app in front. Later it has to listen.
    @MainActor private func hasIgnored(_ raw: String) {
        guard isPaused || isJustResumed, let index = acts.firstIndex(where: { if case .command(raw) = $0.what { $0.result == nil } else { false } }) else { return }
        acts.remove(at: index)
        goOn()
    }

    /// The program may have a window in mind that another tab has replaced, or that is gone or hidden, and nobody has said so yet.
    /// Then another one gets the keys, and only the program can say which.
    private func keys(of window: UInt32?) -> Keys {
        guard let window = window.map(tab) else { return .desktop }
        return gone.contains(window) || mac.windows[window]?.app.isHidden == true ? .open : .window(window)
    }

    /// The tab that is in front now, if it was one of a window with tabs.
    private func tab(of window: UInt32) -> UInt32 {
        var window = window
        while let tab = tabs[window] { window = tab }
        return window
    }

    @MainActor private func goOn() {
        while let act = acts.first, act.isOver {
            acts.removeFirst()
            doneAt = act.at
            switch act.what {
                case .command(let raw):
                    let before = current
                    ran(raw, act)
                    // The workspace that the app in fullscreen had come from doesn't count as one they were on
                    if act.isInFullscreen, current != before { previous = nil }
                    if acts.contains(where: \.isPick), let before = act.look?.window, let after = act.result?.window { directions.usesEither(before, after) }
                    // They were in that one for a moment only, on the way to the next
                    if let step, step.after == act.look?.window, act.at - step.at < 300.ms { directions.usesEither(step.before, step.after) }
                    step = if let before = act.look?.window, let after = act.result?.window, before != after { (before, after, act.at) } else { nil }
                case .goes(let window, let from):
                    guard let window, let home = homes[window] else {
                        // It has just opened, or was let go right after a key. Only the program can say where it is
                        if window != nil { isAnyonesGuess = true }
                        wants(window == nil ? .other : .open, since: act.at)
                        continue
                    }
                    // A command before that has sent it away, only nobody could see it yet
                    if home != from { piece?.isClickedLate = true; continue }
                    goes(to: home)
                    wants(.window(window), since: act.at)
                case .leaves: wants(.other, since: act.at)
                case .visits(let workspace):
                    goes(to: workspace)
                    let isEmpty = !homes.contains { $1 == workspace && mac.windows[$0].map { $0.place == .desktop && !$0.app.isHidden } == true }
                    wants(isEmpty && !isAnyonesGuess ? .desktop : .open, since: act.at)
                case .opens(let window):
                    if act.isBlind { isAnyonesGuess = true }
                    // A rule of theirs takes it to its workspace, and they go with it
                    if let name = ruled.removeValue(forKey: window) {
                        if name != current { places[window] = nil }
                        homes[window] = name
                        goes(to: name)
                    }
                    wants(act.isBlind ? .open : .window(window), since: act.at)
                case .drops(let window, let workspace):
                    if let workspace, homes[window] == workspace { continue }
                    forgetsHomes(of: [window])
                    guard let workspace else {
                        (isAnyonesGuess, isOtherDisplayOpen) = (true, true)
                        previous = nil
                        wants(.open, since: act.at)
                        continue
                    }
                    homes[window] = workspace
                    goes(to: workspace)
            }
        }
    }

    /// The window that their last key for one has picked, and when they pressed it.
    private var led: (window: UInt32, at: Micro)?

    /// The one that has the keys on the screen when they press, or the one that their keys before that lead to. It may well close none.
    private func judgeClosing(_ act: Act, _ raw: String) {
        if raw.contains("--quit-if-last-window") {
            for window in act.closed.compactMap({ mac.windows[$0] }) {
                let others = others[window.id] ?? []
                if window.app.hasEnded, !others.isEmpty { find(.quits, at: act.at, "\(window.app.name) quits with window \(window.id), and it still had \(others)") }
                if !window.app.hasEnded, others.isEmpty, act.isCalm, !window.app.traits.asksBeforeClosing { find(.quitsNot, at: act.at, "\(window.app.name) had only window \(window.id)") }
            }
        }
        // It may well do nothing, but not always
        if act.closed.isEmpty, act.isCalm, let seen = act.seen, mac.windows[seen]?.place != .closed { find(.closesNone, at: act.at, "window \(seen) stays") }
        var meant = Set([act.seen, act.chosen].compactMap { $0 }.flatMap { [$0, tab(of: $0)] })
        if case .window(let window) = keys { meant.insert(window) }
        // Right after a key that picks a window they mean that one, unless another one has opened since
        if let led, act.at - led.at < 1000.ms, !openedAt.values.contains(where: { $0 > led.at && $0 <= act.at }) { meant.formUnion([led.window, tab(of: led.window)]) }
        // This one has opened by itself a moment ago. Nobody reacts that fast, so they pressed for the one before it
        if let seen = act.seen, let opened = openedAt[seen], act.at - opened < 150.ms, let before = fronts.last(where: { $0.since < opened && $0.window != seen })?.window { meant.insert(before) }
        // Several presses, one after the other: for the next tab, if there is one. Else the program says which window is next
        let before = closedInRow[act.row, default: []].compactMap { mac.windows[$0] }, tabs = before.filter { $0.place == .closed }.compactMap { mac.tabAfter($0)?.id }
        meant.formUnion(tabs)
        closedInRow[act.row, default: []] += act.closed
        let isNext = act.isSeenAway || !before.isEmpty && tabs.isEmpty && before.allSatisfy { $0.place == .closed }
        for window in act.closed where !meant.contains(window) && !(isNext && homes[window] == current && openedAt[window, default: 0] < act.at) {
            find(.closes, at: act.at, "window \(window), which \(whenInFront(window, act.at)), is told to close, and the person had \(act.seen.map { "window \($0)" } ?? "none") in front (keys: \(keys))")
        }
    }

    @MainActor private func ran(_ raw: String, _ act: Act) {
        guard let result = act.result else { return }
        if Self.isClose(raw) { judgeClosing(act, raw) } else if raw.hasPrefix("focus") || raw.hasPrefix("workspace") { led = result.window.map { ($0, act.at) } }
        touchesShapes(raw, act)
        if let look = act.look, let arrived = act.arrived {
            times.counts[.directions, default: 0] += 1
            if let answers = look.answers {
                times.counts[.judged, default: 0] += 1
                if answers.contains(where: { $0.display != look.display }) { times.counts[.crossed, default: 0] += 1 }
            }
        }
        // Before its body ran they had already gone to another window by themselves
        let isOvertaken = acts.contains { $0.isPick && $0.at <= result.at }
        if let look = act.look, let arrived = act.arrived, let wrong = directions.ran(look, display: arrived, window: result.window, home: act.home), !isOvertaken {
            find(.direction, at: act.at, "`\(raw)` \(wrong)", isExcused: piece?.isHard ?? false)
        }
        let isEarly = act.at < lastRun
        if !raw.hasPrefix("workspace ") { lastRun = result.at }
        // It chooses no window and moves none to another workspace. The Finder may keep the keys
        let mayStayThere = act.isOnWallpaper && !raw.hasPrefix("workspace") && !raw.hasPrefix("focus") && act.sent.isEmpty && act.went.isEmpty
        if mayStayThere, acts.isEmpty { isOnWallpaper = true }
        if act.isBlind, !raw.hasPrefix("workspace ") {
            // It is about the window in front, and nobody can say which one the program took for that. The person sees what it did
            (isRearranged, isAnyonesGuess, isOrderOpen) = (true, true, true)
            places = [:]
            forgetsHomes(of: act.sent + act.went.keys)
            for window in act.closed.compactMap({ mac.windows[$0] }) where !window.app.traits.asksBeforeClosing {
                if let next = mac.tabAfter(window) { changesTab(window.id, next.id) }
            }
            piece?.isPlain = false
            goes(to: result.workspace)
            previous = nil
            return wants(.open, since: act.at, need: act.need)
        }
        let words = raw.split(separator: " ").map(String.init), window: UInt32? = if case .window(let id) = keys { id } else { nil }
        var keys = keys
        switch words[0] {
            // Between two displays the judge can say itself where it goes
            case _ where act.look?.command.mayCross == true && (act.look?.command.key != nil || mac.displays.count > 2 || words[0] != "focus-monitor"):
                crosses(act)
                goes(to: result.workspace)
                keys = .some
            case "workspace" where ["next", "prev"].contains(words[1]):
                goes(to: result.workspace)
                keys = .some
            case "workspace":
                // A window that had just opened comes along, or stays behind
                let isNewOne = openedAt.values.contains { $0 <= act.at && act.at - $0 < 300.ms }
                // Already there, in the window they chose last. From native fullscreen it goes back to the desktop
                if words[1] == current, keys != .open, window.map({ mac.windows[$0]?.place != .fullscreen }) ?? true {
                    // It overtakes the command before it, and that one may have been about to choose another window there
                    if isEarly || isNewOne { keys = .open }
                    break
                }
                goes(to: words[1])
                keys = isNewOne ? .open : .some
                if act.isBlind {
                    // Whether the app before that has brought its workspace along on another display, only the program can say
                    for info in globalUnsortedMonitorInfos where UInt32(info.monitorAppKitNsScreenScreensId) != display[current] {
                        shown[UInt32(info.monitorAppKitNsScreenScreensId)] = info.visibleWorkspace.name
                    }
                    previous = nil
                }
            case "workspace-back-and-forth":
                // From an app in fullscreen the desktop behind it comes back
                goes(to: act.isInFullscreen ? current : previous ?? result.workspace)
                keys = .some
            case "move-node-to-workspace":
                guard let window, let target = words.last else {
                    isOrderOpen = true
                    forgetsHomes(of: act.sent)
                    // Whichever window it is, the person goes with it
                    if keys != .desktop, words.contains("--focus-follows-window") { goes(to: result.workspace); keys = .open }
                    break
                }
                forgetsOrder(of: window)
                leavesHole(window)
                if homes[window].flatMap({ display[$0] }) != Workspace.all.first(where: { $0.name == target }).map(Self.display) { places[window] = nil }
                homes[window] = target
                piece?.moved.insert(window)
                if words.contains("--focus-follows-window") { goes(to: target) } else if target != current { keys = .some }
            case "focus-monitor":
                // Which displays there are now, only the engine knows
                guard let other = isRearranged ? result.workspace : shown.first(where: { $0.value != current })?.value else {
                    // With one display it is like the key for its workspace
                    if window.flatMap({ mac.windows[$0] })?.place == .fullscreen { keys = .some }
                    break
                }
                goes(to: other)
                keys = .some
            case "focus": if keys != .desktop { keys = .some }
            case "close":
                // If it closes nothing, the person sees that
                guard let window = act.closed.last, let fake = mac.windows[window] else { break }
                // It has a question first, and the person has to answer that. A key right after it was meant for the next window
                if fake.app.traits.asksBeforeClosing {
                    lastSurprise = max(lastSurprise, act.at)
                    piece?.arranges += 2 // The others take its place at once, and give it back when it stays
                    for index in acts.indices where acts[index].at - act.at < 300.ms { if case .command = acts[index].what { acts[index].isBlind = true } }
                    break
                }
                piece?.isPlain = false
                if let next = mac.tabAfter(fake) { return changesTab(window, next.id) }
                homes[window] = nil
                keys = .some
            case "layout", "move", "join-with":
                // In a kept layout with a place for each window it changes places with another one
                if words[0] == "move", Workspace.get(byName: current).keptRecipe != nil { isOrderOpen = true }
                guard let window else { isOrderOpen = true; break }
                places[window] = nil
                forgetsOrder(of: window)
            case "swap":
                // Inside the workspace. `DirectionJudge` only says between displays which one it is
                isOrderOpen = true
                if let window { places[window] = nil }
                if words.contains("--swap-focus") { keys = .some }
            case "resize", "fullscreen":
                if let window {
                    places[window] = nil
                    directions.touches(window)
                }
            default: break
        }
        // An earlier command may have sent it away since then
        let isStale = result.window.map { homes[$0] != current } ?? false
        if keys == .some { keys = result.workspace == current && !isStale ? self.keys(of: result.window) : .open }
        if mayStayThere { keys = .open }
        // The program may not know yet that a window there is back, for example of an app that was hidden
        if keys == .desktop, homes.contains(where: { $1 == current && mac.windows[$0]?.isOnScreen == true }) { keys = .open }
        wants(keys, since: act.at, need: act.need)
        // Not `globalFocus`: an old command that a newer one has overtaken still sees the focus it began with
        let shown = currentFocus.live.workspace.name
        if acts.isEmpty, !isAnyonesGuess, !act.isBlind, shown != current { find(.shown, at: act.at, "after \(raw) the engine is on workspace \(shown), not \(current)") }
    }

    /// These change no sizes. All others may, in every workspace that they have to do with.
    private static let harmless: Set<String> = ["workspace", "workspace-back-and-forth", "focus", "focus-monitor", "move-workspace-to-monitor", "move-mouse", "close"]

    @MainActor private func touchesShapes(_ raw: String, _ act: Act) {
        let name = raw.split(separator: " ").first.map(String.init) ?? ""
        if name.hasPrefix("list-") || Self.harmless.contains(name) { return }
        if let look = act.look, name == "swap", !act.isBlind {
            // Each of the two gets the place and the size of the other one
            guard let window = look.window, let other = act.went.keys.first(where: { $0 != window }) else { return shapes.swaps(in: look.workspace) }
            if act.went.count == 2 { return shapes.swaps(window, other) }
        }
        for window in act.sent + act.went.keys { shapes.touches(homes[window]) }
        for name in [current, act.look?.workspace, act.result?.workspace] + act.went.values.map(Optional.some) { shapes.touches(name) }
        if raw.hasPrefix("move-node-to-workspace") { shapes.touches(raw.split(separator: " ").last.map(String.init)) }
        // It may have been about any of those that are shown
        if act.look == nil || act.isBlind { for name in shown.values { shapes.touches(name) } }
    }

    /// A command that may lead to another display. The program has chosen that, and `DirectionJudge` has said whether it is the right one.
    @MainActor private func crosses(_ act: Act) {
        guard let look = act.look, let result = act.result else { return }
        if !look.command.name.hasPrefix("focus") { isOrderOpen = true }
        if ["move", "swap"].contains(look.command.name), let window = look.window { places[window] = nil }
        for (window, workspace) in act.went {
            leavesHole(window)
            places[window] = nil
            homes[window] = workspace
            piece?.moved.insert(window)
        }
        // The key back takes a window that floats to where it was
        let free = Set(Workspace.all.flatMap(\.allLeafWindowsRecursive).filter(\.isFloating).map { tab(of: $0.number) })
        for (window, frame) in directions.returned where free.contains(window) { places[window] = frame }
        guard let arrived = act.arrived, arrived != look.display else { return }
        if look.command.name == "move-workspace-to-monitor" {
            // Which one its display shows instead, only the program can say. Free windows have the same place on the other one, if they fit
            covered[look.workspace] = nil
            for (window, home) in homes where home == look.workspace { places[window] = nil }
            shown[look.display] = globalUnsortedMonitorInfos.first { UInt32($0.monitorAppKitNsScreenScreensId) == look.display }?.visibleWorkspace.name
            if let instead = shown[look.display] { piece?.workspaces.insert(instead) }
        } else if let known = shown[arrived], known != result.workspace, !isOtherDisplayOpen, !isRearranged {
            find(.shown, at: act.at, "display \(arrived) shows \(result.workspace), not \(known)")
        }
    }

    /// The person clicks this window, or picks its app in the Dock or with Cmd-Tab. Nil: the app has none.
    @MainActor func picks(_ window: UInt32?) { picks(.goes(window, from: window.flatMap { homes[$0] })) }

    /// ⌘`. The app has another window in front, and nobody has clicked it: until the app says so, and answers which one it is, the program can't know.
    @MainActor func cycles(to window: UInt32) {
        let isRace = mac.clock.now - lastCommand < 120.ms
        picks(window)
        guard let app = mac.windows[window]?.app else { return }
        // The app may just as well have got to what our key asked for only now
        if isRace { isAnyonesGuess = true; wants(.open, since: mac.clock.now) }
        heardAt = mac.clock.now + 10.ms + app.traits.comesAfter.upperBound + app.traits.tellsAfter.upperBound + app.need(3)
    }

    private var heardAt: Micro = 0

    /// The person goes to something that isn't managed.
    @MainActor func leaves() { picks(.leaves) }

    /// They click the wallpaper of this display. On another one they go to what it shows, on their own to the Finder.
    @MainActor func clicksWallpaper(of display: UInt32) {
        if !acts.isEmpty || isRearranged { (isAnyonesGuess, isOtherDisplayOpen) = (true, true) }
        defer { isOnWallpaper = true }
        guard !isPaused, let name = shown[display], name != current || isAnyonesGuess else { return leaves() }
        picks(.visits(name))
    }

    /// The last thing they chose. If it was on the display that has the focus, the Finder keeps the keys.
    private var isOnWallpaper = false

    @MainActor private func picks(_ what: Act.What) {
        begins(isPlain: true)
        overtakesPick()
        isOnWallpaper = false
        piece?.picks += 1
        if followsFocus { piece?.arranges += 1 }
        // It has to come, to say so, and to answer which window it has
        if case .goes(let window?, _) = what, let app = mac.windows[window]?.app { piece!.heardAfter = max(piece!.heardAfter, app.traits.comesAfter.upperBound + app.traits.tellsAfter.upperBound + app.need(3)) }
        lastPick = mac.clock.now
        chosen = if case .goes(let window, _) = what { window } else { nil }
        picked = if case .goes(let window, _) = what { window } else { nil }
        acts.append(Act(what: what, at: mac.clock.now))
        goOn()
    }

    /// An app comes to the front without the person. As long as the window they asked for isn't there, and for a second after the
    /// key, that is no reason to take them to another workspace. Everything else is followed, and so is a Space of its own.
    @MainActor func comesByItself(_ window: UInt32?) {
        let isHere = window.flatMap { homes[$0] } == current || window.map { mac.windows[$0]?.place == .fullscreen } == true
        if isHere || isRight == true && mac.clock.now - lastCommand > 1000.ms { picks(window) } else { begins(isPlain: true) }
        lastSurprise = mac.clock.now
    }

    /// Not if the program may still wait for this app, or can't have heard yet how things stand. Nor around the end of that second.
    func canSayWhoFollows(_ app: FakeApp) -> Bool {
        let now = mac.clock.now, need = mac.front?.need(3) ?? 0
        guard acts.isEmpty, let isRight, !app.isExpected else { return false }
        if !isRight { return now - wantedSince < 300.ms }
        if now - max(key.since, wantedSince) <= 300.ms + need { return false }
        if now - lastCommand > 1400.ms + need { return true }
        guard let window = app.mainWindow?.id, openedAt[window].map({ $0 < lastCommand - 300.ms }) ?? true else { return false }
        return now - lastCommand < 900.ms && hasLastGone && lastPick < lastCommand
    }

    /// The person clicks a window that should be gone by now. Right after a command it was only on its way out, and they
    /// are somewhere else already.
    @MainActor func clicksLate(_ window: UInt32) {
        if mac.clock.now - lastCommand >= 1000.ms { return picks(window) }
        begins(isPlain: true)
        piece?.isClickedLate = true
    }

    /// Around a second after a command, it is a matter of milliseconds whether a window that is on its way out is taken for one
    /// that was clicked. And if the person has gone somewhere since the command, it depends on what was still on its way.
    var canSayWhoIsClicked: Bool { acts.isEmpty && !((lastPick > lastCommand ? 0 : 800.ms) ... 1300.ms).contains(mac.clock.now - lastCommand) }

    /// A command is still bringing a window. If another one opens now, it is a race who gets the keys.
    var isBringing: Bool { !acts.isEmpty || isRight == false || mac.clock.now - lastCommand < 300.ms }

    /// New windows of apps that always open on the same workspace, and that one.
    private var ruled: [UInt32: String] = [:]

    /// A window opens, or comes back from the Dock. `isRace`: `isBringing` before that, because some are in front at once.
    @MainActor func opens(_ window: UInt32, isRace: Bool, isBack: Bool = false) {
        openedAt[window] = mac.clock.now
        ruled[window] = isBack ? nil : mac.windows[window].flatMap { mac.habits.sends[$0.app.name] }
        chosen = window
        cameOn[window] = isRace || isBack || isAnyonesGuess || isRearranged || ruled[window] != nil || !acts.isEmpty ? nil : current
        wants(mac.windows[window]?.app)
        begins(isPlain: false)
        overtakesPick()
        homes[window] = nil
        gone.remove(window)
        lastSurprise = mac.clock.now
        acts.append(Act(what: .opens(window), at: mac.clock.now, isBlind: isRace))
        goOn()
    }

    /// A dialog opens over the window that they are in. It stays where its app has put it.
    @MainActor func opensDialog(_ window: UInt32, at frame: CGRect, isRace: Bool) {
        let rule = mac.windows[window].flatMap { mac.habits.sends[$0.app.name] } ?? current, isHere = rule == current
        opens(window, isRace: isRace)
        if !isRace, isHere { places[window] = frame }
    }

    /// An app that they have started at that moment is in front now, and has no window yet. If they have gone on since, nobody can say who is to have the
    /// keys: it may be that app, or the window that they have gone to.
    @MainActor func hasStarted(since: Micro) {
        if lastCommand < since, lastPick < since, acts.isEmpty { return picks(nil) }
        begins(isPlain: true)
        lastSurprise = mac.clock.now
        isAnyonesGuess = true
        wants(.open, since: mac.clock.now)
    }

    /// The app in front ends, and it had no window. macOS has the next one in front, and only the program can say which window the person gets here.
    @MainActor func losesFront() {
        begins(isPlain: false)
        lastSurprise = mac.clock.now
        wants(.open, since: mac.clock.now)
    }

    /// The next app is there right after Command has gone up, as with Cmd-Tab. The program may follow it, or stay.
    func mayBeChosen() {
        begins(isPlain: false)
        lastSurprise = mac.clock.now
        (isAnyonesGuess, isOtherDisplayOpen, previous) = (true, true, nil)
        wants(.open, since: mac.clock.now)
    }

    /// Its first window shows, and somebody else is in front by then. The keys stay where they are, and so does the workspace.
    @MainActor func opensBehind(_ window: UInt32) {
        openedAt[window] = mac.clock.now
        begins(isPlain: false)
        homes[window] = nil
        lastSurprise = mac.clock.now
    }

    /// In our panel they have chosen another layout for this workspace, or that it keeps none. The keys stay where they are.
    func arranges(_ workspace: String) {
        begins(isPlain: false)
        piece?.arranges += 1
        isOrderOpen = true
        isPutThere = true
        for (window, home) in homes where home == workspace {
            places[window] = nil
            directions.touches(window)
            parked.remove(window) // Also what the row had out of view
        }
        shapes.touches(workspace)
    }

    /// In our panel they drag the card of this window onto a workspace. It goes there, and they stay where they are. If it had the keys, the program
    /// says which window has them next, but the workspace is the same.
    @MainActor func sendsCard(_ window: UInt32, to workspace: String) {
        begins(isPlain: false)
        piece?.arranges += 1
        if homes[window] == workspace { return }
        directions.touches(window)
        shapes.touches(homes[window])
        shapes.touches(workspace)
        forgetsOrder(of: window)
        leavesHole(window)
        parked.remove(window)
        if homes[window].flatMap({ display[$0] }) != Workspace.all.first(where: { $0.name == workspace }).map(Self.display) { places[window] = nil }
        homes[window] = workspace
        piece?.moved.insert(window)
        if keys == .window(window) { wants(.open, since: mac.clock.now) }
    }

    /// A setting that moves the windows of every workspace: the gaps between them.
    func changesSettings() {
        begins(isPlain: false)
        piece?.arranges += 1
        isPutThere = true
        for window in homes.keys {
            places[window] = nil
            directions.touches(window)
        }
        parked = []
        for name in Set(homes.values) { shapes.touches(name) }
    }

    /// The workspace that they are on.
    var workspace: String { current }

    /// Windows close, or go to the Dock. The workspace stays.
    @MainActor func loses(_ windows: [UInt32], isForAWhile: Bool = false) {
        if !isForAWhile { for window in windows { shapes.touches(homes[window]) } }
        gone.formUnion(windows)
        hides(windows)
        for window in windows { homes[window] = nil }
    }

    /// The person hides this app. One that is on its way to the front already comes all the same. And right after a command the
    /// program asks once more for an app that isn't in front, because macOS says only later that it is hidden.
    @MainActor func hides(_ app: FakeApp) {
        if !mac.habits.unhidesApps, acts.isEmpty, !app.isExpected, ranAt.map({ mac.clock.now - $0 > 300.ms }) ?? true { hidden[app.pid] = mac.clock.now }
        hides(app.windows.map(\.id))
    }

    /// The apps that stay hidden until the person wants them back.
    private var hidden: [Int32: Micro] = [:]

    func wants(_ app: FakeApp?) { if let app { hidden[app.pid] = nil } }

    /// The person wants a hidden app back. If it has windows on several workspaces, only the program can say which one they get.
    @MainActor func wants(back app: FakeApp) {
        wants(app)
        picks(app.mainWindow?.id)
        guard Set(app.windows.filter { $0.place == .desktop }.compactMap { homes[$0.id] }).count > 1 else { return }
        (isAnyonesGuess, isOtherDisplayOpen, previous) = (true, true, nil)
        wants(.open, since: mac.clock.now)
    }

    private func judgeHidden() {
        for (pid, since) in hidden where mac.app(pid)?.isHidden != true {
            hidden[pid] = nil
            find(.unhidden, "\(mac.app(pid)?.name ?? "\(pid)") after \((mac.clock.now - since) / 1000) ms")
        }
    }

    /// When windows last went out of sight without a command. It takes a moment until the program knows.
    private var lastLoss: Micro = -1_000_000

    @MainActor private func hides(_ windows: [UInt32]) {
        begins(isPlain: false)
        lastLoss = mac.clock.now
        // They had just gone to it, and nobody has seen its workspace yet
        if let picked, windows.contains(picked), !isPickInView { (isAnyonesGuess, isOtherDisplayOpen, previous) = (true, true, nil) }
        // It has opened and gone again before its app has told anybody of it. That app is in front, and more nobody can know
        if windows.contains(where: { mac.clock.now - openedAt[$0, default: -9000.ms] < 3000.ms && Window.get(byId: OpaqueWindowId(UInt64($0)))?.nodeWorkspace == nil }) {
            (isAnyonesGuess, isOtherDisplayOpen, previous) = (true, true, nil)
        }
        for window in windows { leavesHole(window) }
        if case .window(let window) = keys, windows.contains(window) { wants(.open, since: mac.clock.now) }
    }

    /// Without this window its workspace may cover less than it did, until it has been seen at rest again.
    private func leavesHole(_ window: UInt32) { if let home = homes[window] { covered[home] = nil } }

    /// Nobody but the program can say which window it has sent away.
    private func forgetsHomes(of windows: [UInt32]) {
        for window in windows {
            leavesHole(window)
            homes[window] = nil
            cameOn[window] = nil
        }
    }

    /// An app hangs, or does something wrong.
    func isDisturbedBy(_ app: FakeApp?) {
        hardUntilRest = true
        piece?.isHard = true
    }

    /// The app has not said that this tab shows now, and in the place of which. The program sees that at the next thing that happens.
    private var unheard: [UInt32: (old: UInt32, at: Micro)] = [:]

    /// `byItself`: nobody has pressed or clicked anything for it. `isHeard`: its app says so.
    func changesTab(_ old: UInt32, _ new: UInt32, byItself: Bool = false, isHeard: Bool = true) {
        begins(isPlain: false, isHeard: isHeard)
        if !isHeard { unheard[new] = (unheard.removeValue(forKey: old)?.old ?? old, mac.clock.now) }
        (lastSurprise, lastUpheaval) = (mac.clock.now, mac.clock.now)
        (tabs[new], tabs[old]) = (nil, new)
        tabAt[new] = mac.clock.now
        // They went on in that app while a shortcut of ours was still under way. Whichever comes last, nobody can complain
        if !byItself, !acts.isEmpty, !acts.contains(where: \.isPick) { (isAnyonesGuess, isOtherDisplayOpen) = (true, true) }
        if !byItself || chosen == old { chosen = new }
        directions.changesTab(old, new)
        shapes.shows(new, insteadOf: old)
        homes[new] = homes.removeValue(forKey: old)
        places[new] = places.removeValue(forKey: old)
        for name in order.keys where order[name]!.contains(old) { order[name] = order[name]!.filter { $0 != new }.map { $0 == old ? new : $0 } }
        if keys == .window(old) { wants(.window(new), since: mac.clock.now) }
    }

    /// The person drags it, or its app moves it. From now on that is its place.
    func moves(_ window: UInt32) {
        begins(isPlain: false)
        places[window] = nil
        directions.touches(window)
        piece?.moved.insert(window)
    }

    /// The window in their hand. Until they let it go, nothing is at rest. It is contested if something that the program had asked
    /// for before took it out of the hand.
    private var held: (window: UInt32, since: Micro, isContested: Bool)?

    func grabs(_ window: UInt32) {
        shapes.touches(homes[window])
        moves(window)
        held = (window, mac.clock.now, false)
    }

    /// They let it go on this display. It belongs to the workspace there, and there it may change places with another one.
    @MainActor func letsGo(of window: UInt32, on display: UInt32?) {
        let isOpen = held.map { lastCommand > $0.since || $0.isContested } ?? false
        held = nil
        moves(window)
        isOrderOpen = true
        for name in shown.values { shapes.touches(name) }
        lastDrop = mac.clock.now
        if isOpen {
            // The hand has not moved since they pressed the key, so the window may have stayed where it was, or not. And they are where it is
            homes[window] = nil
            (isAnyonesGuess, isOtherDisplayOpen) = (true, true)
            if keys == .window(window) { wants(.open, since: mac.clock.now) }
        } else if let display {
            drops(window, on: display)
        }
    }

    @MainActor private func drops(_ window: UInt32, on display: UInt32) {
        guard let now = shown[display] else { return }
        // Behind an app in fullscreen there is a desktop too, but they can't see it
        let isClear = acts.isEmpty && !isRearranged && mac.spaces[display] == nil
        acts.append(Act(what: .drops(window, on: isClear ? now : nil), at: mac.clock.now))
        goOn()
    }

    /// Just before that.
    func displaysChange() {
        disturbs()
        lastUpheaval = mac.clock.now
        if !isRearranged { (steady, hadFocus) = (Set(mac.displays.map(\.id)), []) }
        isRearranged = true
        // Also those that they are just going to
        hadFocus.insert(current)
        for act in acts { if case .command(let raw) = act.what, raw.hasPrefix("workspace "), let name = raw.split(separator: " ").last { hadFocus.insert(String(name)) } }
        places = [:]
    }

    /// And right after it.
    func displaysHaveChanged() { steady.formIntersection(mac.displays.map(\.id)) }

    /// The displays that were there all the time while others came or went, or changed their places.
    private var steady: Set<UInt32> = []
    /// The workspaces that the person has been on since then. One of them may have come to a display that is left, because its own went.
    private var hadFocus: Set<String> = []

    /// Anything else that windows may answer to. What the program knew of them may not be true any more.
    func disturbs() {
        begins(isPlain: false)
        asked = [:]
    }

    /// The screen is unlocked. Before that nobody could wait for anything.
    func unlocks() {
        disturbs()
        unlockedAt = mac.clock.now
        if isRight != true { wantedSince = unlockedAt }
        if takenAt != nil { takenAt = unlockedAt }
    }

    private var unlockedAt: Micro = 0

    func pauses() {
        begins(isPlain: false)
        isPaused = true
        acts = []
    }

    func resumes() {
        begins(isPlain: false)
        isPaused = false
        isJustResumed = true
        isPutThere = true
        previous = nil
        wants(.open, since: mac.clock.now)
    }

    /// The last thing it does may take two seconds.
    func quits() {
        isQuitTooSoon = lastUpheaval.map { mac.clock.now - $0 < 300.ms } ?? false
        begins(isPlain: false)
        acts = []
        longest = mac.main.longest
        hardAtQuit = Set(mac.apps.filter(isHard).map(\.pid))
    }

    private var longest: (time: Micro, what: String, at: Micro)?
    /// Another tab, or other displays. The program needs a moment to learn of that, and nobody quits it meanwhile.
    private var lastUpheaval: Micro?
    private var isQuitTooSoon = false
    /// Nobody can wait longer than that for them.
    private var hardAtQuit: Set<Int32> = []

    // MARK: - One piece, from rest to rest

    /// Everything from the first key to the next rest. A burst is one piece.
    private struct Piece {
        let since: Micro
        /// Only keys and clicks. Otherwise a hole can be nobody's fault.
        var isPlain: Bool
        var commands = 0, picks = 0
        /// Commands that change the frames of windows in view.
        var arranges = 0
        /// Those that were shown, or that somebody asked for.
        var workspaces: Set<String> = []
        var moved: Set<UInt32> = []
        var moments: [(from: Micro, to: Micro, screen: Screen)] = []
        var writes: [UInt32: (positions: Int, sizes: Int, useless: Int)] = [:]
        /// These windows were asked for something new, and their app made something else of it.
        var insists: Set<UInt32> = []
        var isHard = false
        /// The fingers have a row, or it is still on its way to where it comes to rest without them.
        var hasRowInHand = false
        /// In a row that scrolls and was in view.
        var columns: Set<UInt32> = []
        var isClickedLate = false
        /// An app that was picked may take this long until it is in front and macOS says so. Before that the program knows nothing.
        var heardAfter: Micro = 0
        /// What the last command has to wait for before it can run: the app in front has to say which window that is.
        var waits: Micro = 0
        var lastCommand = ""
        var lastAct: Micro
    }

    private var piece: Piece?
    private var hardUntilRest = false
    /// Covered points of each workspace when it was last seen at rest.
    private(set) var covered: [String: Grid]

    /// Now, when everything is at rest: what the windows of the workspaces in view cover.
    @MainActor static func covered(on mac: FakeMac) -> [String: Grid] {
        let screen = look(at: mac)
        return Dictionary(globalUnsortedMonitorInfos.compactMap { info in screen.displays[UInt32(info.monitorAppKitNsScreenScreensId)].map { (info.visibleWorkspace.name, $0.grid) } }) { $1 }
    }
    private var screenBefore: Screen?

    private func begins(isPlain: Bool, isHeard: Bool = true) {
        let now = mac.clock.now
        // Until it can be seen in the window list nothing helps
        if isHeard { unheard = unheard.filter { now - $0.value.at < 300.ms } }
        fingers.isMixed()
        if isPlain { fingers.acts() }
        if piece == nil {
            screenBefore = screen
            piece = Piece(since: now, isPlain: isPlain, lastAct: now)
            piece!.hasRowInHand = fingers.row != nil
            piece!.columns = Set(columns.keys)
            piece!.workspaces.formUnion(shown.values)
            screenSince = now
        }
        piece!.isPlain = piece!.isPlain && isPlain
        piece!.lastAct = now
        if hardUntilRest || mac.apps.contains(where: isHard) { piece!.isHard = true }
    }

    /// Nobody can wait for it.
    private func isHard(_ app: FakeApp) -> Bool { !mac.isPermitted || app.isHung && !app.isStarting || app.failures > 0 || app.ignoredActivations > 0 || app.need(1) > 140.ms }

    /// What the app itself may take until its windows are where they were sent: is the flag on, off with it, is it off, for each
    /// window a place and a size, and one request that was still on its way.
    private func need(_ app: FakeApp) -> Micro {
        app.need(4 + 2 * app.windows.count) + app.traits.draws * app.windows.count + app.traits.showsAfter.upperBound
    }

    private func need(_ window: UInt32) -> Micro { mac.windows[window].map { need($0.app) } ?? 0 }

    /// Nothing moves, nothing waits.
    @MainActor var isAtRest: Bool {
        mac.underWay == 0 && mac.main.openJobs.isEmpty && program.waiting.isEmpty && acts.isEmpty && held == nil && !mac.isLocked && !mac.isInMissionControl && mac.clock.now >= hoversUntil
            // The engine believes no list until half a second after it, and then it has to look once more
            && mac.missionControlEndedAt.map { mac.clock.now - $0 > 1000.ms } ?? true
            && mac.windows.values.allSatisfy { $0.settles < mac.clock.now }
            && mac.apps.allSatisfy { !$0.isHung && $0.openRequests == 0 && $0.thread.openJobs == 0 }
    }

    /// Between two steps. If everything is at rest, the piece is over.
    @MainActor func looksAround() {
        judgeCovers()
        judgeHold()
        endsQuietly()
        if piece != nil, isAtRest { rests() }
    }

    /// Everything is at rest, or at the end of a run should be.
    @MainActor private func rests() {
        endMoment()
        parked = Set(shownNow(Array(Self.columnsOutOfView())))
        for window in besides.keys.sorted() { finds(beside: window) }
        learnColumns()
        judgeLanding()
        if let piece, piece.isPlain, !isPaused { judge(piece); judgePointer(piece) }
        piece = nil
        (puts, restedOn) = ([], (display[current], mac.keyWindow?.id))
        hardUntilRest = false
        for window in asked.keys { asked[window]![isWanted(window)]?.isKnown = true }
        judgeRest()
        for (display, name) in shown { covered[name] = screen.displays[display]?.grid }
    }

    // MARK: - The pointer

    /// Where the program has put it since everything was at rest, and what had the focus then.
    private var puts: [CGPoint] = []
    private var restedOn: (display: UInt32?, window: UInt32?) = (nil, nil)

    func pointerWasPut(at point: CGPoint) {
        puts.append(point)
        isPutThere = true
    }

    /// The window that the pointer has moved into, for a focus that follows it.
    private var entered: UInt32?
    /// Since then a command has run, a button was let go, a row has passed below it, or the program itself has moved it. What is below it now was
    /// put there, and nobody has chosen that. So a small movement in it changes nothing.
    private(set) var isPutThere = true
    func putsBelowPointer() { isPutThere = true }

    /// The pointer has come to a picture beside a row. The program waits for a moment whether it rests there.
    private var hoversUntil: Micro = 0

    /// Everything is at rest, and the person moves the pointer to this point. How long it takes until the program can have followed it.
    @MainActor func pointerMoves(to point: CGPoint) -> Micro {
        guard mac.habits.focusFollowsPointer, !isPaused, mac.isPermitted, !mac.isLocked, !mac.isInMissionControl else { return 0 }
        if isPutThere { entered = mac.window(at: mac.hand.at)?.id }
        isPutThere = false
        guard let window = mac.window(at: point) else {
            // A picture beside the row, once the pointer rests there
            guard let view = mac.rowView(at: point), view.window != entered.map(tab), let app = mac.windows[view.window]?.app else { return 100.ms }
            entered = view.window
            picks(view.window)
            hoversUntil = mac.clock.now + 150.ms
            needBefore += 220.ms + app.need(2) + (mac.front?.need(3) ?? 0)
            return 520.ms + app.need(2) + (mac.front?.need(3) ?? 0)
        }
        // It asks the app whose window is there, every free window in front of it for its frame, and the app in front
        let free = Workspace.all.filter(\.isVisible).flatMap(\.floatingWindows).compactMap { mac.windows[$0.number]?.app.need(2) }.reduce(0, +)
        let need = 60.ms + window.app.need(2) + free + (mac.front?.need(3) ?? 0)
        if window.id != entered.map(tab) {
            entered = window.id
            picks(window.id)
            needBefore += need
        }
        return 300.ms + need
    }

    /// After keys. A click has the pointer where it is right already, and so have fingers that move a row. With another key right behind it, the window
    /// may have gone on.
    @MainActor private func judgePointer(_ piece: Piece) {
        guard mac.habits.pointerFollows != .nothing, piece.commands > 0, piece.picks == 0, !piece.hasRowInHand, mac.handMovedAt < piece.since, !isRearranged, let own = display[current], let before = restedOn.display else { return }
        let hand = mac.hand.at, isDisplay = mac.habits.pointerFollows == .display, isSwitch = piece.lastCommand.hasPrefix("workspace") // Also `workspace-back-and-forth`
        func text(_ point: CGPoint) -> String { "\(Int(point.x)),\(Int(point.y))" }
        // A workspace that comes on the same display leaves it where it is, and so does everything else that stays there
        if piece.commands == 1, own == before, isDisplay || isSwitch, let put = puts.last {
            return find(.pointer, at: piece.since, "it goes to \(text(put)) after `\(piece.lastCommand)`, and the focus stays on display \(own)", isExcused: piece.isHard)
        }
        if isDisplay {
            guard own != before, let frame = mac.displays.first(where: { $0.id == own })?.frame, !frame.contains(hand) else { return }
            find(.pointer, at: piece.since, "it is at \(text(hand)) after `\(piece.lastCommand)`, and the focus on display \(own)", isExcused: piece.isHard)
        } else if piece.commands == 1, !isSwitch || own != before, let window = mac.keyWindow, window.id != restedOn.window, window.isOnScreen, window.place == .desktop, isRight == true, homes[window.id] == current, !isAway(window) {
            if window.shown.insetBy(dx: -2, dy: -2).contains(hand) { return }
            find(.pointer, at: piece.since, "it is at \(text(hand)) after `\(piece.lastCommand)`, and window \(window.id) has the focus at \(Self.text(window.shown))", isExcused: piece.isHard)
        }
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
        /// `isCut`: by macOS, right after it has come from another display. The program can only see that and ask again.
        struct Row { let window: UInt32; let frame: CGRect; var isCut = false }
        var displays: [UInt32: Display] = [:]
        /// Front to back.
        var rows: [Row] = []
    }

    /// The last place and size that a window was asked for.
    private struct Asked {
        var origin: CGPoint?, size: CGSize?
        /// Its app has made something else of it.
        var isRefused = false
        /// It has come to rest like that, so the program can know.
        var isKnown = false
    }

    /// For each window, in view and out of view: in its corner is another thing.
    private var asked: [UInt32: [Bool: Asked]] = [:]

    private var screen: Screen
    private var screenSince: Micro = 0

    private static func look(at mac: FakeMac) -> Screen {
        var screen = Screen()
        screen.rows = mac.stacked.filter(\.isOnScreen).map { Screen.Row(window: $0.id, frame: $0.shown, isCut: $0.claims != nil) }
        for display in mac.displays {
            var grid = Grid()
            let isCovered = mac.covers[display.id] != nil || mac.spaces[display.id] != nil || mac.isLocked || mac.isInMissionControl
            if isCovered { grid = .full } else {
                for row in screen.rows where mac.habits.hasSeparateSpaces != true || mac.displays(showing: row.frame).contains(display) { grid.add(row.frame, in: display.area) }
            }
            screen.displays[display.id] = Screen.Display(grid: grid, isCovered: isCovered)
        }
        return screen
    }

    func screenChanged() {
        endMoment()
        screen = Self.look(at: mac)
        judgeHidden()
        judgeColumns()
        judgePictures()
        fingers.looks(need, isAway: isAway)
    }

    // MARK: - Pictures beside a row

    /// What isn't as promised, since when, and how long it may be so.
    private var wrongPictures: [String: (since: Micro, limit: Micro)] = [:]

    /// At any moment: only with the permission, on the display of the row and nowhere else, only while the row is on the screen, and not beside the window
    /// itself, once that is there.
    private func judgePictures() {
        var wrong: [String: Micro] = [:]
        for view in mac.rowViews.values.sorted(by: { $0.window < $1.window }) {
            let name = "that of window \(view.window)", on = mac.displays.filter { $0.frame.intersects(view.part) }
            if !mac.habits.allowsPictures { wrong["\(name), and nobody has allowed it to take pictures"] = 0 }
            // The program hears a bit later that displays have changed
            if on.count != 1 || !on[0].frame.contains(view.part) { wrong["\(name) lies on \(on.count == 1 ? "no display with all of it" : "\(on.count) displays")"] = isRearranged ? 1000.ms : 0 }
            if isPaused || mac.isLocked { wrong["\(name), and the program is \(isPaused ? "paused" : "behind the lock screen")"] = 100.ms }
            // Until the program has heard that the window is gone, or has planned the switch
            guard let fake = mac.windows[view.window], fake.isOnScreen, fake.place == .desktop else { wrong["\(name), which isn't on the desktop any more"] = 2000.ms; continue }
            let own = columns[view.window]
            if own == nil || !isRearranged && !on.contains(where: { $0.id == own }) { wrong["\(name), and \(own == nil ? "no row in view has it" : "its row is on another display")"] = 150.ms + (isRearranged ? 1000.ms : 0) }
            // It stays below the window until that has been seen there. And where the window covers all of it, nobody sees it
            if !isAway(fake), !fake.shown.contains(view.part), abs(fake.shown.minX - view.frame.minX) > 40 || abs(fake.shown.minY - view.frame.minY) > 60, !on.contains(where: { screen.displays[$0.id]?.isCovered == true }) {
                wrong["\(name), and the window itself is in view at another place"] = 250.ms + 2 * need(view.window)
            }
        }
        let now = mac.clock.now
        for (what, (since, limit)) in wrongPictures where wrong[what] == nil { if now - since > limit { find(.picture, at: since, "\(what), for \((now - since) / 1000) ms") } }
        wrongPictures = wrong.reduce(into: [:]) { all, new in all[new.key] = (wrongPictures[new.key]?.since ?? now, new.value) }
        for (what, limit) in wrong where limit == 0 { find(.picture, at: now, what); wrongPictures[what] = nil }
    }

    /// Everything is at rest: each picture stands exactly where the row has its window, in its size, and is fresh. And the window isn't there itself.
    @MainActor private func judgePicturesAtRest() {
        let now = mac.clock.now
        for (what, (since, limit)) in wrongPictures.sorted(by: { $0.key < $1.key }) where now - since > limit {
            find(.picture, at: since, "\(what), for \((now - since) / 1000) ms, and it is still up")
            wrongPictures[what] = (now, limit)
        }
        // Its app may say something else (`cutsSizesFor`), but this is the size that everybody sees
        let rows = mac.displays.compactMap { RestingRow(on: $0.id) }
        for view in mac.rowViews.values.sorted(by: { $0.window < $1.window }) {
            guard let row = rows.first(where: { $0.frames[view.window] != nil }), let fake = mac.windows[view.window], fingers.row?.end != nil || fingers.row == nil else { continue }
            let frame = row.frames[view.window]!, name = "that of window \(view.window)"
            if !isAway(fake) { find(.picture, "\(name) is up at \(Self.text(view.part)), and the window itself is there at \(Self.text(fake.shown))") }
            if abs(view.frame.minX - frame.minX) > 2 || abs(view.frame.minY - frame.minY) > 2 { find(.picture, "\(name) stands at \(Self.text(view.frame)), and the row has it at \(Self.text(frame))") }
            if abs(view.frame.width - fake.shown.width) > 2 || abs(view.frame.height - fake.shown.height) > 2 { find(.picture, "\(name) is \(Self.text(view.frame)), and the window is \(Int(fake.shown.width))x\(Int(fake.shown.height))") }
            if abs(view.size.width - fake.shown.width) > 2 || abs(view.size.height - fake.shown.height) > 2 { find(.picture, "\(name) shows it \(Int(view.size.width))x\(Int(view.size.height)), and it is \(Int(fake.shown.width))x\(Int(fake.shown.height))") }
            if now - view.takenAt > 1000.ms { find(.picture, "\(name) is \((now - view.takenAt) / 1000) ms old") }
        }
    }

    /// The program may fill a strip of this row that no window can fill.
    @MainActor private func hasPictures(for workspace: Workspace) -> Bool {
        mac.habits.allowsPictures && SwitchMotion.style != .off && !workspace.rootTilingContainer.allLeafWindowsRecursive.contains { mac.windows[$0.number]?.app.traits.refusesPictures ?? true }
    }

    // MARK: - Fingers on a row

    /// The windows of the scrolling workspaces that are shown, and their displays.
    private var columns: [UInt32: UInt32] = [:]
    /// Seen on another display since then.
    private var besides: [UInt32: (since: Micro, display: UInt32, frame: CGRect)] = [:]

    /// Those that were in sight on another display when they got this one, and have not come to it yet.
    private var travellers: Set<UInt32> = []

    @MainActor private func learnColumns() {
        let old = columns
        columns = FramePlan.make([:], held: nil, paused: false).displays.reduce(into: [:]) { columns, display in
            for window in (display.strip ?? [:]).keys { columns[window] = display.id }
        }
        piece?.columns.formUnion(columns.keys)
        travellers = travellers.filter { columns[$0] == old[$0] }
        for (window, own) in columns where old[window] != own {
            if let fake = mac.windows[window], fake.isOnScreen, !isAway(fake), mac.display(with: fake.shown) != own { travellers.insert(window) }
        }
    }

    /// At any moment. Nobody has put them there, unlike a free window.
    private func judgeColumns() {
        for (window, own) in columns {
            if travellers.contains(window), let fake = mac.windows[window], !fake.isOnScreen || isAway(fake) || mac.display(with: fake.shown) == own { travellers.remove(window) }
            guard let fake = mac.windows[window], fake.isOnScreen, fake.place == .desktop, !travellers.contains(window), !isAway(fake), !isRearranged, !isPaused, longest == nil, held?.window != window, piece?.moved.contains(window) != true,
                  // macOS cuts it off at the edge as long as most of it is here
                  mac.habits.hasSeparateSpaces == false || mac.display(with: fake.shown) != own,
                  // Some apps put their windows lower than they were asked to, and nobody can keep them from that
                  case let seen = fake.shown.offsetBy(dx: -fake.app.traits.shift.x, dy: -fake.app.traits.shift.y),
                  let other = mac.displays(showing: seen).first(where: { $0.id != own && min($0.area.intersection(seen).width, $0.area.intersection(seen).height) > 10 }),
                  !(screen.displays[other.id]?.isCovered ?? false)
            else { finds(beside: window); continue }
            // After it wakes, macOS takes some out of their corners
            if mac.pulled[window] == fake.shown { continue }
            if besides[window] == nil { besides[window] = (mac.clock.now, other.id, fake.shown) }
        }
    }

    private func finds(beside window: UInt32) {
        guard let seen = besides.removeValue(forKey: window), let own = columns[window] else { return }
        // It comes with the size that it had, and the new one right after that
        let fake = mac.windows[window], app = fake?.app
        let limit = fake?.shown.size != seen.frame.size ? Limit.slack + (app.map { $0.need(4) + $0.traits.draws + $0.traits.showsAfter.upperBound + $0.traits.resizesAfter.upperBound } ?? 0) : 2.ms
        if mac.clock.now - seen.since <= limit { return }
        find(.beside, at: seen.since, "window \(window) of display \(own) on display \(seen.display) at \(Self.text(seen.frame)), \((mac.clock.now - seen.since) / 1000) ms", isExcused: piece?.isHard ?? false)
    }

    /// The row must take the fingers when nothing else is going on.
    private var mustTake = false

    /// Three fingers begin to go sideways, with the pointer on this display.
    @MainActor func touches(_ display: UInt32?) {
        fingers.isOver()
        way = 0
        pans.append(mac.clock.now)
        touched = display
        mustTake = isAtRest && !isPaused && display.map { mac.covers[$0] == nil && mac.spaces[$0] == nil && PanJudge.strip(on: $0) != nil } ?? false
        begins(isPlain: false, isHeard: false)
        isPutThere = true
    }

    private var touched: UInt32?
    private var pans: [Micro] = []
    private var lastDrop: Micro?

    @MainActor func hears(_ touch: FingersOnMac.Touch, isOnRow: Bool) {
        switch touch {
            case .began:
                if isOnRow, let touched {
                    fingers.begins(on: touched, keys: mac.keyWindow?.id)
                    // A command from before is still to come, or what the mouse has just let go of
                    let isBusy = !acts.isEmpty || lastDrop.map { mac.clock.now - $0 < 1000.ms } ?? false
                    if isBusy || mac.clock.now - lastPick < 400.ms + (mac.front?.need(3) ?? 0) { fingers.isMixed() }
                } else if mustTake { find(.fingers, "the row on display \(touched ?? 0) doesn't take the fingers") }
            case .moved where isOnRow && fingers.row == nil:
                // It was busy, and now it goes along
                if let touched { fingers.begins(on: touched, keys: mac.keyWindow?.id, at: way) }
                fingers.isMixed()
            case .moved, .lifted:
                guard !isOnRow, let row = fingers.row, !row.isLost, !row.isQuiet else { break }
                if !row.isMixed { find(.fingers, "the row on display \(row.display) is taken out of their hand") }
                fingers.isTaken()
            case .cancelled: break
        }
    }

    private var way: CGFloat = 0

    func fingersMove(to x: CGFloat) {
        way = x
        fingers.moves(to: x)
        fingers.looks(need, isAway: isAway)
    }

    /// The row gets the focus, also on another display, unless hardly anything has happened.
    @MainActor func lifts(x: CGFloat, speed: CGFloat) {
        guard let row = fingers.row, !row.isLost, !row.isQuiet else { return }
        if let empty = row.empty, !row.isMixed { find(.fingers, at: empty.at, "display \(row.display) is all but empty for \(empty.time / 1000) ms while they have its row", isExcused: piece?.isHard ?? false) }
        judgeFollowing(row)
        fingers.ends(x: x, speed: speed)
        if abs(x - row.start) < 3, abs(speed) < 250 { return }
        if !acts.isEmpty || row.isMixed { (isAnyonesGuess, isOtherDisplayOpen) = (true, true) }
        lastPick = mac.clock.now
        picked = nil
        goes(to: row.workspace)
        wants(.open, since: mac.clock.now)
    }

    private func judgeFollowing(_ row: PanJudge.Row) {
        guard let worst = row.worst, !row.isMixed else { return }
        // Another program has set the flag again meanwhile, and the window slides. The next ones have to wait for that
        let isSurprised = (mac.windows[worst.window]?.surprisedAt).map { worst.at - $0 < 1000.ms } ?? false
        find(.fingers, at: worst.at, "\(worst.window == 0 ? "the row in pictures" : "window \(worst.window)") is \(Int(worst.by)) points away from where they have it", isExcused: piece?.isHard ?? false || isSurprised)
    }

    /// Everything is at rest, and nothing else has happened since they were lifted.
    @MainActor private func judgeLanding() {
        guard let row = fingers.row, let end = row.end else { return }
        fingers.isOver()
        guard !row.isMixed, !row.isLost, let (workspace, frames) = PanJudge.strip(on: row.display), workspace.name == row.workspace, Set(frames.keys) == Set(row.frames.keys), let first = row.columns.first else { return }
        let gone = frames[first]!.minX - row.frames[first]!.minX, isExcused = piece?.isHard ?? false
        if abs(end.x) < 3, abs(end.speed) < 250 {
            if abs(gone) > 2 { find(.fingers, at: end.at, "nobody has moved it, and the row is \(Int(gone)) points away from where it was", isExcused: isExcused) }
            return
        }
        // The keyboard always brings a column in line with a side of the display, or leaves the row where it is. A column stands in the middle
        // if it is the only one, or if beside another display the others can't fill this one
        let isMiddle = Set(frames.values.map { Int($0.minX) }).count == 1 || mac.displays.count > 1
        let edges = frames.values.flatMap { [abs($0.minX - row.area.minX), abs($0.maxX - row.area.maxX)] + (isMiddle ? [abs($0.midX - row.area.midX)] : []) }
        if abs(gone) > 2, (edges.min() ?? 0) > 2 { find(.fingers, at: end.at, "the row stops between two places, \(Int(edges.min()!)) points beside the nearest one", isExcused: isExcused) }
        // It goes on a little as if thrown, and then to the nearest place: never farther from there than the width of a column
        // From beyond its end it comes back in any case
        let (least, most) = row.ends, room = least <= most ? least ... most : 0 ... 0
        let thrown = row.shift(end.x + end.speed * 0.15).clamped(to: room), widest = frames.values.map(\.width).max() ?? 0, away = max(thrown.lowerBound - gone, gone - thrown.upperBound)
        if away > widest + 2 + row.slack { find(.fingers, at: end.at, "the row stops \(Int(away)) points away from where they have thrown it", isExcused: isExcused) }
        // A quick swipe goes on by one at least: the row does, or the focus in it
        guard abs(end.speed) >= 250, end.x * end.speed > 0, let before = row.focus.flatMap(row.columns.firstIndex), let now = workspace.rootTilingContainer.mostRecentWindowRecursive.flatMap({ row.columns.firstIndex(of: $0.number) }) else { return }
        let side: CGFloat = end.x < 0 ? -1 : 1, isLast = side < 0 ? row.frames[row.columns[before]]!.maxX >= row.frames.values.map(\.maxX).max()! - 2 : row.frames[row.columns[before]]!.minX <= row.frames.values.map(\.minX).min()! + 2
        let hasGone = gone * side > 2, hasFocusGone = CGFloat(before - now) * side > 0
        if !hasGone, !hasFocusGone, !isLast { find(.fingers, at: end.at, "a swipe with \(Int(end.speed)) points a second, and the row and its focus stay where they were", isExcused: isExcused) }
        let back = least > most ? gone : min(max(0, least), most)
        if (gone - back) * side < -2 { find(.fingers, at: end.at, "a swipe with \(Int(end.speed)) points a second, and the row goes \(Int(abs(gone))) points the other way", isExcused: isExcused) }
    }

    /// When the covers began that have been found already.
    private var covers: Set<Micro> = []

    /// Pictures that the fingers have hide what somebody may want to click or type into. So they go soon after the fingers have said something last, and
    /// after anything else that is done.
    private func judgeHold() {
        for display in mac.rowShifts.keys.sorted() {
            guard let cover = mac.covers[display], !covers.contains(cover.since) else { continue }
            let row = fingers.row.flatMap { $0.display == display ? $0 : nil }, since = max(cover.since, row?.way.last?.at ?? 0)
            // The engine lets go 1.5 s after the last word, and hears that a key was pressed with the next picture
            let what: String? = if mac.clock.now - since > 2200.ms { "after the last word of the fingers" }
                else if let actedAt = row?.actedAt, mac.clock.now - max(actedAt, cover.since) > 700.ms { "after something else was done" }
                else { nil }
            guard let what else { continue }
            covers.insert(cover.since)
            find(.cover, at: since, "the row in pictures stays on display \(display) \(what)")
        }
    }

    /// The fingers haven't said a word for a second and a half, and the engine has let go of the pictures, so that what lies below can be clicked and typed into. It
    /// is as if they had been lifted, and what they do after that comes to nothing.
    @MainActor private func endsQuietly() {
        guard let row = fingers.row, row.pictures != nil, row.end == nil, !row.isLost, row.actedAt == nil, mac.rowShifts[row.display] == nil, let last = row.way.last, mac.clock.now - last.at > 1400.ms else { return }
        lifts(x: last.x + row.start, speed: 0)
        fingers.isQuiet()
    }

    private func judgeCovers() {
        for (id, cover) in mac.covers where mac.rowShifts[id] == nil && mac.clock.now - cover.since > 4500.ms && covers.insert(cover.since).inserted { find(.cover, at: cover.since, "on display \(id)") }
    }

    private func endMoment() {
        let now = mac.clock.now
        if now > screenSince { piece?.moments.append((screenSince, now, screen)) }
        screenSince = now
    }

    /// Windows that the program has sent out of view. A free one comes back with all of it on the display.
    private var sentAway: Set<UInt32> = []

    @MainActor private func inFull(_ place: CGRect, on workspace: Workspace) -> CGPoint {
        guard let display = mac.displays.first(where: { $0.id == Self.display(of: workspace) }) else { return place.origin }
        return CGPoint(x: max(display.frame.minX, min(place.minX, display.frame.maxX - place.width)), y: max(display.area.minY, min(place.minY, display.frame.maxY - place.height)))
    }

    func wrote(_ window: FakeWindow, _ write: FakeMac.Write) {
        guard piece != nil else { return }
        if let row = fingers.row, row.end == nil, !row.isLost, !row.isMixed, let pictures = row.pictures, mac.rowShifts[row.display] != nil, row.frames[window.id] != nil, mac.clock.now - pictures.since > 50.ms + need(window.id) {
            find(.fingers, "window \(window.id) is asked for another place while they have pictures of its row")
        }
        if held?.window == window.id { held!.isContested = true }
        var count = piece!.writes[window.id] ?? (0, 0, 0)
        let isInView = isWanted(window.id), isRefused: Bool
        var ask = asked[window.id]?[isInView] ?? Asked()
        switch write {
            case .position(let position):
                count.positions += 1
                let taken = window.app.place(position, window.own.size)
                if taken == window.own.origin { count.useless += 1 }
                if isAway(CGRect(origin: taken, size: window.own.size), window.id) { sentAway.insert(window.id) }
                isRefused = taken != position
                if ask.origin != position { ask = Asked(origin: position) }
            case .size(let size):
                count.sizes += 1
                let taken = window.app.size(size)
                if taken == window.own.size { count.useless += 1 }
                isRefused = taken != size
                if ask.size != size { ask = Asked(origin: ask.origin, size: size, isRefused: ask.size == nil && ask.isRefused) }
        }
        piece!.writes[window.id] = count
        if isRefused {
            ask.isRefused = true
            if !ask.isKnown { piece!.insists.insert(window.id) }
        }
        asked[window.id, default: [:]][isInView] = ask
    }

    // MARK: - The keyboard

    private var wantedSince: Micro = 0
    /// What the command has to ask before, and for macOS to slide away from a window in native fullscreen.
    private var needBefore: Micro = 0
    /// Which window has the keys, and since when.
    private var key: (window: UInt32?, since: Micro) = (nil, 0) { didSet { fronts.append(key) } }
    private var fronts: [(window: UInt32?, since: Micro)] = []

    /// When this window had the keys, as seen from a press.
    private func whenInFront(_ window: UInt32, _ press: Micro) -> String {
        if let after = fronts.first(where: { $0.window == window && $0.since > press }) { return "came to the front \((after.since - press) / 1000) ms after the press" }
        guard let index = fronts.lastIndex(where: { $0.window == window }) else { return "never had the keys" }
        return "was in front until \((press - (index + 1 < fronts.count ? fronts[index + 1].since : press)) / 1000) ms before the press"
    }
    /// The right window has had the keys since the person asked.
    private var hadKeys = false
    private var takenAt: Micro?

    private var isRight: Bool? {
        switch keys {
            // Once the program has closed it, only the program can say which one is next
            case .window(let window): mac.windows[window]?.place == .closed ? nil : mac.keyWindow?.id == window
            case .desktop: mac.keyWindow == nil
            case .other: mac.keyWindow == nil && !mac.isProgramInFront
            case .some, .open: nil
        }
    }

    func keysChanged() {
        if mac.keyWindow?.id != key.window { key = (mac.keyWindow?.id, mac.clock.now) }
        judgeKeys()
    }

    private func judgeKeys() {
        guard let isRight, !isPaused, acts.isEmpty else { return }
        let now = mac.clock.now
        if isRight {
            // It may have had them before anybody could say that it is the right one
            if !hadKeys { late(until: max(key.since, wantedSince)) }
            if let takenAt, now > takenAt { taken(from: takenAt, to: now) }
            hadKeys = true
            takenAt = nil
        } else if hadKeys, takenAt == nil {
            takenAt = now
        }
    }

    /// What the app may take to come to the front: its window is raised behind everything else it was asked for.
    private var needForKeys: Micro {
        // The program can only ask again, and look whether it has come
        guard case .window(let window) = keys, let app = mac.windows[window]?.app else { return needBefore + 2 * mac.habits.losesProgramFor }
        return needBefore + app.need(5 + 2 * app.windows.count) + app.traits.draws * app.windows.count + app.traits.comesAfter.upperBound + app.traits.opensAfter.upperBound
    }

    private func late(until now: Micro) {
        let time = now - wantedSince, limit = Limit.keys + needForKeys
        if let piece, piece.commands == 1, piece.picks == 0, !piece.isHard { times.keys.append(time) }
        if time > limit { find(.keysLate, at: wantedSince, "\(name(keys)) after \(time / 1000) ms, and \(limit / 1000) would do", isExcused: piece?.isHard ?? false) }
    }

    private func taken(from: Micro, to: Micro) {
        if piece?.isClickedLate == true { return } // The person did that
        if piece?.isHard == false { times.taken.append(to - from) }
        if to - from > Limit.old + Limit.slack + needForKeys { find(.keysTaken, at: from, "\(name(keys)), back after \((to - from) / 1000) ms", isExcused: piece?.isHard ?? false) }
    }

    private func name(_ keys: Keys) -> String {
        switch keys {
            case .window(let window): "window \(window)"
            case .desktop: "the empty desktop"
            case .other: "the other program"
            case .some: "some window"
            case .open: "anything"
        }
    }

    // MARK: - Judging a piece

    private func judge(_ piece: Piece) {
        let end = Dictionary(screen.rows.map { ($0.window, $0.frame) }) { $1 }
        let atStart = Set(screenBefore?.rows.filter { !isAway($0.frame, $0.window) }.map(\.window) ?? [])
        // Windows that were not in view, and now should be
        let new = end.filter { isWanted($0.key) && !atStart.contains($0.key) && !isAway($0.value, $0.key) }
        // While windows change their sizes there is a hole between a fast app and a slow one
        if piece.arranges == 0 { judgeBare(piece, isExcused: piece.isHard || end.keys.contains { isWanted($0) && need($0) > Limit.old }) }
        judgeTracks(piece)
        judgeGlides(piece)
        judgeChange(piece, new)
        for (window, writes) in piece.writes.sorted(by: { $0.key < $1.key }) {
            // An app that insists on something else is asked for the place, the size, the size once more and the place again. The
            // first time it is asked three times
            let isRefusing = asked[window]?.values.contains(where: \.isRefused) ?? false || mac.windows[window]?.app.traits.refusesSizes ?? false
            // The program looks after 150 ms whether the window is there, and asks once more if not
            let isShownLate = mac.windows[window].map { $0.app.traits.showsAfter.upperBound > 100.ms } ?? false
            // Behind a window in native fullscreen it can't see whether they are where they should be. It asks once more and leaves it at that
            let isBehind = mac.windows[window].map { $0.place == .desktop && mac.spaces[mac.display(of: $0)] != nil } ?? false
            let limit = 1 + (piece.commands + piece.picks) * (isRefusing || isBehind ? 5 : 1) + (piece.insists.contains(window) ? 10 : 0) + (isShownLate ? 4 : 0)
            if writes.useless <= limit { continue }
            find(.writes, at: piece.since, "window \(window): \(writes.positions) positions and \(writes.sizes) sizes, \(writes.useless) of them for nothing", isExcused: piece.isHard)
        }
    }

    private func isWanted(_ window: UInt32) -> Bool { homes[window].map { shown.values.contains($0) } ?? false && !parked.contains(window) }

    private func judgeBare(_ piece: Piece, isExcused: Bool) {
        for (display, state) in screen.displays.sorted(by: { $0.key < $1.key }) {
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
            if longest > 2.ms { find(.bare, at: began, "\(longest / 1000) ms, \(worst.share) % of display \(display), \(worst.part)", isExcused: isExcused) }
        }
    }

    /// Follows every window through the piece: each time it comes into view it has to be at its place at once.
    private func judgeTracks(_ piece: Piece) {
        struct Track { let before: (isInView: Bool, size: CGSize); var isInView: Bool; var frame: CGRect; var origins = 0; var sizes = 0; var since: Micro }
        var tracks: [UInt32: Track] = [:], flashes: [UInt32: (since: Micro, time: Micro)] = [:]
        for moment in piece.moments {
            for row in moment.screen.rows where !piece.moved.contains(row.window) {
                let isInView = !isAway(row.frame, row.window) && !isUnderCover(row.frame, moment.screen)
                if isInView, let home = homes[row.window], !piece.workspaces.contains(home) {
                    let known = flashes[row.window]
                    flashes[row.window] = (known?.since ?? moment.from, (known?.time ?? 0) + moment.to - moment.from)
                }
                guard let old = tracks[row.window] else {
                    tracks[row.window] = Track(before: (isInView, row.frame.size), isInView: isInView, frame: row.frame, since: moment.from)
                    continue
                }
                var track = old
                if isInView, old.isInView, moment.from > old.since {
                    if row.frame.origin != old.frame.origin { track.origins += 1 }
                    if row.frame.size != old.frame.size, !row.isCut { track.sizes += 1 }
                }
                (track.isInView, track.frame, track.since) = (isInView, row.frame, moment.from)
                tracks[row.window] = track
            }
        }
        for (window, track) in tracks.sorted(by: { $0.key < $1.key }) {
            if track.origins > piece.arranges, !((rowsGlide || piece.hasRowInHand) && piece.columns.contains(window)) { find(.slides, at: piece.since, "window \(window) at \(track.origins + 1) places", isExcused: piece.isHard || isHopeless(window, piece)) }
            // If its slot changed while it was out of view, the place comes first, and the size right after it
            let hasNewSlot = !track.before.isInView && track.before.size != track.frame.size
            if track.sizes > piece.arranges + (hasNewSlot ? 1 : 0) { find(.sizes, at: piece.since, "window \(window) with \(track.sizes + 1) sizes", isExcused: piece.isHard) }
        }
        for (window, flash) in flashes.sorted(by: { $0.key < $1.key }) {
            find(.flashes, at: flash.since, "window \(window) of workspace \(homes[window] ?? ""), \(flash.time / 1000) ms", isExcused: piece.isHard)
        }
    }

    private var rowsGlide: Bool { mac.habits.glides && (mac.habits.covers == .none || mac.habits.swipesPictures) && !mac.habits.reducesMotion }

    /// The way of each column after the last key: never back and forth, not for longer than it takes, and no jump if the apps are fast.
    private func judgeGlides(_ piece: Piece) {
        guard rowsGlide, piece.workspaces.isSubset(of: Set(shown.values)) else { return }
        for (window, _) in columns.sorted(by: { $0.key < $1.key }) where !piece.moved.contains(window) && !piece.insists.contains(window) {
            // One that leaves goes to its corner before it is there
            guard let fake = mac.windows[window], fake.app.traits.flagAgainAfter == nil, fake.app.traits.flagInFront == nil, !isHopeless(window, piece), !isAway(fake) else { continue }
            // What it was asked for before the last key can still be on its way
            let begin = piece.lastAct + (piece.commands + piece.picks > 1 ? need(window) + Limit.slack : 0)
            var way: [(at: Micro, x: CGFloat)] = []
            for moment in piece.moments where moment.to > begin {
                guard let row = moment.screen.rows.first(where: { $0.window == window }), !isAway(row.frame, window), !isUnderCover(row.frame, moment.screen) else { continue }
                if way.last?.x != row.frame.minX { way.append((moment.from, row.frame.minX)) }
            }
            guard way.count > 1 else { continue }
            let steps = zip(way, way.dropFirst()).map { $1.x - $0.x }, far = way.last!.x - way.first!.x
            // One that has another place in the row now goes there at once, and the rest of the way with the row
            let back = steps.filter { $0 * far < 0 }.map(abs).max() ?? 0
            if back > 2, piece.lastCommand.hasPrefix("focus") { find(.glides, at: piece.lastAct, "window \(window) goes \(Int(back)) points back on its way: \(way.map { "\(Int($0.x))" }.joined(separator: ", "))", isExcused: piece.isHard) }
            let time = way.last!.at - way[1].at, limit = 220.ms + 100.ms + 2 * need(window) + Limit.slack
            if time > limit { find(.glides, at: piece.lastAct, "window \(window) is on its way for \(time / 1000) ms, and \(limit / 1000) would do", isExcused: piece.isHard) }
            guard piece.commands == 1, piece.picks == 0, piece.lastCommand.hasPrefix("focus"), need(window) < 40.ms, abs(far) >= 200 else { continue }
            if steps.contains(where: { abs($0) > abs(far) / 2 }) { find(.glides, at: piece.lastAct, "window \(window) jumps: \(way.map { "\(Int($0.x))" }.joined(separator: ", "))", isExcused: piece.isHard) }
        }
    }

    /// It slides. Somebody switched the flag on after the program had looked, and before the app was asked to move.
    private func isHopeless(_ window: UInt32, _ piece: Piece) -> Bool { (mac.windows[window]?.surprisedAt).map { $0 >= piece.since } ?? false }

    /// From the old windows to the new ones.
    private func judgeChange(_ piece: Piece, _ new: [UInt32: CGRect]) {
        var firstNew: Micro?, allNew: Micro?, whole: Micro?, oldGone: Micro?
        var over = 0, worst = (time: 0, limit: 0, old: UInt32(0), new: UInt32(0)), stays: (window: UInt32, until: Micro, limit: Micro)?
        for moment in piece.moments {
            let rows = moment.screen.rows.filter { !isAway($0.frame, $0.window) && !isUnderCover($0.frame, moment.screen) }
            let there = rows.indices.filter { new[rows[$0].window]?.origin == rows[$0].frame.origin }
            if !there.isEmpty { firstNew = firstNew ?? moment.from }
            if there.count == new.count { allNew = allNew ?? moment.from } else { (allNew, whole) = (nil, nil) }
            let old = rows.indices.filter { homes[rows[$0].window] != nil && !isWanted(rows[$0].window) && !isHopeless(rows[$0].window, piece) }
            if !old.isEmpty { oldGone = moment.to }
            // Anything of it is over a new window
            var pair: (old: UInt32, new: UInt32)?
            for index in there {
                let above = old.first { $0 < index && rows[$0].frame.intersection(rows[index].frame).insetBy(dx: 10, dy: 10).isEmpty == false }
                if let above { pair = (rows[above].window, rows[index].window); break }
            }
            // In a burst the workspaces before the last one were asked for too
            if let pair, there.count == new.count, moment.to > piece.lastAct {
                over += moment.to - max(moment.from, piece.lastAct)
                // An app that makes something else of what it is asked may cost the full wait, once
                if over > worst.time { worst = (over, (piece.insists.contains(where: isWanted) ? Limit.old + Limit.slack : Limit.over) + need(pair.old), pair.old, pair.new) }
            } else {
                over = 0
            }
            if pair == nil, there.count == new.count { whole = whole ?? moment.from } else { whole = nil }
            for index in old {
                let window = rows[index].window, limit = Limit.old + Limit.slack + need(window) + piece.heardAfter + piece.waits
                if moment.to > piece.lastAct + limit, moment.to > stays?.until ?? 0 { stays = (window, moment.to, limit) }
            }
        }
        if worst.time > worst.limit { find(.oldOverNew, at: allNew, "window \(worst.old) over window \(worst.new) for \(worst.time / 1000) ms, and \(worst.limit / 1000) would do", isExcused: piece.isHard) }
        if let stays { find(.oldStays, at: piece.lastAct, "window \(stays.window) for \((stays.until - piece.lastAct) / 1000) ms, and \(stays.limit / 1000) would do", isExcused: piece.isHard) }
        guard piece.commands == 1, piece.picks == 0, !piece.isHard, let firstNew else { return }
        times.firstNew.append(firstNew - piece.since)
        if let allNew { times.lastNew.append(allNew - firstNew) }
        if let whole { times.whole.append(whole - piece.since) }
        if let oldGone { times.oldGone.append(max(0, oldGone - firstNew)) }
    }

    private func isUnderCover(_ frame: CGRect, _ screen: Screen) -> Bool {
        mac.displays.contains { screen.displays[$0.id]?.isCovered ?? false && $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
    }

    // MARK: - Judging the rest

    /// Where a free window was when everything was at rest and it was in view.
    private var places: [UInt32: CGRect] = [:]

    /// The tiles of each workspace in their order, also those that are away for a while.
    private var order: [String: [UInt32]] = [:]
    /// Nobody can say which window the person has moved among the others.
    private var isOrderOpen = true

    /// It goes elsewhere. On which side of it those come back that are away meanwhile, nobody can say then.
    private func forgetsOrder(of window: UInt32) {
        for name in order.keys where order[name]!.contains(window) { order[name]!.removeAll { $0 == window || isAwayForAWhile($0) } }
    }

    /// In the Dock, in native fullscreen, or its app is hidden. When it comes back, it has the place that it had.
    private func isAwayForAWhile(_ window: UInt32) -> Bool {
        guard let window = mac.windows[window] else { return false }
        return window.place == .dock || window.place == .fullscreen || window.place != .closed && window.app.isHidden
    }

    /// The program can't know yet which tab has just come to the front. Until then that one is where the one before it is.
    private func shownNow(_ windows: [UInt32]) -> [UInt32] {
        var windows = windows
        for (new, (old, _)) in unheard where windows.contains(old) {
            windows.removeAll { $0 == new }
            windows[windows.firstIndex(of: old)!] = new
        }
        return windows
    }

    @MainActor private func judgeOrder() {
        for workspace in Workspace.all {
            let tree = shownNow(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.number)).filter { mac.windows[$0]?.place != .behindTab }
            // In a kept layout with three windows the first one can be in the middle
            let tiles = workspace.keptRecipe == nil ? tree : shownNow(workspaceMenuSlotOrder(workspace.name).map { UInt32($0) }).filter(tree.contains)
            let known = isOrderOpen ? [] : order[workspace.name] ?? []
            let before = known.filter(tiles.contains), now = tiles.filter(known.contains)
            if before != now { find(.order, "workspace \(workspace.name) has windows \(now), and had \(before)") }
            var all = tiles
            for (index, window) in known.enumerated() where !tiles.contains(window) && isAwayForAWhile(window) {
                if let left = known[..<index].last(where: all.contains) { all.insert(window, at: all.firstIndex(of: left)! + 1) }
                else if let right = known[(index + 1)...].first(where: all.contains) { all.insert(window, at: all.firstIndex(of: right)!) }
            }
            order[workspace.name] = all
        }
        isOrderOpen = false
    }

    /// What was found at the last rest. As long as it stays like that, it is one fault.
    private var known: Set<String> = []

    @MainActor private func judgeRest() {
        let count = findings.count
        findAtRest()
        let new = findings[count...], texts = Set(new.map { "\($0.question) \($0.what)" })
        findings.removeSubrange(count...)
        findings += new.filter { !known.contains("\($0.question) \($0.what)") }
        known = texts
    }

    @MainActor private func findAtRest() {
        for app in mac.apps where !app.hasEnded && app.flag != app.flagOfOthers { find(.flag, app.name, isExcused: hardAtQuit.contains(app.pid)) }
        if program.hasQuit || isPaused {
            for window in mac.windows.values.sorted(by: { $0.id < $1.id }) where window.isOnScreen && window.place == .desktop && homes[window.id] != nil && isAway(window) {
                find(.corner, "window \(window.id) at \(Self.text(window.shown)), and the program has let go of it", isExcused: isQuitTooSoon || hardAtQuit.contains(window.app.pid))
            }
            return
        }
        if isRearranged || keys == .open { adopt() }
        judgeBound()
        judgeWindows()
        judgeStrips()
        judgePicturesAtRest()
        judgeOrder()
        judgeShapes()
        judgeFocus()
    }

    /// The person can't have known what the program makes of it. But the workspace they are on stays shown, windows stay on their
    /// workspace, and nothing happens on another display that nobody has touched.
    @MainActor private func adopt() {
        looksForWorkspace()
        let before = current, homes = homes, shown = shown, isOtherDisplayOpen = isOtherDisplayOpen, steady = isRearranged && !isJustResumed && !isAnyonesGuess && !isOtherDisplayOpen ? steady : []
        let hadFocus = hadFocus
        let mayBeAnywhere = isJustResumed || isAnyonesGuess, why = isRearranged ? ", after the displays changed" : "", areDisplaysOpen = isRearranged || mayBeAnywhere
        let isResumed = isJustResumed
        learn()
        if !isResumed { self.homes = homes }
        if !areDisplaysOpen { (self.shown, self.isOtherDisplayOpen) = (shown, isOtherDisplayOpen) }
        if isOnWallpaper, mac.keyWindow == nil { keys = .other }
        if current != before, !mayBeAnywhere { find(.shown, "workspace \(current) has the focus instead of \(before)\(why)") }
        // A display keeps its workspace, unless it has to take in the one with the focus, or its own has gone back to where it came from
        for display in steady.sorted() {
            guard let was = shown[display], let now = self.shown[display], was != now, now != current, !hadFocus.contains(now), !self.shown.contains(where: { $0.value == was && !steady.contains($0.key) }),
                  !(self.display[was].map { $0 != display && !steady.contains($0) } ?? false) else { continue }
            find(.shown, "display \(display) shows \(now) instead of \(was)\(why)")
        }
    }

    private func isAway(_ window: FakeWindow) -> Bool { isAway(window.shown, window.id) }

    /// In its corner, as far as macOS lets the windows of this app go there: at most a sliver of it is left.
    private func isAway(_ frame: CGRect, _ window: UInt32) -> Bool {
        let sliver = mac.windows[window]?.app.traits.sliver ?? .zero
        return mac.displays(showing: frame).allSatisfy { display in
            let part = display.area.intersection(frame)
            return part.isNull || min(part.width, part.height) <= 2 || part.width <= sliver.width + 1 && part.height <= sliver.height + 1
        }
    }

    @MainActor private func find(_ question: Question, window: UInt32, _ what: String) {
        find(question, "window \(window)\(what)")
        mac.trace.add("  \(program.knows(of: window))")
    }

    /// A workspace that is bound to a display is there, as long as that display is.
    @MainActor private func judgeBound() {
        for (name, display) in mac.habits.binds.sorted(by: { $0.key < $1.key }) where mac.toldDisplays.contains(where: { $0.id == display }) {
            guard let workspace = Workspace.all.first(where: { $0.name == name }) else { continue }
            let own = Self.display(of: workspace)
            if own != display { find(.homes, "workspace \(name) is bound to display \(display), and is on display \(own)") }
        }
    }

    @MainActor private func judgeWindows() {
        var tree = Dictionary(Workspace.all.flatMap { workspace in workspace.allLeafWindowsRecursive.map { ($0.number, workspace) } }) { $1 }, slots = slots()
        for (new, (old, _)) in unheard where tree[new] == nil { (tree[new], slots[new]) = (tree[old], slots.removeValue(forKey: old)) }
        for window in mac.windows.values.sorted(by: { $0.id < $1.id }) where window.isOnScreen && window.place == .desktop {
            guard let workspace = tree[window.id] else { find(.lost, "window \(window.id)"); continue }
            if let home = homes[window.id], home != workspace.name { find(.homes, "window \(window.id) is on \(workspace.name), not \(home)") }
            if homes[window.id] == nil, workspace.name == current, keys == .desktop { keys = .open } // It came later, and now the workspace has a window
            // It was gone, and has come back on another display
            if homes[window.id] == nil, let place = places[window.id], !(mac.displays.first { $0.id == Self.display(of: workspace) }?.frame.contains(CGPoint(x: place.midX, y: place.midY)) ?? false) { places[window.id] = nil }
            homes[window.id] = workspace.name
            let isAway = isAway(window), slot = slots[window.id].map { window.app.outcome(of: $0, for: window) }
            guard workspace.isVisible, !parked.contains(window.id) else {
                if !isAway { find(.inView, window: window.id, " of workspace \(workspace.name) at \(Self.text(window.shown))") }
                continue
            }
            // A column hangs over the edge, and its window is too narrow to reach into view
            let isNarrow = slot.map { window.shown.isAbout($0) && self.isAway($0, window.id) } ?? false
            if isAway, !isNarrow, !shownNow(Array(Self.columnsOutOfView())).contains(window.id) { find(.corner, window: window.id, " of workspace \(workspace.name) at \(Self.text(window.shown))"); continue }
            if let slot {
                // macOS may cut a size that its app insists on (`cutsSizesFor`), and then the window is right after all
                if !window.shown.isAbout(slot), !window.shown.isAbout(slots[window.id]!) { find(.place, window: window.id, " is at \(Self.text(window.shown)), not \(Self.text(slot))") }
            } else {
                if let place = places[window.id], !window.shown.isAbout(place) {
                    // Some apps always put a window a bit lower than they were asked to, or round its size. Once that can't be helped,
                    // but it must not add up
                    let asked = sentAway.contains(window.id) ? [place, CGRect(origin: inFull(place, on: workspace), size: place.size)] : [place]
                    let made = asked.map { window.app.outcome(of: $0, for: window) }, sizes = [place.size, made[0].size]
                    if (asked + made).contains(where: { frame in sizes.contains { window.shown.isAbout(CGRect(origin: frame.origin, size: $0)) } }) { continue }
                    find(.place, "free window \(window.id) is at \(Self.text(window.shown)), not \(Self.text(place))")
                }
                places[window.id] = window.shown
            }
            sentAway.remove(window.id)
        }
        for (id, slot) in slots.sorted(by: { $0.key < $1.key }) {
            let isThere = mac.windows[id].map { $0.place == .desktop && !$0.app.isHidden } ?? false
            if !isThere { find(.hole, window: id, " isn't there and has the place \(Self.text(slot))") }
        }
    }

    /// Of the scrolling workspaces that are shown: those that the plan has a place for, but not in view.
    @MainActor private static func columnsOutOfView() -> Set<UInt32> {
        let plan = FramePlan.make([:], held: nil, paused: false)
        return plan.displays.reduce(into: []) { out, display in
            guard let row = RestingRow(on: display.id) else { return }
            out.formUnion(row.isAway.subtracting(display.windows.filter { $0.source == .fullscreen }.map { $0.window.number }))
        }
    }

    /// The column that the person was in when they were last on a scrolling workspace.
    private var lastColumn: [String: UInt32] = [:]

    @MainActor private func judgeShapes() {
        for shown in FramePlan.make([:], held: nil, paused: false).displays {
            // A maximized window has another size as soon as it loses the focus
            guard let workspace = shown.workspace, let display = mac.displays.first(where: { $0.id == shown.id }), !workspace.allLeafWindowsRecursive.contains(where: \.isFullscreen) else { continue }
            var frames: [UInt32: CGRect] = shown.strip ?? [:]
            if shown.strip == nil { for tile in shown.windows where tile.source == .slot { if let size = tile.size { frames[tile.window.number] = CGRect(origin: tile.topLeft.asCGPoint, size: size) } } }
            // In an accordion each of them shows a bit more or less, as the focus goes
            for tile in workspace.rootTilingContainer.allLeafWindowsRecursive {
                guard let pile = tile.parentsWithSelf.compactMap({ $0 as? TilingContainer }).last(where: { $0.layout == .accordion }), frames[tile.number] != nil, shown.strip == nil else { continue }
                frames[tile.number] = pile.allLeafWindowsRecursive.compactMap { frames[$0.number] }.reduce(CGRect.null) { $0.union($1) }
            }
            if let wrong = shapes.rests(workspace.name, ShapeJudge.Shape(frames: frames, display: display.area, scrolls: shown.strip != nil), isAway: isAwayForAWhile) { find(.stays, "on workspace \(workspace.name) \(wrong)") }
        }
    }

    /// What a person expects of the columns, whatever the plan says.
    @MainActor private func judgeStrips() {
        for workspace in Workspace.all where workspace.isVisible && workspace.scrolls {
            guard let display = mac.displays.first(where: { $0.id == Self.display(of: workspace) }) else { continue }
            let tiles = workspace.rootTilingContainer.allLeafWindowsRecursive.compactMap { mac.windows[$0.number] }.filter { $0.isOnScreen && $0.place == .desktop && !isAway($0) }
            let area = display.area.insetBy(dx: -2, dy: -2)
            for (index, tile) in tiles.enumerated() {
                let part = display.frame.intersection(tile.shown)
                if part.isNull || part.width < min(40, tile.shown.width) - 1 { find(.strip, window: tile.id, " shows \(part.isNull ? 0 : Int(part.width)) points at \(Self.text(tile.shown))") }
                // macOS cuts it off at the edge as long as more than half of it is here
                let isOurs = mac.habits.hasSeparateSpaces != false && part.width >= tile.shown.width * 0.505 - 1
                let shift = tile.app.traits.shift // It always stands so far from where it was asked to go
                if !isOurs, let other = mac.displays.first(where: { $0.id != display.id && $0.frame.insetBy(dx: 2 + abs(shift.x), dy: 2 + abs(shift.y)).intersects(tile.shown) }) { find(.strip, window: tile.id, " stands on display \(other.id) too") }
                // One that refuses a size can't be helped
                for next in tiles[(index + 1)...] where tile.shown.insetBy(dx: 9, dy: 18).intersects(next.shown.insetBy(dx: 9, dy: 18)) && !tile.app.traits.refusesSizes && !next.app.traits.refusesSizes {
                    find(.strip, "windows \(tile.id) and \(next.id) overlap: \(Self.text(tile.shown)) and \(Self.text(next.shown))")
                }
            }
            guard let focused = workspace.rootTilingContainer.mostRecentWindowRecursive.flatMap({ mac.windows[$0.number] }), focused.isOnScreen, focused.place == .desktop else { continue }
            if globalFocus.windowOrNil?.number == focused.id { lastColumn[workspace.name] = focused.id }
            if lastColumn[workspace.name] != focused.id { continue }
            // As long as the fingers have the row it is where they want it
            if let row = fingers.row, row.workspace == workspace.name, row.end == nil, !row.isLost, mac.clock.now - (row.way.last?.at ?? row.since) < 11_000.ms { continue }
            let isInView = !isAway(focused) && (focused.shown.width > area.width || focused.shown.minX >= area.minX - 8 && focused.shown.maxX <= area.maxX + 8)
            if !isInView { find(.strip, window: focused.id, " has the focus on \(workspace.name) and is at \(Self.text(focused.shown)), not all in view") }
            guard let row = EmptyRow(on: display, of: mac, focus: focused.id) else { continue }
            times.counts[.rows, default: 0] += 1
            guard let hole = row.empty.max(by: { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }) else { continue }
            let text = "\(Int(hole.upperBound - hole.lowerBound)) points of workspace \(workspace.name) from \(Int(hole.lowerBound)) on, with window \(focused.id) in focus"
            // A picture of the next column can help in any case, and without one the row has to stand elsewhere
            if hasPictures(for: workspace) { find(.empty, "\(text), and no picture is there") } else if let way = row.way { find(.empty, "\(text). \(Int(abs(way))) points to the \(way < 0 ? "left" : "right") the row would fill them") } else {
                times.counts[.pictures, default: 0] += 1
                mac.trace.add("  only a picture fills \(text)")
            }
        }
    }

    /// The layout of the visible workspaces, straight from the tree.
    @MainActor private func slots() -> [UInt32: CGRect] {
        let plan = FramePlan.make([:], held: nil, paused: false)
        var slots: [UInt32: CGRect] = [:]
        for shown in plan.displays.flatMap(\.windows) where shown.source == .slot || shown.source == .fullscreen && !shown.window.isFloating {
            if let size = shown.size { slots[shown.window.number] = CGRect(origin: shown.topLeft.asCGPoint, size: size) }
        }
        return slots
    }

    @MainActor private func judgeFocus() {
        looksForWorkspace()
        for (display, name) in shown.sorted(by: { $0.key < $1.key }) {
            guard let info = globalUnsortedMonitorInfos.first(where: { $0.monitorAppKitNsScreenScreensId == Int(display) }) else { continue }
            if info.visibleWorkspace.name != name, name == current || !isOtherDisplayOpen { find(.shown, "display \(display) shows \(info.visibleWorkspace.name), not \(name)") }
        }
        let key = mac.keyWindow
        if isRight == false { find(.keysWrong, "\(key.map { "window \($0.id)" } ?? "the desktop") has them, not \(name(keys))") }
        if let key, let workspace = Workspace.all.first(where: { $0.allLeafWindowsRecursive.contains { $0.number == key.id } }) {
            if !workspace.isVisible { find(.keysHidden, "window \(key.id) of workspace \(workspace.name)") }
            if globalFocus.windowOrNil?.number != key.id { find(.model, "the engine says \(globalFocus.windowOrNil.map { "window \($0.number)" } ?? "the desktop of \(globalFocus.workspace.name)"), macOS window \(key.id)") }
        } else if key == nil, keys != .other, let focused = globalFocus.windowOrNil {
            find(.model, "the engine says window \(focused.number), macOS the desktop")
        }
        if !globalFocus.workspace.isVisible { find(.shown, "workspace \(globalFocus.workspace.name) has the focus and is not shown") }
        // Later pieces begin from what is, so that one fault is found once
        let isElsewhere = keys == .other && isRight == true
        learn()
        if isElsewhere { keys = .other }
        takenAt = nil
        hadKeys = isRight ?? false
    }

    /// So many jobs ran on the main thread in ten seconds, long after everything had come to rest.
    /// Each pan looks once more after ten seconds whether its end got lost.
    func wasQuiet(_ jobs: Int) {
        // On an empty workspace nothing else tells it where the pointer goes, so it reads that twenty times a second
        let looks = (mac.habits.focusFollowsPointer && mac.isProgramInFront ? 200 : 0) + mac.rowViews.count * 100 // And takes each picture anew twice a second
        if jobs > 2 + looks + pans.filter({ mac.clock.now - $0 < 25_000.ms }).count { find(.busy, "\(jobs) jobs in ten seconds") }
    }

    /// At the end of a run, long after the last step.
    @MainActor func ends() {
        if !isAtRest {
            var open = program.waiting + mac.main.openJobs.map { "job \($0)" } + mac.apps.filter { $0.thread.openJobs > 0 }.map { "the thread for \($0.name)" }
            if mac.underWay > 0 { open.append("macOS has something to say") }
            find(.waiting, open.isEmpty ? "windows are still moving" : open.joined(separator: ", "))
        }
        rests()
        let longest = longest ?? mac.main.longest
        if longest.time > 100.ms { find(.blocked, at: longest.at, "\(longest.time / 1000) ms, \(longest.what)") }
        if mac.main.longest.time > 2160.ms { find(.blocked, at: mac.main.longest.at, "\(mac.main.longest.time / 1000) ms, \(mac.main.longest.what)") }
    }

    private static func text(_ frame: CGRect) -> String { FakeMac.text(frame) }
}

/// How long good switches take, in microseconds: one key, no app that hangs.
struct SwitchTimes {
    /// From the key to the first new window at its place, and from there to the last one, and to the old ones being gone.
    var firstNew: [Micro] = [], lastNew: [Micro] = [], oldGone: [Micro] = []
    /// From the key until all new windows are there and no old one lies over them.
    var whole: [Micro] = []
    /// From the key until the right window has the keyboard.
    var keys: [Micro] = []
    /// It had them and they went elsewhere, for this long.
    var taken: [Micro] = []
    var bare: Micro = 0
    /// How often the judge could say what is right, and how often not. A question that is never asked is never red.
    var counts: [Count: Int] = [:]
    enum Count: String, CaseIterable {
        case directions = "direction keys", judged = "of them judged", crossed = "of these to another display", rows = "scrolling rows at rest", pictures = "of them with a part that only a picture fills"
    }

    static func += (a: inout SwitchTimes, b: SwitchTimes) {
        a.firstNew += b.firstNew
        a.lastNew += b.lastNew
        a.oldGone += b.oldGone
        a.whole += b.whole
        a.keys += b.keys
        a.taken += b.taken
        a.bare += b.bare
        a.counts.merge(b.counts, uniquingKeysWith: +)
    }
}

extension CGRect {
    /// Rounding is not another place.
    fileprivate func isAbout(_ other: CGRect) -> Bool {
        abs(minX - other.minX) <= 1.5 && abs(minY - other.minY) <= 1.5 && abs(width - other.width) <= 1.5 && abs(height - other.height) <= 1.5
    }
}
