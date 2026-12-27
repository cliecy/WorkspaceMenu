import AppKit
import Common
import Strip

/// WorkspaceMenu: where every window belongs right now, worked out without touching anything.
///
/// `make` only reads the tree, the displays and what it is told about the windows. It asks no app and no window server,
/// changes no field and creates no workspace, so it can run again whenever something changed. It keeps nothing either:
/// what was asked of a window, where it was seen and where its home is belong to the caller, who hands them in as
/// `Known` and compares the plan with them. A plan says what is wanted, never whether anything has to be sent.
///
/// The order, for a refresh, for pausing and for quitting alike:
/// 1. the window modes (`enforceWorkspaceWindowModes`), the only step that waits
/// 2. `prepareDisplays()`
/// 3. the kept layouts (`conformWorkspaceLayouts`)
/// 4. the window list is read, and compared with the displays: if it was made for others, look again and plan nothing
/// 5. `make`
/// 6. `store`
/// From 2 on without an `await` in between. Every window ends up exactly once in `windows`, `stays`, `hidden`,
/// `leftAlone` or `broughtOut`.
///
/// Whether a window is shown or hidden is said per window, never by its workspace: a scrolling workspace that is visible
/// has columns out of view, which wait in the corner. All tiled frames of a workspace come from `Layout.addTiles`. A
/// strip takes its place there, with one `Slot` per window that says whether it is in view. While paused all of them are.
@MainActor
struct FramePlan {
    // MARK: What it is told

    /// The place a window comes back to. It has no display: it is used on the one that has the workspace by then. A tile
    /// that is hidden has one too, the newest `Hidden.slot`, place and size together. It counts when the window is free by
    /// the time it is shown.
    struct Home {
        /// The top left corner, as shares of the width and height of the display's full rect.
        var position: Point
        var size: CGSize

        init(position: Point, size: CGSize) {
            self.position = position
            self.size = size
        }

        /// Of a frame on a display with this full rect. Only for a frame somebody chose, or where the window was at rest
        /// in full sight: never a corner, a sliver, or a reading in the middle of a move.
        init(_ frame: Rect, on display: Rect) {
            position = Point(x: (frame.minX - display.minX) / display.width, y: (frame.minY - display.minY) / display.height)
            size = frame.size
        }

        /// The one way from a home to a frame, for a window of this size: all of it on the display, its title bar not
        /// under the menu bar, and smaller only if it is larger than the display. `area` is for shares of another rect than
        /// the full one.
        func frame(on display: Rect, visible: Rect, size: CGSize, sharesOf area: Rect? = nil) -> Rect {
            var size = size
            if size.width > display.width { size.width = visible.width }
            if size.height > display.height { size.height = visible.height }
            let frame = (area ?? display).restoredFrame(position: position, size: size)
            return Rect(Point(x: frame.minX, y: max(frame.minY, visible.minY)), size)
        }
    }

    /// What a command (Arrange, a snap, a resize, fullscreen) wants of a free window, also if it is hidden in between. Not
    /// what a plan wants of it: the way back home is no ask.
    ///
    /// It ends once the window is at rest outside the corner after its app has answered, wherever and however large that
    /// is: what the app made of it is the window's place from then on. It also ends when the user takes hold of the window
    /// and when it becomes a tile. A newer one replaces it. The plan can't see any of this. As long as it is handed in, the
    /// window is sent there.
    struct Ask {
        /// Nil: only the size.
        var topLeft: Point?
        /// Nil: only the place.
        var size: CGSize?
        /// The full rect of the display `topLeft` was meant for. If the window belongs to another one by now, or to this one
        /// with another size, the place is converted like a home. Nil: the display it is on.
        var display: Rect?
    }

    /// `returns` and `appears` end when the window is seen at rest in sight, after its app has answered the newest ask. A
    /// look while an older ask is still open proves nothing.
    enum Sight {
        /// It is in sight and was not asked away. It stays where the user left it, even if that is only a strip. If it is
        /// hidden all the same (`isHidden`), it counts as `returns`.
        case stays
        /// It was asked away, and has not been seen back since. This goes before `appears`.
        case returns
        /// Nobody can say how it got where it is: it is new, or comes from the Dock, a hidden app or a native fullscreen
        /// Space, or the Mac woke up or its displays changed. In sight it stays, else it gets a place.
        case appears
    }

    /// Any of it may be missing. A window that was not asked away and that nobody has looked at yet is left where it is:
    /// make another plan when it has been seen.
    struct Known {
        var sight = Sight.appears
        /// Where the window list last had it. If it has been sent somewhere in sight and isn't there yet, that place:
        /// else each plan made on the way would send it elsewhere.
        var seen: Rect?
        var home: Home?
        /// From before a restart, for a window without a home. Keep it until the window has been seen at rest in sight.
        var saved: Home?
        /// The newest one. For a free window it goes before everything else.
        var ask: Ask?
        /// How much further in than asked its app keeps a window that is sent to a corner. Zero as long as nobody has seen that.
        var keptIn = CGSize.zero
        /// Corners where its app has not let a window wait: it came to rest far from there, in view.
        var refusedCorners: [Point] = []
    }

    /// By the tab in front. When another tab of the group comes to the front, the whole entry is handed over to it before
    /// the next plan: the group keeps its place.
    typealias Knowledge = [OpaqueWindowId: Known]

    // MARK: What it says

    struct Shown {
        enum Source: String, CaseIterable {
            /// Its place in the layout, or all of the display.
            case slot, fullscreen
            /// Free windows
            case ask, home, saved
            /// From the same place on another display, where its workspace isn't.
            case otherDisplay
            /// Nobody knew a place for it, so it goes to the middle of the display. That is its home from now on.
            case middle
        }

        let window: Window
        let workspace: Workspace
        let topLeft: Point
        /// Nil: it keeps its own.
        let size: CGSize?
        let source: Source
    }

    /// A free window that stays where it is.
    struct Staying {
        /// Unknown: nobody has looked yet.
        enum Sight: String, CaseIterable { case inSight, onlyAStrip, unknown }

        let window: Window
        let workspace: Workspace
        /// As it was told.
        let frame: Rect?
        let sight: Sight
    }

    struct Display {
        let id: CGDirectDisplayID
        let rect: Rect
        let visibleRect: Rect
        /// Nil until `prepareDisplays()` gives the display one.
        let workspace: Workspace?
        /// While paused also the windows of the display's other workspaces.
        fileprivate(set) var windows: [Shown] = []
        fileprivate(set) var stays: [Staying] = []
        /// Where each window of a scrolling workspace stands on its strip, in and out of view. Nil for other workspaces.
        fileprivate(set) var strip: [UInt32: CGRect]?
        fileprivate let info: any MonitorInfo
    }

    /// A window that is not to be seen, in every plan, wherever it is now.
    struct Hidden {
        let window: Window
        /// The one it waits on. Not the one of its workspace if another display covers both bottom corners of that.
        let display: CGDirectDisplayID
        let topLeft: Point
        /// The frame it will have when it is shown, and its home from now on. It gets that size while nobody sees it, from
        /// whoever sends it to the corner, and again when the size changes. Nil for a window that has no place in a
        /// layout: its size stays as it is.
        let slot: Rect?
        var size: CGSize? { slot?.size }
    }

    enum Reason: String, CaseIterable {
        case nativeFullscreen, minimized, popup
        /// On a visible workspace, but its app is hidden.
        case hiddenApp
        /// On a visible workspace, but not there to be seen: a background tab, or a window that closed or is on another
        /// Space.
        case takesNoSpace
        /// A tiled window on a workspace whose windows float. The window modes have not been applied yet.
        case workspaceFloats
        /// Whether its workspace is shown or not. The plan after it is let go says where it belongs.
        case heldByMouse
        /// Its display has no visible workspace yet, see `prepareDisplays()`.
        case displayShowsNothing
        /// Its workspace is on no display that is connected, see `prepareDisplays()`. So is every window while macOS
        /// lists no display at all.
        case displayGone
    }

    /// Nothing is asked of it, and nothing that is known about it changes.
    struct LeftAlone {
        let window: Window
        let reason: Reason
    }

    /// Only while paused: a window that is hidden, and is in no place where a plan would show it, because it is minimized,
    /// its app is hidden, or its workspace has no tiles any more. Nobody brings it back later, so it goes to its place now.
    /// Don't wait to see it there.
    struct BroughtOut {
        let window: Window
        let display: CGDirectDisplayID
        let topLeft: Point
        /// Nil: it keeps its own.
        let size: CGSize?
        let source: Shown.Source
    }

    /// In the order of the screens. Empty while macOS lists none: then there is nothing to do.
    private(set) var displays: [Display]
    private(set) var hidden: [Hidden] = []
    private(set) var leftAlone: [LeftAlone] = []
    private(set) var broughtOut: [BroughtOut] = []

    /// What `store` writes.
    struct Row {
        let container: TilingContainer
        let orientation: Orientation
        let children: [TreeNode]
        let weights: [CGFloat]
    }

    struct Rects {
        let node: TreeNode
        let parent: TreeNode?
        let physical: Rect?
        let virtual: Rect?
    }

    private(set) var rows: [Row] = []
    private(set) var rects: [Rects] = []
    /// Windows that are no longer fullscreen (the engine's own, not a macOS Space) once this plan is stored. A free
    /// window is made fullscreen only once. Until it is seen there, that frame is its `Ask`.
    private(set) var endFullscreen: [Window] = []

    private let known: Knowledge
    private let held: OpaqueWindowId?

    // MARK: - Lengths

    /// Lengths that differ by no more than this are the same, here and for whoever compares two plans. Sums of shares are
    /// off in their last digits.
    static let tolerance: CGFloat = 0.0001

    /// A window shows this much of its width and height, or all of it, or it counts as out of sight. Some (iPhone
    /// Mirroring) keep a sliver on screen in their corner.
    private static let sliver: CGFloat = 100

    /// The one meaning of hidden: no display has more than this of it in its usable area, on one axis. Next to a Dock at
    /// the side, apps stop above the corner, so there may be a patch of it beside the Dock.
    nonisolated static func isHidden(_ frame: Rect, on usable: [Rect]) -> Bool {
        usable.allSatisfy { shownLength(frame, on: $0) <= 2 }
    }

    // MARK: - Making

    /// Follows display changes, also with the direction of the layouts that go by the shape of their display, and gives
    /// every display a visible workspace, which may create one. Not part of `make`, because it changes the tree.
    static func prepareDisplays() {
        if globalUnsortedMonitorInfos.isEmpty { return } // For a moment, while displays change. The tree keeps the old ones
        gcMonitors()
        for info in globalUnsortedMonitorInfos { _ = info.visibleWorkspace }
        for workspace in Workspace.all { workspace.alignAutoRootOrientationWithMonitorShape() }
    }

    /// Paused, every workspace is laid out and nothing is hidden. The same plan brings everything back before quitting.
    /// `held` is the window under the mouse, tiled or free, on any workspace.
    static func make(_ known: Knowledge, held: OpaqueWindowId?, paused: Bool = !TrayMenuModel.shared.isEnabled) -> FramePlan {
        var plan = FramePlan(known, held)
        for workspace in Workspace.all { plan.add(workspace, paused: paused) }
        let main = plan.displays.firstIndex { $0.info.isMain } ?? plan.displays.indices.first // They have no workspace
        plan.leave(macosMinimizedWindowsContainer.allLeafWindowsRecursive, .minimized, bringOutOn: paused ? main : nil)
        plan.leave(macosPopupWindowsContainer.allLeafWindowsRecursive, .popup)
        return plan
    }

    /// The only place that reads the displays. The tree has rects of its own, from the last display change.
    private init(_ known: Knowledge, _ held: OpaqueWindowId?) {
        (self.known, self.held) = (known, held)
        let monitors = Monitor.all
        displays = globalUnsortedMonitorInfos.map { info in
            let containers = monitors.first { $0.info.rect.topLeftCorner == info.rect.topLeftCorner }?
                .children.filterIsInstance(of: WorkspacesContainer.self)
            // Not `visibleWorkspace`, which creates a workspace when there is none
            let workspace = containers?.first.flatMap { container in
                container.children.filterIsInstance(of: Workspace.self).first { $0.name == container.visibleWorkspaceNameOrStale }
            }
            return Display(id: info.displayID, rect: info.rect, visibleRect: info.visibleRect, workspace: workspace, info: info)
        }
    }

    /// With a display: those that are hidden are brought out there.
    private mutating func leave(_ windows: [Window], _ reason: Reason, bringOutOn display: Int? = nil) {
        for window in windows {
            if window.windowId == held {
                leftAlone.append(LeftAlone(window: window, reason: .heldByMouse))
            } else if let display, isAway(window), let place = freePlace(window, on: display) {
                broughtOut.append(BroughtOut(window: window, display: displays[display].id, topLeft: place.topLeft, size: place.size, source: place.source))
            } else {
                leftAlone.append(LeftAlone(window: window, reason: reason))
            }
        }
    }

    private mutating func add(_ workspace: Workspace, paused: Bool) {
        let windows = workspace.allLeafWindowsRecursive
        leave(windows.filter(\.inNativeSpace), .nativeFullscreen)
        let others = windows.filter { !$0.inNativeSpace }
        guard let origin = workspace.nodeMonitorInfo?.rect.topLeftCorner,
              let index = displays.firstIndex(where: { $0.rect.topLeftCorner == origin })
        else { return leave(others, .displayGone) }

        let isShown = paused || displays[index].workspace === workspace
        if !isShown, displays[index].workspace == nil { return leave(others, .displayShowsNothing) }
        if windows.isEmpty { return }

        // Not `rootTilingContainer` and `floatingWindowsContainer`, which create what is missing
        let root = workspace.children.filterIsInstance(of: TilingContainer.self).first
        let context = Context(
            workspace: workspace, display: index, area: displays[index].info.visibleRectPaddedByOuterGaps,
            gaps: ResolvedGaps(gaps: config.gaps, monitor: displays[index].info),
            held: held, isPaused: paused, mostRecentTiled: root?.mostRecentWindowRecursive,
            strip: scrollingStrip(of: workspace.name), lag: paused || !isShown ? StripLag() : RowGlides.shared.lag(of: workspace.name), screen: StripScreen(displays[index].info, all: displays.map(\.rect)),
        )
        let layout = Layout(root, context, fullscreenFrame)
        if isShown { show(workspace, root, layout, context) }
        if isShown { return hide(layout.slots.filter { !$0.isInView }.map(\.window), layout, on: index) }
        leave(others.filter { $0.windowId == held }, .heldByMouse)
        hide(others.filter { $0.windowId != held }, layout, on: index)
    }

    /// The tiles of a workspace as the tree has them this moment, stretched over the whole display: without gaps, menu bar and
    /// Dock. A window in an accordion has all of it. Not for a scrolling workspace, and without a window in the hand.
    static func tiles(of workspace: Workspace) -> [OpaqueWindowId: Rect] {
        guard let info = workspace.nodeMonitorInfo, let root = workspace.children.filterIsInstance(of: TilingContainer.self).first else { return [:] }
        var area = info.rect
        area.height += 1 // A layout takes it off, see `Layout`
        let context = Context(
            workspace: workspace, display: 0, area: area, gaps: ResolvedGaps(gaps: config.gaps, monitor: info), held: currentlyManipulatedWithMouseWindowId,
            isPaused: false, mostRecentTiled: root.mostRecentWindowRecursive, strip: nil, lag: StripLag(), screen: StripScreen(info, all: []),
        )
        return Layout(root, context) { _, context in context.area }.rects.reduce(into: [:]) { result, it in
            if let window = it.node as? Window { result[window.windowId] = it.virtual }
        }
    }

    private struct Context {
        let workspace: Workspace
        let display: Int
        /// Without the outer gaps.
        let area: Rect
        let gaps: ResolvedGaps
        let held: OpaqueWindowId?
        let isPaused: Bool
        let mostRecentTiled: Window?
        /// Of a scrolling workspace.
        let strip: ColumnStrip?
        /// It scrolls, and its windows are still on their way.
        let lag: StripLag
        let screen: StripScreen
    }

    private func fullscreenFrame(_ window: Window, _ context: Context) -> Rect {
        window.noOuterGapsInFullscreen ? displays[context.display].visibleRect : context.area
    }

    // MARK: - Shown windows

    private mutating func show(_ workspace: Workspace, _ root: TilingContainer?, _ layout: Layout, _ context: Context) {
        rects += layout.rects
        rows += layout.rows
        endFullscreen += layout.endFullscreen
        leftAlone += layout.leftAlone
        displays[context.display].strip = context.isPaused ? nil : layout.strip
        displays[context.display].windows += layout.slots.filter(\.isInView).map {
            Shown(window: $0.window, workspace: workspace, topLeft: $0.frame.topLeftCorner, size: $0.frame.size, source: $0.isFullscreen ? .fullscreen : .slot)
        }
        let display = context.isPaused ? context.display : nil
        if let root, workspace.floatsByMode { leave(root.allLeafWindowsRecursive, .workspaceFloats, bringOutOn: display) }
        for child in workspace.children {
            switch child.nodeCases {
                case .floatingWindowsContainer(let container):
                    for window in container.children.filterIsInstance(of: Window.self) { addFree(window, context) }
                case .macosHiddenAppsWindowsContainer(let container): leave(container.allLeafWindowsRecursive, .hiddenApp, bringOutOn: display)
                default: break
            }
        }
    }

    private mutating func addFree(_ window: Window, _ context: Context) {
        rects.append(Rects(node: window, parent: window.parent, physical: nil, virtual: nil))
        if window.windowId == context.held { return leave([window], .heldByMouse) }
        if !window.lifeStatus.isInhabited { return leave([window], .takesNoSpace) }
        if window.isFullscreen {
            endFullscreen.append(window)
            let frame = fullscreenFrame(window, context)
            displays[context.display].windows.append(Shown(
                window: window, workspace: context.workspace, topLeft: frame.topLeftCorner, size: frame.size, source: .fullscreen,
            ))
        } else if let place = freePlace(window, on: context.display) {
            displays[context.display].windows.append(Shown(
                window: window, workspace: context.workspace, topLeft: place.topLeft, size: place.size, source: place.source,
            ))
        } else {
            let seen = known[window.windowId]?.seen
            displays[context.display].stays.append(Staying(
                window: window, workspace: context.workspace, frame: seen, sight: seen.map { isInSight($0, on: displays) ? .inSight : .onlyAStrip } ?? .unknown,
            ))
        }
    }

    /// It was asked away, or is in a corner without anybody having asked.
    private func isAway(_ window: Window) -> Bool {
        guard let it = known[window.windowId] else { return false }
        return it.sight == .returns || it.seen.map { Self.isHidden($0, on: displays.map(\.visibleRect)) } ?? false
    }

    /// The one rule for a free window on a shown workspace. Nil: it stays where it is.
    private func freePlace(_ window: Window, on index: Int) -> (topLeft: Point, size: CGSize?, source: Shown.Source)? {
        guard let it = known[window.windowId] else { return nil }
        let size = it.ask?.size ?? ownSize(window, it), length = size ?? Self.unknownSize, display = displays[index]
        /// It only gets a size if it is larger than the display, or if one was asked for.
        func at(_ home: Home, sharesOf area: Rect? = nil, _ source: Shown.Source) -> (topLeft: Point, size: CGSize?, source: Shown.Source) {
            let frame = home.frame(on: display.rect, visible: display.visibleRect, size: length, sharesOf: area)
            return (frame.topLeftCorner, size != nil && frame.size != length ? frame.size : it.ask?.size, source)
        }

        if let topLeft = it.ask?.topLeft {
            let frame = Rect(topLeft, length), there = self.index(at: frame.center) ?? index, meant = it.ask?.display ?? displays[there].rect
            let isMeantHere = meant.topLeftCorner == display.rect.topLeftCorner && meant.size == display.rect.size
            // Mostly on another display it would be sent back here as soon as the ask has ended
            if isMeantHere, there == index, isInSight(frame, on: [display]) { return (topLeft, it.ask?.size, .ask) }
            return at(Home(frame, on: meant), .ask)
        }
        if !isAway(window) {
            guard let seen = it.seen else { return nil } // Nobody knows where, and a size alone waits until somebody does
            let frame = Rect(seen.topLeftCorner, length) // A smaller size may take it out of sight
            if it.sight == .stays && !Self.isHidden(frame, on: displays.map(\.visibleRect)) || isInSight(frame, on: displays) {
                if let there = self.index(at: frame.center), there != index {
                    // Its workspace is on this display and not there, so it follows. As today, by shares of the usable rects
                    return at(Home(frame, on: displays[there].visibleRect), sharesOf: display.visibleRect, .otherDisplay)
                }
                return it.ask.map { (seen.topLeftCorner, $0.size, .ask) }
            }
        }
        for (home, source) in [(it.home, Shown.Source.home), (it.saved, .saved)] {
            if let home, home.position.x.isFinite, home.position.y.isFinite { return at(home, source) }
        }
        let area = display.visibleRect
        let shares = size.map { Point(x: (1 - $0.width / area.width) / 2, y: (1 - $0.height / area.height) / 2) } ?? Point(x: 1.0 / 6, y: 1.0 / 6)
        return at(Home(position: shares, size: length), sharesOf: area, .middle)
    }

    /// Its size as far as anybody knows. Windows keep it while they are hidden, so what was seen is newer than a home.
    private func ownSize(_ window: Window, _ it: Known) -> CGSize? {
        [it.seen?.size, it.home?.size, it.saved?.size, window.lastFloatingSize].lazy.compactMap { $0 }.first { $0.width >= 1 && $0.height >= 1 }
    }

    /// Of a window whose size nobody knows, this much is there to be seen from its top left corner on.
    private static let unknownSize = CGSize(width: sliver, height: sliver)

    /// Whether one of them shows more than a sliver of it on both axes, or all of it if it is smaller.
    private func isInSight(_ frame: Rect, on displays: [Display]) -> Bool {
        displays.contains { display in
            min(frame.maxX, display.rect.maxX) - max(frame.minX, display.rect.minX) >= min(Self.sliver, frame.width) &&
                min(frame.maxY, display.rect.maxY) - max(frame.minY, display.rect.minY) >= min(Self.sliver, frame.height)
        }
    }

    /// As `Point.monitorApproximation`, without reading the displays again.
    private func index(at point: Point) -> Int? {
        displays.indices.min { point.distance(toOuterFrame: displays[$0].rect) < point.distance(toOuterFrame: displays[$1].rect) }
    }

    // MARK: - Tiles

    private struct Slot {
        let window: Window
        let frame: Rect
        let isFullscreen: Bool
        /// False for a column that is scrolled out of a visible workspace.
        var isInView = true
    }

    /// The tiled windows of a workspace, shown or not. `store` writes it only for shown ones.
    private struct Layout {
        private(set) var slots: [Slot] = []
        private(set) var rows: [Row] = []
        private(set) var rects: [Rects] = []
        private(set) var endFullscreen: [Window] = []
        private(set) var leftAlone: [LeftAlone] = []
        private(set) var strip: [UInt32: CGRect]?

        private let context: Context
        private let fullscreenFrame: @MainActor (Window, Context) -> Rect

        @MainActor init(_ root: TilingContainer?, _ context: Context, _ fullscreenFrame: @escaping @MainActor (Window, Context) -> Rect) {
            self.context = context
            self.fullscreenFrame = fullscreenFrame
            // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
            // window on the upper monitor to take full width. rect.height - 1 resolves this problem
            // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
            let room = Room(topLeft: context.area.topLeftCorner, width: context.area.width, height: context.area.height - 1)
            note(context.workspace, room.rect, context.area)
            if let root, !context.workspace.floatsByMode {
                if let strip = context.strip { addColumns(root, strip) } else { addTiles(root, room, virtual: context.area) }
            }
        }

        /// A scrolling workspace. The tree has the same columns, but not their places. Its sizes stay as they are.
        @MainActor private mutating func addColumns(_ root: TilingContainer, _ kept: ColumnStrip) {
            let isPanned = kept.isPanned // `Workspace.isPannedBeforeTabsAreKnown`
            let windows = root.allLeafWindowsRecursive, live = windows.filter { $0.lifeStatus.isInhabited && !(isPanned && kept.lacksUnseen($0)) }
            // While paused nobody has told the strip what came and went
            var columns = kept
            columns.sync(windows: live.map(\.windowId.rawId), focused: nil, portrait: context.screen.isPortrait)
            var lag = context.lag
            if isPanned && !context.isPaused && lag.isEmpty {
                lag = panLanding(context.workspace, strip: columns, unit: context.screen.area.width + CGFloat(context.screen.columnGap))
            }
            let places = Dictionary(uniqueKeysWithValues: columns.placements(on: context.screen, lag).map { ($0.window, $0) })
            note(root, context.area, context.area)
            leftAlone += windows.filter { it in !live.contains { $0 === it } }.map { LeftAlone(window: $0, reason: .takesNoSpace) }
            var stands: [UInt32: CGRect] = [:]
            var stacks: [(container: TilingContainer, frame: CGRect)] = []
            defer { self.strip = stands }
            for window in live {
                guard let place = places[window.windowId.rawId] else { continue }
                stands[window.number] = place.stripFrame
                note(window, Rect(place.stripFrame), Rect(place.stripFrame))
                if let stack = window.parent as? TilingContainer, stack !== root {
                    if stacks.last?.container === stack { stacks[stacks.count - 1].frame = stacks[stacks.count - 1].frame.union(place.stripFrame) } else { stacks.append((stack, place.stripFrame)) }
                }
                if window.isFullscreen { endFullscreen.append(window) }
                if window.windowId == context.held { leftAlone.append(LeftAlone(window: window, reason: .heldByMouse)); continue }
                // A parked one: where it would be once it is scrolled in, and where it goes when the engine lets go. One that is cut
                // off by another display goes there then, too: nobody could scroll to the rest of it
                let isCut = context.isPaused && context.screen.others.contains { $0.intersects(place.stripFrame) }
                let frame = place.isParked || isCut ? place.scrolledIn(context.area.cgRect) : place.stripFrame
                slots.append(Slot(window: window, frame: Rect(frame), isFullscreen: false, isInView: !place.isParked || context.isPaused))
            }
            for stack in stacks { note(stack.container, Rect(stack.frame), Rect(stack.frame)) } // Only its column: the mouse looks for windows by it
        }

        /// A rect that keeps lengths below zero, which layouts with too little room get. `Rect` makes them zero, and the
        /// windows further inside would get other sizes.
        private struct Room {
            var topLeft: Point
            var width: CGFloat
            var height: CGFloat
            var rect: Rect { Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: width, height: height) }
        }

        @MainActor private mutating func note(_ node: TreeNode, _ physical: Rect?, _ virtual: Rect?) {
            rects.append(Rects(node: node, parent: node.parent, physical: physical, virtual: virtual))
        }

        @MainActor private mutating func addTiles(_ node: TreeNode, _ room: Room, virtual: Rect) {
            switch node.tilingTreeNodeCasesOrDie() {
                case .window(let window):
                    if window.windowId == context.held { leftAlone.append(LeftAlone(window: window, reason: .heldByMouse)); return }
                    let isFullscreen = window.isFullscreen && window == context.mostRecentTiled
                    note(window, isFullscreen ? nil : room.rect, virtual)
                    if window.isFullscreen && !isFullscreen { endFullscreen.append(window) }
                    slots.append(Slot(window: window, frame: isFullscreen ? fullscreenFrame(window, context) : room.rect, isFullscreen: isFullscreen))
                case .tilingContainer(let container):
                    note(container, room.rect, virtual)
                    let children = container.inhabitedChildren
                    for child in container.children where !children.contains(child) {
                        leftAlone += child.allLeafWindowsRecursive.map { LeftAlone(window: $0, reason: .takesNoSpace) }
                    }
                    switch container.layout {
                        case .tiles: addRow(container, children, room, virtual: virtual)
                        case .accordion: addAccordion(container, children, room, virtual: virtual)
                    }
            }
        }

        @MainActor private mutating func addRow(_ container: TilingContainer, _ children: [TreeNode], _ room: Room, virtual: Rect) {
            let orientation = container.orientation
            if children.isEmpty { return }
            let rawGap = CGFloat(context.gaps.inner.get(orientation))
            // Half a gap on each side that has a neighbour
            let gaps = children.indices.map { i in rawGap - (i == 0 ? rawGap / 2 : 0) - (i == children.count - 1 ? rawGap / 2 : 0) }
            let weights = FramePlan.shared(orientation == .h ? room.width : room.height, stored: children.map { $0.getWeight(orientation) }, gaps: gaps)
            rows.append(Row(container: container, orientation: orientation, children: children, weights: weights))
            var point = room.topLeft, virtualPoint = virtual.topLeftCorner
            for (i, (child, weight)) in zip(children, weights).enumerated() {
                let topLeft = i == 0 ? point : point.addingOffset(orientation, rawGap / 2)
                func part(_ topLeft: Point, _ length: CGFloat) -> Room {
                    Room(topLeft: topLeft, width: orientation == .h ? length : room.width, height: orientation == .v ? length : room.height)
                }
                addTiles(child, part(topLeft, weight - gaps[i]), virtual: part(virtualPoint, weight).rect)
                point = point.addingOffset(orientation, weight)
                virtualPoint = virtualPoint.addingOffset(orientation, weight)
            }
        }

        @MainActor private mutating func addAccordion(_ container: TilingContainer, _ children: [TreeNode], _ room: Room, virtual: Rect) {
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
                ), virtual: virtual)
            }
        }
    }

    /// The smallest width or height a window in a row or column is given, unless there is too little room for all.
    private static let smallestTile: CGFloat = 100

    /// Shares a length among the children of a row or column. The difference to their stored sizes is spread evenly, as
    /// upstream does. That can take more from a small window than it has, for example on a smaller display. Then all are
    /// shared in proportion to their stored sizes, and none gets less than `smallestTile`.
    private static func shared(_ length: CGFloat, stored: [CGFloat], gaps: [CGFloat]) -> [CGFloat] {
        var delta = (length - stored.reduce(0, +)) / CGFloat(stored.count)
        // Else a stored plan would move its own windows by their last digit, again and again
        if abs(delta) <= tolerance { delta = 0 }
        let even = stored.map { $0 + delta }
        var smallest = gaps.map { smallestTile + $0 }
        let needed = smallest.reduce(0, +)
        if needed > length { smallest = smallest.map { $0 * length / needed } }
        if zip(even, smallest).allSatisfy({ $0 >= $1 - tolerance }) { return even }
        if needed >= length { return smallest }

        var result = smallest
        var open = Array(stored.indices) // Those that get their share, and not the smallest size
        while true {
            let rest = length - result.indices.filter { !open.contains($0) }.map { result[$0] }.reduce(0, +)
            let total = open.map { max(stored[$0], 1) }.reduce(0, +)
            let shares = open.map { ($0, rest * max(stored[$0], 1) / total) }
            let enough = shares.filter { $0.1 >= smallest[$0.0] }
            if enough.count == open.count {
                for (i, share) in shares { result[i] = share }
                return result
            }
            open = enough.map(\.0) // Never empty: together they have more than their smallest sizes
        }
    }

    // MARK: - Hidden windows

    private mutating func hide(_ windows: [Window], _ layout: Layout, on index: Int) {
        if windows.isEmpty { return }
        let corners = parkingCorners(for: index)
        let slots = Dictionary(uniqueKeysWithValues: layout.slots.map { (ObjectIdentifier($0.window), $0.frame) })
        hidden += windows.map { window in
            let slot = slots[ObjectIdentifier(window)]
            let place = parkingPlace(window, slot, corners)
            return Hidden(window: window, display: place.display, topLeft: place.topLeft, slot: slot)
        }
    }

    private enum ScreenCorner { case bottomLeftCorner, bottomRightCorner }
    private typealias ParkingCorner = (display: Display, corner: ScreenCorner)

    /// The first corner where no display shows more of the window than one point on one axis. The display that reaches
    /// furthest right has one, unless its Dock is there. If there is none at all, today's place.
    ///
    /// macOS and some apps keep a sliver of a window in sight, and nobody knows of it before. So of the two corners of a
    /// display the one counts where such a window, that much further in, isn't on another display either. Once it has been seen
    /// how much of it stays (`Known.keptIn`), the window goes where the least of that is in view, also beside another display.
    private func parkingPlace(_ window: Window, _ slot: Rect?, _ corners: [ParkingCorner]) -> (display: CGDirectDisplayID, topLeft: Point) {
        let own = corners[0].display, size = parkingSize(window, slot, on: own)
        // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/AeroSpace/issues/527
        let offset: CGFloat = window.app.rawAppBundleId == KnownBundleId.zoom.rawValue ? 0 : 1
        func topLeft(_ place: ParkingCorner) -> Point {
            let area = place.display.visibleRect
            return switch place.corner {
                case .bottomLeftCorner: area.bottomLeftCorner + Point(x: offset - size.width, y: -offset)
                case .bottomRightCorner: area.bottomRightCorner - Point(x: offset, y: offset)
            }
        }
        func isOutOfSight(_ corner: ParkingCorner) -> Bool {
            let frame = Rect(topLeft(corner), size)
            return displays.allSatisfy { Self.shownLength(frame, on: $0.rect) <= 1 + Self.tolerance }
        }
        func staysOnItsDisplay(_ corner: ParkingCorner) -> Bool {
            let further = topLeft(corner) + Point(x: corner.corner == .bottomLeftCorner ? Self.sliver : -Self.sliver, y: -Self.sliver)
            return displays.allSatisfy { $0.id == corner.display.id || Self.shownLength(Rect(further, size), on: $0.rect) <= 1 + Self.tolerance }
        }
        let keptIn = known[window.windowId]?.keptIn ?? .zero
        /// What would be in view there, on whichever display.
        func areaInSight(_ corner: ParkingCorner) -> CGFloat {
            let frame = Rect(topLeft(corner) + Point(x: corner.corner == .bottomLeftCorner ? keptIn.width : -keptIn.width, y: -keptIn.height), size).cgRect
            return displays.map { $0.rect.cgRect.intersection(frame) }.filter { !$0.isNull }.map { $0.width * $0.height }.reduce(0, +)
        }
        let refused = known[window.windowId]?.refusedCorners ?? []
        func isRefused(_ corner: ParkingCorner) -> Bool {
            let place = topLeft(corner)
            return refused.contains { abs($0.x - place.x) <= 2 && abs($0.y - place.y) <= 2 }
        }
        let allowed = refused.isEmpty ? corners : corners.filter { !isRefused($0) }, corners = allowed.isEmpty ? corners : allowed
        let hiding = corners.filter(isOutOfSight)
        if keptIn != .zero, let least = hiding.map(areaInSight).min(), let place = hiding.first(where: { areaInSight($0) <= least + 1 }) { return (place.display.id, topLeft(place)) }
        let first = hiding.first ?? corners[0]
        let place = corners.first { $0.display.id == first.display.id && isOutOfSight($0) && staysOnItsDisplay($0) } ?? first
        return (place.display.id, topLeft(place))
    }

    /// The app may take the size it is asked for or keep the one it has, so the larger one counts on each axis: with the
    /// smaller one it is only further out.
    private func parkingSize(_ window: Window, _ slot: Rect?, on display: Display) -> CGSize {
        let it = known[window.windowId] ?? Known()
        let sizes = [slot?.size, it.ask?.size, it.seen?.size].compactMap { $0 }
        if let width = sizes.map(\.width).max(), let height = sizes.map(\.height).max() { return CGSize(width: width, height: height) }
        // Not known: as large as the display, or it could be in sight
        return ownSize(window, it) ?? window.lastAppliedLayoutPhysicalRect?.size ?? display.rect.size
    }

    /// The bottom corners where windows of a display may wait, the best ones first: its own, then those of the other
    /// displays from the nearest on. A display below another one can cover both corners of the upper one.
    private func parkingCorners(for index: Int) -> [ParkingCorner] {
        let own = displays[index].rect
        func distance(_ display: Display) -> (gap: CGFloat, centers: CGFloat, id: CGDirectDisplayID) {
            let rect = display.rect
            let gap = Point(x: max(0, rect.minX - own.maxX, own.minX - rect.maxX), y: max(0, rect.minY - own.maxY, own.minY - rect.maxY))
            return (gap.vectorLength, (rect.center - own.center).vectorLength, display.id)
        }
        let others = displays.indices.filter { $0 != index }.map { displays[$0] }.sorted { distance($0) < distance($1) }
        return ([displays[index]] + others).flatMap { display -> [ParkingCorner] in
            let first = quieterCorner(of: display.rect)
            return [(display, first), (display, first == .bottomLeftCorner ? .bottomRightCorner : .bottomLeftCorner)]
        }
    }

    /// The bottom corner with fewer other displays around it.
    private func quieterCorner(of rect: Rect) -> ScreenCorner {
        let xOff = rect.width * 0.1, yOff = rect.height * 0.1
        /// `side` points away from the display.
        func crowd(_ corner: Point, _ side: CGFloat) -> Int {
            func count(_ x: CGFloat, _ y: CGFloat) -> Int { displays.count { $0.rect.contains(corner + Point(x: x, y: y)) } }
            return count(2 * side, -yOff) + count(-xOff * side, 2) + 10 * count(2 * side, 2)
        }
        return crowd(rect.bottomLeftCorner, -1) < crowd(rect.bottomRightCorner, 1) ? .bottomLeftCorner : .bottomRightCorner
    }

    /// How much of a frame is on a display, on the axis where it is less.
    nonisolated private static func shownLength(_ frame: Rect, on rect: Rect) -> CGFloat {
        max(0, min(min(frame.maxX, rect.maxX) - max(frame.minX, rect.minX), min(frame.maxY, rect.maxY) - max(frame.minY, rect.minY)))
    }

    // MARK: - Storing

    /// Writes the sizes, the rects and the ended fullscreens of this plan into the tree. Hidden workspaces keep theirs.
    /// False, and nothing is written, if the tree is no longer the one it was made for: make another plan.
    @discardableResult
    func store() -> Bool {
        let isCurrent = rects.allSatisfy { $0.node.parent === $0.parent } && rows.allSatisfy {
            $0.container.layout == .tiles && $0.container.orientation == $0.orientation && $0.container.inhabitedChildren == $0.children
        }
        guard isCurrent else { return false }
        for row in rows {
            for (child, weight) in zip(row.children, row.weights) { child.setWeight(row.orientation, weight) }
        }
        for rect in rects {
            rect.node.lastAppliedLayoutPhysicalRect = rect.physical
            rect.node.lastAppliedLayoutVirtualRect = rect.virtual
        }
        for window in endFullscreen { window.isFullscreen = false }
        return true
    }
}

extension Rect {
    fileprivate init(_ topLeft: Point, _ size: CGSize) {
        self.init(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height)
    }
}

extension MonitorInfo {
    /// What macOS calls this display. Unlike the index of the screen it stays when other displays come and go. In tests
    /// it is the screen's number.
    @MainActor var displayID: CGDirectDisplayID {
        if isUnitTest { return CGDirectDisplayID(monitorAppKitNsScreenScreensId) }
        let screen = NSScreen.screens.getOrNil(atIndex: monitorAppKitNsScreenScreensId - 1)
        return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? kCGNullDirectDisplay
    }
}
