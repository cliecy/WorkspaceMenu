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
    /// Whether the user chose that width. Otherwise it is the one of a new column and follows the display's shape.
    public let hasOwnWidth: Bool
    /// Whether the column is at full width and remembers the width to go back to.
    public let isExpanded: Bool
}

/// The columns of one scrolling workspace, its focus and where its view is.
///
/// It is the truth about a scrolling workspace: the engine tells it what happened, then asks where each window
/// goes (`placements(on:)`). After every change the focused column is completely in view, so there is no separate
/// step to settle it. Widths are shares of the screen, so none of this depends on the size of a display. What a
/// display asks for only changes what shows, never what is kept: smallest sizes of windows, stacks that are too tall
/// for it and stand side by side meanwhile (`fit`), and the widths nobody chose. So a stay on another one leaves no trace.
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
    /// The smallest sizes and the screen they are for, nil before the first `fit`.
    var limits: StripLimits?
    /// The arrangement with the windows that are away in it, nil while none is (StripPlaces.swift).
    var places: [PlaceColumn]?
    /// The only column shows at its own width because the user asked for one while it was alone.
    var ownWidthAlone = false
    /// The mouse has an edge: the view doesn't look for a better place until it lets go. Only as of the last `fit`.
    var holdsView = false
    /// The fingers on the trackpad have the view (StripPan.swift). Not saved.
    var pan: StripPan?
    /// Whether the display is higher than wide, which decides the width of columns that have none of their own.
    var portrait = false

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
        self.portrait = portrait
        let oldColumns = old?.arrangement ?? []
        var oldIndex: [UInt64: Int] = [:]
        for (index, column) in oldColumns.enumerated() {
            for window in column.slots.map(\.key) { oldIndex[window] = index }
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
        let focusedBefore = Set(old?.workspace.columns.map { $0.windows[$0.focusedWindow].rawValue } ?? [])
        workspace.columns = stacks.map { stack in
            guard let index = stack.old else {
                return Column(window: stack.windows[0], width: .ofNewColumn)
            }
            var column = oldColumns[index].column(stack.windows)
            column.focusedWindow = stack.windows.firstIndex { focusedBefore.contains($0.rawValue) } ?? 0
            return column
        }
        workspace.scrollOffset = old?.workspace.scrollOffset ?? 0
        workspace.scrollFocus = old?.workspace.scrollFocus
        limits = old?.limits
        places = oldColumns
        ownWidthAlone = stacks.count == 1 && stacks[0].old.map { oldColumns[$0].ownWidthAlone } == true
        if !select(focused) { select(old?.focusedWindow) }
        if let old, separated.columns.count < old.separated.columns.count { releaseView() }
        settle()
    }

    // MARK: Reading

    public var isEmpty: Bool { workspace.columns.isEmpty }

    /// Every window: columns from left to right, each from top to bottom. What the other layouts get.
    public var order: [UInt64] { workspace.columns.flatMap(\.windows).map(\.rawValue) }

    /// The columns as they stand on the screen the strip was last fitted to: a stack too tall for it counts as several.
    public var columns: [StripColumn] {
        separated.columns.map {
            StripColumn(windows: $0.windows.map(\.rawValue), focusedWindow: $0.windows[$0.focusedWindow].rawValue,
                        width: $0.width.share(portrait: portrait), hasOwnWidth: $0.width != .ofNewColumn,
                        isExpanded: $0.preMaximizedWidth != nil)
        }
    }

    public var focusedWindow: UInt64? { workspace.focusedTiledWindowID?.rawValue }

    /// The index of the focused one of `columns`, nil without windows.
    public var focusedColumn: Int? { isEmpty ? nil : separated.focusedColumn }

    /// Whether there is one column and it fills the screen instead of leaving most of it empty. Its own width
    /// comes back with a second column, or when the user asks for a width.
    public var fillsScreen: Bool { !ownWidthAlone && separated.columns.count == 1 }

    /// Where the view starts, in screen widths from the left end of the first column. Below zero when a centred
    /// column has room to its left.
    public var offset: Double { workspace.scrollOffset }

    /// Whether the window's column shows as wide as the screen, for whatever reason.
    public func isFullWidth(_ window: UInt64) -> Bool { location(of: window).map { shownWidth($0.column) >= 1 - 1e-9 } ?? false }

    public func contains(_ window: UInt64) -> Bool { location(of: window) != nil }

    /// `order` with the windows that are away at their places.
    public var orderWithAway: [UInt64] { arrangement.keys }

    /// The windows that are away and have a place to come back to, from left to right.
    public var away: [UInt64] { (places ?? []).keys.filter { !contains($0) } }

    // MARK: Windows coming and going

    /// Brings the strip in line with the windows the workspace has now, and with the window that has focus.
    ///
    /// Windows that are gone leave. New ones become columns to the right of the column that was focused, or where
    /// that was if it left, in the given order. On an upright display every second one goes below the one before instead
    /// (`takesOneBelow`). The view moves once, after all of it. It also shows new windows without
    /// the focus, as many as fit beside the focused column: mostly the focus is still on its way to them.
    ///
    /// `away` are windows that belong to the workspace but take no room in the strip now: floating, in native
    /// fullscreen, a tab in the background, not back yet after a restart. Their places are kept, and they get them back when they are in
    /// `windows` again. It may name windows that never had a place.
    @discardableResult
    public mutating func sync(windows: [UInt64], away: Set<UInt64> = [], focused: UInt64?, portrait: Bool) -> Bool {
        change { strip in
            strip.turn(portrait)
            let live = Set(windows)
            // The focus may have moved since the last pass, before a new window opened. A focus that is only there
            // because the focused window closed does not count: the new one probably replaces that.
            if let old = strip.focusedWindow, live.contains(old), let focused, live.contains(focused) { strip.select(focused) }
            let before = strip.arrangement, lastFocus = strip.focusedWindow

            let places = before.filter { live.contains($0) || away.contains($0) }
            let count = strip.separated.columns.count
            // Of a stack that shows as several columns the others may move together once some are gone. They were not in the centred one
            let centered = strip.workspace.scrollFocus?.windowID
            let mate = centered.flatMap { id in strip.separated.columns.first { $0.windows.contains(id) } }?.windows.first { live.contains($0.rawValue) }
            for window in strip.order where !live.contains(window) { strip.drop(window) }
            if let centered, !live.contains(centered.rawValue) { strip.workspace.scrollFocus?.windowID = mate ?? centered }
            let hasLost = strip.separated.columns.count < count // Also if as many new ones come
            strip.places = places
            var known = Set(strip.order)
            for window in places.keys where live.contains(window) && known.insert(window).inserted {
                strip.putBack(window)
            }
            var index = strip.indexForNew(after: lastFocus, in: before)
            let new = windows.filter { !known.contains($0) }
            // The column a new window would go below: that of the focused one, then that of the new one before it
            var column = lastFocus.flatMap { before.position(of: $0)?.column }.flatMap { place in
                before[place].slots.compactMap { strip.location(of: $0.key)?.column }.first
            }
            for window in windows where known.insert(window).inserted {
                if let column, strip.takesOneBelow(column, window) {
                    strip.workspace.columns[column].windows.append(WindowID(rawValue: window))
                    continue
                }
                column = index
                strip.workspace.columns.insert(Column(window: WindowID(rawValue: window), width: .ofNewColumn), at: index)
                if index <= strip.workspace.focusedColumn, strip.workspace.columns.count > 1 { strip.workspace.focusedColumn += 1 }
                index += 1
            }
            strip.select(focused)
            if hasLost { strip.releaseView() }
            if !before.isEmpty { strip.reveal(new) }
        }
    }

    /// Adds a window as a column to the right of the focused one. No other column changes its width. On an upright display it
    /// goes below the focused one if that is alone in its column, unless `alone`.
    /// `width` is for a window that brings its own, as from another scrolling workspace. It gets its own column too.
    @discardableResult
    public mutating func add(_ window: UInt64, width: Double? = nil, portrait: Bool, focus: Bool = true, alone: Bool = false) -> Bool {
        guard !contains(window) else { return false }
        return change { strip in
            strip.turn(portrait)
            strip.places = strip.places?.filter { $0 != window }
            let width = Self.validWidth(width).map { ColumnWidth.fraction($0) }
            if !alone, width == nil, !strip.isEmpty, strip.takesOneBelow(strip.workspace.focusedColumn, window) {
                strip.workspace.columns[strip.workspace.focusedColumn].windows.append(WindowID(rawValue: window))
                if focus { strip.select(window) }
                return
            }
            insertNewWindow(WindowID(rawValue: window), width: width ?? .ofNewColumn, into: &strip.workspace,
                            settings: Self.rules, focusInsertedWindow: focus)
        }
    }

    /// Takes a window out. `next` is the window that has focus afterwards; without it the column that takes the
    /// place of a removed focused column does. A place kept for it is forgotten.
    @discardableResult
    public mutating func remove(_ window: UInt64, focusing next: UInt64? = nil) -> Bool {
        change { strip in
            strip.drop(window)
            strip.places = strip.places?.filter { $0 != window }
            strip.select(next)
        }
    }

    /// Gives windows other ids, as when a strip is saved or read in a later run.
    /// Windows without a new id leave, and so does the second of two that would get the same.
    public mutating func renumber(_ newId: (UInt64) -> UInt64?) {
        var ids: [UInt64: UInt64] = [:]
        var taken: Set<UInt64> = []
        for window in order + away { if let id = newId(window), taken.insert(id).inserted { ids[window] = id } }
        let places = arrangement.mapKeys { ids[$0] }
        let count = separated.columns.count
        for window in order where ids[window] == nil { drop(window) }
        if separated.columns.count < count { releaseView() }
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
            known.narrow = Dictionary(uniqueKeysWithValues: known.narrow.compactMap { old, width in
                ids[old.rawValue].map { (WindowID(rawValue: $0), width) }
            })
            limits = known
        }
        self.places = places
        settle()
    }

    /// A native tab takes over the place of another one of its window, also if that is away. After a restart a window that
    /// is back takes the one it was saved in. If the old tab closed
    /// and the strip has already let it go, `before` is the strip from before that.
    @discardableResult
    public mutating func replace(_ old: UInt64, by new: UInt64, before: ColumnStrip? = nil) -> Bool {
        guard old != new else { return false }
        return change { strip in
            if strip.arrangement.position(of: old) == nil {
                guard let before = before?.arrangement, before.position(of: old) != nil else { return }
                strip.places = strip.arrangement.adding([old], from: before)
            }
            let focused = strip.focusedWindow
            let oldIsHere = strip.contains(old), newIsHere = strip.contains(new)
            strip.places = strip.arrangement.filter { $0 != new }.mapKeys { $0 == old ? new : $0 }
            strip.drop(new)
            if oldIsHere {
                strip.rename([old: new])
                if strip.workspace.scrollFocus?.windowID.rawValue == old { strip.workspace.scrollFocus?.windowID = WindowID(rawValue: new) }
            } else if newIsHere {
                strip.putBack(new)
            }
            strip.renamePan([old: new]) // Also if the old one has left meanwhile
            strip.select(focused == old ? new : focused)
            // Both are the same window, which was only gone for a moment.
            if let before, before.ownWidthAlone, strip.workspace.columns.count == 1 { strip.ownWidthAlone = true }
        }
    }

    /// Tells the strip which windows do not get smaller than some size, in points, and on which screen.
    /// A window that is not named has no limit. Call it in every pass, after `sync`.
    ///
    /// A column shows at least as wide as its widest limit and keeps its own width for when the limit is gone.
    /// The others keep theirs and make room, and the focused column stays where it is as long as it is in view.
    /// The windows of a stack that is too tall for the screen show side by side, as a new column does, and as a stack
    /// again where there is room. Only an edit of one of them makes that lasting. A limit larger than the screen counts
    /// as the whole screen.
    ///
    /// `narrow`: how wide windows are that don't fill their column. macOS goes by that at the edge to another display.
    ///
    /// `holdsView`: the mouse has an edge of a window. The columns don't move away beneath it, and if much of the screen is
    /// empty, that is put right once it lets go.
    @discardableResult
    public mutating func fit(on screen: StripScreen, minimumSizes: [UInt64: CGSize], narrow: [UInt64: Double] = [:], holdsView: Bool = false) -> Bool {
        change { strip in
            strip.holdsView = holdsView
            strip.keepingFocusInPlace {
                $0.limits = StripLimits(screen, minimumSizes: minimumSizes, narrow: narrow, windows: $0.order)
                $0.portrait = screen.isPortrait
            }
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
        changeShown { strip in
            switch direction {
                case .left, .right: try focusColumn(direction.defi, in: &strip.workspace, settings: Self.rules)
                case .up, .down: try DefiCore.focusWindow(direction.defi, in: &strip.workspace)
            }
        }
    }

    @discardableResult
    public mutating func focusFirstColumn() -> Bool {
        changeShown { try focusColumn(.first, in: &$0.workspace, settings: Self.rules) }
    }

    @discardableResult
    public mutating func focusLastColumn() -> Bool {
        changeShown { try focusColumn(.last, in: &$0.workspace, settings: Self.rules) }
    }

    // MARK: Moving

    /// What the move command does: up and down reorder a stack, left and right take a window out of its stack,
    /// or move a column with a single window past its neighbour. False when there is nowhere to go.
    @discardableResult
    public mutating func move(_ direction: StripDirection) -> Bool {
        switch direction {
            case .up, .down: moveInStack(direction)
            case .left, .right: isStacked ? takeOut(direction) : moveColumn(direction)
        }
    }

    /// Moves the focused column, with all its windows, past its neighbour.
    @discardableResult
    public mutating func moveColumn(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        return changeShown { try moveFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Moves the focused window up or down in its stack.
    @discardableResult
    public mutating func moveInStack(_ direction: StripDirection) -> Bool {
        guard !direction.isHorizontal else { return false }
        return changeShown { try moveFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Puts the focused window at the bottom of the neighbouring column, which keeps its width.
    /// False when the windows are known to be too tall for one column.
    @discardableResult
    public mutating func join(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        let limits = limits
        return changeShown {
            try joinFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) { windows in
                guard let limits else { return .fits }
                return stackFit(windows, windowsByID: limits.windows, viewport: limits.viewport, settings: limits.settings)
            }
        }
    }

    /// Takes the focused window out of its stack into a column of its own beside it, as wide as the stack.
    @discardableResult
    public mutating func takeOut(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal, isStacked else { return false }
        return changeShown { try unjoinFocusedWindow(toward: direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Gives every window its own column, as wide as the stack it was in. The focused window stays where it is.
    @discardableResult
    public mutating func flatten() -> Bool {
        change { strip in
            strip.places = strip.places?.flatMap { column in
                column.slots.map { slot in
                    PlaceColumn(slots: [.init(key: slot.key)], width: column.width, widthBefore: column.widthBefore, focused: slot.key,
                                ownWidthAlone: column.ownWidthAlone && column.slots.count == 1)
                }
            }
            strip.keepingFocusInPlace {
                let focused = $0.focusedWindow
                $0.workspace.columns = $0.workspace.columns.flatMap { column in
                    column.windows.map { Column(window: $0, width: column.width, preMaximizedWidth: column.preMaximizedWidth) }
                }
                $0.select(focused)
            }
        }
    }

    /// Two windows trade places, sizes included. The focus stays with its window.
    @discardableResult
    public mutating func swap(_ first: UInt64, _ second: UInt64) -> Bool {
        guard first != second, contains(first), contains(second) else { return false }
        return change { strip in
            let focused = strip.focusedWindow
            let ids = [first: second, second: first]
            strip.places = strip.places?.mapKeys { ids[$0] ?? $0 }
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
        for column in workspace.columns where column.windows[column.focusedWindow].rawValue != window {
            next.select(column.windows[column.focusedWindow].rawValue)
        }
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
        let portrait = portrait
        return changeWidth { column, minimum in
            column.width = .fraction(column.width.share(portrait: portrait))
            cycleWidth(of: &column, direction: .next, presets: Self.widths, minimumFraction: minimum, viewportWidth: 1000)
        }
    }

    /// Makes the focused column wider or narrower by a share of the screen (`StripScreen.share(ofPoints:)`).
    /// The other columns keep their widths.
    @discardableResult
    public mutating func resize(by share: Double) -> Bool {
        guard share.isFinite else { return false }
        return adjustWidth(by: share)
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
        let before = holdsView
        holdsView = true // The next `fit` knows whether the mouse still has it
        let hasMoved = edge.isHorizontal
            ? adjustWidth(of: window, from: edge, by: share)
            : changeHeight(of: window, by: share, from: edge)
        if !hasMoved { holdsView = before }
        return hasMoved
    }

    /// Every column as wide as a new one, and the windows of every stack equally high. Stacks stay together.
    @discardableResult
    public mutating func balance(portrait: Bool) -> Bool {
        change { strip in
            strip.turn(portrait)
            strip.places = strip.places?.map { column in
                PlaceColumn(slots: column.slots.map { .init(key: $0.key) }, width: .ofNewColumn, focused: column.focused)
            }
            strip.keepingFocusInPlace {
                for index in $0.workspace.columns.indices {
                    $0.workspace.columns[index].width = .ofNewColumn
                    $0.workspace.columns[index].preMaximizedWidth = nil
                    $0.workspace.columns[index].windowHeights = nil
                }
                $0.ownWidthAlone = false
            }
        }
    }

    /// Full width, and back to the width before. A column that was never narrower goes to a new column's width.
    /// For a column alone on the screen this goes between filling it and its own width.
    @discardableResult
    public mutating func toggleFullWidth(portrait: Bool) -> Bool {
        turn(portrait)
        if separated.columns.count == 1 {
            return change { strip in
                if !strip.isFull(0) { strip.ownWidthAlone = false; return }
                let before = strip, column = strip.workspace.columns[0]
                strip.ownWidthAlone = true
                if column.width == .fraction(1) {
                    strip.workspace.columns[0].width = column.preMaximizedWidth ?? .ofNewColumn
                    strip.workspace.columns[0].preMaximizedWidth = nil
                }
                // Neither width may be there to choose: a portrait screen, or a window that does not get narrower.
                if strip.isFull(0) { strip = before }
            }
        }
        return changeWidth { column, _ in
            let wasAlwaysFull = column.width == .fraction(1) && column.preMaximizedWidth == nil
            maximizeColumn(&column, defaultWidth: 1)
            if wasAlwaysFull { column.width = .ofNewColumn }
        }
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
    var arrangement: [PlaceColumn] {
        places ?? workspace.columns.map { PlaceColumn($0, ownWidthAlone: ownWidthAlone) }
    }

    /// Runs one edit and shows the focused column. An edit Defi refuses, as at the end of the strip, changes nothing.
    private mutating func change(_ edit: (inout ColumnStrip) throws -> Void) -> Bool {
        var next = self
        do { try edit(&next) } catch { return false }
        if next.separated.columns.count < separated.columns.count { next.releaseView() }
        next.settle()
        guard next != self else { return false }
        self = next
        return true
    }

    /// The same for an edit of the columns as they show. Stacks that only stand side by side because the screen is too
    /// low become stacks again, except for the windows whose column was edited or which are no longer neighbours. So
    /// nothing else changes its place on the screen.
    private mutating func changeShown(_ edit: (inout ColumnStrip) throws -> Void) -> Bool {
        change { strip in
            let stacks = strip.workspace.columns
            strip.workspace = strip.separated
            let pieces = strip.workspace.columns
            try edit(&strip)
            if pieces.count > stacks.count { strip.rejoin(pieces, of: stacks) }
        }
    }

    private mutating func rejoin(_ pieces: [Column], of stacks: [Column]) {
        var origin: [WindowID: (stack: Int, piece: Int)] = [:]
        for (piece, column) in pieces.enumerated() {
            guard let stack = stacks.firstIndex(where: { $0.windows.contains(column.windows[0]) }), stacks[stack].windows != column.windows else { continue }
            origin[column.windows[0]] = (stack, piece)
        }
        func from(_ column: Column) -> (stack: Int, piece: Int)? {
            guard let origin = origin[column.windows[0]] else { return nil }
            var before = pieces[origin.piece]
            before.focusedWindow = column.focusedWindow
            return column == before ? origin : nil
        }
        let focused = focusedWindow
        var columns: [Column] = [], last: (stack: Int, piece: Int)?
        for column in workspace.columns {
            let this = from(column)
            if let this, let last, this.stack == last.stack, this.piece == last.piece + 1 {
                var stack = stacks[this.stack]
                let remembered = stack.windows[stack.focusedWindow]
                stack.windows = columns[columns.count - 1].windows + column.windows
                stack.focusedWindow = stack.windows.firstIndex(of: remembered) ?? 0
                columns[columns.count - 1] = stack
            } else {
                columns.append(column)
            }
            last = this
        }
        workspace.columns = columns
        select(focused)
    }

    private mutating func adjustWidth(of window: UInt64? = nil, from edge: StripDirection = .right, by share: Double) -> Bool {
        let portrait = portrait
        return changeWidth(of: window, from: edge) { column, minimum in
            column.width = .fraction(column.width.share(portrait: portrait))
            setWidth(of: &column, .adjust(.fraction(share)), stripWidth: 1, gaps: 0, minimumFraction: max(minimum, Self.minimumWidth))
        }
    }

    /// Edits the width of a column, given the narrowest it can show: the one of this window, or the focused one.
    /// An edit nobody could see is dropped. `edge` is the one that moves.
    private mutating func changeWidth(of window: UInt64? = nil, from edge: StripDirection = .right,
                                      _ edit: (inout Column, _ minimum: Double) -> Void) -> Bool {
        let old = self
        return changeShown { strip in
            guard let index = window.map({ strip.location(of: $0)?.column }) ?? strip.focusedColumn else { return }
            let shown = strip.shownWidth(index)
            var column = strip.workspace.columns[index]
            if strip.fillsScreen { // The user sees a full column, so that is what the command starts from
                column.width = .fraction(1)
                column.preMaximizedWidth = nil
            }
            let minimum = strip.minimumShare(column)
            edit(&column, minimum)
            guard abs(max(column.width.share(portrait: strip.portrait), minimum) - shown) > 1e-9 else { return }
            strip.workspace.columns[index] = column
            strip.ownWidthAlone = strip.workspace.columns.count == 1
            if edge == .left { strip.moveView(by: strip.shownWidth(index) - shown, from: old) }
        }
    }

    /// With an edge, only the neighbour there gives or takes the height, as far as both have it to give.
    private mutating func changeHeight(of window: UInt64, by share: Double, from edge: StripDirection? = nil) -> Bool {
        changeShown { strip in
            guard let (index, row) = strip.location(of: window) else { return }
            var column = strip.workspace.columns[index]
            let neighbour = edge.map { $0 == .up ? row - 1 : row + 1 }
            guard column.windows.count > 1, neighbour.map(column.windows.indices.contains) != false else { return }
            let current = strip.shownHeights(column)
            var shares = current
            if let neighbour {
                let least = strip.limits?.leastHeights(column.windows) ?? current.map { _ in 0 }
                func smallest(_ row: Int) -> Double { min(max(least[row], minimumStackWindowShare), current[row]) }
                let both = current[row] + current[neighbour]
                shares[row] = min(max(current[row] + share, smallest(row)), both - smallest(neighbour))
                // Not `stackShares`: it raises both to `minimumStackWindowShare`, also at the cost of a window that isn't there
                shares[neighbour] = both - shares[row]
            } else {
                shares = stackShares(current, setting: row, to: current[row] + share)
            }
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
        trimHeights()
        for index in workspace.columns.indices {
            workspace.columns[index].windows = workspace.columns[index].windows.map(new)
            workspace.columns[index].windowHeights = workspace.columns[index].windowHeights.map { heights in
                // Two may get the same id only if one is not in this column, and that one does not matter.
                Dictionary(heights.map { (new($0), $1) }, uniquingKeysWith: { first, _ in first })
            }
        }
        renamePan(ids)
    }

    /// Puts a window that is not in the strip where `places` has it. The focused column stays where it shows.
    private mutating func putBack(_ window: UInt64) {
        guard let places, let (index, row) = places.position(of: window) else { return }
        func isHere(_ slot: PlaceColumn.Slot) -> Bool { contains(slot.key) }
        let old = self, before = leftEdgeOfFocus, id = WindowID(rawValue: window)
        let column = places[index], focused = focusedWindow
        if let mate = column.slots.first(where: isHere)?.key, let target = location(of: mate)?.column {
            let row = column.slots[..<row].count(where: isHere)
            workspace.columns[target].windows.insert(id, at: row)
            if column.focused == window {
                workspace.columns[target].focusedWindow = row
            } else if row <= workspace.columns[target].focusedWindow {
                workspace.columns[target].focusedWindow += 1
            }
            workspace.columns[target].windowHeights = column.heights(workspace.columns[target].windows)
        } else {
            let target = places[..<index].count { $0.slots.contains(where: isHere) }
            let wasEmpty = isEmpty
            workspace.columns.insert(column.column([id]), at: target)
            if wasEmpty { ownWidthAlone = column.ownWidthAlone }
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
        guard contains(window) else { return }
        let old = self, before = leftEdgeOfFocus, focused = focusedWindow
        removeWindow(WindowID(rawValue: window), from: &workspace, settings: Self.rules)
        // Defi moves the view by the column's own width, which need not be the one it showed.
        moveView(by: focusedWindow == focused ? leftEdgeOfFocus - before : 0, from: old)
        // A column stays centred when a window of it goes.
        if let centered = workspace.scrollFocus?.windowID, centered.rawValue == window,
           let mate = old.separated.columns.first(where: { $0.windows.contains(centered) })?.windows.first(where: { $0 != centered }) {
            workspace.scrollFocus?.windowID = mate
        }
        if isEmpty { ownWidthAlone = false } // Its place remembers it
    }

    /// Where a new column goes: right of the nearest one of which something is still here, seen from the place this
    /// window had in `old`.
    private func indexForNew(after window: UInt64?, in old: [PlaceColumn]) -> Int {
        func index(_ column: PlaceColumn) -> Int? {
            for window in column.slots.map(\.key) { if let here = location(of: window) { return here.column } }
            return nil
        }
        guard let window, let place = old.position(of: window)?.column else { return workspace.columns.count }
        for column in old[...place].reversed() { if let index = index(column) { return index + 1 } }
        for column in old[(place + 1)...] { if let index = index(column) { return index } }
        return workspace.columns.count
    }

    /// Whether a new window goes below the one of this column: on an upright display, where a column is as wide as the display
    /// and two of them over each other are seen at once. Not below a stack, also if the other one of it is only away, and not if the
    /// two are known to be too tall.
    private func takesOneBelow(_ column: Int, _ window: UInt64) -> Bool {
        let windows = workspace.columns[column].windows
        guard portrait, windows.count == 1 else { return false }
        if let places, let place = places.position(of: windows[0].rawValue)?.column, places[place].slots.count > 1 { return false }
        guard let limits else { return true }
        return stackFit(windows + [WindowID(rawValue: window)], windowsByID: limits.windows, viewport: limits.viewport, settings: limits.settings) == .fits
    }

    /// Notes the shape of the display.
    private mutating func turn(_ portrait: Bool) {
        if portrait != self.portrait { keepingFocusInPlace { $0.portrait = portrait } }
    }

    /// Moves the view as little as needed to show these beside the focused column, from the first on, as long as they fit.
    /// Not if one of them has the focus, or if the focused column was centred.
    private mutating func reveal(_ windows: [UInt64]) {
        guard let focused = focusedWindow, !windows.isEmpty, !windows.contains(focused) else { return }
        if let focus = workspace.scrollFocus, focus.pinned == true, workspace.columns[workspace.focusedColumn].windows.contains(focus.windowID) { return }
        let shown = shownWorkspace
        var right = 0.0
        let edges = shown.columns.map { column in
            defer { right += column.width.share(portrait: portrait) }
            return (left: right, right: right + column.width.share(portrait: portrait))
        }
        var span = edges[shown.focusedColumn]
        for window in windows {
            guard let index = shown.columns.firstIndex(where: { $0.windows.contains(WindowID(rawValue: window)) }) else { continue }
            let wider = (left: min(span.left, edges[index].left), right: max(span.right, edges[index].right))
            if wider.right - wider.left > 1 + 1e-9 { break }
            span = wider
        }
        let offset = min(max(workspace.scrollOffset, span.right - 1), span.left)
        if abs(offset - workspace.scrollOffset) <= 1e-9 { return }
        workspace.scrollOffset = offset
        workspace.scrollFocus = nil // It would hold the view where it was
    }

    /// Runs an edit that changes widths. The focused column stays where it shows.
    private mutating func keepingFocusInPlace(_ edit: (inout ColumnStrip) -> Void) {
        let old = self, before = leftEdgeOfFocus
        edit(&self)
        moveView(by: leftEdgeOfFocus - before, from: old)
    }

    /// Ends the holding of the view after a column was centred, unless that one is still focused. For when columns
    /// leave: what was beside them could stay empty.
    private mutating func releaseView() {
        guard let focus = workspace.scrollFocus else { return }
        let isCentered = focus.pinned == true && !isEmpty && workspace.columns[workspace.focusedColumn].windows.contains(focus.windowID)
        if !isCentered { workspace.scrollFocus = nil }
    }

    /// Puts the view where it was in `old`, moved by a share of the screen.
    private mutating func moveView(by shift: Double, from old: ColumnStrip) {
        workspace.scrollOffset = old.workspace.scrollOffset + shift
        workspace.scrollFocus?.heldOffset = old.workspace.scrollFocus?.heldOffset.map { $0 + shift }
    }

    /// Whether the focused window shares the column it shows in.
    private var isStacked: Bool {
        let shown = separated
        return !isEmpty && shown.columns[shown.focusedColumn].windows.count > 1
    }

    private var leftEdgeOfFocus: Double {
        let shown = shownWorkspace
        return shown.columns.prefix(shown.focusedColumn).reduce(0) { $0 + $1.width.share(portrait: portrait) }
    }

    /// The narrowest a column can show, 0 without a limit.
    private func minimumShare(_ column: Column) -> Double {
        limits.map { limits in column.windows.map(limits.minimumShare).max() ?? 0 } ?? 0
    }

    /// The width that shows of one of the columns of `workspace`.
    private func shownWidth(_ index: Int) -> Double {
        fillsScreen ? 1 : shownWidth(of: workspace.columns[index])
    }

    private func shownWidth(of column: Column) -> Double {
        max(column.width.share(portrait: portrait), minimumShare(column))
    }

    private func isFull(_ index: Int) -> Bool { shownWidth(index) > 1 - 1e-9 }

    private func shownHeights(_ column: Column) -> [Double] {
        stackWindowShares(column.windows, proportions: column.windowHeights, windowsByID: limits?.windows ?? [:],
                          viewport: limits?.viewport, settings: limits?.settings ?? Self.rules)
    }

    /// Defi's value with the stacks that are too tall for the screen as several columns. The windows keep their order,
    /// and separating twice is the same as once.
    var separated: Workspace {
        guard let limits, workspace.columns.contains(where: { $0.windows.count > 1 }) else { return workspace }
        var next = self
        guard separateInfeasibleStacks(in: &next.workspace, viewport: limits.viewport, windowsByID: limits.windows,
                                       settings: limits.settings) else { return workspace }
        next.trimHeights()
        next.workspace.scrollOffset = workspace.scrollOffset
        next.workspace.targetScrollOffset = workspace.targetScrollOffset
        return next.workspace
    }

    /// The same with the widths that show, for everything that is about places on the screen.
    var shownWorkspace: Workspace {
        var shown = separated
        let fills = shown.columns.count == 1 && !ownWidthAlone
        for index in shown.columns.indices {
            shown.columns[index].width = .fraction(fills ? 1 : shownWidth(of: shown.columns[index]))
        }
        return shown
    }

    /// Leaves only heights of windows that share a column, each in its own.
    private mutating func trimHeights() {
        for index in workspace.columns.indices {
            guard let heights = workspace.columns[index].windowHeights else { continue }
            let windows = workspace.columns[index].windows
            let kept = heights.filter { windows.contains($0.key) }
            workspace.columns[index].windowHeights = windows.count == 1 || kept.isEmpty ? nil : kept
        }
    }

    /// Moves the view as little as needed to show the focused column, and leaves only what a strip needs, so that
    /// equal strips compare equal. Doing it twice is the same as doing it once.
    mutating func settle() {
        trimHeights()
        if let known = limits { limits = known.only(workspace.columns.flatMap(\.windows)) }
        if workspace.columns.count != 1 { ownWidthAlone = false }
        if workspace.columns.isEmpty { workspace.scrollOffset = 0 }
        carryPlacesOver()
        if workspace.columns.isEmpty { pan = nil }
        if pan != nil { return followPan() }
        var shown = shownWorkspace
        // A single column is always in the middle, wherever the view was held before.
        if shown.columns.count < 2 { shown.scrollFocus = nil }
        shown.targetScrollOffset = shown.scrollOffset
        var target = focusedColumnScrollTarget(workspace: shown, settings: Self.rules)
        if target.focus?.pinned != true, let better = offsetWithLessEmpty(shown, near: target.offset) { target = (better, nil) }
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

    /// At rest no part of the screen stays empty as long as a column isn't completely in view. Beside another display, and where only a
    /// sliver of it would be seen, a column is parked. Then the view goes where the columns fill the most, as near as possible,
    /// and always with all of the focused one. If no other can be seen at all, that one stands in the middle. Nil if all is well.
    private func offsetWithLessEmpty(_ shown: Workspace, near offset: Double) -> Double? {
        guard let limits, shown.columns.count > 1 else { return nil }
        let edges = edges(of: shown), focused = edges[shown.focusedColumn], end = edges.last!.right
        if holdsView { return limits.sharesEdge ? min(max(shown.scrollOffset, focused.right - 1), focused.left) : nil }
        if end <= 1 + 1e-9 { return nil }
        func filled(_ offset: Double) -> Double { shares(edges, at: offset, limits).reduce(0, +) }
        let first = max(focused.right - 1, 0), last = max(min(focused.left, end - 1), first)
        // How much is filled changes its slope or jumps only at these
        var ways = [offset, first, last]
        for edge in edges { ways += [edge.left, edge.right - 1] + limits.lastOffsets(from: edge.left, to: edge.right) }
        ways = ways.filter { first - 1e-9 <= $0 && $0 <= last + 1e-9 }
        let fills = ways.map(filled), most = fills.max() ?? 0
        if most <= focused.right - focused.left + limits.point {
            if limits.showsPictures { return min(max(offset, first), last) }
            return (focused.left + focused.right) / 2 - 0.5
        }
        var best: Double?
        for (way, fill) in zip(ways, fills) where fill >= most - limits.point {
            guard let old = best else { best = way; continue }
            // The nearest, and of two at the same distance the left one
            let (new, now) = (abs(way - offset), abs(old - offset))
            if new < now - 1e-7 || new < now + 1e-7 && way < old { best = way }
        }
        return best
    }

    /// Where a column stands in the row, in shares of the screen.
    struct Edges {
        let left, right: Double
        /// The widths of its windows that don't fill it, if all of them are like that.
        let narrow: [Double]
    }

    func edges(of shown: Workspace) -> [Edges] {
        var end = 0.0
        return shown.columns.map { column in
            let left = end
            end += column.width.share(portrait: portrait)
            let narrow = column.windows.compactMap { limits?.narrow[$0] }
            return Edges(left: left, right: end, narrow: narrow.count == column.windows.count ? narrow : [])
        }
    }

    /// Brings `places` in line with the strip after a change.
    private mutating func carryPlacesOver() {
        guard let old = places else { return }
        let here = Set(order)
        let others = Set(old.keys).subtracting(here)
        guard !others.isEmpty else { places = nil; return }
        places = workspace.columns.map { PlaceColumn($0, ownWidthAlone: ownWidthAlone) }.adding(others, from: old)
    }

    /// The width within its limits, nil if it is not a width at all.
    static func validWidth(_ width: Double?) -> Double? {
        guard let width, width.isFinite, width > 0 else { return nil }
        return min(max(width, minimumWidth), 1)
    }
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
