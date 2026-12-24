import Common
import Foundation

/// WorkspaceMenu: where every window belongs right now, worked out without touching anything.
///
/// `make` only reads the tree, the displays and what it is told about the windows. It asks no app and no window server,
/// changes no field and creates no workspace, so it can run again whenever something changed. `store` writes the sizes
/// and rects of a plan into the tree. Call it in the same turn as `make`, without an `await` in between.
///
/// Before `make`: `prepareDisplays()`, then the window modes (`enforceWorkspaceWindowModes`) and the kept layouts
/// (`conformWorkspaceLayouts`). Every window ends up exactly once in `windows`, `stays`, `hidden` or `leftAlone`.
///
/// Room for scrolling workspaces: all tiled frames of a workspace come from `addTiles`. A strip takes its place there
/// with one `Shown` for each column in view and one `Hidden` for each column out of view. Nothing here assumes that
/// the windows of a visible workspace are all shown.
@MainActor
struct FramePlan {
    /// What is known about a hidden window.
    struct Parked {
        /// Where it was before, as shares of its display's width and height.
        var home: Point
        /// Where it was asked to wait. Nil: not known.
        var topLeft: Point?
    }

    /// What is known about the windows. Any of it may be missing.
    struct Places {
        /// Where each window is, or where it is going if it was asked to move and has not got there yet.
        var frames: [OpaqueWindowId: Rect] = [:]
        /// The hidden windows.
        var parked: [OpaqueWindowId: Parked] = [:]
    }

    struct Shown {
        let window: Window
        let workspace: Workspace
        let wanted: Rect
        /// False: only the position is asked for. `wanted` then has the window's own size, or zero if nobody knows it.
        let writesSize: Bool
    }

    /// A free window that stays where it is. Without a frame nobody knows where that is.
    struct Staying {
        let window: Window
        let workspace: Workspace
        let frame: Rect?
    }

    struct Display {
        /// The index in `NSScreen.screens`, from 1.
        let screen: Int
        let rect: Rect
        let visibleRect: Rect
        /// Nil until `prepareDisplays()` gives the display one.
        let workspace: Workspace?
        /// While paused also the windows of the display's other workspaces.
        var windows: [Shown] = []
        var stays: [Staying] = []
    }

    struct Weight {
        let node: TreeNode
        let orientation: Orientation
        let value: CGFloat
    }

    struct Rects {
        let node: TreeNode
        let physical: Rect?
        let virtual: Rect?
    }

    struct Hidden {
        let window: Window
        /// Where it waits. Its size stays as it is.
        let topLeft: Point
        /// Where to bring it back to, as in `Parked`. Never the corner. Nil: not known, which only matters for a
        /// free window. Whoever hides a free window also notes its size in `lastFloatingSize`.
        let home: Point?
    }

    enum Reason: String, CaseIterable {
        case nativeFullscreen, minimized, popup
        /// On a visible workspace, but its app is hidden.
        case hiddenApp
        /// A tiled window that takes no space now: a background tab, or a window that closed or is on another Space.
        case takesNoSpace
        /// A tiled window on a workspace whose windows float. The window modes have not been applied yet.
        case workspaceFloats
        case heldByMouse
        /// Hidden, and already in its corner or as close to it as it goes.
        case parked
        /// A window to hide that has no place in a layout, and nobody knows where it is, so it could not come back.
        case placeUnknown
        /// Its display has no visible workspace yet, see `prepareDisplays()`.
        case displayShowsNothing
        /// Its workspace is on no display that is connected.
        case displayGone
    }

    struct LeftAlone {
        let window: Window
        let reason: Reason
    }

    private(set) var displays: [Display]
    private(set) var hidden: [Hidden] = []
    private(set) var leftAlone: [LeftAlone] = []
    /// What `store` writes.
    private(set) var weights: [Weight] = []
    private(set) var rects: [Rects] = []
    /// Windows that are no longer fullscreen (the engine's own, not a macOS Space). A free window is made fullscreen
    /// only once: the plan after `store` lets it stay where it was sent, so its frame must not get lost before that.
    private(set) var endFullscreen: [Window] = []

    private let places: Places

    // MARK: - Making

    /// Follows display changes and gives every display a visible workspace, which may create one. Not part of `make`,
    /// because it changes the tree.
    static func prepareDisplays() {
        gcMonitors()
        for info in globalUnsortedMonitorInfos { _ = info.visibleWorkspace }
    }

    /// Paused, every workspace is laid out and nothing is hidden.
    static func make(_ places: Places, paused: Bool = !TrayMenuModel.shared.isEnabled) -> FramePlan {
        var plan = FramePlan(places)
        for workspace in Workspace.all { plan.add(workspace, paused: paused) }
        plan.leave(macosMinimizedWindowsContainer.allLeafWindowsRecursive, .minimized)
        plan.leave(macosPopupWindowsContainer.allLeafWindowsRecursive, .popup)
        return plan
    }

    private init(_ places: Places) {
        self.places = places
        let infos = globalUnsortedMonitorInfos
        let monitors = Monitor.all
        displays = infos.map { info in
            let containers = monitors.first { $0.info.rect.topLeftCorner == info.rect.topLeftCorner }?
                .children.filterIsInstance(of: WorkspacesContainer.self)
            // Not `visibleWorkspace`, which creates a workspace when there is none
            let workspace = containers?.first.flatMap { container in
                container.children.filterIsInstance(of: Workspace.self).first { $0.name == container.visibleWorkspaceNameOrStale }
            }
            return Display(screen: info.monitorAppKitNsScreenScreensId, rect: info.rect, visibleRect: info.visibleRect, workspace: workspace)
        }
    }

    private mutating func leave(_ windows: [Window], _ reason: Reason) {
        leftAlone += windows.map { LeftAlone(window: $0, reason: reason) }
    }

    private mutating func add(_ workspace: Workspace, paused: Bool) {
        let windows = workspace.allLeafWindowsRecursive
        leave(windows.filter(\.inNativeSpace), .nativeFullscreen)
        let others = windows.filter { !$0.inNativeSpace }
        guard let monitor = workspace.nodeMonitorInfo,
              let index = displays.firstIndex(where: { $0.rect.topLeftCorner == monitor.rect.topLeftCorner })
        else { return leave(others, .displayGone) }

        if paused || displays[index].workspace === workspace {
            if windows.isEmpty { return }
            show(workspace, on: index, monitor)
        } else if displays[index].workspace == nil {
            leave(others, .displayShowsNothing)
        } else {
            let corner = parkingCorner(of: displays[index].rect)
            for window in others { hide(window, corner, monitor) }
        }
    }

    // MARK: - Shown windows

    private struct Context {
        let workspace: Workspace
        let display: Int
        let monitor: any MonitorInfo
        let gaps: ResolvedGaps
        let mostRecentTiled: Window?
    }

    /// A rect that keeps lengths below zero, which layouts with too little room get. `Rect` makes them zero, and the
    /// windows further inside would get other sizes.
    private struct Room {
        var topLeft: Point
        var width: CGFloat
        var height: CGFloat
        var rect: Rect { Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: width, height: height) }
    }

    private mutating func show(_ workspace: Workspace, on display: Int, _ monitor: any MonitorInfo) {
        // Not `rootTilingContainer` and `floatingWindowsContainer`, which create what is missing
        let root = workspace.children.filterIsInstance(of: TilingContainer.self).first
        let context = Context(workspace: workspace, display: display, monitor: monitor, gaps: ResolvedGaps(gaps: config.gaps, monitor: monitor),
                              mostRecentTiled: root?.mostRecentWindowRecursive)
        let area = monitor.visibleRectPaddedByOuterGaps
        // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
        // window on the upper monitor to take full width. rect.height - 1 resolves this problem
        // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
        let room = Room(topLeft: area.topLeftCorner, width: area.width, height: area.height - 1)
        rects.append(Rects(node: workspace, physical: room.rect, virtual: area))
        if let root {
            if workspace.floatsByMode {
                leave(root.allLeafWindowsRecursive, .workspaceFloats)
            } else {
                addTiles(root, room, virtual: area, context)
            }
        }
        for child in workspace.children {
            switch child.nodeCases {
                case .floatingWindowsContainer(let container):
                    for window in container.children.filterIsInstance(of: Window.self) { addFree(window, context) }
                case .macosHiddenAppsWindowsContainer(let container): leave(container.allLeafWindowsRecursive, .hiddenApp)
                default: break
            }
        }
    }

    private mutating func addTiles(_ node: TreeNode, _ room: Room, virtual: Rect, _ context: Context) {
        switch node.tilingTreeNodeCasesOrDie() {
            case .window(let window):
                if window.windowId == currentlyManipulatedWithMouseWindowId { return leave([window], .heldByMouse) }
                let isFullscreen = window.isFullscreen && window == context.mostRecentTiled
                rects.append(Rects(node: window, physical: isFullscreen ? nil : room.rect, virtual: virtual))
                if window.isFullscreen && !isFullscreen { endFullscreen.append(window) }
                displays[context.display].windows.append(Shown(
                    window: window, workspace: context.workspace,
                    wanted: isFullscreen ? fullscreenFrame(window, context) : room.rect, writesSize: true,
                ))
            case .tilingContainer(let container):
                rects.append(Rects(node: container, physical: room.rect, virtual: virtual))
                let shown = container.inhabitedChildren
                for child in container.children where !shown.contains(child) { leave(child.allLeafWindowsRecursive, .takesNoSpace) }
                switch container.layout {
                    case .tiles: addRow(container, shown, room, virtual: virtual, context)
                    case .accordion: addAccordion(container, shown, room, virtual: virtual, context)
                }
        }
    }

    private mutating func addRow(_ container: TilingContainer, _ children: [TreeNode], _ room: Room, virtual: Rect, _ context: Context) {
        let orientation = container.orientation
        guard let delta = ((orientation == .h ? room.width : room.height) - CGFloat(children.sumOfDouble { $0.getWeight(orientation) }))
            .div(children.count) else { return }
        let rawGap = CGFloat(context.gaps.inner.get(orientation))
        var point = room.topLeft, virtualPoint = virtual.topLeftCorner
        for (i, child) in children.enumerated() {
            let weight = child.getWeight(orientation) + delta
            weights.append(Weight(node: child, orientation: orientation, value: weight))
            // Half a gap on each side that has a neighbour
            let gap = rawGap - (i == 0 ? rawGap / 2 : 0) - (i == children.count - 1 ? rawGap / 2 : 0)
            let topLeft = i == 0 ? point : point.addingOffset(orientation, rawGap / 2)
            func part(_ topLeft: Point, _ length: CGFloat) -> Room {
                Room(topLeft: topLeft, width: orientation == .h ? length : room.width, height: orientation == .v ? length : room.height)
            }
            addTiles(child, part(topLeft, weight - gap), virtual: part(virtualPoint, weight).rect, context)
            point = point.addingOffset(orientation, weight)
            virtualPoint = virtualPoint.addingOffset(orientation, weight)
        }
    }

    private mutating func addAccordion(_ container: TilingContainer, _ children: [TreeNode], _ room: Room, virtual: Rect, _ context: Context) {
        guard let recent = container.mostRecentInhabitedChild.flatMap({ children.firstIndex(of: $0) }) else { return }
        let padding = CGFloat(config.accordionPadding)
        for (index, child) in children.enumerated() {
            let (before, after): (CGFloat, CGFloat) = switch index {
                case 0 where children.count == 1: (0, 0)
                case 0:                           (0, padding)
                case children.indices.last:       (padding, 0)
                case recent - 1:                  (0, 2 * padding)
                case recent + 1:                  (2 * padding, 0)
                default:                          (padding, padding)
            }
            let isRow = container.orientation == .h
            addTiles(child, Room(
                topLeft: room.topLeft.addingOffset(container.orientation, before),
                width: room.width - (isRow ? before + after : 0),
                height: room.height - (isRow ? 0 : before + after),
            ), virtual: virtual, context)
        }
    }

    /// A free window goes back to where it was hidden from, follows its workspace to another display, or stays.
    private mutating func addFree(_ window: Window, _ context: Context) {
        rects.append(Rects(node: window, physical: nil, virtual: nil))
        if window.windowId == currentlyManipulatedWithMouseWindowId { return leave([window], .heldByMouse) }
        var frame = places.frames[window.windowId]
        var isAsked = false
        if let parked = places.parked[window.windowId] {
            let noted = window.lastFloatingSize ?? .zero
            let back = context.monitor.rect.restoredFrame(position: parked.home, size: noted)
            let size = frame?.size ?? noted
            frame = Rect(topLeftX: back.minX, topLeftY: back.minY, width: size.width, height: size.height)
            isAsked = true
        }
        if let old = frame, let there = display(at: old.center), there.workspace !== context.workspace {
            let position = Point(x: (old.minX - there.visibleRect.minX) / there.visibleRect.width,
                                 y: (old.minY - there.visibleRect.minY) / there.visibleRect.height)
            frame = context.monitor.visibleRect.restoredFrame(position: position, size: old.size)
            isAsked = true
        }
        if window.isFullscreen {
            endFullscreen.append(window)
            displays[context.display].windows.append(Shown(
                window: window, workspace: context.workspace, wanted: fullscreenFrame(window, context), writesSize: true,
            ))
        } else if isAsked, let frame {
            displays[context.display].windows.append(Shown(window: window, workspace: context.workspace, wanted: frame, writesSize: false))
        } else {
            displays[context.display].stays.append(Staying(window: window, workspace: context.workspace, frame: frame))
        }
    }

    private func fullscreenFrame(_ window: Window, _ context: Context) -> Rect {
        window.noOuterGapsInFullscreen ? context.monitor.visibleRect : context.monitor.visibleRectPaddedByOuterGaps
    }

    /// As `Point.monitorApproximation`, without reading the displays again.
    private func display(at point: Point) -> Display? {
        displays.min { point.distance(toOuterFrame: $0.rect) < point.distance(toOuterFrame: $1.rect) }
    }

    // MARK: - Hidden windows

    /// How far from its corner a hidden window may stop, on each axis. Some (iPhone Mirroring) keep a sliver on screen
    /// and move back when asked again, so asking again would make them flicker.
    private static let settleDistance: CGFloat = 100

    private mutating func hide(_ window: Window, _ corner: OptimalHideCorner, _ monitor: any MonitorInfo) {
        let frame = places.frames[window.windowId], parked = places.parked[window.windowId]
        let isTiled = window.parent is TilingContainer
        // A layout knows where a tiled window goes. Any other would not find its way back
        if parked == nil, frame == nil, !isTiled { return leave([window], .placeUnknown) }

        let topLeft = Self.parkingPlace(corner, monitor.visibleRect, size: frame?.size, isZoom: window.app.rawAppBundleId == KnownBundleId.zoom.rawValue)
        func isNear(_ point: Point?, _ distance: CGFloat) -> Bool {
            point.map { abs($0.x - topLeft.x) <= distance && abs($0.y - topLeft.y) <= distance } == true
        }
        if isNear(parked?.topLeft, 1), isNear(frame?.topLeftCorner, Self.settleDistance) { return leave([window], .parked) }
        hidden.append(Hidden(window: window, topLeft: topLeft, home: parked?.home ?? frame.flatMap(home)))
    }

    /// Nil for a window that is out of sight already: that is no place to come back to.
    private func home(_ frame: Rect) -> Point? {
        let isInSight = displays.contains { display in
            min(frame.maxX, display.rect.maxX) - max(frame.minX, display.rect.minX) > 2 &&
                min(frame.maxY, display.rect.maxY) - max(frame.minY, display.rect.minY) > 2
        }
        guard isInSight, let rect = display(at: frame.center)?.rect else { return nil }
        return Point(x: (frame.minX - rect.minX) / rect.width, y: (frame.minY - rect.minY) / rect.height)
    }

    /// The top left corner of a window that waits in a corner with one point of it in sight.
    static func parkingPlace(_ corner: OptimalHideCorner, _ visibleRect: Rect, size: CGSize?, isZoom: Bool) -> Point {
        // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/AeroSpace/issues/527
        let offset: CGFloat = isZoom ? 0 : 1
        if corner == .bottomLeftCorner, let size { // The left one needs the width
            return visibleRect.bottomLeftCorner + Point(x: offset - size.width, y: -offset)
        }
        return visibleRect.bottomRightCorner - Point(x: offset, y: offset)
    }

    /// The bottom corner with fewer other displays around it.
    private func parkingCorner(of rect: Rect) -> OptimalHideCorner {
        let xOff = rect.width * 0.1, yOff = rect.height * 0.1
        /// `side` points away from the display.
        func crowd(_ corner: Point, _ side: CGFloat) -> Int {
            func count(_ x: CGFloat, _ y: CGFloat) -> Int { displays.count { $0.rect.contains(corner + Point(x: x, y: y)) } }
            return count(2 * side, -yOff) + count(-xOff * side, 2) + 10 * count(2 * side, 2)
        }
        return crowd(rect.bottomLeftCorner, -1) < crowd(rect.bottomRightCorner, 1) ? .bottomLeftCorner : .bottomRightCorner
    }

    // MARK: - Storing

    /// Writes the sizes, the rects and the ended fullscreens of this plan into the tree. Hidden workspaces keep theirs.
    func store() {
        for weight in weights { weight.node.setWeight(weight.orientation, weight.value) }
        for rect in rects {
            rect.node.lastAppliedLayoutPhysicalRect = rect.physical
            rect.node.lastAppliedLayoutVirtualRect = rect.virtual
        }
        for window in endFullscreen { window.isFullscreen = false }
    }
}
