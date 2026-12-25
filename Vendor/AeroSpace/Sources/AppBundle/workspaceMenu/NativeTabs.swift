import AppKit
import Common
import Strip

// WorkspaceMenu extension: a native macOS tab group counts as one window.
//
// Every native tab is a window with its own id. macOS shows the selected one and takes the others off every Space,
// but keeps them alive, so the engine keeps a place for each tab it once saw selected and that place stays empty.
//
// Each layout pass asks the window server which windows are on any Space (one call). From that:
//   - A tab switch or a closed tab: one window left and another of the same app appeared with the same frame. The
//     new one takes over the old one's place, size, slot, floating state and workspace. Nothing else moves.
//     If the window was on its way, macOS may have moved only one of the two tabs. So the frame may also be one that
//     the old tab had when it left, or was asked for. If the two are known to belong together, it can be any frame.
//     A command that comes before the pass looks first, so it acts on the window and not only on its new tab.
//   - A window on no Space whose frame is that of a shown window of the same app (or that was seen in its tab group)
//     is a background tab. After `settle` it takes no space. It is only marked, not moved, so a window marked by
//     mistake is back in its place at the first pass that sees it on a Space again.
//   - A new window that appears exactly on top of a shown one of the same app may be a tab whose old tab has not
//     left yet. It is held back for `settle`, so the layout stays as it is instead of drawing an extra column.
// Windows on another Space or in native fullscreen are on a Space, so they never count as background tabs.
// Nothing happens when the query fails, or when the config turns on upstream's `experimental-native-tabs`.

/// What the window server knows. Window ids are CGWindowIDs, which are also the engine's ids while
/// `experimental-native-tabs` is off.
struct NativeTabsServer {
    /// Every window on any Space, or nil when the query failed.
    var shown: @MainActor () -> Set<UInt64>?
    /// Frames in the engine's top-left coordinates. Also for windows on no Space.
    var frames: @MainActor (Set<OpaqueWindowId>) -> [OpaqueWindowId: CGRect]
    var now: @MainActor () -> TimeInterval
    /// Every normal window of this app that exists, also the tabs that wait behind another one. Those keep the frame that they had when they
    /// were in front.
    var windows: @MainActor (Int32) -> [OpaqueWindowId: (frame: CGRect, isOnScreen: Bool)] = { _ in [:] }

    static let live = NativeTabsServer(
        shown: {
            NSWindow.windowNumbers(options: [.allApplications, .allSpaces]).map { Set($0.map(\.uint64Value)) }
        },
        frames: { ids in
            var values: [UnsafeRawPointer?] = unsafe ids.map { unsafe UnsafeRawPointer(bitPattern: UInt($0.rawId)) }
            guard let array = values.withUnsafeMutableBufferPointer({ unsafe CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }),
                  let rows = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] else { return [:] }
            var result: [OpaqueWindowId: CGRect] = [:]
            for row in rows {
                guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint64Value,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
                result[OpaqueWindowId(id)] = rect
            }
            return result
        },
        now: { ProcessInfo.processInfo.systemUptime },
        windows: { pid in
            var result: [OpaqueWindowId: (frame: CGRect, isOnScreen: Bool)] = [:]
            for row in CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [] {
                guard row[kCGWindowOwnerPID as String] as? Int32 == pid, row[kCGWindowLayer as String] as? Int == 0,
                      let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint64Value,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
                result[OpaqueWindowId(id)] = (rect, row[kCGWindowIsOnscreen as String] as? Bool == true)
            }
            return result
        },
    )
}

@MainActor var nativeTabsServerForTests: NativeTabsServer? = nil

@MainActor
final class NativeTabs {
    static let shared = NativeTabs()

    /// How long a window must look like a background tab, or sit exactly on top of another, before that counts.
    static let settle: TimeInterval = 0.25
    /// How long the place of a closed tab waits for the next one. A tab that still exists waits as long as it takes:
    /// the engine registers no new window while the mouse button is down, as when clicking a tab slowly.
    static let closedWait: TimeInterval = 1
    /// A tab that changed this long before or after the displays did can have been moved by that.
    static let movedWait: TimeInterval = 5
    /// A window marked by mistake gets the exact sizes around it back when it returns within this time.
    static let restoreWindow: TimeInterval = 10

    private struct Mark { let since: TimeInterval; let before: TreeSnapshot? }
    private struct Left { let since: TimeInterval; let places: [CGRect] }

    /// Tabs known to belong together: the same number, the same tab group.
    private var groups: [OpaqueWindowId: Int] = [:]
    private var nextGroup = 0
    /// Background tabs of tiled and floating windows. They take no space.
    private var background: [OpaqueWindowId: Mark] = [:]
    /// Background tabs of native fullscreen windows. Only left out of lists of fullscreen windows.
    private var fullscreenBackground: Set<OpaqueWindowId> = []
    /// New windows on top of another window of their app, held back since.
    private var held: [OpaqueWindowId: TimeInterval] = [:]
    /// Windows that look like background tabs, since when.
    private var suspected: [OpaqueWindowId: TimeInterval] = [:]
    /// Windows that were shown and no longer are, since when, and where they were or were going.
    private var left: [OpaqueWindowId: Left] = [:]
    private var known: Set<OpaqueWindowId> = []
    /// The displays as a pass saw them last, and when it saw that they had changed. macOS moves the windows then.
    private var displays: (areas: Set<CGRect>, changedAt: TimeInterval)?
    /// Where a window was when a pass first saw it. One that its app opened as a tab came in the place of the tab before it.
    private var firstFrames: [OpaqueWindowId: CGRect] = [:]
    private var shownBefore: Set<OpaqueWindowId> = []
    private var observing = false
    /// Every workspace before this refresh changed it, and the one a closed window was on.
    private var snapshots: [String: TreeSnapshot] = [:]
    private var closed: [OpaqueWindowId: TreeSnapshot] = [:]

    func reset() {
        groups = [:]
        ended = []
        stopObserving()
    }

    private func stopObserving() {
        // As without this file: every window counts.
        for id in Set(background.keys).union(held.keys) {
            guard let window = Window.get(byId: id) else { continue }
            window.lifeStatus = .alive
            window.nodeWorkspace?.normalizeContainers()
        }
        background = [:]
        fullscreenBackground = []
        held = [:]
        suspected = [:]
        left = [:]
        known = []
        firstFrames = [:]
        shownBefore = []
        snapshots = [:]
        closed = [:]
        displays = nil
        observing = false
    }

    // MARK: Questions

    /// Takes no space in the layout for now.
    func isLeftOut(_ id: OpaqueWindowId) -> Bool { background[id] != nil || held[id] != nil }

    /// A window that opened since the last layout pass. The pass finds out whether it is a tab.
    func isUnseen(_ id: OpaqueWindowId) -> Bool { observing && !known.contains(id) }

    func isBackgroundTab(_ id: OpaqueWindowId) -> Bool { background[id] != nil || fullscreenBackground.contains(id) }

    /// The tab to act on for a window id recorded earlier: the one showing now, when the recorded one is in the
    /// background or closed.
    func showing(_ id: OpaqueWindowId) -> OpaqueWindowId {
        if shownBefore.contains(id) { return id }
        return shownMember(of: id) ?? id
    }

    private func shownMember(of id: OpaqueWindowId) -> OpaqueWindowId? {
        guard let group = groups[id] else { return nil }
        return shownBefore.first { $0 != id && groups[$0] == group }
    }

    // MARK: Closing

    /// On any Space. If not, another tab is in front of it, also one that no pass has seen yet. True if nobody knows.
    func isShown(_ id: OpaqueWindowId) -> Bool {
        shownNow?.contains(id.rawId) ?? true
    }

    /// The windows on any Space. Nil if nobody knows.
    var shownNow: Set<UInt64>? { server?.shown().flatMap { $0.isEmpty ? nil : $0 } }

    /// Another tab may show once this one has closed: one that waits behind it, or a window of its app that shows nowhere and that nobody
    /// knows. It can have been there since before the engine started.
    func mayHaveTabBehind(_ window: Window) -> Bool {
        if let group = groups[window.windowId], fullscreenBackground.union(background.keys).contains(where: { $0 != window.windowId && groups[$0] == group }) { return true }
        guard let server, let shown = server.shown(), !shown.isEmpty else { return false }
        return server.windows(window.app.pid).contains { id, other in
            id != window.windowId && !other.isOnScreen && !shown.contains(id.rawId) && isNoWindowYet(id) && !isHelper(other.frame)
        }
    }

    /// Its app has no other window that the person could go back to, as far as anybody can tell: also not on another Space. If macOS doesn't
    /// say, there may be one. Many apps keep windows that they have closed or never shown. Those are on no Space, and don't count. Tabs are on
    /// none either, but the window itself has the list of its tabs (`isListedAlone`).
    func isOnlyWindow(_ window: Window) -> Bool {
        let pid = window.app.pid
        if Window.all.contains(where: { $0 !== window && $0.app.pid == pid && $0.lifeStatus != .dead && !($0.parent is MacosPopupWindowsContainer) }) { return false }
        guard let server else { return true }
        guard let shown = server.shown(), !shown.isEmpty else { return false }
        return !server.windows(pid).contains { id, other in id != window.windowId && shown.contains(id.rawId) && isNoWindowYet(id) && !isHelper(other.frame) }
    }

    /// Its app no longer has it. Many apps keep it all the same, and then the window server has it out of sight until they quit.
    func hasClosed(_ id: OpaqueWindowId) { ended.insert(id) }
    private var ended: Set<OpaqueWindowId> = []

    /// The windows of this app on the screen, also those that the engine doesn't know.
    func onScreen(_ pid: Int32) -> Set<OpaqueWindowId> {
        server?.windows(pid).filter { $1.isOnScreen && !isHelper($1.frame) }.keys.toSet() ?? []
    }

    /// Nobody knows it, or not as a window of its own.
    private func isNoWindowYet(_ id: OpaqueWindowId) -> Bool {
        guard let window = Window.get(byId: id) else { return !ended.contains(id) }
        return window.isNewSince != nil || isLeftOut(id) || fullscreenBackground.contains(id) || window.nodeWorkspace != nil && isUnseen(id)
    }

    /// AppKit gives every app such a window, and some have a small one. The menu bar's are flat.
    private func isHelper(_ frame: CGRect) -> Bool {
        frame.width < 100 || frame.height < 100 || frame.minX == 0 && frame.size == CGSize(width: 500, height: 500)
    }

    /// Another tab is where this window was, and the tree doesn't have it there yet.
    func nextTabShows(after window: Window) -> Bool {
        guard let server else { return false }
        let id = window.windowId, all = server.windows(window.app.pid)
        let there = places(of: id, [:]) + [window.lastAppliedLayoutPhysicalRect?.cgRect, all[id]?.frame].compactMap { $0 }
        return all.contains { other, seen in
            guard other != id, seen.isOnScreen, isNoWindowYet(other) else { return false }
            return groups[id] != nil && groups[other] == groups[id] || isAt(seen.frame, there) || there.contains { sameFrame($0, seen.frame, slack: 48) }
        }
    }

    // MARK: Hooks

    private var server: NativeTabsServer? {
        if experimentalNativeTabs { return nil } // Upstream's own support is on
        return nativeTabsServerForTests ?? (isUnitTest ? nil : .live)
    }

    /// Start of every model refresh, before commands run: the answers of the apps made windows alive again. No query.
    func beforeModelChanges() {
        guard observing else { bringStripsInLine(); return }
        applyStatuses()
        noteClosedWindows()
        bringStripsInLine() // Closed windows are noted with the strip they were in
        snapshots = [:]
        for workspace in Workspace.all { snapshots[workspace.name] = TreeSnapshot(workspace) }
    }

    /// Start of every command, which acts on the window in front. That can be a tab that no layout pass has seen shown yet.
    func beforeCommand(in front: Window) async throws {
        if observing, !shownBefore.contains(front.windowId) { try await beforeLayout() }
    }

    /// Start of every layout pass, before any frame.
    func beforeLayout() async throws {
        guard let server, let shownNow = server.shown(), !shownNow.isEmpty else { stopObserving(); return }
        // Only suspects that waited long enough are asked, once, whether they are minimized or entering fullscreen.
        var notTabs: Set<OpaqueWindowId> = []
        for window in managedWindows() where !shownNow.contains(window.windowId.rawId) && !window.inNativeSpace {
            guard let since = suspected[window.windowId], server.now() - since >= Self.settle else { continue }
            if let state = try await window.getMacosWindowNativeState(.cancellable), state != .normal { notTabs.insert(window.windowId) }
        }
        update(server, shownNow, notTabs) // No suspension point: the tree cannot change halfway
    }

    // MARK: Update

    private func managedWindows() -> [Window] {
        Workspace.all.flatMap(\.allLeafWindowsRecursive).filter {
            ($0.parent is TilingContainer || $0.parent is FloatingWindowsContainer || $0.inNativeSpace) &&
                $0.lifeStatus != .dead && !$0.app.isHidden
        }
    }

    private func update(_ server: NativeTabsServer, _ shownNow: Set<UInt64>, _ notTabs: Set<OpaqueWindowId>) {
        let now = server.now()
        let windows = Dictionary(managedWindows().map { ($0.windowId, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = Set(windows.keys.filter { shownNow.contains($0.rawId) })
        // What we know about these stays until they are back in the tree, which can be a moment after their app is back. Another tab can be in
        // front then
        let hidden = Set(Window.all.filter { $0.app.isHidden || $0.parent is MacosHiddenAppsWindowsContainer }.map(\.windowId))
        noteClosedWindows()
        fullscreenBackground = fullscreenBackground.filter { windows[$0]?.inNativeSpace == true }

        // Everything counts as alive while the tree changes. The marks are applied at the end.
        for id in Set(background.keys).union(held.keys) { windows[id]?.lifeStatus = .alive }
        for workspace in Set(Set(background.keys).union(held.keys).compactMap { windows[$0]?.nodeWorkspace }) {
            workspace.normalizeContainers()
        }

        let areas = Set(globalUnsortedMonitorInfos.map(\.rect.cgRect))
        if areas != displays?.areas { displays = (areas, displays == nil ? -.infinity : now) }
        let back = shown.intersection(left.keys) // They were away themselves, so they took nobody's place
        for id in back { left[id] = nil }
        if observing {
            let gone = shownBefore.subtracting(shown).filter { windows[$0] != nil || closed[$0] != nil }
            let frames = gone.isEmpty ? [:] : server.frames(gone)
            for id in gone { left[id] = Left(since: now, places: places(of: id, frames)) }
        }
        left = left.filter { windows[$0.key] != nil || hidden.contains($0.key) || closed[$0.key] != nil && now - $0.value.since <= Self.closedWait }
        closed = closed.filter { left[$0.key] != nil }

        let appeared = observing ? shown.subtracting(shownBefore).subtracting(back) : []
        let unshown = Set(windows.keys).subtracting(shown)
        let unsettled = unshown.filter { background[$0] == nil && !fullscreenBackground.contains($0) }
        let arriving = appeared.union(held.keys).intersection(shown)
        var frames: [OpaqueWindowId: CGRect] = [:]
        if !arriving.isEmpty || !unsettled.isEmpty {
            let pids = Set(arriving.union(unsettled).compactMap { windows[$0]?.app.pid })
            frames = server.frames(Set(windows.values.filter { pids.contains($0.app.pid) }.map(\.windowId)).union(left.keys))
        }

        for id in arriving where firstFrames[id] == nil { firstFrames[id] = frames[id] }
        shownBefore = shown.union(shownBefore.intersection(hidden)) // `shownMember` answers for this pass from here on

        // 1. A tab took another one's place. If the next one comes right after it, no pass has seen it settle, and it is behind already. Then it is
        // as if a pass had come in between: it takes the place, and the next one takes it from there.
        let covered = unsettled.filter { id in (isUnseen(id) || held[id] != nil) && windows[id].map(nextTabShows) == true }
        for id in covered { (left[id], held[id]) = (nil, nil) }
        var paired: Set<OpaqueWindowId> = []
        for id in covered.sorted(by: { $0.rawId < $1.rawId }) + arriving.sorted(by: { $0.rawId < $1.rawId }) {
            defer { if covered.contains(id) { left[id] = Left(since: now, places: places(of: id, frames)) } }
            guard let window = windows[id], let old = leftTab(for: window, windows, frames) else { continue }
            if let oldWindow = windows[old] {
                takePlace(of: oldWindow, by: window)
                if window.inNativeSpace { fullscreenBackground.insert(old) } else { background[old] = Mark(since: now, before: nil) }
            } else if let snapshot = closed[old] {
                takePlace(ofClosed: old, snapshot, by: window)
            }
            join(id, to: old)
            left[old] = nil
            closed[old] = nil
            suspected[old] = nil
            held[id] = nil
            background[id] = nil
            fullscreenBackground.remove(id)
            paired.insert(id)
        }

        // 2. Other windows that appeared: hold one that may be a tab, bring back one that was marked.
        for id in arriving.subtracting(paired).sorted(by: { $0.rawId < $1.rawId }) {
            guard let window = windows[id] else { continue }
            let mark = background[id]
            let knownTab = mark != nil && groups[id] != nil && mark?.before == nil
            let onTop = !window.inNativeSpace && (!known.contains(id) || held[id] != nil || knownTab) &&
                shown.contains { other in
                    other != id && !appeared.contains(other) && held[other] == nil &&
                        windows[other]?.app.pid == window.app.pid && sameFrame(frames[id], frames[other])
                }
            if onTop, now - (held[id] ?? now) < Self.settle {
                held[id] = held[id] ?? now
                continue
            }
            held[id] = nil
            background[id] = nil
            groups[id] = nil // On its own now: dragged out, or never a tab
            if let mark, let before = mark.before, now - mark.since <= Self.restoreWindow { _ = before.restore() }
        }

        // 3. Windows on no Space that belong to a shown window.
        for id in unsettled {
            guard let window = windows[id], !notTabs.contains(id), let owner = owner(of: window, windows, frames) else { suspected[id] = nil; continue }
            let since = suspected[id] ?? now
            // A tab already seen in this group (its window left fullscreen or was restored) needs no second look. A new one that no pass has seen
            // settle can't wait: with a tile of its own it would move away, and never look like a tab again.
            let isKnownTab = groups[id] != nil && groups[id] == groups[owner]
            guard now - since >= Self.settle || isKnownTab || isUnseen(id) || held[id] != nil else { suspected[id] = since; continue }
            suspected[id] = nil
            left[id] = nil
            join(id, to: owner)
            if window.inNativeSpace {
                fullscreenBackground.insert(id)
            } else {
                // One whose place was just taken keeps the mark from above, which says that it is a tab for certain
                background[id] = background[id] ?? Mark(since: now, before: window.nodeWorkspace.flatMap { snapshots[$0.name] })
                // It can't come to the front any more. A tab opened so soon after its window that no pass has seen that one
                if globalFocus.windowOrNil == window, let other = windows[owner], other.nodeWorkspace === window.nodeWorkspace { refocus(window, id, other) }
            }
        }

        // Forget what no longer applies.
        let away = hidden.union(Window.all.filter { $0.layoutReason != .standard }.map(\.windowId)) // They come back as what they were
        background = background.filter { id, _ in windows[id].map { unshown.contains(id) && !$0.inNativeSpace } ?? away.contains(id) }
        fullscreenBackground = fullscreenBackground.filter { unshown.contains($0) && windows[$0]?.inNativeSpace == true }
        held = held.filter { shown.contains($0.key) }
        suspected = suspected.filter { unshown.contains($0.key) }
        known = Set(windows.keys).union(away)
        firstFrames = firstFrames.filter { known.contains($0.key) }
        let liveGroups = Set(known.compactMap { groups[$0] })
        groups = groups.filter { liveGroups.contains($0.value) }

        for id in background.keys { if let window = windows[id] { followGroup(window, windows) } }
        observing = true
        applyStatuses()
        publishNativeSpaceChanges()
        if !held.isEmpty || !suspected.isEmpty {
            RefreshOwner.shared.request(.layout, .globalObserver("nativeTabs"), .after(.milliseconds(Int(Self.settle * 1000) + 30)))
        }
    }

    private func applyStatuses() {
        var changed: Set<Workspace> = []
        for id in Set(background.keys).union(held.keys) {
            guard let window = Window.get(byId: id), !window.inNativeSpace, window.lifeStatus != .dead else { continue }
            window.lifeStatus = .invisible
            if let workspace = window.nodeWorkspace { changed.insert(workspace) }
        }
        for workspace in changed { workspace.normalizeContainers() }
    }

    /// Windows that were in the tree at the last snapshot and that are gone from the engine, or count as closed.
    private func noteClosedWindows() {
        for snapshot in snapshots.values {
            for id in snapshot.allIds where closed[id] == nil && Window.get(byId: id)?.lifeStatus ?? .dead == .dead { closed[id] = snapshot }
        }
    }

    // MARK: Matching

    /// Rounded frames, and the few points a window's opening animation is off.
    private func sameFrame(_ a: CGRect?, _ b: CGRect?, slack: CGFloat = 8) -> Bool {
        guard let a, let b else { return false }
        return abs(a.minX - b.minX) <= 8 && abs(a.minY - b.minY) <= 8 &&
            abs(a.width - b.width) <= slack && abs(a.height - b.height) <= slack
    }

    /// Where a tab that isn't shown may have been last, or may be by now.
    private func places(of id: OpaqueWindowId, _ frames: [OpaqueWindowId: CGRect]) -> [CGRect] {
        SwitchDriver.shared.places(of: UInt32(truncatingIfNeeded: id.rawId)) + [frames[id]].compactMap { $0 }
    }

    /// A window that moves gets its position first and then its size, so each may be from another one of the places.
    private func isAt(_ frame: CGRect, _ places: [CGRect]) -> Bool {
        places.contains { sameFrame(CGRect(origin: $0.origin, size: frame.size), frame) } &&
            places.contains { sameFrame(CGRect(origin: frame.origin, size: $0.size), frame) }
    }

    /// The tab `window` replaced: one of the same app that just left, where the new one is now. nil when unclear.
    private func leftTab(for window: Window, _ windows: [OpaqueWindowId: Window], _ frames: [OpaqueWindowId: CGRect]) -> OpaqueWindowId? {
        guard let frame = frames[window.windowId] else { return nil }
        let candidates = left.keys.filter { id in
            guard id != window.windowId else { return false }
            if let old = windows[id] { return old.app.pid == window.app.pid && old.inNativeSpace == window.inNativeSpace }
            return closed[id]?.places[id].map { $0.pid == window.app.pid && $0.fullscreen == window.inNativeSpace } == true
        }
        let matches = candidates.filter { id in
            // The window server forgot it. Its tile is close: apps with character cells are a little smaller.
            if windows[id] == nil, frames[id] == nil, sameFrame(closed[id]?.places[id]?.tile, frame, slack: 48) { return true }
            return isAt(frame, left[id]!.places + places(of: id, frames))
        }
        if let only = matches.singleOrNil() { return only }
        // Its row passes under the fingers, or glides. The new tab stands where the old one was some steps before
        if matches.isEmpty, isUnseen(window.windowId) || held[window.windowId] != nil,
           let only = candidates.filter({ id in
               guard let old = windows[id], let row = old.scrollingWorkspace, RowGlides.shared.hasJustMoved(row.name) else { return false }
               return (left[id]!.places + places(of: id, frames)).contains { sameFrame(CGRect(x: frame.minX, y: $0.minY, width: $0.width, height: $0.height), frame, slack: 48) }
           }).singleOrNil() { return only }
        // macOS has moved the windows since, and nobody saw the old tab where the new one is. If only one can have left for it, it was that one
        if matches.isEmpty, isUnseen(window.windowId) || held[window.windowId] != nil,
           let now = server?.now(), let changedAt = displays?.changedAt, now - changedAt <= Self.restoreWindow,
           let only = candidates.filter({ windows[$0] != nil && abs(left[$0]!.since - changedAt) <= Self.movedWait }).singleOrNil() { return only }
        guard let group = groups[window.windowId] else {
            // A new tab. If one that has closed had a next one, that has shown by now. So it is the one that has left the screen and is still there
            return matches.filter { windows[$0] != nil }.singleOrNil()
        }
        // An app that is late can move a tab when that one is in front again. So a tab of this group can be anywhere.
        return (matches.isEmpty ? candidates : matches).filter { groups[$0] == group }.singleOrNil()
    }

    /// The shown window whose background tab `window` is.
    private func owner(of window: Window, _ windows: [OpaqueWindowId: Window], _ frames: [OpaqueWindowId: CGRect]) -> OpaqueWindowId? {
        if let member = shownMember(of: window.windowId), windows[member]?.inNativeSpace == window.inNativeSpace { return member }
        let others = shownBefore.sorted { $0.rawId < $1.rawId }.filter { id in
            windows[id].map { $0.app.pid == window.app.pid && $0.inNativeSpace == window.inNativeSpace } == true
        }
        // In the corner all windows of an app can stand alike. One that was on the screen itself has no owner there
        let isOwnWindow = !isUnseen(window.windowId)
        if let same = others.first(where: { id in
            sameFrame(frames[id], frames[window.windowId]) && !(isOwnWindow && windows[id].map(SwitchDriver.shared.mayBeParked) == true)
        }) { return same }
        // Its app was so slow to name it that the next tab has gone to its tile already. That one came where this one still is
        return isUnseen(window.windowId) ? others.first { sameFrame(firstFrames[$0], frames[window.windowId]) } : nil
    }

    /// Puts a tab in another one's group, leaving the group it was in (it may have been dragged over).
    private func join(_ id: OpaqueWindowId, to other: OpaqueWindowId) {
        if groups[other] == nil {
            nextGroup += 1
            groups[other] = nextGroup
        }
        groups[id] = groups[other]
    }

    // MARK: Moving a place from tab to tab

    private func takePlace(of old: Window, by new: Window) {
        guard let parent = old.parent, let workspace = old.nodeWorkspace else { return }
        let focused = globalFocus.windowOrNil
        let previous = new.nodeWorkspace
        let weight = (parent as? TilingContainer).map { old.getWeight($0.orientation) } ?? WEIGHT_AUTO
        new.unbindFromParent()
        bringToLife(parent)
        new.bind(to: parent, adaptiveWeight: weight, index: old.ownIndex(in: .all) ?? INDEX_BIND_LAST)
        new.lastFloatingSize = old.lastFloatingSize
        (old.usedAt, new.usedAt) = (min(old.usedAt, new.usedAt), max(old.usedAt, new.usedAt)) // As recent as the more recent of the two
        new.isFullscreen = old.isFullscreen
        new.noOuterGapsInFullscreen = old.noOuterGapsInFullscreen
        new.layoutReason = old.layoutReason
        old.isFullscreen = false
        replaceInState(old.windowId, by: new.windowId, workspace.name)
        SwitchDriver.shared.tabChanged(from: old.number, to: new.number)
        previous?.normalizeContainers() // The container the new tab left may be empty
        refocus(focused, old.windowId, new)
        resetClosedWindowsCache() // A frozen world would bring the old tab back into the layout
    }

    private func takePlace(ofClosed old: OpaqueWindowId, _ snapshot: TreeSnapshot, by new: Window) {
        guard let workspace = Workspace.all.first(where: { $0.name == snapshot.workspace }), let place = snapshot.places[old] else { return }
        let focused = globalFocus.windowOrNil
        let previous = new.nodeWorkspace
        replaceInState(old, by: new.windowId, workspace.name, before: snapshot)
        SwitchDriver.shared.tabChanged(from: UInt32(truncatingIfNeeded: old.rawId), to: new.number)
        if place.fullscreen {
            if new.nodeWorkspace !== workspace { new.bind(to: workspace.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST) }
        } else if place.floating {
            if new.nodeWorkspace !== workspace || !new.isFloating { new.bindAsFloatingWindow(to: workspace) }
            new.lastFloatingSize = place.floatingSize ?? new.lastFloatingSize
        } else {
            if new.nodeWorkspace !== workspace || !(new.parent is TilingContainer) {
                new.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            }
            new.isFullscreen = place.enlarged
            if !snapshot.restore(replacing: old, by: new.windowId),
               let before = snapshot.tiledIds.prefix(while: { $0 != old }).reversed()
                   .compactMap({ id in workspace.rootTilingContainer.allLeafWindowsRecursive.first { $0.windowId == id && $0 != new } }).first,
               let parent = before.parent as? TilingContainer
            {
                // Other windows changed too. Go behind the window that was in front of the closed tab.
                new.unbindFromParent()
                bringToLife(parent)
                new.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: (before.ownIndex(in: .all) ?? 0) + 1)
            }
        }
        previous?.normalizeContainers()
        refocus(focused, old, new)
        resetClosedWindowsCache()
    }

    /// The tab that goes may have been the last one in there that wasn't closed yet.
    private func bringToLife(_ node: TreeNode) {
        for case let container as TilingContainer in node.parentsWithSelf { container.lifeStatus = .alive }
    }

    private func refocus(_ focused: Window?, _ old: OpaqueWindowId, _ new: Window) {
        if FocusOwner.shared.replaced(old, by: new) { return }
        if let focused, focused.windowId == old || focused.windowId == RefreshOwner.shared.heir(of: old) || focused == new && FocusOwner.shared.requests.isSettled(on: new.windowId) { _ = new.focusWindow() }
    }

    private func replaceInState(_ old: OpaqueWindowId, by new: OpaqueWindowId, _ workspace: String, before: TreeSnapshot? = nil) {
        replaceSlot(old, by: new, workspace, order: before?.slotOrder, strip: before?.strip)
        replaceWindowFlags(old, by: new, workspace)
        replaceInWindowSet(old, by: new, workspace)
        LeftPlaces.replace(old, by: new)
        DisplayPath.shared.replace(old, by: new)
        FloatingMoves.shared.replace(old, by: new)
    }

    /// A background tab stays with its group, so it never keeps an empty workspace alive.
    private func followGroup(_ window: Window, _ windows: [OpaqueWindowId: Window]) {
        guard let member = shownMember(of: window.windowId).flatMap({ windows[$0] }), !member.inNativeSpace,
              let workspace = member.nodeWorkspace,
              workspace !== window.nodeWorkspace || member.isFloating != window.isFloating else { return }
        let parent: NonLeafTreeNodeObject = member.isFloating ? workspace.floatingWindowsContainer : workspace.rootTilingContainer
        window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }
}

/// One workspace's windows and tiling tree at a moment, to put a place and the sizes around it back.
@MainActor
struct TreeSnapshot {
    struct Place {
        let pid: Int32
        let floating: Bool
        let fullscreen: Bool
        let enlarged: Bool
        let floatingSize: CGSize?
        let tile: CGRect?
    }

    private indirect enum Node {
        case window(OpaqueWindowId, weight: CGFloat)
        case container(Layout, Orientation, weight: CGFloat, [Node])

        var ids: [OpaqueWindowId] {
            switch self {
                case .window(let id, _): [id]
                case .container(_, _, _, let children): children.flatMap(\.ids)
            }
        }

        /// Without `new`, and with `old` renamed to `new`.
        func replacing(_ old: OpaqueWindowId, by new: OpaqueWindowId) -> Node? {
            switch self {
                case .window(new, _): nil
                case .window(old, let weight): .window(new, weight: weight)
                case .window: self
                case .container(let layout, let orientation, let weight, let children):
                    .container(layout, orientation, weight: weight, children.compactMap { $0.replacing(old, by: new) })
            }
        }
    }

    let workspace: String
    let places: [OpaqueWindowId: Place]
    let slotOrder: [OpaqueWindowId]?
    let strip: ColumnStrip?
    private let root: Node
    private let live: Set<OpaqueWindowId>

    init(_ workspace: Workspace) {
        self.workspace = workspace.name
        let windows = workspace.allLeafWindowsRecursive
        places = Dictionary(windows.map { window in
            (window.windowId, Place(pid: window.app.pid, floating: window.isFloating, fullscreen: window.inNativeSpace,
                                    enlarged: window.isFullscreen, floatingSize: window.lastFloatingSize,
                                    tile: window.lastAppliedLayoutPhysicalRect?.cgRect))
        }, uniquingKeysWith: { first, _ in first })
        slotOrder = slotOrders[workspace.name]
        strip = strips[workspace.name]?.strip
        root = Self.node(workspace.rootTilingContainer, weight: 1)
        live = Self.liveTiled(workspace)
    }

    var allIds: [OpaqueWindowId] { Array(places.keys) }
    var tiledIds: [OpaqueWindowId] { root.ids }

    private static func liveTiled(_ workspace: Workspace) -> Set<OpaqueWindowId> {
        Set(workspace.rootTilingContainer.allLeafWindowsRecursive
            .filter { $0.lifeStatus.isInhabited && !NativeTabs.shared.isLeftOut($0.windowId) }.map(\.windowId))
    }

    private static func node(_ container: TilingContainer, weight: CGFloat) -> Node {
        .container(container.layout, container.orientation, weight: weight, container.children.compactMap { child in
            let weight = child.getWeight(container.orientation)
            if let window = child as? Window { return .window(window.windowId, weight: weight) }
            return (child as? TilingContainer).map { node($0, weight: weight) }
        })
    }

    /// Rebuilds the tree as it was, when the workspace tiles the same windows again and keeps the same kind of layout.
    func restore(replacing old: OpaqueWindowId? = nil, by new: OpaqueWindowId? = nil) -> Bool {
        guard let workspace = Workspace.all.first(where: { $0.name == self.workspace }), !workspace.floatsByMode else { return false }
        var target = root
        var expected = live
        if let old, let new {
            guard let replaced = root.replacing(old, by: new) else { return false }
            target = replaced
            expected.remove(old)
            expected.insert(new)
        }
        let container = workspace.rootTilingContainer
        guard Self.liveTiled(workspace) == expected, case .container(let layout, let orientation, _, let children) = target else { return false }
        let windows = Dictionary(container.allLeafWindowsRecursive.map { ($0.windowId, $0) }, uniquingKeysWith: { first, _ in first })
        for window in windows.values { window.unbindFromParent() }
        for child in container.children { child.unbindFromParent() }
        let auto = container.autoRootOrientation
        container.layout = layout
        container.changeOrientation(orientation)
        container.autoRootOrientation = auto
        Self.build(children, in: container, windows)
        for window in windows.values where window.parent == nil {
            window.bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        noteConformed(self.workspace, expected)
        return true
    }

    private static func build(_ nodes: [Node], in parent: TilingContainer, _ windows: [OpaqueWindowId: Window]) {
        for node in nodes {
            switch node {
                case .window(let id, let weight): windows[id]?.bind(to: parent, adaptiveWeight: weight, index: INDEX_BIND_LAST)
                case .container(let layout, let orientation, let weight, let children):
                    guard node.ids.contains(where: { windows[$0] != nil }) else { continue }
                    build(children, in: TilingContainer(parent: parent, adaptiveWeight: weight, orientation, layout, index: INDEX_BIND_LAST), windows)
            }
        }
    }
}

extension Window {
    /// Behind another tab, or on another Space: it has no place among the tiles that a command could change, and a container
    /// that holds only such windows takes nothing in.
    @MainActor var isTabBehind: Bool { parent is TilingContainer && !lifeStatus.isInhabited }
    var isTabBehindMessage: String { "Window \(windowId) isn't in view, so it has no place in the layout. It may be a tab behind another one" }
}
