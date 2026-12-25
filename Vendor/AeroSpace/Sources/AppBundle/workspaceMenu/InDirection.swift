import AppKit
import Common

// WorkspaceMenu: what lies to the left, to the right, above or below. The one place that picks a window or a display in a
// direction, for
//
//   focus, swap, join-with, move    the window beside this one, and at the edge of the workspace (also at the end of a
//                                   scrolling row) the display beside this one
//   focus-monitor, move-node-to-monitor, move-workspace-to-monitor   the display
//
// Within a scrolling row `move` and `join-with` go by the order of its columns (`ColumnStrip`). In a workspace that arranges
// by layout, the host picks the slot a floating window moves to (`SnapMath`).

/// What there is to choose from.
struct Surroundings {
    let workspace: Workspace
    /// The one to look from
    let window: Window?
    /// Its frame, or the display's if there is none or nobody knows it.
    var from: Rect
    let display: MonitorInfo
    /// All displays, from left to right, and from top to bottom where they start at the same x
    let displays: [MonitorInfo]
    /// The windows of all workspaces in view and their frames, also those that others cover. Tiles are those of the tree and
    /// not of the last layout pass, because the next key can come before it. They have no gaps between them. Of a scrolling row
    /// it is the part in view.
    var windows: [(window: Window, frame: Rect)]
    /// The command starts where the focus is, not in a window or workspace it names.
    let hasFocus: Bool
    /// The windows of the workspace float where they like, so the tree doesn't know which one lies where.
    var goesByFrames = false

    /// Asks no app and changes no window: a command can look around in the middle of its work.
    @MainActor init(_ window: Window?, in workspace: Workspace, on display: MonitorInfo? = nil) {
        self.workspace = workspace
        self.window = window
        displays = globalSortedMonitorInfos
        // The displays may have changed a moment ago, and the tree still has the old ones
        let old = display ?? workspace.nodeMonitorInfo ?? mainMonitorInfo
        self.display = displays.first { $0.corner == old.corner } ?? displays.first { $0.displayID == old.displayID } ?? mainMonitorInfo
        let focus = globalFocus
        hasFocus = focus.workspace === workspace && focus.windowOrNil == window
        windows = Workspace.all.filter { $0.isVisible || $0 === workspace }.flatMap(frames)
        from = self.display.rect
        if let window { from = windows.first { $0.window == window }?.frame ?? from }
    }

    /// For a workspace whose windows float. `frames` are its windows as their apps have them.
    @MainActor mutating func goByFrames(_ frames: [(window: Window, frame: Rect)]) {
        goesByFrames = true
        windows = windows.filter { $0.window.nodeWorkspace !== workspace } + frames
        from = frames.first { $0.window == window }?.frame ?? from
    }
}

struct InDirection {
    /// The nearest node on that side in the tree. It holds `window`.
    var neighbour: (parent: TilingContainer, index: Int)?
    /// The window on that side in the same workspace
    var window: Window?
    /// The one to go to if there is none and the command wraps around in the workspace
    var wrappedWindow: Window?
    /// The display on that side
    var display: MonitorInfo?
    /// The one to go to if there is none and the command wraps around. It can be the same display again. Nil only if the
    /// display to look from isn't there any more.
    var wrappedDisplay: MonitorInfo?
}

extension Surroundings {
    /// `wholeDisplay`: the command is about displays, so the frame of the window doesn't matter.
    @MainActor func look(_ direction: CardinalDirection, wholeDisplay: Bool = false) -> InDirection {
        var result = InDirection()
        if goesByFrames {
            (result.window, result.wrappedWindow) = floatingWindow(direction)
        } else {
            if let (parent, _, index) = window?.closestParent(hasInhabitedChildrenInDirection: direction, withLayout: nil) {
                result.neighbour = (parent, index)
                result.window = parent.children[index].findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)
            }
            result.wrappedWindow = workspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)
        }
        guard let here = displays.firstIndex(where: isHere) else { return result }
        result.display = display(direction, wholeDisplay, from: here)
        result.wrappedDisplay = result.display ?? displays[farthest(direction.opposite, from: here)]
        return result
    }

    /// The way back, or else by `DisplayRule`.
    @MainActor private func display(_ direction: CardinalDirection, _ wholeDisplay: Bool, from here: Int) -> MonitorInfo? {
        guard displays.count > 1 else { return nil }
        if let back = DisplayPath.shared.wayBack(direction, self), let display = displays.first(where: { $0.corner == back.left }) { return display }
        let targets = DisplayRule.targets(displays.map(\.rect), from: here, start(direction, wholeDisplay), direction)
        return DisplayPath.shared.usedLast(targets.map { displays[$0] })
    }

    /// Where the same key ends when it is pressed again and again, whatever the windows are.
    @MainActor private func farthest(_ direction: CardinalDirection, from here: Int) -> Int {
        let rects = displays.map(\.rect)
        var last = here, visited: Set = [here]
        while true {
            let next = DisplayRule.targets(rects, from: last, DisplayRule.start(rects[last], on: rects[last], direction), direction).filter { !visited.contains($0) }
            guard let display = DisplayPath.shared.usedLast(next.map { displays[$0] }), let index = next.first(where: { displays[$0].corner == display.corner }) else { return last }
            last = index
            visited.insert(index)
        }
    }

    /// The key only leads back, although the tree has a window on that side: this one covers it (`fullscreen`).
    @MainActor func goesBack(_ direction: CardinalDirection) -> Bool {
        window?.isFullscreenOnTop == true && DisplayPath.shared.wayBack(direction, self) != nil
    }

    @MainActor private func start(_ direction: CardinalDirection, _ wholeDisplay: Bool) -> DisplayRule.Turned {
        let isWhole = wholeDisplay || window?.isFullscreenOnTop == true
        return DisplayRule.start(isWhole ? display.rect : from, on: display.rect, direction)
    }

    /// The window that gets the focus on the display the key goes to. Nil: whichever its workspace says, the one used last.
    @MainActor func landing(on display: MonitorInfo, _ direction: CardinalDirection, wholeDisplay: Bool = false) -> Window? {
        if let window = windowInFront(of: display) { return window }
        let workspace = display.visibleWorkspace
        let onTop = workspace.rootTilingContainer.mostRecentWindowRecursive.flatMap { $0.isFullscreen ? $0 : nil }
        if let window = windowLeft(on: display, direction), window.isFloating || window.parent is TilingContainer && (onTop == nil || onTop == window) { return window }
        if wholeDisplay { return nil }
        if workspace.floatsByMode {
            let floating = frames(workspace).filter { $0.window.isFloating && !$0.window.app.isHidden }
            return DisplayRule.landing(floating: floating.map(\.frame), usedAt: floating.map(\.window.usedAt), start(direction, false), direction).map { floating[$0].window }.max { $0.usedAt < $1.usedAt }
        }
        // One in full screen, or a floating one used last, lies on top
        guard onTop == nil, workspace.desktopMRU?.parent is TilingContainer else { return nil }
        return tile(in: workspace, direction)
    }

    /// The tile that a window from here can change places with. What lies on top of the tiles doesn't matter.
    @MainActor func tileToSwap(on display: MonitorInfo, _ direction: CardinalDirection) -> Window? {
        if let window = windowLeft(on: display, direction), window.parent is TilingContainer, !window.isFullscreen { return window }
        return tile(in: display.visibleWorkspace, direction)
    }

    @MainActor private func windowLeft(on display: MonitorInfo, _ direction: CardinalDirection) -> Window? {
        guard let back = DisplayPath.shared.wayBack(direction, self), back.left == display.corner,
              let window = back.leftWindow.flatMap(Window.get(byId:)), window.nodeWorkspace === display.visibleWorkspace,
              window.lifeStatus.isInhabited, !window.app.isHidden else { return nil }
        return window
    }

    @MainActor private func tile(in workspace: Workspace, _ direction: CardinalDirection) -> Window? {
        let inView = workspace.scrolls ? wholeInStrip(workspace) : nil
        var windows = frames(workspace).filter { $0.window.isInFront && !$0.window.isFullscreenOnTop && !$0.window.app.isHidden }
        if let inView {
            let whole = windows.filter { inView.contains($0.window.windowId.rawId) }
            windows = whole.isEmpty ? windows.max { $0.frame.width < $1.frame.width }.map { [$0] } ?? [] : whole
        }
        return DisplayRule.landing(windows.map(\.frame), start(direction, false), direction).map { windows[$0].window }.max { $0.usedAt < $1.usedAt }
    }

    private func isHere(_ monitor: MonitorInfo) -> Bool { monitor.rect.topLeftCorner == display.rect.topLeftCorner }

    /// The nearest one by its middle, first of all among those that share a row (a column for up and down) with this one.
    private func floatingWindow(_ direction: CardinalDirection) -> (Window?, wrapped: Window?) {
        let items = windows.filter { $0.window.nodeWorkspace === workspace }
        guard let window, let current = items.first(where: { $0.window == window }) else { return (items.first?.window, nil) }

        let origin = current.frame.center
        var overlapping: [(window: Window, score: CGFloat)] = []
        var anyInDirection: [(window: Window, score: CGFloat)] = []
        for item in items where item.window != window {
            let center = item.frame.center
            let primary: CGFloat = switch direction {
                case .left: origin.x - center.x
                case .right: center.x - origin.x
                case .up: origin.y - center.y
                case .down: center.y - origin.y
            }
            guard primary > 1 else { continue }
            let isSideways = direction.orientation == .h
            let cross = isSideways ? abs(center.y - origin.y) : abs(center.x - origin.x)
            let perpOverlap = isSideways
                ? min(current.frame.maxY, item.frame.maxY) > max(current.frame.minY, item.frame.minY)
                : min(current.frame.maxX, item.frame.maxX) > max(current.frame.minX, item.frame.minX)
            let score = primary + 2.5 * cross
            anyInDirection.append((item.window, score))
            if perpOverlap { overlapping.append((item.window, score)) }
        }
        if let best = (overlapping.isEmpty ? anyInDirection : overlapping).min(by: { $0.score < $1.score }) {
            return (best.window, nil)
        }

        // Co-located / stacked windows (e.g. Maximize all): cycle deterministically instead of deadlocking focus.
        let colocated = items
            .filter { hypot($0.frame.center.x - origin.x, $0.frame.center.y - origin.y) <= 8 }
            .sorted { $0.window.windowId.rawId < $1.window.windowId.rawId }
        if colocated.count > 1, let index = colocated.firstIndex(where: { $0.window == window }) {
            return (colocated.get(wrappingIndex: index + (direction.isPositive ? 1 : -1))?.window, nil)
        }

        let others = items.filter { $0.window != window }
        let wrapped = switch direction {
            case .left: others.max { $0.frame.center.x < $1.frame.center.x }
            case .right: others.min { $0.frame.center.x < $1.frame.center.x }
            case .up: others.max { $0.frame.center.y < $1.frame.center.y }
            case .down: others.min { $0.frame.center.y < $1.frame.center.y }
        }
        return (nil, wrapped?.window)
    }
}

extension Window {
    /// Of one with another window in front, the next layout pass ends the full screen.
    @MainActor fileprivate var isFullscreenOnTop: Bool {
        isFullscreen && nodeWorkspace?.rootTilingContainer.mostRecentWindowRecursive == self
    }

    /// Tiled, and no other window of an accordion lies on top of it.
    @MainActor fileprivate var isInFront: Bool {
        guard parent is TilingContainer else { return false }
        return parentsWithSelf.allSatisfy { node in
            guard let parent = node.parent as? TilingContainer, parent.layout == .accordion else { return true }
            return parent.mostRecentInhabitedChild === node
        }
    }
}

/// The windows of a workspace and where they are. A window nobody has seen yet is left out.
@MainActor private func frames(_ workspace: Workspace) -> [(window: Window, frame: Rect)] {
    let inStrip = workspace.scrolls ? shownInStrip(workspace) : nil
    let tiles = workspace.scrolls ? [:] : FramePlan.tiles(of: workspace)
    return workspace.allLeafWindowsRecursive.compactMap { window in
        guard window.lifeStatus.isInhabited, window.isFloating || window.parent is TilingContainer else { return nil }
        let frame: Rect? = if window.isFloating {
            SwitchDriver.shared.frame(of: window)
        } else if window.isFullscreenOnTop {
            workspace.nodeMonitorInfo?.rect
        } else if workspace.scrolls {
            inStrip?[window.windowId.rawId]
        } else {
            tiles[window.windowId] ?? SwitchDriver.shared.frame(of: window) // In the hand
        }
        return frame.map { (window, $0) }
    }
}

/// Gives the focus to the window that a direction key lands on, or to the workspace. A window in macOS full screen has a Space of
/// its own.
@MainActor func focusLanding(_ window: Window?, on display: MonitorInfo) -> Bool {
    guard let window else { return display.visibleWorkspace.focusWorkspace() }
    if window.inNativeSpace { SwitchIntent.current?.fullscreen = window.windowId }
    return window.focusWindow()
}

/// For a key that names a display and has no direction, or wraps around: what the person sees there gets the focus.
@MainActor func focusDisplay(_ display: MonitorInfo) -> Bool { focusLanding(windowInFront(of: display), on: display) }

/// The window in macOS full screen that covers the workspace of the display.
@MainActor private func windowInFront(of display: MonitorInfo) -> Window? {
    SwitchDriver.shared.windowInFullscreenSpace(on: display).flatMap { $0.nodeMonitorInfo?.corner == display.corner ? $0 : nil }
}
