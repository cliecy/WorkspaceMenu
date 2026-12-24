import CoreGraphics
import DefiCore
import DefiModel

public enum StripDirection: Sendable, CaseIterable { case left, right, up, down }

/// One column: a window, or a stack of windows from top to bottom.
public struct StripColumn: Equatable, Sendable {
    public let windows: [UInt64]
    /// The window that gets focus when the column does.
    public let focusedWindow: UInt64
    /// The column's own share of the screen's width, gaps included. It shows wider when it is alone
    /// (`ColumnStrip.fillsScreen`) or when a window in it does not get that narrow (`ColumnStrip.fit`).
    public let width: Double
    /// Whether the column is at full width and remembers the width to go back to.
    public let isExpanded: Bool
}

/// The columns of one scrolling workspace, its focus and where its view is.
///
/// It is the truth about a scrolling workspace: the engine tells it what happened, then asks where each window
/// goes (`placements(on:)`). After every change the focused column is completely in view, so there is no separate
/// step to settle it. Widths are shares of the screen, so none of this depends on the size of a display. Only the
/// smallest sizes of windows do, and the strip learns those with the display they apply to (`fit`).
///
/// Windows are known by the engine's window ids. The maths is Defi's (DefiCore); this file holds our rules.
public struct ColumnStrip: Equatable, Sendable {
    /// The widths `useNextWidth` goes through.
    public static let widths: [Double] = [1.0 / 3, 1.0 / 2, 2.0 / 3, 1]
    /// The narrowest a column gets.
    public static let minimumWidth = 0.1

    /// The width of a new column: half the screen, or all of a portrait one.
    public static func newColumnWidth(portrait: Bool) -> Double { portrait ? 1 : 0.5 }

    /// Defi's value. Only its columns, focused column, scroll offset and scroll focus are used.
    var workspace = ColumnStrip.emptyWorkspace
    /// The smallest sizes in effect, nil while none is known.
    var limits: StripLimits?
    /// The arrangement with the windows that are away in it, nil while none is (StripPlaces.swift).
    var places: [PlaceColumn]?
    /// The only column shows at its own width because the user asked for one while it was alone.
    var ownWidthAlone = false

    static let emptyWorkspace = Workspace(id: WorkspaceID(rawValue: ""))
    /// No column size depends on a gap here: gaps only matter for frames.
    static let rules = LayoutSettings(
        centerFocusedColumn: .never, alwaysCenterSingleColumn: true, innerHorizontalGap: 0, innerVerticalGap: 0,
        outerTopGap: 0, outerRightGap: 0, outerBottomGap: 0, outerLeftGap: 0,
    )

    /// A strip without windows.
    public init() {}

    /// Turns a plain window order into columns, one window each.
    ///
    /// With the strip the workspace had before, windows that were stacked and are still next to each other stay
    /// stacked, and every column keeps its width. The same order gives back the same strip. Windows of the old strip
    /// that are not in the order count as away until the next `sync`.
    public init(order: [UInt64], focused: UInt64? = nil, portrait: Bool, resuming old: ColumnStrip? = nil) {
        let oldColumns = old?.arrangement ?? []
        var oldIndex: [UInt64: Int] = [:]
        for (index, column) in oldColumns.enumerated() {
            for case .window(let window) in column.slots.map(\.key) { oldIndex[window] = index }
        }

        var seen: Set<UInt64> = []
        var stacks: [(windows: [WindowID], old: Int?)] = []
        for window in order where seen.insert(window).inserted {
            let index = oldIndex[window]
            if let index, index == stacks.last?.old {
                stacks[stacks.count - 1].windows.append(WindowID(rawValue: window))
            } else {
                stacks.append(([WindowID(rawValue: window)], index))
            }
        }
        let focusedBefore = Set(old?.columns.map(\.focusedWindow) ?? [])
        workspace.columns = stacks.map { stack in
            guard let index = stack.old else {
                return Column(window: stack.windows[0], width: .fraction(Self.newColumnWidth(portrait: portrait)))
            }
            var column = oldColumns[index].column(stack.windows)
            column.focusedWindow = stack.windows.firstIndex { focusedBefore.contains($0.rawValue) } ?? 0
            return column
        }
        workspace.scrollOffset = old?.workspace.scrollOffset ?? 0
        workspace.scrollFocus = old?.workspace.scrollFocus
        limits = old?.limits
        places = oldColumns
        ownWidthAlone = old?.ownWidthAlone == true && stacks.first?.old != nil
        if !select(focused) { select(old?.focusedWindow) }
        settle()
    }

    // MARK: Reading

    public var isEmpty: Bool { workspace.columns.isEmpty }

    /// Every window: columns from left to right, each from top to bottom. What the other layouts get.
    public var order: [UInt64] { workspace.columns.flatMap(\.windows).map(\.rawValue) }

    public var columns: [StripColumn] {
        workspace.columns.map {
            StripColumn(windows: $0.windows.map(\.rawValue), focusedWindow: $0.windows[$0.focusedWindow].rawValue,
                        width: $0.share, isExpanded: $0.preMaximizedWidth != nil)
        }
    }

    public var focusedWindow: UInt64? { workspace.focusedTiledWindowID?.rawValue }

    /// The index of the focused column, nil without windows.
    public var focusedColumn: Int? { isEmpty ? nil : workspace.focusedColumn }

    /// Whether there is one column and it fills the screen instead of leaving most of it empty. Its own width
    /// comes back with a second column, or when the user asks for a width.
    public var fillsScreen: Bool { workspace.columns.count == 1 && !ownWidthAlone }

    /// Where the view starts, in screen widths from the left end of the first column. Below zero when a centred
    /// column has room to its left.
    public var offset: Double { workspace.scrollOffset }

    /// Whether the window's column shows as wide as the screen, for whatever reason.
    public func isFullWidth(_ window: UInt64) -> Bool { location(of: window).map { shownWidth($0.column) >= 1 - 1e-9 } ?? false }

    public func contains(_ window: UInt64) -> Bool { location(of: window) != nil }

    /// `order` with the windows that are away at their places.
    public var orderWithAway: [UInt64] { arrangement.keys.compactMap { if case .window(let id) = $0 { id } else { nil } } }

    /// The windows that are away and have a place to come back to, from left to right.
    public var away: [UInt64] { (places ?? []).keys.compactMap { if case .window(let id) = $0, !contains(id) { id } else { nil } } }

    /// The windows of a saved strip that have not come back yet, by the ids they were saved under.
    public var awaited: [UInt64] { (places ?? []).keys.compactMap { if case .awaited(let id) = $0 { id } else { nil } } }

    // MARK: Windows coming and going

    /// Brings the strip in line with the windows the workspace has now, and with the window that has focus.
    ///
    /// Windows that are gone leave. New ones become columns to the right of the column that was focused, in the
    /// given order. The view moves once, after all of it.
    ///
    /// `away` are windows that belong to the workspace but take no room in the strip now: floating, in native
    /// fullscreen, a tab in the background. Their places are kept, and they get them back when they are in
    /// `windows` again. It may name windows that never had a place.
    @discardableResult
    public mutating func sync(windows: [UInt64], away: Set<UInt64> = [], focused: UInt64?, portrait: Bool) -> Bool {
        change { strip in
            let live = Set(windows)
            let places = strip.arrangement.filter {
                switch $0 {
                    case .window(let window): live.contains(window) || away.contains(window)
                    case .awaited: true
                }
            }
            for window in strip.order where !live.contains(window) { strip.drop(window) }
            strip.places = places
            var known = Set(strip.order)
            for case .window(let window) in places.keys where live.contains(window) && known.insert(window).inserted {
                strip.putBack(window)
            }
            var index = strip.isEmpty ? 0 : strip.workspace.focusedColumn + 1
            for window in windows where known.insert(window).inserted {
                strip.workspace.columns.insert(
                    Column(window: WindowID(rawValue: window), width: .fraction(Self.newColumnWidth(portrait: portrait))),
                    at: index,
                )
                index += 1
            }
            strip.select(focused)
        }
    }

    /// Adds a window as a column to the right of the focused one. No other column changes its width.
    /// `width` is for a window that brings its own, as from another scrolling workspace.
    @discardableResult
    public mutating func add(_ window: UInt64, width: Double? = nil, portrait: Bool, focus: Bool = true) -> Bool {
        guard !contains(window) else { return false }
        return change { strip in
            strip.places = strip.places?.filter { $0 != .window(window) }
            let width = Self.validWidth(width) ?? Self.newColumnWidth(portrait: portrait)
            insertNewWindow(WindowID(rawValue: window), width: .fraction(width), into: &strip.workspace,
                            settings: Self.rules, focusInsertedWindow: focus)
        }
    }

    /// Takes a window out. `next` is the window that has focus afterwards; without it the column that takes the
    /// place of a removed focused column does. A place kept for it is forgotten.
    @discardableResult
    public mutating func remove(_ window: UInt64, focusing next: UInt64? = nil) -> Bool {
        change { strip in
            strip.drop(window)
            strip.places = strip.places?.filter { $0 != .window(window) }
            strip.select(next)
        }
    }

    /// Gives windows other ids, as when a strip is saved or read in a later run.
    /// Windows without a new id leave, and so does the second of two that would get the same.
    ///
    /// With `awaitingOthers`, for a strip just read, the places of windows without a new id are kept until
    /// `arrived` names their window, the user edits the strip, or `stopAwaiting`. Awaited windows keep their ids.
    public mutating func renumber(awaitingOthers: Bool = false, _ newId: (UInt64) -> UInt64?) {
        var ids: [UInt64: UInt64] = [:]
        var taken: Set<UInt64> = []
        for window in order + away { if let id = newId(window), taken.insert(id).inserted { ids[window] = id } }
        let places = arrangement.mapKeys { key in
            guard case .window(let window) = key else { return key }
            return ids[window].map { .window($0) } ?? (awaitingOthers ? .awaited(window) : nil)
        }
        for window in order where ids[window] == nil { drop(window) }
        self.places = nil
        settle() // The view must not refer to a window that just left: its old id may be somebody's new one.
        rename(ids)
        if let window = workspace.scrollFocus?.windowID, let id = ids[window.rawValue] {
            workspace.scrollFocus?.windowID = WindowID(rawValue: id)
        }
        if var known = limits {
            known.minimumSizes = Dictionary(uniqueKeysWithValues: known.minimumSizes.compactMap { old, size in
                ids[old.rawValue].map { (WindowID(rawValue: $0), size) }
            })
            limits = known
        }
        self.places = places
        settle()
    }

    /// An awaited window is back, as this one. It takes its place at once if a pass already made it a column, and
    /// otherwise with the next `sync` that has it. False if nothing is awaited under that id.
    @discardableResult
    public mutating func arrived(_ saved: UInt64, as window: UInt64) -> Bool {
        change { strip in
            guard strip.places?.position(of: .awaited(saved)) != nil else { return }
            let isHere = strip.contains(window), focused = strip.focusedWindow
            strip.drop(window)
            strip.places = strip.places?.filter { $0 != .window(window) }.mapKeys { $0 == .awaited(saved) ? .window(window) : $0 }
            if isHere { strip.putBack(window) }
            strip.select(focused)
        }
    }

    /// Gives up the places of windows that did not come back, as when the time for it is over.
    @discardableResult
    public mutating func stopAwaiting() -> Bool {
        change { $0.places = $0.places?.filter { !$0.isAwaited } }
    }

    /// A native tab takes over the place of another one of its window, also if that is away. If the old tab closed
    /// and the strip has already let it go, `before` is the strip from before that.
    @discardableResult
    public mutating func replace(_ old: UInt64, by new: UInt64, before: ColumnStrip? = nil) -> Bool {
        guard old != new else { return false }
        return change { strip in
            if strip.arrangement.position(of: .window(old)) == nil {
                guard let before = before?.arrangement, before.position(of: .window(old)) != nil else { return }
                strip.places = strip.arrangement.adding([.window(old)], from: before)
            }
            let focused = strip.focusedWindow
            let oldIsHere = strip.contains(old), newIsHere = strip.contains(new)
            strip.places = strip.arrangement.filter { $0 != .window(new) }.mapKeys { $0 == .window(old) ? .window(new) : $0 }
            strip.drop(new)
            if oldIsHere {
                strip.rename([old: new])
                if strip.workspace.scrollFocus?.windowID.rawValue == old { strip.workspace.scrollFocus?.windowID = WindowID(rawValue: new) }
            } else if newIsHere {
                strip.putBack(new)
            }
            strip.select(focused == old ? new : focused)
        }
    }

    /// Tells the strip which windows do not get smaller than some size, in points, and on which screen.
    /// A window that is not named has no limit. Call it in every pass, after `sync`.
    ///
    /// A column shows at least as wide as its widest limit and keeps its own width for when the limit is gone.
    /// The others keep theirs and make room, and the focused column stays where it is as long as it is in view.
    /// A stack that is too low for its windows is split into columns. A limit larger than the screen counts as the
    /// whole screen.
    @discardableResult
    public mutating func fit(on screen: StripScreen, minimumSizes: [UInt64: CGSize]) -> Bool {
        let old = self
        return change { strip in
            let before = strip.leftEdgeOfFocus
            strip.limits = StripLimits(screen, minimumSizes: minimumSizes, windows: strip.order)
            if let limits = strip.limits {
                separateInfeasibleStacks(in: &strip.workspace, viewport: limits.viewport, windowsByID: limits.windows,
                                         settings: limits.settings)
            }
            strip.moveView(by: strip.leftEdgeOfFocus - before, from: old)
        }
    }

    // MARK: Focus

    /// Focuses a window and shows its column. False if it had focus already or is not here.
    @discardableResult
    public mutating func focus(_ window: UInt64) -> Bool {
        change { $0.select(window) }
    }

    /// Left and right go to the next column, up and down to the next window of a stack. False at the end.
    @discardableResult
    public mutating func focus(_ direction: StripDirection) -> Bool {
        change { strip in
            switch direction {
                case .left, .right: try focusColumn(direction.defi, in: &strip.workspace, settings: Self.rules)
                case .up, .down: try DefiCore.focusWindow(direction.defi, in: &strip.workspace)
            }
        }
    }

    @discardableResult
    public mutating func focusFirstColumn() -> Bool {
        change { try focusColumn(.first, in: &$0.workspace, settings: Self.rules) }
    }

    @discardableResult
    public mutating func focusLastColumn() -> Bool {
        change { try focusColumn(.last, in: &$0.workspace, settings: Self.rules) }
    }

    // MARK: Moving

    /// What the move command does: up and down reorder a stack, left and right take a window out of its stack,
    /// or move a column with a single window past its neighbour. False when there is nowhere to go.
    @discardableResult
    public mutating func move(_ direction: StripDirection) -> Bool {
        switch direction {
            case .up, .down: moveInStack(direction)
            case .left, .right: takeOut(direction) || moveColumn(direction)
        }
    }

    /// Moves the focused column, with all its windows, past its neighbour.
    @discardableResult
    public mutating func moveColumn(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        return change(byUser: true) { try moveFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Moves the focused window up or down in its stack.
    @discardableResult
    public mutating func moveInStack(_ direction: StripDirection) -> Bool {
        guard !direction.isHorizontal else { return false }
        return change(byUser: true) { try moveFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Puts the focused window at the bottom of the neighbouring column, which keeps its width.
    /// False when the windows are known to be too tall for one column.
    @discardableResult
    public mutating func join(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        let limits = limits
        return change(byUser: true) {
            try joinFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) { windows in
                guard let limits else { return .fits }
                return stackFit(windows, windowsByID: limits.windows, viewport: limits.viewport, settings: limits.settings)
            }
        }
    }

    /// Takes the focused window out of its stack into a column of its own beside it, as wide as the stack.
    @discardableResult
    public mutating func takeOut(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        return change(byUser: true) { try unjoinFocusedWindow(toward: direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Gives every window its own column, as wide as the stack it was in. The focused window stays where it is.
    @discardableResult
    public mutating func flatten() -> Bool {
        let old = self
        return change(byUser: true) { strip in
            strip.places = strip.places?.flatMap { column in
                column.slots.map { slot in
                    PlaceColumn(slots: [.init(key: slot.key)], width: column.width, widthBefore: column.widthBefore, focused: slot.key)
                }
            }
            let focused = strip.focusedWindow
            let before = strip.leftEdgeOfFocus
            strip.workspace.columns = strip.workspace.columns.flatMap { column in
                column.windows.map { Column(window: $0, width: column.width, preMaximizedWidth: column.preMaximizedWidth) }
            }
            strip.select(focused)
            strip.moveView(by: strip.leftEdgeOfFocus - before, from: old)
        }
    }

    /// Two windows trade places, sizes included. The focus stays with its window.
    @discardableResult
    public mutating func swap(_ first: UInt64, _ second: UInt64) -> Bool {
        guard first != second, contains(first), contains(second) else { return false }
        return change(byUser: true) { strip in
            let focused = strip.focusedWindow
            let ids = [first: second, second: first]
            strip.places = strip.places?.mapKeys { key in
                guard case .window(let window) = key, let other = ids[window] else { return key }
                return .window(other)
            }
            strip.rename(ids)
            strip.select(focused)
        }
    }

    // MARK: Sizes and view

    /// Runs a command that acts on the focused window for another one. The focus stays, and so does the focused
    /// column on the screen: only what is around it changes.
    @discardableResult
    public mutating func act(on window: UInt64, _ command: (inout ColumnStrip) -> Bool) -> Bool {
        guard let focused = focusedWindow, contains(window) else { return false }
        if window == focused { return command(&self) }
        var next = self
        next.select(window)
        guard command(&next) else { return false }
        for column in columns where column.focusedWindow != window { next.select(column.focusedWindow) }
        next.select(focused)
        next.workspace.scrollFocus = workspace.scrollFocus
        next.moveView(by: next.leftEdgeOfFocus - leftEdgeOfFocus, from: self)
        next.settle()
        guard next != self else { return false }
        self = next
        return true
    }

    /// The next of `widths`, and the narrowest after full width. Widths that would look the same are left out.
    @discardableResult
    public mutating func useNextWidth() -> Bool {
        changeWidth { column, minimum in
            cycleWidth(of: &column, direction: .next, presets: Self.widths, minimumFraction: minimum, viewportWidth: 1000)
        }
    }

    /// Makes the focused column wider or narrower by a share of the screen (`StripScreen.share(ofPoints:)`).
    /// The other columns keep their widths.
    @discardableResult
    public mutating func resize(by share: Double) -> Bool {
        guard share.isFinite else { return false }
        return changeWidth { Self.adjust(&$0, by: share, minimum: $1) }
    }

    /// Makes the focused window of a stack taller or shorter by a share of the screen's height.
    /// The others in the stack share what is left as they did before.
    @discardableResult
    public mutating func resizeHeight(by share: Double) -> Bool {
        guard share.isFinite, let window = focusedWindow else { return false }
        return changeHeight(of: window, by: share)
    }

    /// Moves one edge of a window outwards by a share of the screen, or inwards if it is negative, as dragging it
    /// does. The opposite edge stays where it is as long as the focused column is in view and the view on the strip.
    ///
    /// Left and right change the width of the window's column and of no other. Up and down take the height from the
    /// neighbour at that edge, so the outer edges of a stack do not move.
    @discardableResult
    public mutating func moveEdge(_ edge: StripDirection, of window: UInt64, by share: Double) -> Bool {
        guard share.isFinite, contains(window) else { return false }
        return edge.isHorizontal
            ? changeWidth(of: window, from: edge) { Self.adjust(&$0, by: share, minimum: $1) }
            : changeHeight(of: window, by: share, from: edge)
    }

    /// Every column as wide as a new one, and the windows of every stack equally high. Stacks stay together.
    @discardableResult
    public mutating func balance(portrait: Bool) -> Bool {
        let old = self
        return change(byUser: true) { strip in
            let before = strip.leftEdgeOfFocus, width = Self.newColumnWidth(portrait: portrait)
            strip.places = strip.places?.map { column in
                PlaceColumn(slots: column.slots.map { .init(key: $0.key) }, width: width, focused: column.focused)
            }
            for index in strip.workspace.columns.indices {
                strip.workspace.columns[index].width = .fraction(width)
                strip.workspace.columns[index].preMaximizedWidth = nil
                strip.workspace.columns[index].windowHeights = nil
            }
            strip.ownWidthAlone = false
            strip.moveView(by: strip.leftEdgeOfFocus - before, from: old)
        }
    }

    /// Full width, and back to the width before. A column that was never narrower goes to a new column's width.
    /// For a column alone on the screen this goes between filling it and its own width.
    @discardableResult
    public mutating func toggleFullWidth(portrait: Bool) -> Bool {
        if workspace.columns.count == 1 {
            return change(byUser: true) { strip in
                let before = strip, column = strip.workspace.columns[0]
                strip.ownWidthAlone.toggle()
                if strip.ownWidthAlone, column.share == 1 {
                    strip.workspace.columns[0].width = column.preMaximizedWidth ?? .fraction(Self.newColumnWidth(portrait: portrait))
                    strip.workspace.columns[0].preMaximizedWidth = nil
                }
                // Neither width may be there to choose: a portrait screen, or a window that does not get narrower.
                if strip.ownWidthAlone, strip.shownWidth(0) == 1 { strip = before }
            }
        }
        return changeWidth { column, _ in maximizeColumn(&column, defaultWidth: Self.newColumnWidth(portrait: portrait)) }
    }

    /// Puts the focused column in the middle of the screen. It stays there while it is focused, and the view
    /// then stays put as long as the next focused column is completely in it.
    @discardableResult
    public mutating func center() -> Bool {
        change { strip in
            guard let window = strip.workspace.focusedTiledWindowID else { return }
            strip.workspace.scrollFocus = ScrollFocus(windowID: window, centered: false, pinned: true)
        }
    }
}

extension ColumnStrip {
    /// The columns with the windows that are away in them.
    var arrangement: [PlaceColumn] { places ?? workspace.columns.map(PlaceColumn.init) }

    /// Runs one edit and shows the focused column. An edit Defi refuses, as at the end of the strip, changes nothing.
    /// Once the user has edited the strip, no more windows of a saved one are expected in it.
    private mutating func change(byUser: Bool = false, _ edit: (inout ColumnStrip) throws -> Void) -> Bool {
        var next = self
        do { try edit(&next) } catch { return false }
        next.settle()
        guard next != self else { return false }
        if byUser { next.stopAwaiting() }
        self = next
        return true
    }

    private static func adjust(_ column: inout Column, by share: Double, minimum: Double) {
        setWidth(of: &column, .adjust(.fraction(share)), stripWidth: 1, gaps: 0, minimumFraction: max(minimum, minimumWidth))
    }

    /// Edits the width of a column, given the narrowest it can show: the one of this window, or the focused one.
    /// An edit nobody could see is dropped. `edge` is the one that moves.
    private mutating func changeWidth(of window: UInt64? = nil, from edge: StripDirection = .right,
                                      _ edit: (inout Column, _ minimum: Double) -> Void) -> Bool {
        guard let index = window.map({ location(of: $0)?.column }) ?? focusedColumn else { return false }
        let old = self
        return change(byUser: true) { strip in
            let shown = strip.shownWidth(index)
            var column = strip.workspace.columns[index]
            if strip.fillsScreen { // The user sees a full column, so that is what the command starts from
                column.width = .fraction(1)
                column.preMaximizedWidth = nil
            }
            let minimum = strip.minimumShare(column)
            edit(&column, minimum)
            guard abs(max(column.share, minimum) - shown) > 1e-9 else { return }
            strip.workspace.columns[index] = column
            strip.ownWidthAlone = strip.workspace.columns.count == 1
            if edge == .left { strip.moveView(by: strip.shownWidth(index) - shown, from: old) }
        }
    }

    /// With an edge, only the neighbour there gives or takes the height.
    private mutating func changeHeight(of window: UInt64, by share: Double, from edge: StripDirection? = nil) -> Bool {
        guard let (index, row) = location(of: window) else { return false }
        return change(byUser: true) { strip in
            var column = strip.workspace.columns[index]
            let neighbour = edge.map { $0 == .up ? row - 1 : row + 1 }
            guard column.windows.count > 1, neighbour.map(column.windows.indices.contains) != false else { return }
            let current = strip.shownHeights(column)
            let shares = stackShares(current, setting: row, to: current[row] + share, absorber: neighbour)
            column.windowHeights = Dictionary(uniqueKeysWithValues: zip(column.windows, shares))
            // A window that is already as small as it gets keeps its share, so the way back is not longer.
            if zip(current, strip.shownHeights(column)).contains(where: { abs($0 - $1) > 1e-9 }) {
                strip.workspace.columns[index] = column
            }
        }
    }

    /// Gives windows of the strip other ids. Everything else stays with the place.
    private mutating func rename(_ ids: [UInt64: UInt64]) {
        func new(_ window: WindowID) -> WindowID { ids[window.rawValue].map(WindowID.init) ?? window }
        for index in workspace.columns.indices {
            workspace.columns[index].windows = workspace.columns[index].windows.map(new)
            workspace.columns[index].windowHeights = workspace.columns[index].windowHeights.map { heights in
                Dictionary(uniqueKeysWithValues: heights.map { (new($0), $1) })
            }
        }
    }

    /// Puts a window that is not in the strip where `places` has it. The focused column stays where it shows.
    private mutating func putBack(_ window: UInt64) {
        guard let places, let (index, row) = places.position(of: .window(window)) else { return }
        func isHere(_ slot: PlaceColumn.Slot) -> Bool { if case .window(let id) = slot.key { contains(id) } else { false } }
        let old = self, before = leftEdgeOfFocus, id = WindowID(rawValue: window)
        let column = places[index], focused = focusedWindow
        if case .window(let mate)? = column.slots.first(where: isHere)?.key, let target = location(of: mate)?.column {
            let row = column.slots[..<row].count(where: isHere)
            workspace.columns[target].windows.insert(id, at: row)
            if column.focused == .window(window) {
                workspace.columns[target].focusedWindow = row
            } else if row <= workspace.columns[target].focusedWindow {
                workspace.columns[target].focusedWindow += 1
            }
            workspace.columns[target].windowHeights = column.heights(workspace.columns[target].windows)
        } else {
            let target = places[..<index].count { $0.slots.contains(where: isHere) }
            let wasEmpty = isEmpty
            workspace.columns.insert(column.column([id]), at: target)
            if !wasEmpty, target <= workspace.focusedColumn { workspace.focusedColumn += 1 }
        }
        select(focused) // Its stack may prefer it, but the focus is elsewhere.
        moveView(by: leftEdgeOfFocus - before, from: old)
    }

    private func location(of window: UInt64) -> (column: Int, row: Int)? {
        let window = WindowID(rawValue: window)
        for (index, column) in workspace.columns.enumerated() {
            if let row = column.windows.firstIndex(of: window) { return (index, row) }
        }
        return nil
    }

    /// Makes a window the focused one without moving the view.
    @discardableResult
    mutating func select(_ window: UInt64?) -> Bool {
        guard let window, let (column, row) = location(of: window) else { return false }
        workspace.focusedColumn = column
        workspace.columns[column].focusedWindow = row
        return true
    }

    /// Removes a window. What is on screen stays put when something left of the focused column goes.
    private mutating func drop(_ window: UInt64) {
        guard let column = location(of: window)?.column else { return }
        let old = self, before = leftEdgeOfFocus
        removeWindow(WindowID(rawValue: window), from: &workspace, settings: Self.rules)
        // Defi moves the view by the column's own width, which need not be the one it showed.
        moveView(by: column < old.workspace.focusedColumn ? leftEdgeOfFocus - before : 0, from: old)
        if isEmpty { ownWidthAlone = false }
    }

    /// Puts the view where it was in `old`, moved by a share of the screen.
    private mutating func moveView(by shift: Double, from old: ColumnStrip) {
        workspace.scrollOffset = old.workspace.scrollOffset + shift
        workspace.scrollFocus?.heldOffset = old.workspace.scrollFocus?.heldOffset.map { $0 + shift }
    }

    private var leftEdgeOfFocus: Double {
        (0 ..< workspace.focusedColumn).reduce(0) { $0 + shownWidth($1) }
    }

    /// The narrowest a column can show, 0 without a limit.
    private func minimumShare(_ column: Column) -> Double {
        limits.map { limits in column.windows.map(limits.minimumShare).max() ?? 0 } ?? 0
    }

    private func shownWidth(_ index: Int) -> Double {
        fillsScreen ? 1 : max(workspace.columns[index].share, minimumShare(workspace.columns[index]))
    }

    private func shownHeights(_ column: Column) -> [Double] {
        stackWindowShares(column.windows, proportions: column.windowHeights, windowsByID: limits?.windows ?? [:],
                          viewport: limits?.viewport, settings: limits?.settings ?? Self.rules)
    }

    /// Defi's value with the widths that show, for everything that is about places on the screen.
    var shownWorkspace: Workspace {
        var shown = workspace
        for index in shown.columns.indices { shown.columns[index].width = .fraction(shownWidth(index)) }
        return shown
    }

    /// Moves the view as little as needed to show the focused column, and leaves only what a strip needs, so that
    /// equal strips compare equal. Doing it twice is the same as doing it once.
    mutating func settle() {
        for index in workspace.columns.indices {
            let heights = workspace.columns[index].windowHeights
            if workspace.columns[index].windows.count == 1 || heights?.isEmpty == true {
                workspace.columns[index].windowHeights = nil
            }
        }
        if let known = limits { limits = known.only(workspace.columns.flatMap(\.windows)) }
        if workspace.columns.count != 1 { ownWidthAlone = false }
        // A single column is always in the middle, wherever the view was held before.
        if workspace.columns.count < 2 { workspace.scrollFocus = nil }
        if workspace.columns.isEmpty { workspace.scrollOffset = 0 }
        carryPlacesOver()
        workspace.targetScrollOffset = workspace.scrollOffset
        let target = focusedColumnScrollTarget(workspace: shownWorkspace, settings: Self.rules)
        // Sums of thirds leave crumbs that would make the view creep from one settling to the next.
        let offset = (target.offset * 1e9).rounded() / 1e9
        workspace.scrollOffset = offset
        workspace.targetScrollOffset = offset
        // Defi also notes here what its centring on overflow needs. We never use that mode.
        workspace.scrollFocus = target.focus.flatMap {
            $0.pinned == true || $0.heldOffset != nil
                ? ScrollFocus(windowID: $0.windowID, centered: false, pinned: $0.pinned,
                              heldOffset: $0.heldOffset.map { _ in offset }) : nil
        }
    }

    /// Brings `places` in line with the strip after a change.
    private mutating func carryPlacesOver() {
        guard let old = places else { return }
        let here = Set(order.map(StripKey.window))
        let others = Set(old.keys).subtracting(here)
        guard !others.isEmpty else { places = nil; return }
        places = workspace.columns.map(PlaceColumn.init).adding(others, from: old)
    }

    /// The width within its limits, nil if it is not a width at all.
    static func validWidth(_ width: Double?) -> Double? {
        guard let width, width.isFinite, width > 0 else { return nil }
        return min(max(width, minimumWidth), 1)
    }
}

extension Column {
    var share: Double { width.share }
}

extension StripDirection {
    var isHorizontal: Bool { self == .left || self == .right }

    var defi: Direction {
        switch self {
            case .left: .left
            case .right: .right
            case .up: .up
            case .down: .down
        }
    }
}
