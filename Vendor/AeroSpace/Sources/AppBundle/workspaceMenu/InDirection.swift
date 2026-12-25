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
    /// Its frame as it is shown, or the display's if there is none or nobody knows it.
    var from: Rect
    let display: MonitorInfo
    /// All displays, from left to right, and from top to bottom where they start at the same x
    let displays: [MonitorInfo]
    /// The windows of all workspaces in view and their frames as they are shown, also those that others cover. Without
    /// columns that are scrolled out of view.
    var windows: [(window: Window, frame: Rect)]
    /// The windows of the workspace float where they like, so the tree doesn't know which one lies where.
    var goesByFrames = false

    /// Asks no app and changes nothing: a command can look around in the middle of its work.
    @MainActor init(_ window: Window?, in workspace: Workspace, on display: MonitorInfo? = nil) {
        self.workspace = workspace
        self.window = window
        self.display = display ?? workspace.nodeMonitorInfo ?? mainMonitorInfo
        displays = globalSortedMonitorInfos
        windows = Workspace.all.filter { $0.isVisible || $0 === workspace }.flatMap(shownFrames)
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
    @MainActor func look(_ direction: CardinalDirection) -> InDirection {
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
        (result.display, result.wrappedDisplay) = display(direction)
        return result
    }

    /// Upstream's: the displays that share a row with this one (left and right) or don't (up and down), in their order.
    private func display(_ direction: CardinalDirection) -> (MonitorInfo?, wrapped: MonitorInfo?) {
        let monitors = displays.filter { isHere($0) || $0.relation(to: display) == direction.orientation }
        guard let index = monitors.firstIndex(where: isHere) else { return (nil, nil) }
        let next = index + direction.focusOffset
        return (monitors.getOrNil(atIndex: next), monitors.get(wrappingIndex: next))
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

/// The windows of a workspace with their frames as they are shown. A window nobody has seen or placed yet is left out.
@MainActor private func shownFrames(_ workspace: Workspace) -> [(window: Window, frame: Rect)] {
    let inStrip = workspace.scrolls ? shownInStrip(workspace) : nil
    return workspace.allLeafWindowsRecursive.compactMap { window in
        guard window.lifeStatus.isInhabited, window.isFloating || window.parent is TilingContainer else { return nil }
        let frame: Rect? = if window.isFullscreen {
            workspace.nodeMonitorInfo?.visibleRect
        } else if window.isFloating {
            SwitchDriver.shared.frame(of: window)
        } else if let inStrip {
            inStrip[window.windowId.rawId]
        } else {
            window.lastAppliedLayoutPhysicalRect
        }
        return frame.map { (window, $0) }
    }
}
