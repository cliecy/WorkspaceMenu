import AppKit
import Common
import DefiMacOS
import Strip

// WorkspaceMenu extension: beside another display macOS draws a window only where more than half of it is, and nowhere one that shows
// less than 40 points. A column of a scrolling row that is over the edge by more waits in its corner then. Where no real window can
// fill its part of the screen, its picture does, exactly where the window would stand.
//
// Only with the Screen Recording permission, and not with the style Off. Pictures are taken of these windows only, and are gone with them.

@MainActor
final class RowFill {
    static var shared = RowFill()

    private let host: any RowPicturing
    init(_ host: any RowPicturing = RowPictures.shared) {
        self.host = host
        host.onPress = { [weak self] in self?.pressed($0) }
        host.onMove = { [weak self] in self?.pointerMoved(to: $0) }
    }

    /// About twice a second while a picture is up.
    static let refresh: Duration = .milliseconds(500)
    /// The pointer has come to rest.
    static let rest: Duration = .milliseconds(120)

    /// Windows that nobody may picture, or whose picture did not come, since when. The row does without. Later one more is tried where nobody
    /// sees it, and only if it comes the row counts on it again: else the row would move back and forth.
    private var refused: [UInt32: ContinuousClock.Instant] = [:]
    static let again: Duration = .seconds(60)
    private var wasAllowed = false
    private var up: [CGWindowID: RowPicture] = [:]
    /// May be needed in a moment, because the row moves.
    private var soon: Set<CGWindowID> = []
    /// There is a picture of these, and it shows them in this size. A tile gets the size of its slot in the corner, after the plan.
    private var taken: [CGWindowID: CGSize] = [:]
    private var taking: Set<CGWindowID> = []
    private var fresher: Task<Void, Never>?

    /// Whether the row of this display may leave room that a picture has to fill.
    func mayFill(_ monitor: any MonitorInfo) -> Bool {
        guard SwitchMotion.style != .off, host.isAllowed else { return false }
        if refused.isEmpty { return true }
        return !monitor.visibleWorkspace.rootTilingContainer.allLeafWindowsRecursive.contains { refused[$0.number] != nil }
    }

    var overlayWindows: Set<CGWindowID> { up.isEmpty ? [] : host.overlayWindows }

    private func isRefused(_ id: UInt32) -> Bool { refused[id].map { EngineTime.current.now() - $0 < Self.again } ?? false }

    /// After every plan, before any app is asked to move a window. `behind`: the displays that show a window in native fullscreen. The desktop
    /// with the row is on another Space there.
    func follow(_ plan: FramePlan, _ state: SwitchOwner.State, behind: Set<UInt32>) {
        if SwitchMotion.style == .off || state.isPaused || state.isLocked || state.hasQuit { return end() }
        let live = Set(Window.all.map(\.number))
        refused = refused.filter { live.contains($0.key) }
        // The permission can come after the first windows
        if host.isAllowed != wasAllowed { (refused, wasAllowed) = ([:], host.isAllowed) }
        let parked = Set(plan.hidden.map(\.window.number))
        var new: [CGWindowID: RowPicture] = [:], near: Set<CGWindowID> = []
        for display in plan.displays {
            guard let strip = display.strip, let workspace = display.workspace, workspace.scrolls, host.isAllowed, !behind.contains(display.id) else { continue }
            let area = display.visibleRect.cgRect, reach = area.insetBy(dx: -area.width / 2, dy: 0), screen = workspace.stripScreen
            let isMoving = RowGlides.shared.isMoving(display.id)
            for (id, place) in strip where !isRefused(id) {
                // A window that takes another size is pictured in that
                let size = taken[id].flatMap { $0.width > 1 ? $0 : nil } ?? state.windows[id]?.seen?.size ?? place.size
                let picture = RowPicture(window: id, frame: CGRect(origin: place.origin, size: size), area: area)
                let isOver = screen.sharesLeftEdge && place.minX < area.minX || screen.sharesRightEdge && place.maxX > area.maxX
                // At a free edge it is only a sliver, and nobody misses that in passing
                let isInView = !picture.part.isNull && picture.part.width >= (isOver || !isMoving ? 1 : ColumnStrip.leastShown) && picture.part.height >= 1
                if refused[id] != nil {
                    if isInView, parked.contains(id) { near.insert(id) }
                    continue
                }
                // It stays below the window until that is there
                if isInView, parked.contains(id) || up[id] != nil && !isThere(picture, state) { new[id] = picture }
                if isOver, isMoving, reach.intersects(place) { near.insert(id) }
            }
        }
        soon = near
        show(new)
    }

    /// The windows have been seen, or their apps have answered.
    func settle(_ state: SwitchOwner.State) {
        if up.isEmpty { return }
        if state.isPaused || state.isLocked || state.hasQuit { return end() }
        let behind = state.stages.filter(\.isOutOfSight).map(\.display.area)
        let left = up.filter { state.windows[$0.key] != nil && !behind.contains($0.value.area) && ($0.value.isWaiting(state) || !isThere($0.value, state)) }
        if left.count != up.count { show(left) }
        for (id, size) in taken where up[id] != nil && !taking.contains(id) {
            if let seen = state.windows[id]?.seen?.size, !seen.isAbout(size) { take(id) }
        }
    }

    func end() {
        soon = []
        if !up.isEmpty || !taken.isEmpty || !taking.isEmpty { show([:]) }
    }

    /// The window is seen at the height of its place. In a corner it is far below that.
    private func isThere(_ picture: RowPicture, _ state: SwitchOwner.State) -> Bool {
        guard let window = state.windows[picture.window], window.goal != .hidden, let seen = window.seen else { return false }
        return abs(seen.minY - picture.frame.minY) <= 50 && seen.intersection(picture.area).width >= 1
    }

    private func show(_ new: [CGWindowID: RowPicture]) {
        let wanted = soon.union(new.keys)
        up = new
        taken = taken.filter { wanted.contains($0.key) }
        host.show(new.values.sorted { $0.window < $1.window }, keeping: soon)
        for id in wanted.subtracting(taken.keys).subtracting(taking).sorted() where !isRefused(id) { take(id) }
        if new.isEmpty {
            fresher?.cancel()
            fresher = nil
        } else if fresher == nil {
            fresher = Task.startUnstructured { @MainActor [weak self] in
                while !Task.isCancelled {
                    await EngineTime.current.sleep(EngineTime.current.now() + Self.refresh)
                    guard let self, !Task.isCancelled else { return }
                    for id in up.keys.sorted() where !taking.contains(id) { take(id) }
                }
            }
        }
    }

    private func take(_ id: CGWindowID, again: Bool = true) {
        taking.insert(id)
        Task.startUnstructured { @MainActor [self] in
            let isTaken = await host.take(id)
            taking.remove(id)
            guard up[id] != nil || soon.contains(id) else { return }
            if isTaken {
                if refused[id] != nil {
                    // Whatever was in the way is gone, so the others may come, too. The row counts on pictures only if none is refused
                    refused = [:]
                    RefreshOwner.shared.request(.layout, .globalObserver("a picture after all"))
                }
                let size = SwitchDriver.shared.state.windows[id]?.seen?.size, isNew = taken[id] == nil
                let isOther = size.map { !$0.isAbout(up[id]?.frame.size ?? $0) } ?? false
                taken[id] = size ?? up[id]?.frame.size ?? CGSize(width: 1, height: 1)
                if isOther, let size { up[id]!.frame.size = size }
                if isNew || isOther { host.show(up.values.sorted { $0.window < $1.window }, keeping: soon) }
            } else if taken[id] == nil {
                // One capture may fail. After the second the row does without
                if again { return take(id, again: false) }
                if refused.updateValue(EngineTime.current.now(), forKey: id) == nil { RefreshOwner.shared.request(.layout, .globalObserver("no picture")) }
            }
        }
    }

    // MARK: The mouse

    /// As a click on the window itself: it gets the focus, and the row comes to it.
    private func pressed(_ id: CGWindowID) {
        hovering?.cancel()
        guard up[id] != nil, let token: RunSessionGuard = .isServerEnabled else { return }
        Task.startUnstructured { @MainActor in
            try await runLightSession(.menuBarButton, token) {
                guard let window = Window.all.first(where: { $0.number == id }), window.nodeWorkspace?.isVisible == true else { return }
                _ = window.focusWindow()
            }
        }
    }

    private var hovering: Task<Void, Never>?

    /// Every movement begins the wait anew, so a pointer that only crosses the picture changes nothing.
    private func pointerMoved(to point: CGPoint) {
        hovering?.cancel()
        guard config.focusFollowsMouse.enabled else { return }
        hovering = Task.startUnstructured { @MainActor [weak self] in
            await EngineTime.current.sleep(EngineTime.current.now() + Self.rest)
            guard let self, !Task.isCancelled, up.values.contains(where: { $0.part.contains(point) }) else { return }
            mouseMoved(to: Point(x: point.x, y: point.y)) { _ in .unknown } // macOS knows only the picture there, the engine knows whose place it is
        }
    }
}

extension CGSize {
    fileprivate func isAbout(_ other: CGSize) -> Bool { abs(width - other.width) <= 1 && abs(height - other.height) <= 1 }
}

extension RowPicture {
    /// Its window belongs in the corner.
    fileprivate func isWaiting(_ state: SwitchOwner.State) -> Bool { state.windows[window]?.goal == .hidden }
}
