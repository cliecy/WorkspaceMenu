import AppKit
import Common
import Strip

// WorkspaceMenu extension: what commands mean in a scrolling workspace (StripWorkspace.swift).
//
//   move                          `ColumnStrip.move`; at the end of the strip the usual boundary handling
//   join-with left|right          into the neighbouring column
//   resize                        the width of the column; the height in a stack
//   fullscreen                    full width and back; the window never becomes `isFullscreen`
//   balance-sizes, flatten-workspace-tree, swap, dropping a window on another one: the same on the strip
//   layout tiles accordion        the next layout, chosen by the host as in Arrange by layout
//   split, a direction, join-with up|down   have no meaning; the host shows why (`workspaceMenuStripRefused`)
//   arrange width-next|center-column|first-column|last-column   through the host, `workspaceMenuStripAction`
//
// An edit goes to the strip, and the tree follows at once. All other commands (focus, close, moves between
// workspaces, …) change the tree, and `bringStripsInLine` tells the strip when the command is over.

/// Why a command did nothing in a scrolling workspace. The raw value is what the host knows it by.
public enum WorkspaceMenuStripRefusal: String, CaseIterable, Sendable {
    case joinsSideways = "joins-sideways"
    case tooTall = "too-tall"
    case noDirection = "no-direction"
    case onlyStacksHaveHeights = "only-stacks-have-heights"
    case smallest, largest

    var message: String {
        switch self {
            case .joinsSideways: "In a scrolling workspace 'join-with' takes left or right"
            case .tooTall: "The windows don't fit on top of each other"
            case .noDirection: "A scrolling workspace always runs side by side. 'join-with left' or 'right' puts windows on top of each other"
            case .onlyStacksHaveHeights: "Only windows on top of each other can change their height in a scrolling workspace"
            case .smallest: "The window doesn't get smaller"
            case .largest: "The window doesn't get larger"
        }
    }
}

/// Called when a command had no effect in a scrolling workspace for a reason nobody can see. Installed by the host.
@MainActor public var workspaceMenuStripRefused: (@MainActor (WorkspaceMenuStripRefusal) -> Void)? = nil

@MainActor private func refuse(_ reason: WorkspaceMenuStripRefusal, _ io: CmdIo) -> BinaryExitCode {
    workspaceMenuStripRefused?(reason)
    return .fail(io.err(reason.message))
}

extension Workspace {
    @MainActor var scrolls: Bool { !floatsByMode && tilingLayout(of: name) == .scrolling }

    /// Whether the engine keeps the shape of the tree, so that commands act on the layout.
    @MainActor var keepsLayout: Bool { scrolls || keptRecipe != nil }

    /// Changes the strip, and the tree with it. `body` finds the windows and the focus of this moment, and says
    /// whether it changed anything.
    @MainActor @discardableResult func editStrip(_ body: (inout ColumnStrip) -> Bool) -> Bool {
        guard scrolls, strips[name]?.isWaiting != true else { return false }
        conformToLayout()
        guard var strip = strips[name]?.strip, body(&strip) else { return false }
        strips[name]?.strip = strip
        conformToLayout()
        return true
    }

    /// The display as the strip sees it.
    @MainActor var stripScreen: StripScreen {
        StripScreen(workspaceMonitorInfo, all: globalUnsortedMonitorInfos.map(\.rect))
    }
}

/// Whether each display cuts its windows off at its edges, so that none reaches into another one. A setting of macOS that
/// counts from the next login on. Tests say it themselves.
@MainActor var displaysClipWindows: () -> Bool = { NSScreen.screensHaveSeparateSpaces }

extension StripScreen {
    @MainActor init(_ monitor: any MonitorInfo, all displays: [Rect]) {
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
        var area = monitor.visibleRectPaddedByOuterGaps.cgRect
        area.size.height -= 1 // As in every layout, see `FramePlan.Layout`
        self.init(
            frame: monitor.rect.cgRect, visible: monitor.visibleRect.cgRect, area: area,
            others: displays.filter { $0.topLeftCorner != monitor.rect.topLeftCorner }.map(\.cgRect), clipsWindows: displaysClipWindows(),
            showsPictures: RowFill.shared.mayFill(monitor),
            columnGap: Double(gaps.inner.horizontal), stackGap: Double(gaps.inner.vertical),
        )
    }
}

extension Window {
    /// The scrolling workspace this window is tiled in.
    @MainActor var scrollingWorkspace: Workspace? {
        guard parent is TilingContainer, let workspace = nodeWorkspace, workspace.scrolls else { return nil }
        return workspace
    }
}

/// After every command, and before the next one: strips learn what a command did to the tree and the focus.
///
/// Two cases wait for the layout pass. A window that NativeTabs has not looked at may be a tab that takes over
/// another one's place. And windows that floated because of the workspace's mode, or that
/// come back after a restart, take their places only in the pass.
@MainActor func bringStripsInLine() {
    for workspace in Workspace.all where workspace.scrolls { workspace.bringStripInLine() }
}

extension Workspace {
    @MainActor fileprivate func bringStripInLine() {
        guard let kept = strips[name], kept.isCurrent, !kept.isWaiting,
              !rootTilingContainer.allLeafWindowsRecursive.contains(where: { NativeTabs.shared.isUnseen($0.windowId) })
        else { return }
        conformToLayout()
    }
}

extension StripPlacement {
    /// The frame, moved sideways as little as needed to be in `area`.
    func scrolledIn(_ area: CGRect) -> CGRect { AppBundle.scrolledIn(stripFrame, area) }
}

private func scrolledIn(_ frame: CGRect, _ area: CGRect) -> CGRect {
    CGRect(x: min(max(frame.minX, area.minX), max(area.maxX - frame.width, area.minX)), y: frame.minY, width: frame.width, height: frame.height)
}

/// A window that leaves its row is brought in whole if a part of it is beside its display: there is no row any more to scroll to
/// that. Parked ones come in anyway. Call it while it is still a tile.
/// `size`: what it will have then, if not the one of its column.
@MainActor func leavesStrip(_ window: Window, in workspace: Workspace, size: CGSize? = nil) {
    guard window.parent is TilingContainer, let kept = strips[workspace.name], kept.isCurrent, !kept.isWaiting else { return }
    let screen = workspace.stripScreen
    guard let place = kept.strip.rested().placements(on: screen).first(where: { $0.window == window.windowId.rawId }), !place.isParked else { return }
    let whole = scrolledIn(CGRect(origin: place.stripFrame.origin, size: size ?? place.stripFrame.size), screen.area)
    // Compared with where it stands: the row may have just been told to scroll
    if abs(whole.minX - (window.lastAppliedLayoutPhysicalRect?.minX ?? place.stripFrame.minX)) > 1 { SwitchDriver.shared.wants(window, Rect(whole).topLeftCorner, nil) }
}

/// Where a window of a scrolling workspace is to be, for the pointer. `on-focus-changed` runs before the pass that scrolls, so
/// what the last pass noted can be far beside the display. Nil if the strip doesn't have the window.
@MainActor func placeInStrip(_ window: Window, size: (CGSize) -> CGSize = { $0 }) -> Rect? {
    guard let workspace = window.scrollingWorkspace else { return nil }
    if TrayMenuModel.shared.isEnabled { workspace.bringStripInLine() }
    let screen = workspace.stripScreen
    guard let place = strips[workspace.name]?.strip.rested(on: window.windowId.rawId).placements(on: screen).first(where: { $0.window == window.windowId.rawId }) else { return nil }
    let frame = place.isParked ? place.scrolledIn(screen.area) : place.stripFrame
    // One without the focus may hang over the edge
    return Rect(CGRect(origin: frame.origin, size: size(frame.size)).intersection(screen.area))
}

/// The part of every window that is in view, as the strip has it now. Nil while the strip waits for the layout pass.
@MainActor func shownInStrip(_ workspace: Workspace) -> [UInt64: Rect]? {
    guard let kept = strips[workspace.name], !kept.isWaiting else { return nil }
    let screen = workspace.stripScreen
    return kept.strip.placements(on: screen).filter { !$0.isParked }
        .reduce(into: [:]) { $0[$1.window] = Rect($1.stripFrame.intersection(screen.frame)) }
}

/// The windows that are completely in view. Nil while the strip waits for the layout pass.
@MainActor func wholeInStrip(_ workspace: Workspace) -> Set<UInt64>? {
    guard let kept = strips[workspace.name], !kept.isWaiting else { return nil }
    let screen = workspace.stripScreen
    return Set(kept.strip.placements(on: screen).filter {
        !$0.isParked && $0.stripFrame.minX >= screen.area.minX - 1 && $0.stripFrame.maxX <= screen.area.maxX + 1
    }.map(\.window))
}

// MARK: Commands

/// `move`. Nil at the end of the strip, false if the window has no column now.
@MainActor func moveInStrip(_ window: Window, _ direction: CardinalDirection, _ workspace: Workspace) -> Bool? {
    var isHere = false
    let moved = workspace.editStrip { strip in
        isHere = strip.contains(window.windowId.rawId)
        return strip.act(on: window.windowId.rawId) { $0.move(direction.inStrip) }
    }
    return moved ? true : isHere ? nil : false
}

@MainActor func joinInStrip(_ window: Window, _ direction: CardinalDirection, _ workspace: Workspace, _ io: CmdIo) -> BinaryExitCode {
    guard direction.orientation == .h else { return refuse(.joinsSideways, io) }
    let id = window.windowId.rawId
    var hasNeighbour = false
    let joined = workspace.editStrip { strip in
        guard let column = strip.columns.firstIndex(where: { $0.windows.contains(id) }) else { return false }
        hasNeighbour = strip.columns.indices.contains(direction.isPositive ? column + 1 : column - 1)
        return strip.act(on: id) { $0.join(direction.inStrip) }
    }
    if joined { return .succ }
    return hasNeighbour ? refuse(.tooTall, io) : .fail(io.err("No windows in the specified direction"))
}

@MainActor func splitInStrip(_ io: CmdIo) -> BinaryExitCode { refuse(.noDirection, io) }

/// `smart` is the width, also in a stack: the keys for it change what a strip is about.
@MainActor func resizeInStrip(_ window: Window, _ args: ResizeCmdArgs, _ workspace: Workspace, _ io: CmdIo) -> BinaryExitCode {
    let id = window.windowId.rawId, screen = workspace.stripScreen
    let isWidth = switch args.dimension.val {
        case .width, .smart: true
        case .height, .smartOpposite: false
    }
    var points = 0.0, isStacked = false, retried: [UInt64] = []
    let resized = workspace.editStrip { strip in
        guard let frame = strip.placements(on: screen).first(where: { $0.window == id })?.stripFrame else { return false }
        isStacked = strip.columns.contains { $0.windows.count > 1 && $0.windows.contains(id) }
        points = switch args.units.val {
            case .set(let unit): Double(unit) - (isWidth ? frame.width : frame.height)
            case .add(let unit): Double(unit)
            case .subtract(let unit): -Double(unit)
        }
        func length(_ size: CGSize) -> Double { isWidth ? size.width : size.height }
        let target = length(frame.size) + points
        var missing = points
        if points < -0.5 {
            let windows = isWidth ? strip.columns.first { $0.windows.contains(id) }?.windows ?? [] : [id]
            let limiting = windows.filter { length(smallestSizes[$0] ?? .zero) > target + 0.5 }
            if tryAgain(limiting, width: isWidth, height: !isWidth, &strip, on: screen),
               let now = strip.placements(on: screen).first(where: { $0.window == id })?.stripFrame
            {
                retried = limiting
                missing = target - length(now.size)
            }
        }
        let hasChanged = strip.act(on: id) {
            isWidth ? $0.resize(by: screen.share(ofPoints: missing)) : $0.resizeHeight(by: screen.heightShare(ofPoints: missing))
        }
        return hasChanged || abs(missing - points) > 0.5
    }
    if resized {
        SwitchDriver.shared.askAnew(retried, says: true)
        return .succ
    }
    if !isWidth, !isStacked { return refuse(.onlyStacksHaveHeights, io) }
    if abs(points) < 0.5 { return .succ }
    return refuse(points < 0 ? .smallest : .largest, io)
}

/// Forgets how small the windows get, because the user wants them smaller: that can depend on what they show. An app that still
/// refuses is found out again. Not if a stack that is too tall would be together until then. False if nothing was known.
@MainActor private func tryAgain(_ windows: [UInt64], width: Bool, height: Bool, _ strip: inout ColumnStrip, on screen: StripScreen) -> Bool {
    var sizes = smallestSizes
    for window in windows {
        guard var size = sizes[window] else { continue }
        if width { size.width = 0 }
        if height { size.height = 0 }
        sizes[window] = size == .zero ? nil : size
    }
    if sizes == smallestSizes { return false }
    var next = strip
    next.fit(on: screen, minimumSizes: sizes, narrow: narrowWidths, holdsView: isEdgeHeld(in: next))
    if next.columns.count < strip.columns.count { return false }
    (smallestSizes, strip) = (sizes, next)
    return true
}

/// Whether the window's column fills the display, for `fullscreen`. Nil outside a scrolling workspace.
@MainActor func isFullscreenInStrip(_ window: Window) -> Bool? {
    guard let workspace = window.scrollingWorkspace else { return nil }
    workspace.conformToLayout()
    return strips[workspace.name]?.strip.isFullWidth(window.windowId.rawId)
}

@MainActor func toggleFullscreenInStrip(_ window: Window, _ workspace: Workspace, _ io: CmdIo) -> BinaryExitCode {
    let id = window.windowId.rawId, portrait = workspace.isPortrait
    let before = isFullscreenInStrip(window)
    workspace.editStrip { strip in strip.act(on: id) { $0.toggleFullWidth(portrait: portrait) } }
    return isFullscreenInStrip(window) != before ? .succ : refuse(before == true ? .smallest : .largest, io)
}

@MainActor func balanceStrip(_ workspace: Workspace) {
    let portrait = workspace.isPortrait, screen = workspace.stripScreen
    let known = smallestSizes
    workspace.editStrip { strip in
        let hasWidths = tryAgain(strip.order, width: true, height: false, &strip, on: screen)
        let hasHeights = tryAgain(strip.order, width: false, height: true, &strip, on: screen)
        return strip.balance(portrait: portrait) || hasWidths || hasHeights
    }
    SwitchDriver.shared.askAnew(known.keys.filter { known[$0] != smallestSizes[$0] }, says: false)
}

@MainActor func flattenStrip(_ workspace: Workspace) { workspace.editStrip { $0.flatten() } }

/// `layout …` without floating or tiling. Several names that include tiles or accordion are a key to go through the
/// layouts; one name asks for that layout.
@MainActor func layoutInStrip(_ requested: [LayoutCmdArgs.LayoutDescription], _ workspace: Workspace, failIfNoop: Bool, _ io: CmdIo) async -> BinaryExitCode {
    func has(_ names: LayoutCmdArgs.LayoutDescription...) -> Bool { requested.contains(where: names.contains) }
    let hasTiles = has(.tiles, .h_tiles, .v_tiles), hasAccordion = has(.accordion, .h_accordion, .v_accordion)
    if requested.count > 1, hasTiles || hasAccordion {
        guard let handler = workspaceMenuActionHandler else {
            return .fail(io.err("Changing the layout of a scrolling workspace is only available while WorkspaceMenu manages windows"))
        }
        let result = await handler("arrange", hasTiles ? "next" : "prev", workspace.name)
        return result.ok ? .succ : .fail(io.err(result.message))
    }
    if hasAccordion {
        workspace.chooseTilingLayout(.shaped(.maximize))
        return .succ
    }
    if has(.vertical, .v_tiles) { return refuse(.noDirection, io) }
    return failIfNoop ? .fail : .succ(io.err("Already side by side. Tip: use --fail-if-noop to exit with non-zero code"))
}

// MARK: Moving between workspaces

/// Before a window moves to another workspace: the strip there is settled without it. Returns the width the window
/// takes along from its own strip if the user chose it, unless one display is upright and the other is not.
@MainActor func prepareStrip(of target: Workspace, for window: Window) -> Double? {
    if SavedPlaces.shared.mayBringBack(window) { return nil }
    if target.scrolls { target.conformToLayout() }
    guard let workspace = window.scrollingWorkspace, workspace.isPortrait == target.isPortrait else { return nil }
    return strips[workspace.name]?.strip.columns.first { $0.windows.contains(window.windowId.rawId) }.flatMap { $0.hasOwnWidth ? $0.width : nil }
}

/// After it. From the display to the left it enters at the left end, so the opposite key takes it straight back;
/// up, down or without a direction it goes where a new window would. The mouse drops it beside `target`.
@MainActor func enterStrip(_ window: Window, width: Double?, moving direction: CardinalDirection?, beside target: Window? = nil, before: Bool = false) {
    // After a restart a rule can take it here before it is back in its own column
    guard window.lifeStatus.isInhabited, !SavedPlaces.shared.mayBringBack(window), let workspace = window.scrollingWorkspace, var strip = strips[workspace.name]?.strip else { return }
    if let target { strip.focus(target.windowId.rawId) }
    strip.add(window.windowId.rawId, width: width, portrait: workspace.isPortrait, alone: target != nil || direction?.orientation == .h)
    if before { strip.moveColumn(.left) }
    if let direction, direction.orientation == .h {
        while strip.moveColumn(direction == .right ? .left : .right) {}
    }
    strips[workspace.name]?.strip = strip
    workspace.conformToLayout()
}

// MARK: The mouse

/// The window whose edge the mouse holds, and whether its width or height has changed noticeably since.
@MainActor private var held: (window: OpaqueWindowId, isWide: Bool, isHigh: Bool)?

@MainActor func releaseEdge() { held = nil }

@MainActor func isEdgeHeld(in strip: ColumnStrip) -> Bool {
    held.map { $0.window == currentlyManipulatedWithMouseWindowId && strip.contains($0.window.rawId) } ?? false
}

/// The user has dragged an edge of the window, which is at `rect` now. The strip follows: the column gets that width and no
/// other column changes its own; in a stack the neighbour at that edge gives or takes the height.
@MainActor func dragEdge(of window: Window, to rect: CGRect, in workspace: Workspace) {
    let id = window.windowId.rawId, screen = workspace.stripScreen
    if held?.window != window.windowId { held = (window.windowId, false, false) }
    workspace.editStrip { strip in
        guard let slot = strip.placements(on: screen).first(where: { $0.window == id })?.stripFrame else { return false }
        // Only the size counts: the strip may have scrolled since, and the window under the mouse stays where it is.
        // Some apps snap to whole characters, so a small difference at first is not the user's.
        let width = rect.width - slot.width, height = rect.height - slot.height
        held!.isWide = held!.isWide || abs(width) > 5
        held!.isHigh = held!.isHigh || abs(height) > 12
        var hasChanged = false
        if held!.isWide, abs(width) > 0.5 {
            let edge = abs(rect.minX - slot.minX) > abs(rect.maxX - slot.maxX) ? StripDirection.left : .right
            hasChanged = strip.moveEdge(edge, of: id, by: screen.share(ofPoints: width))
        }
        if held!.isHigh, abs(height) > 0.5 {
            let edge = abs(rect.minY - slot.minY) > abs(rect.maxY - slot.maxY) ? StripDirection.up : .down
            hasChanged = strip.moveEdge(edge, of: id, by: screen.heightShare(ofPoints: height)) || hasChanged
        }
        return hasChanged
    }
}

// MARK: Words of `arrange`

public enum WorkspaceMenuStripAction: String, CaseIterable, Sendable {
    case nextWidth = "width-next"
    case centerColumn = "center-column"
    case firstColumn = "first-column"
    case lastColumn = "last-column"
}

@MainActor public func workspaceMenuScrolls(_ workspace: String) -> Bool {
    Workspace.all.first { $0.name == workspace }?.scrolls == true
}

/// How many windows of each scrolling workspace wait out of view, left and right of what it shows. Without those that
/// have all in view.
@MainActor public func workspaceMenuWindowsAside() -> [String: (left: Int, right: Int)] {
    guard TrayMenuModel.shared.isEnabled else { return [:] }
    var result: [String: (left: Int, right: Int)] = [:]
    for workspace in Workspace.all where workspace.scrolls {
        guard let kept = strips[workspace.name], kept.isCurrent, !kept.isWaiting else { continue }
        let screen = workspace.stripScreen
        let aside = kept.strip.placements(on: screen).filter(\.isParked)
        let left = aside.count { $0.stripFrame.midX < screen.area.midX }
        if !aside.isEmpty { result[workspace.name] = (left, aside.count - left) }
    }
    return result
}

/// Runs one of them on the focused column of a scrolling workspace. False if there is none.
@MainActor public func workspaceMenuRunStripAction(_ action: WorkspaceMenuStripAction, workspace name: String) -> Bool {
    guard let workspace = Workspace.all.first(where: { $0.name == name }), workspace.scrolls else { return false }
    workspace.conformToLayout()
    guard let strip = strips[name]?.strip, !strip.isEmpty else { return false }
    switch action {
        case .nextWidth: workspace.editStrip { $0.useNextWidth() }
        case .centerColumn: workspace.editStrip { $0.center() }
        case .firstColumn, .lastColumn:
            let column = action == .firstColumn ? strip.columns.first : strip.columns.last
            guard let window = column.flatMap({ Window.get(byId: OpaqueWindowId($0.focusedWindow)) }) else { return false }
            if globalFocus.workspace === workspace { _ = window.focusWindow() } else { window.markAsMostRecentChild() }
            workspace.conformToLayout()
    }
    return true
}

extension CardinalDirection {
    fileprivate var inStrip: StripDirection {
        switch self {
            case .left: .left
            case .right: .right
            case .up: .up
            case .down: .down
        }
    }
}
