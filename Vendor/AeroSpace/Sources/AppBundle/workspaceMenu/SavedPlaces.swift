import AppKit
import Common

// WorkspaceMenu: after a restart everything is as it was.
//
// The host hands over what the last run saved before the engine starts. From then on:
//   - Every display shows the workspace it showed, before the engine looks for windows. This class also remembers what
//     was on a display that is away, before a restart or after, and gives it back.
//   - Each layout pass first takes the windows the engine has found since the last one and puts back those it
//     recognises: workspace, order, splits, sizes, floating and maximized state. At startup that is all of them at
//     once, before the first frame is sent, so nothing is laid out where the windows happened to be found.
//   - After that, a window that opens is new and stays where the user is. Only these places are kept, and what is saved
//     meanwhile has them too:
//       - The window still exists, but it can't be read: its app hangs, it is on another Space, or the screen was locked.
//       - The Mac was started again, and the apps still have to bring their windows. That ends after some time (the host
//         says when), and once the user has gone to another workspace: what opens then may be theirs. Only an app that was
//         already starting isn't.
//       - Such an app has closed a window again right away. It was a splash window, and the real one gets its place.
//   - What has closed is gone, also if its app keeps the window and shows it again.
// How a window is recognised: Common/workspaceMenu/WindowRecognition.swift. How a tree that has changed since takes a
// window back: Common/workspaceMenu/SavedShape.swift.

@MainActor
final class SavedPlaces {
    static private(set) var shared = SavedPlaces(nil, sameSession: true, isFirstLook: false)

    /// An app that was started again brings its windows within this time after the first one (seconds). Later ones are
    /// new: the user opened them.
    static let appTime: TimeInterval = 30

    /// Nil when there is nothing to wait for. Windows that are back have their numbers of today in it.
    private var saved: SavedArrangement?
    private let isSameSession: Bool
    /// Versions before 3.0 saved only in which workspace and where a window was.
    private let isOld: Bool
    /// Saved windows that are not back and still can come, by their number in `saved`.
    private var waiting: [UInt64: SavedWindow]
    /// No window has been found yet.
    private var isFirstLook: Bool
    /// Windows that were compared with the saved ones, once each.
    private var looked: Set<OpaqueWindowId> = []
    /// Where a window was before the first command that could have moved it. Anywhere else is where the user put it.
    private var firstSeen: [OpaqueWindowId: String] = [:]
    /// After another start of the Mac: since when an app is bringing its windows, by its bundle identifier.
    private var appSince: [String: TimeInterval] = [:]
    /// The user has gone to another workspace since then.
    private var isUserElsewhere = false

    /// Where floating windows belong, until `SwitchDriver` is told: they are not back yet, or can't come out now.
    private var homes: [OpaqueWindowId: Home] = [:]

    private init(_ saved: SavedArrangement?, sameSession: Bool, isFirstLook: Bool) {
        var saved = saved
        if sameSession { saved?.windows.removeAll { $0.pid == 0 } } // Nobody can say any more which window that was
        self.saved = saved
        isSameSession = sameSession
        self.isFirstLook = isFirstLook
        isOld = saved?.workspaces.isEmpty == true
        waiting = Dictionary((saved?.windows ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Before the engine starts. Nil when nothing was saved: windows a crash left in a corner still come out.
    static func restore(_ saved: SavedArrangement?, sameSession: Bool) {
        shared = SavedPlaces(saved, sameSession: sameSession, isFirstLook: true)
    }

    static func resetForTests() {
        check(isUnitTest)
        shared = SavedPlaces(nil, sameSession: true, isFirstLook: false)
    }

    private var server: NativeTabsServer? { nativeTabsServerForTests ?? (isUnitTest ? nil : .live) }
    private var screens: [CGRect] { globalUnsortedMonitorInfos.map(\.rect.cgRect) }
    /// The numbers of all windows on any Space. One that has closed is on none, also if its app keeps it. Nil if nobody
    /// knows, or if the engine has its own numbers.
    var shownWindows: Set<UInt64>? { experimentalNativeTabs ? nil : server?.shown().flatMap { $0.isEmpty ? nil : $0 } }
    var isRunning: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
    /// The apps that were launched a short while ago, whether or not they have a window yet.
    var startingApps: () -> Set<String> = {
        Set(NSWorkspace.shared.runningApplications.filter { $0.launchDate.map { -$0.timeIntervalSinceNow <= SavedPlaces.appTime } ?? false }.compactMap(\.bundleIdentifier))
    }
    /// By where each display is.
    var displayUUIDs: () -> [(origin: CGPoint, uuid: String)] = { isUnitTest ? [] : connectedDisplayUUIDs() }

    // MARK: Startup

    /// Before the engine looks for windows.
    func showWorkspaces() {
        // The engine has its own numbers for windows with `experimental-native-tabs`, and starts over with them
        if !isSameSession || experimentalNativeTabs, let another = saved?.fromAnotherSession {
            saved = another
            waiting = Dictionary(uniqueKeysWithValues: another.windows.map { ($0.id, $0) })
        }
        for workspace in saved?.workspaces ?? [] {
            if let strip = workspace.scroll.flatMap(KeptStrip.init) { strips[workspace.name] = strip }
        }
        if isOld { readOldDisplays() }
        displays = (saved?.displays ?? []).map { Display(saved: $0) }
        connectDisplays()
        if let saved {
            let focused = saved.focus?.workspace.takeIf { WorkspaceName.parse($0).isSuccess }
            _ = (focused.map(workspace) ?? mainMonitorInfo.visibleWorkspace).focusWorkspace()
            showFocused()
        }
        noteDisplays()
        for info in globalSortedMonitorInfos { shownAtStart[info.rect.cgRect.origin] = info.visibleWorkspace.name }
    }

    /// By where each display is. While the engine finds the windows, a rule of the window in front can bring another workspace into view.
    private var shownAtStart: [CGPoint: String] = [:]

    private func showAgain() {
        defer { shownAtStart = [:] }
        if isUserElsewhere { return }
        for info in globalSortedMonitorInfos {
            if let name = shownAtStart[info.rect.cgRect.origin], info.visibleWorkspace.name != name { _ = info.setVisibleWorkspace(workspace(name)) }
        }
    }

    /// Versions before 3.0 didn't save which workspace a display showed. But they saved a frame only for windows of hidden ones.
    private func readOldDisplays() {
        guard let old = saved?.windows, !old.isEmpty else { return }
        let frames = isSameSession ? server?.frames(Set(old.map { OpaqueWindowId($0.id) })) ?? [:] : [:], infos = globalSortedMonitorInfos
        /// By display: how many windows of a workspace were in view there.
        var inView: [[String: Int]] = infos.map { _ in [:] }
        for window in old where WorkspaceName.parse(window.workspace).isSuccess {
            let center = (window.frame ?? frames[OpaqueWindowId(window.id)]).map { CGPoint(x: $0.midX, y: $0.midY) }
            let there = center.flatMap { center in infos.firstIndex { $0.rect.cgRect.contains(center) } } ?? (infos.count == 1 ? 0 : nil)
            if let there { inView[there][window.workspace, default: 0] += window.frame == nil ? 1 : 0 }
        }
        saved?.displays = zip(infos, inView).map { info, count in
            let shown = count.filter { $0.value > 0 }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
            return SavedDisplay(name: info.name, frame: info.rect.cgRect, shows: shown ?? "", workspaces: count.keys.sorted())
        }
        // Which of them had the keyboard, `start` finds out from the window in front
        let shown = saved?.displays.map(\.shows).first { $0 != "" }
        saved?.focus = shown.map { SavedFocus(workspace: $0) }
    }

    /// The first session, once the engine knows the windows. Returns whether the workspace in front has its layout.
    func start() async throws -> Bool {
        guard saved != nil || isFirstLook else { return false }
        let front = try await getNativeFocusedWindow(.cancellable)
        try await bringBack()
        guard let saved else { return false }
        showAgain()
        // A window the user can see and has in front keeps the focus: what was saved before a crash may be older. One in
        // native fullscreen always does, or macOS would leave its Space.
        if front?.inNativeSpace != true {
            let workspace = saved.focus.flatMap { focus in Workspace.existing(focus.workspace) }
            let last = saved.focus?.window.flatMap { Window.get(byId: OpaqueWindowId($0)) }
            // On an empty workspace no window had it, and macOS has put the next app in front since
            let hadNone = isSameSession && saved.focus?.window == nil && workspace?.isVisible == true && workspace?.mostRecentWindowRecursive == nil
            if !hadNone, let window = [front, last].lazy.compactMap(\.self).first(where: { $0.desktopMRU != nil && $0.nodeWorkspace?.isVisible == true }) {
                _ = window.focusWindow()
            } else if let workspace, workspace.isVisible {
                _ = workspace.focusWorkspace()
            } else if !globalFocus.workspace.isVisible {
                _ = mainMonitorInfo.visibleWorkspace.focusWorkspace()
            }
        }
        showFocused()
        return saved.workspaces.contains { $0.name == globalFocus.workspace.name }
    }

    // MARK: Hooks

    /// Before the commands of each session.
    func beforeCommands() {
        followDisplays()
        if waiting.isEmpty { return }
        for window in newWindows() where firstSeen[window.windowId] == nil { firstSeen[window.windowId] = window.nodeWorkspace?.name }
    }

    /// Start of every layout pass, before any frame.
    func beforeLayout() async throws {
        followDisplays()
        forgetClosedWindows()
        try await bringBack()
        handOverHomes()
        if saved != nil, waiting.isEmpty, !appSince.keys.contains(where: isBringingWindows) { stop() }
    }

    // MARK: Waiting

    var isWaiting: Bool { saved != nil }
    func isWaiting(for apps: Set<pid_t>) -> Bool { waiting.values.contains { apps.contains($0.pid) } }
    /// Found, and nobody has compared it yet with what was saved.
    func mayBringBack(_ window: Window) -> Bool { !waiting.isEmpty && !looked.contains(window.windowId) }
    /// Windows that are not back and still can come. A strip keeps their columns.
    var missing: [SavedWindow] { Array(waiting.values) }

    /// From now on every window that opens is a new one.
    func stop() {
        saved = nil
        waiting = [:]
        (looked, firstSeen, appSince) = ([], [:], [:])
    }

    /// The user has changed the workspace in front, and what opens from now on may be theirs. Only an app that was already
    /// starting, and has no window yet or one that nobody has compared yet, wasn't opened there.
    func userWentElsewhere() {
        guard saved != nil, !isUserElsewhere, let server else { return }
        isUserElsewhere = true
        let now = server.now(), justCame = Set(newWindows().compactMap(\.app.rawAppBundleId))
        let withWindow = Set(windowsInTree.compactMap(\.app.rawAppBundleId)).subtracting(justCame)
        for app in startingApps().union(justCame) where appSince[app] == nil { appSince[app] = now }
        giveUp { $0.pid == 0 && $0.bundleId.map(withWindow.contains) != false }
    }

    private func isBringingWindows(_ app: String) -> Bool {
        guard let since = appSince[app], let server else { return false }
        return server.now() - since <= Self.appTime
    }

    private func giveUpWhatIsGone() {
        if waiting.isEmpty || isFirstLook && isSameSession { return } // An app may have been started again meanwhile
        guard let shown = experimentalNativeTabs ? [] : shownWindows else { return }
        let unanswered = RefreshOwner.shared.unanswered
        giveUp { place in
            if shown.contains(place.id) { return false }
            if place.pid != 0 { return !unanswered.contains(place.pid) }
            guard !isSameSession, let app = place.bundleId else { return true }
            return !(appSince[app] == nil ? !isUserElsewhere : isBringingWindows(app))
        }
    }

    private func giveUp(_ isGone: (SavedWindow) -> Bool) {
        let gone = Set(waiting.values.filter(isGone).map(\.id))
        if gone.isEmpty { return }
        waiting = waiting.filter { !gone.contains($0.key) }
        saved?.windows.removeAll { gone.contains($0.id) }
    }

    private func forgetClosedWindows() {
        let missing = windowsThatMayComeBack.union(homes.keys).filter { window($0) == nil }
        if missing.isEmpty { return }
        guard let shown = shownWindows else { return }
        for id in missing where !shown.contains(id.rawId) {
            windowsThatMayComeBack.remove(id)
            homes[id] = nil
        }
    }

    // MARK: Displays

    private struct Display {
        /// The workspaces on it, and the one the user has it show. While it is away: what it gets back.
        var saved: SavedDisplay
        /// What it showed after the last pass. Not the user's choice when the engine had to show the focused workspace.
        var showed = ""
    }

    /// Every display there was, also those that are not connected now.
    private var displays: [Display] = []
    /// `monitorRearrangements` at the last look.
    private var rearrangements = 0

    /// Whatever has changed on the displays since the last look is the user's doing, unless displays came or went. Then
    /// the engine has moved workspaces around, and each display gets back what was on it. Only a workspace the user has
    /// moved, or shows on another display now, stays where it is.
    private func followDisplays() {
        gcMonitors() // The engine looks for changed displays only later in a session
        if displays.isEmpty || rearrangements != monitorRearrangements {
            connectDisplays()
            showFocused()
        } else {
            noteChoices()
        }
        noteDisplays()
    }

    /// Keys must not go to a hidden window.
    private func showFocused() {
        let workspace = globalFocus.workspace
        if !workspace.isVisible, let monitor = workspace.nodeMonitorInfo { _ = monitor.setVisibleWorkspace(workspace) }
    }

    private func index(of info: MonitorInfo) -> Int? {
        displays.firstIndex { !$0.saved.isAway && $0.saved.frame.origin == info.rect.cgRect.origin }
    }

    private func noteChoices() {
        let before = displays
        for info in globalSortedMonitorInfos {
            guard let index = index(of: info) else { continue }
            let visible = info.visibleWorkspace
            // The one with the focus may be there only because it must be on screen
            if visible.name != before[index].showed || visible != globalFocus.workspace { displays[index].saved.shows = visible.name }
            for name in info.workspaces where !before[index].saved.workspaces.contains(name) && before.contains(where: { !$0.saved.isAway && $0.saved.workspaces.contains(name) }) {
                for away in displays.indices where displays[away].saved.isAway { displays[away].saved.lose(name) }
            }
        }
    }

    private func noteDisplays() {
        let there = Set(Workspace.all.filter(\.lasts).map(\.name))
        for info in globalSortedMonitorInfos {
            guard let index = index(of: info) else { continue }
            // One without windows doesn't last. It comes back here, for example after the screen was locked
            let without = displays[index].saved.workspaces.filter { !there.contains($0) }
            displays[index].saved.workspaces = info.workspaces + without
            displays[index].showed = info.visibleWorkspace.name
        }
        displays.removeAll { $0.saved.isAway && $0.saved.workspaces.isEmpty }
        rearrangements = monitorRearrangements
    }

    private func connectDisplays() {
        let infos = globalSortedMonitorInfos, uuids = displayUUIDs()
        func uuid(_ info: MonitorInfo) -> String? { uuids.first { $0.origin == info.rect.cgRect.origin }?.uuid }
        let known = SavedArrangement.recognise(infos.map { (uuid($0), $0.name, $0.rect.cgRect) }, among: displays.map(\.saved))
        let wasAway = displays.map(\.saved.isAway)
        for index in displays.indices { displays[index].saved.isAway = true }
        for (now, index) in known {
            let info = infos[now], old = displays[index].saved
            displays[index].saved = SavedDisplay(uuid: uuid(info), name: info.name, frame: info.rect.cgRect, shows: old.shows, workspaces: old.workspaces)
        }
        // Those that stayed come first: what the user sees on them stays. In their lists are also the workspaces of those
        // that are back
        let connected = known.sorted { (wasAway[$0.value] ? 1 : 0, $0.key) < (wasAway[$1.value] ? 1 : 0, $1.key) }.map { (info: infos[$0.key], index: $0.value) }
        for (info, index) in connected {
            for name in displays[index].saved.workspaces.reversed() {
                guard let workspace = Workspace.existing(name), workspace.nodeMonitorInfo?.rect.topLeftCorner != info.rect.topLeftCorner else { continue }
                _ = info.bindWorkspace(workspace)
            }
        }
        var shown: Set<String> = []
        for (info, index) in connected {
            let names = [displays[index].saved.shows] + info.workspaces
            if let name = names.first(where: { !shown.contains($0) && WorkspaceName.parse($0).isSuccess && info.setVisibleWorkspace(.get(byName: $0)) }) {
                displays[index].saved.shows = name
            }
            shown.insert(info.visibleWorkspace.name)
        }
        for info in infos where index(of: info) == nil {
            displays.append(Display(saved: SavedDisplay(uuid: uuid(info), name: info.name, frame: info.rect.cgRect, shows: info.visibleWorkspace.name)))
        }
    }

    /// Workspaces without windows don't last, so a window that comes back may have to bring its own.
    func workspace(_ name: String) -> Workspace {
        if let there = Workspace.existing(name) { return there }
        let workspace = Workspace.get(byName: name)
        if let monitor = globalSortedMonitorInfos.first(where: { info in index(of: info).map { displays[$0].saved.workspaces.contains(name) } ?? false }) {
            _ = monitor.bindWorkspace(workspace)
        }
        return workspace
    }

    // MARK: Windows

    private struct Back {
        let window: Window
        let saved: SavedWindow
        let frame: CGRect?
        /// The same window with the same number, or another tab of it: nobody has moved it.
        let isSame: Bool
    }

    /// These belong to no workspace: they come back on the one in front.
    private var minimized: [Window] { macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self) }
    private var windowsInTree: [Window] { Workspace.all.flatMap(\.allLeafWindowsRecursive) + minimized }
    private func window(_ id: OpaqueWindowId) -> Window? { Window.get(byId: id) ?? minimized.first { $0.windowId == id } }

    private func newWindows() -> [Window] {
        windowsInTree.filter {
            $0.lifeStatus != .dead && !looked.contains($0.windowId) && !NativeTabs.shared.isLeftOut($0.windowId) && !NativeTabs.shared.isBackgroundTab($0.windowId)
        }
    }

    private func bringBack() async throws {
        guard saved != nil || isFirstLook else { return }
        missVanished()
        giveUpWhatIsGone()
        var windows = newWindows()
        guard !windows.isEmpty, let server else { return }
        let now = server.now()
        let frames = server.frames(Set(windows.map(\.windowId)))
        var found = windows.map { window in
            FoundWindow(id: window.windowId.rawId, pid: window.app.pid, bundleId: window.app.rawAppBundleId,
                        frame: frames[window.windowId], isDialog: isDialog(window.windowId))
        }
        try await readTitles(&found, windows)
        // Nothing waits from here on: no other session sees half of it. One may have been faster during the titles
        windows.removeAll { !$0.isBound || looked.contains($0.windowId) }
        looked.formUnion(windows.map(\.windowId))
        defer { if !windows.isEmpty { isFirstLook = false } }

        let byId = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowId.rawId, $0) })
        found = found.filter { byId[$0.id] != nil }
        let recognised = SavedArrangement.recognise(found, among: Array(waiting.values), shown: waiting.isEmpty ? nil : server.shown(),
                                                    screens: screens, isRunning: { [isRunning] in $0.pid != 0 && isRunning($0.pid) })
        let numbers = Dictionary(recognised.map { ($0.value.id, $0.key) }, uniquingKeysWith: { first, _ in first })
        saved = saved?.renumbered(numbers)
        LeftPlaces.renumber(numbers)
        var back: [Back] = []
        for (id, place) in recognised.sorted(by: { $0.key < $1.key }) {
            let window = byId[id]!, isSame = place.pid == window.app.pid || place.id == id
            waiting[place.id] = nil
            for name in strips.keys { strips[name]?.strip.replace(place.id, by: id) }
            if !isSame, !isSameSession, let app = window.app.rawAppBundleId, appSince[app] == nil { appSince[app] = now }
            // The user moved it. Into the Dock it only went before it was looked at
            if let first = firstSeen[window.windowId], let now = window.nodeWorkspace?.name, first != now { continue }
            back.append(Back(window: window, saved: place, frame: frames[window.windowId], isSame: isSame))
        }
        place(back)
        if isFirstLook {
            for window in windows where recognised[window.windowId.rawId] == nil && window.floatsWhenShown { takeHome(window, frames[window.windowId], nil, isSame: true) }
        }
    }

    /// Called while everything is still there, before the first window vanishes since the last change.
    func beforeWindowsVanish() {
        guard let saved else { return }
        let titles = Dictionary(saved.windows.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        // One that hasn't been compared yet may take a place that waits
        let unknown = windowsInTree.map(\.windowId).filter { !looked.contains($0) }
        var now = arrangement(without: Set(unknown.map(\.rawId)))
        now.salt = saved.salt
        for index in now.windows.indices { now.windows[index].title = titles[now.windows[index].id] ?? nil }
        self.saved = now
    }

    private func missVanished() {
        for var place in saved?.windows ?? [] where waiting[place.id] == nil {
            let id = OpaqueWindowId(place.id)
            // One that counts as closed is still in the tree for a moment, and another window may already want its place
            guard window(id)?.lifeStatus ?? .dead == .dead else { continue }
            looked.remove(id)
            firstSeen[id] = nil
            if let app = place.bundleId, isBringingWindows(app), isRunning(place.pid) { place.pid = 0 }
            waiting[id.rawId] = place
        }
    }

    /// Only where an app that was started again has several windows to tell apart.
    private func readTitles(_ found: inout [FoundWindow], _ windows: [Window]) async throws {
        guard let saved, !waiting.isEmpty else { return }
        let open = waiting.values.filter { $0.pid == 0 || !isRunning($0.pid) }
        let new = found.indices.filter { index in waiting[found[index].id] == nil && open.contains(where: found[index].couldBe) }
        let unclear = new.filter { index in
            open.count(where: found[index].couldBe) > 1 || new.contains { $0 != index && found[$0].bundleId == found[index].bundleId }
        }
        let titles = try await unclear.map { windows[$0] }.mapConcurrentlyOnMain(.cancellable) { try await $0.getTitle(.cancellable) }
        for (index, title) in zip(unclear, titles) { found[index].title = SavedArrangement.hash(title: title, salt: saved.salt) }
    }

    private func place(_ back: [Back]) {
        if back.isEmpty { return }
        let focused = globalFocus.windowOrNil
        let from = Set(back.compactMap(\.window.nodeWorkspace)), arriving = Set(back.map(\.window.windowId.rawId))
        for item in back where item.window.parent is MacosMinimizedWindowsContainer { bind(item, to: globalFocus.workspace) }
        // One that has come out of the Dock since stays where it did
        for (name, windows) in Dictionary(grouping: back, by: { $0.saved.minimized ? $0.window.nodeWorkspace?.name : $0.saved.workspace }) {
            if let name, WorkspaceName.parse(name).isSuccess { place(windows.filter { !($0.window.parent is MacosMinimizedWindowsContainer) }, in: name, of: arriving) }
        }
        for workspace in from { workspace.normalizeContainers() }
        for name in Set(back.map(\.saved.workspace)) {
            guard let place = saved?.workspaces.first(where: { $0.name == name }), let workspace = Workspace.existing(name) else { continue }
            LeftPlaces.restore(place, in: workspace, arriving: arriving, portrait: saved?.displays.first { $0.workspaces.contains(name) }?.isPortrait)
        }
        resetClosedWindowsCache() // It would put windows back where they were found
        guard let focused, back.contains(where: { $0.window === focused }) else { return }
        if focused.nodeWorkspace?.isVisible == true {
            _ = focused.focusWindow()
        } else {
            FocusOwner.shared.askIfUnasked() // Keys must not go to a hidden window
        }
    }

    /// `arriving` are all windows that come back now. Some may still be here, where they were found, and go elsewhere.
    private func place(_ back: [Back], in name: String, of arriving: Set<UInt64>) {
        if back.isEmpty { return }
        let workspace = workspace(name)
        let ids = Set(back.map(\.window.windowId.rawId))
        let now = SavedWorkspace(workspace, without: arriving), settled = workspace.settledShape?.only(Set(now.tree?.slots ?? []))
        for item in back { bind(item, to: workspace) }
        workspace.take(now.bringing(ids, from: places(back, in: workspace), portrait: workspace.isPortrait, settled: settled))
    }

    /// What was saved about the workspace. Versions before 3.0 saved only where its windows were.
    private func places(_ back: [Back], in workspace: Workspace) -> SavedWorkspace {
        var known = isOld ? nil : saved?.workspaces.first { $0.name == workspace.name }
        // One was away then and isn't now
        if let whole = known?.whole, back.contains(where: { item in
            item.window.parent is TilingContainer && known?.tree?.slots.contains(Int(item.window.windowId.rawId)) != true && whole.slots.contains(Int(item.window.windowId.rawId))
        }) { known?.tree = whole }
        if let known, known.tree != nil || !back.contains(where: { $0.window.parent is TilingContainer }) { return known }
        let root = workspace.rootTilingContainer, area = workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps.cgRect
        let tiles = back.filter { $0.window.parent is TilingContainer }
        // Versions before 3.0 put the windows in view in the middle of their display when they quit. Where each one was is lost then, and
        // the order in which they opened is the best guess
        let middle = tiles.first?.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
        let isLost = isOld && tiles.allSatisfy { item in
            guard item.saved.frame == nil, let middle, let frame = item.frame else { return false }
            return abs(frame.midX - middle.x) <= 1 && abs(frame.midY - middle.y) <= 1
        }
        let tiled = tiles.map { item in
            let frame = isLost ? .zero : item.saved.frame ?? item.frame ?? .zero
            return (id: item.window.windowId.rawId, x: (frame.minX - area.minX) / max(1, area.width), y: (frame.minY - area.minY) / max(1, area.height))
        }
        var result = SavedWorkspace(name: workspace.name, layout: workspace.keptRecipe, root: known?.root ?? LayoutRoot(root), tiled: tiled, portrait: workspace.isPortrait)
        result.followsDisplay = known?.followsDisplay ?? (root.autoRootOrientation == root.orientation)
        result.recent = known?.recent ?? []
        return result
    }

    private func bind(_ item: Back, to workspace: Workspace) {
        let window = item.window
        var float = item.saved.float
        if isOld, float == nil { // It didn't say why
            float = isDialog(window.windowId) ? .dialog : item.saved.floating && !workspace.floatsByMode ? .hand : nil
        }
        restoreWindowFlags(window.windowId, float, before: item.saved.before, in: workspace)
        let floats = float != nil || workspace.floatsByMode
        let later = LayoutReason.macos(prevParentKind: floats ? .floatingWindowsContainer : .tilingContainer)
        switch window.parent {
            case is MacosMinimizedWindowsContainer:
                window.layoutReason = later
            case is MacosFullscreenWindowsContainer:
                window.layoutReason = later
                window.bind(to: workspace.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
            case is MacosHiddenAppsWindowsContainer:
                window.layoutReason = later
                window.bind(to: workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
            default:
                if floats {
                    window.bindAsFloatingWindow(to: workspace)
                } else {
                    window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                }
        }
        if floats { takeHome(window, item.frame, item.saved, isSame: item.isSame) }
        window.isFullscreen = item.saved.maximized && item.saved.before == nil
        window.noOuterGapsInFullscreen = item.saved.overGaps && item.saved.before == nil
    }

    // MARK: Floating windows

    private struct Home {
        let recorded: CGRect?
        /// The display `recorded` is on.
        let display: CGRect?
        let size: CGSize
        /// The window was hidden when others closed. If it hasn't gone itself, the driver knows its place.
        var isKept = false

        func frame(on monitor: MonitorInfo) -> CGRect {
            let area = ScreenArea(frame: monitor.rect.cgRect, visible: monitor.visibleRect.cgRect)
            let recorded = recorded.map { frame in
                display.map { CGRect(x: area.frame.minX + (frame.minX - $0.minX) / $0.width * area.frame.width,
                                     y: area.frame.minY + (frame.minY - $0.minY) / $0.height * area.frame.height,
                                     width: frame.width, height: frame.height) } ?? frame
            }
            return WindowPlaces.home(size, recorded: recorded, on: area)
        }
    }

    /// The same window is where the user left it, unless a crash left it in a corner. A new one goes where the old one was.
    private func takeHome(_ window: Window, _ frame: CGRect?, _ place: SavedWindow?, isSame: Bool) {
        let isStuck = frame.map { WindowPlaces.isStuck($0, screens: screens) } ?? false
        guard isStuck || !isSame && place?.frame != nil else { return }
        let display = place?.frame.flatMap { frame in saved?.displays.first { !$0.isAway && $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }?.frame }
        homes[window.windowId] = Home(recorded: place?.frame, display: display, size: frame?.size ?? window.lastFloatingSize ?? .zero)
    }

    /// For parked windows that may be about to go, and with them the place they were parked from.
    func keepHomes(_ windows: [Window]) {
        let parked = windows.filter { $0.floatsWhenShown && SwitchDriver.shared.mayBeParked($0) && homes[$0.windowId] == nil }
        for (window, placement) in zip(parked, workspaceMenuPlacements(of: parked)) {
            guard let display = placement.monitorFrame, let visible = placement.monitorVisibleFrame else { continue }
            let frame = WindowPlaces.unparkedFrame(placement, fallback: ScreenArea(frame: display, visible: visible))
            homes[window.windowId] = Home(recorded: frame, display: display, size: frame.size, isKept: true)
        }
    }

    /// The driver takes a hidden window there once its workspace is shown.
    private func handOverHomes() {
        for (id, home) in homes {
            guard let window = Window.get(byId: id), window.lifeStatus != .dead else { continue } // The screen may be locked
            if window.parent is TilingContainer || home.isKept && SwitchDriver.shared.mayBeParked(window) { homes[id] = nil; continue }
            guard window.isFloating, let monitor = window.nodeMonitorInfo else { continue }
            homes[id] = nil
            let frame = home.frame(on: monitor)
            window.setAxFrame(Point(x: frame.minX, y: frame.minY), frame.size)
            window.lastFloatingSize = frame.size
        }
    }

    /// Where a floating window will be once its workspace is shown, when that is not where it is or was hidden from.
    func home(of window: Window) -> CGRect? {
        homes[window.windowId].flatMap { home in window.floatsWhenShown ? window.nodeMonitorInfo.map(home.frame) : nil }
    }

    // MARK: Saving

    /// Everything as it is now, and windows and displays that are still missing where they will come back to. Without
    /// titles: those are the host's to add. Reads no app over Accessibility and is safe on quit.
    func arrangement() -> SavedArrangement {
        // Found a moment ago and not back in its place yet: that place counts, not where it was found
        arrangement(without: Set(waiting.keys).subtracting(looked.map(\.rawId)))
    }

    private func arrangement(without unplaced: Set<UInt64>) -> SavedArrangement {
        let workspaces = Workspace.all.filter { $0.nodeMonitorInfo != nil }
        let windows = (workspaces.flatMap(\.allLeafWindowsRecursive) + minimized).filter {
            $0.lifeStatus != .dead && !NativeTabs.shared.isBackgroundTab($0.windowId) && !unplaced.contains($0.windowId.rawId)
        }
        let focus = globalFocus
        var result = SavedArrangement(focus: SavedFocus(workspace: focus.workspace.name, window: focus.windowOrNil?.windowId.rawId))
        let onScreen = windows.filter { $0.floatsWhenShown && !$0.inNativeSpace && !SwitchDriver.shared.mayBeParked($0) && homes[$0.windowId] == nil }
        let frames = onScreen.isEmpty ? [:] : server?.frames(Set(onScreen.map(\.windowId))) ?? [:]
        let screens = screens
        result.windows = zip(windows, workspaceMenuPlacements(of: windows)).compactMap { window, placement in
            SavedWindow(window, placement, frames[window.windowId].flatMap { WindowPlaces.isStuck($0, screens: screens) ? nil : $0 })
        }
        result.workspaces = workspaces.map { LeftPlaces.saved($0, without: unplaced) }.filter { !$0.recent.isEmpty }
        result.displays = displays.map(\.saved)
        if let saved { result = result.keeping(Array(waiting.values), from: saved) }
        let known = Set(result.windows.map(\.id))
        for index in result.workspaces.indices {
            let name = result.workspaces[index].name
            if tilingLayout(of: name) == .scrolling, let kept = strips[name], kept.isCurrent { result.workspaces[index].scroll = kept.saved(known) }
        }
        return result
    }
}

private func connectedDisplayUUIDs() -> [(origin: CGPoint, uuid: String)] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
    guard unsafe CGGetActiveDisplayList(32, &ids, &count) == .success else { return [] }
    return ids.prefix(Int(count)).compactMap { id in
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return (CGDisplayBounds(id).origin, CFUUIDCreateString(nil, uuid) as String)
    }
}

extension MonitorInfo {
    /// The names of its workspaces that last, the one used last first.
    @MainActor fileprivate var workspaces: [String] {
        toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()._mruChildren.compactMap { ($0 as? Workspace)?.takeIf(\.lasts)?.name }
    }
}

extension Workspace {
    @MainActor static func existing(_ name: String) -> Workspace? { all.first { $0.name == name } }

    /// The engine soon forgets one that nobody sees and that has no windows.
    @MainActor fileprivate var lasts: Bool { isVisible || !isEffectivelyEmpty }
}

extension SavedWindow {
    /// Nil for windows that belong to no workspace and won't.
    @MainActor fileprivate init?(_ window: Window, _ placement: WindowPlacement, _ frame: CGRect?) {
        let isMinimized = placement.state == .minimized
        guard let workspace = placement.workspace ?? (isMinimized ? LeftPlaces.workspace(of: window.windowId) ?? globalFocus.workspace.name : nil), !workspace.isEmpty else { return nil }
        let id = window.windowId
        let area = ScreenArea(frame: placement.monitorFrame ?? mainMonitorInfo.rect.cgRect, visible: placement.monitorVisibleFrame ?? mainMonitorInfo.visibleRect.cgRect)
        let isKnown = placement.hiddenInCorner || SavedPlaces.shared.home(of: window) != nil
        let place = isKnown ? WindowPlaces.unparkedFrame(placement, fallback: area) : placement.floating ? frame : placement.tileFrame
        let before = placement.floating ? frameBeforeMaximizing(id) : nil // Tiled since, it is no longer maximized
        self.init(id: id.rawId, pid: placement.pid, bundleId: placement.bundleId, workspace: workspace, frame: place?.roundedToHundredths,
                  floating: placement.floating, float: placement.floating ? floatReason(id) : nil, maximized: window.isFullscreen || before != nil,
                  overGaps: window.isFullscreen && window.noOuterGapsInFullscreen, before: before, minimized: isMinimized)
    }
}

extension SavedWorkspace {
    /// A workspace as it is now, without the windows in `left`.
    @MainActor init(_ workspace: Workspace, without left: Set<UInt64> = []) {
        let root = workspace.rootTilingContainer
        let windows = workspace.windowsByRecency.filter { $0.lifeStatus != .dead }.map(\.windowId).filter { !left.contains($0.rawId) && !NativeTabs.shared.isBackgroundTab($0) }
        let recent = windows.map(\.rawId), there = Set(recent)
        let keeps = !workspace.floatsByMode, layout = workspace.keptRecipe
        let tree = keeps ? workspace.tilingShape { there.contains($0.rawId) } : nil
        let order = layout == nil ? [] : slotOrders[workspace.name].map { $0.map(\.rawId).filter(there.contains) } ?? tree?.slots.map(UInt64.init) ?? []
        self.init(name: workspace.name, keeps: keeps, layout: layout, root: LayoutRoot(root),
                  followsDisplay: root.autoRootOrientation == root.orientation, tree: tree, order: order, recent: recent)
    }
}

extension LayoutRoot {
    init(_ container: TilingContainer) { self.init(vertical: container.orientation == .v, accordion: container.layout == .accordion) }
}

extension CGRect {
    /// Without what computing with fractions of a display adds.
    fileprivate var roundedToHundredths: CGRect {
        func round(_ number: CGFloat) -> CGFloat { (number * 100).rounded() / 100 }
        return CGRect(x: round(minX), y: round(minY), width: round(width), height: round(height))
    }
}

extension Workspace {
    /// The tiled windows that `counts`, and the sizes they have, or will have once the workspace is shown. Slots are
    /// window numbers. Windows that take no space are left out. One that has just been found is best left out too: it
    /// has a size AeroSpace guessed, which the others would seem to have given up.
    @MainActor func tilingShape(_ counts: (OpaqueWindowId) -> Bool) -> LayoutShape? {
        rootTilingContainer.shape(tilingArea?.size ?? .zero, counts)
    }
}

extension Workspace {
    /// What the tiled windows share, as in `FramePlan`.
    @MainActor fileprivate var tilingArea: Rect? {
        guard let area = nodeMonitorInfo?.visibleRectPaddedByOuterGaps else { return nil }
        return Rect(topLeftX: area.topLeftX, topLeftY: area.topLeftY, width: area.width, height: area.height - 1)
    }
}

extension TilingContainer {
    /// How these children share this length: what their weights leave over, or take too much, is divided evenly.
    @MainActor private func shares(of length: CGFloat, among children: [TreeNode]) -> [CGFloat] {
        let weights = children.map { $0.getWeight(orientation) }
        let extra = (length - weights.reduce(0, +)) / CGFloat(max(1, weights.count))
        return weights.map { $0 + extra }
    }

    @MainActor fileprivate func shape(_ size: CGSize, _ counts: (OpaqueWindowId) -> Bool) -> LayoutShape? {
        let isRow = orientation == .h
        let children = inhabitedChildren.filter { $0.allLeafWindowsRecursive.contains { $0.lifeStatus.isInhabited && counts($0.windowId) } }
        var shares = layout == .tiles ? shares(of: isRow ? size.width : size.height, among: children) : children.map { _ in 1 }
        if shares.contains(where: { $0 <= 0 }) { shares = children.map { $0.getWeight(orientation) } }
        let parts = zip(children, shares).compactMap { child, share -> LayoutShapePart? in
            let childSize = layout == .accordion ? size : isRow ? CGSize(width: share, height: size.height) : CGSize(width: size.width, height: share)
            let shape = (child as? Window).map { LayoutShape.slot(Int($0.windowId.rawId)) } ?? (child as? TilingContainer)?.shape(childSize, counts)
            return shape.map { LayoutShapePart(weight: Double(share), shape: $0) }
        }
        if parts.isEmpty { return nil }
        if layout == .tiles || parts.count == 1 { return .tiles(vertical: orientation == .v, weighted: parts) }
        return .accordion(vertical: orientation == .v, parts.map(\.shape))
    }
}

// MARK: - Host API

/// Hands over what the last run saved, or nil when there is nothing. Call it before `initAppBundle`. `sameSession` says
/// whether window numbers and processes in it still mean the same.
@MainActor public func workspaceMenuRestore(_ saved: SavedArrangement?, sameSession: Bool) { SavedPlaces.restore(saved, sameSession: sameSession) }

/// Everything a restart needs, as it is now. The host adds the titles.
@MainActor public func workspaceMenuArrangement() -> SavedArrangement { SavedPlaces.shared.arrangement() }

/// Whether saved windows can still come back.
@MainActor public func workspaceMenuIsWaiting() -> Bool { SavedPlaces.shared.isWaiting }

/// The time for apps to bring their windows after another start of the Mac is over.
@MainActor public func workspaceMenuStopWaiting() { SavedPlaces.shared.stop() }

/// Called in every layout pass once workspaces and trees are what they will be. Installed by the host, which saves them.
@MainActor public var workspaceMenuArrangementNoted: (@MainActor () -> Void)?
