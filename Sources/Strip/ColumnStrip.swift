import DefiCore
import DefiModel

public enum StripDirection: Sendable, CaseIterable { case left, right, up, down }

/// One column: a window, or a stack of windows from top to bottom.
public struct StripColumn: Equatable, Sendable {
    public let windows: [UInt64]
    /// The window that gets focus when the column does.
    public let focusedWindow: UInt64
    /// Share of the screen's width, gaps included.
    public let width: Double
    /// Whether the column is at full width and remembers the width to go back to.
    public let isExpanded: Bool
}

/// The columns of one scrolling workspace, its focus and where its view is.
///
/// It is the truth about a scrolling workspace: the engine tells it what happened, then asks where each window
/// goes (`placements(on:)`). After every change the focused column is completely in view, so there is no separate
/// step to settle it. Widths are shares of the screen, so none of this depends on the size of a display.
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
    /// stacked, and every column keeps its width. The same order gives back the same strip.
    public init(order: [UInt64], focused: UInt64? = nil, portrait: Bool, resuming old: ColumnStrip? = nil) {
        let oldColumns = old?.workspace.columns ?? []
        var oldIndex: [WindowID: Int] = [:]
        for (index, column) in oldColumns.enumerated() { for window in column.windows { oldIndex[window] = index } }

        var seen: Set<WindowID> = []
        var previous: Int?
        for window in order.map(WindowID.init) where seen.insert(window).inserted {
            let index = oldIndex[window]
            if let index, index == previous {
                workspace.columns[workspace.columns.count - 1].windows.append(window)
            } else {
                var column = Column(window: window, width: .fraction(Self.newColumnWidth(portrait: portrait)))
                if let index {
                    column = oldColumns[index]
                    column.windows = [window]
                }
                workspace.columns.append(column)
            }
            previous = index
        }
        for index in workspace.columns.indices {
            let windows = workspace.columns[index].windows
            let focusedBefore = oldIndex[windows[0]].map { oldColumns[$0].windows[oldColumns[$0].focusedWindow] }
            workspace.columns[index].focusedWindow = focusedBefore.flatMap(windows.firstIndex(of:)) ?? 0
        }
        workspace.scrollOffset = old?.workspace.scrollOffset ?? 0
        workspace.scrollFocus = old?.workspace.scrollFocus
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

    /// Where the view starts, in screen widths from the left end of the first column. Below zero when the
    /// columns sit in the middle of the screen.
    public var offset: Double { workspace.scrollOffset }

    public func contains(_ window: UInt64) -> Bool { location(of: window) != nil }

    // MARK: Windows coming and going

    /// Brings the strip in line with the windows the workspace has now, and with the window that has focus.
    ///
    /// Windows that are gone leave. New ones become columns to the right of the column that was focused, in the
    /// given order. The view moves once, after all of it.
    @discardableResult
    public mutating func sync(windows: [UInt64], focused: UInt64?, portrait: Bool) -> Bool {
        change { strip in
            let live = Set(windows)
            for window in strip.order where !live.contains(window) { strip.drop(window) }
            var known = Set(strip.order)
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
            let width = Self.validWidth(width) ?? Self.newColumnWidth(portrait: portrait)
            insertNewWindow(WindowID(rawValue: window), width: .fraction(width), into: &strip.workspace,
                            settings: Self.rules, focusInsertedWindow: focus)
        }
    }

    /// Takes a window out. `next` is the window that has focus afterwards; without it the column that takes the
    /// place of a removed focused column does.
    @discardableResult
    public mutating func remove(_ window: UInt64, focusing next: UInt64? = nil) -> Bool {
        change { strip in
            strip.drop(window)
            strip.select(next)
        }
    }

    /// Gives windows other ids, as when a saved strip is read in a later run or a native tab replaces another.
    /// Windows without a new id leave, and so does the second of two that would get the same.
    public mutating func renumber(_ newId: (UInt64) -> UInt64?) {
        var ids: [WindowID: WindowID] = [:]
        var taken: Set<UInt64> = []
        for window in order {
            if let id = newId(window), taken.insert(id).inserted {
                ids[WindowID(rawValue: window)] = WindowID(rawValue: id)
            } else {
                drop(window)
            }
        }
        settle() // The view must not refer to a window that just left: its old id may be somebody's new one.
        for index in workspace.columns.indices {
            workspace.columns[index].windows = workspace.columns[index].windows.compactMap { ids[$0] }
            if let heights = workspace.columns[index].windowHeights {
                workspace.columns[index].windowHeights = Dictionary(
                    uniqueKeysWithValues: heights.compactMap { old, height in ids[old].map { ($0, height) } },
                )
            }
        }
        if let id = workspace.scrollFocus.flatMap({ ids[$0.windowID] }) { workspace.scrollFocus?.windowID = id }
        settle()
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
        return change { try moveFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Moves the focused window up or down in its stack.
    @discardableResult
    public mutating func moveInStack(_ direction: StripDirection) -> Bool {
        guard !direction.isHorizontal else { return false }
        return change { try moveFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Puts the focused window at the bottom of the neighbouring column, which keeps its width.
    @discardableResult
    public mutating func join(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        return change { try joinFocusedWindow(direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Takes the focused window out of its stack into a column of its own beside it, as wide as the stack.
    @discardableResult
    public mutating func takeOut(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal else { return false }
        return change { try unjoinFocusedWindow(toward: direction.defi, in: &$0.workspace, settings: Self.rules) }
    }

    /// Gives every window its own column, as wide as the stack it was in. The focused window stays where it is.
    @discardableResult
    public mutating func flatten() -> Bool {
        change { strip in
            let focused = strip.focusedWindow
            let before = strip.leftEdgeOfFocus
            strip.workspace.columns = strip.workspace.columns.flatMap { column in
                column.windows.map { Column(window: $0, width: column.width, preMaximizedWidth: column.preMaximizedWidth) }
            }
            strip.select(focused)
            let shift = strip.leftEdgeOfFocus - before
            strip.workspace.scrollOffset += shift
            strip.workspace.scrollFocus?.heldOffset? += shift
        }
    }

    // MARK: Sizes and view

    /// The next of `widths`, and the narrowest after full width.
    @discardableResult
    public mutating func useNextWidth() -> Bool {
        changeFocusedColumn { cycleWidth(of: &$0, direction: .next, presets: Self.widths, viewportWidth: 1000) }
    }

    /// Makes the focused column wider or narrower by a share of the screen (`StripScreen.share(ofPoints:)`).
    /// The other columns keep their widths.
    @discardableResult
    public mutating func resize(by share: Double) -> Bool {
        guard share.isFinite else { return false }
        return changeFocusedColumn {
            setWidth(of: &$0, .adjust(.fraction(share)), stripWidth: 1, gaps: 0, minimumFraction: Self.minimumWidth)
        }
    }

    /// Makes the focused window of a stack taller or shorter by a share of the screen's height.
    /// The others in the stack share what is left as they did before.
    @discardableResult
    public mutating func resizeHeight(by share: Double) -> Bool {
        guard share.isFinite else { return false }
        return changeFocusedColumn { column in
            guard column.windows.count > 1 else { return }
            let current = stackWindowShares(column.windows, proportions: column.windowHeights, windowsByID: [:],
                                            viewport: nil, settings: Self.rules)
            let shares = stackShares(current, setting: column.focusedWindow, to: current[column.focusedWindow] + share)
            column.windowHeights = Dictionary(uniqueKeysWithValues: zip(column.windows, shares))
        }
    }

    /// Full width, and back to the width before. A column that was never narrower goes to a new column's width.
    @discardableResult
    public mutating func toggleFullWidth(portrait: Bool) -> Bool {
        changeFocusedColumn { column in
            let width = Self.newColumnWidth(portrait: portrait)
            if column.share == 1, column.preMaximizedWidth == nil, width == 1 { return }
            maximizeColumn(&column, defaultWidth: width)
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
    /// Runs one edit and shows the focused column. An edit Defi refuses, as at the end of the strip, changes nothing.
    private mutating func change(_ edit: (inout ColumnStrip) throws -> Void) -> Bool {
        var next = self
        do { try edit(&next) } catch { return false }
        next.settle()
        guard next != self else { return false }
        self = next
        return true
    }

    private mutating func changeFocusedColumn(_ edit: (inout Column) -> Void) -> Bool {
        guard !isEmpty else { return false }
        return change { edit(&$0.workspace.columns[$0.workspace.focusedColumn]) }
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

    /// Removes a window. When its column goes and was left of the focused one, what is on screen stays put.
    private mutating func drop(_ window: UInt64) {
        removeWindow(WindowID(rawValue: window), from: &workspace, settings: Self.rules)
    }

    private var leftEdgeOfFocus: Double {
        workspace.columns.prefix(workspace.focusedColumn).reduce(0) { $0 + $1.share }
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
        // A single column is always in the middle, wherever the view was held before.
        if workspace.columns.count < 2 { workspace.scrollFocus = nil }
        if workspace.columns.isEmpty { workspace.scrollOffset = 0 }
        workspace.targetScrollOffset = workspace.scrollOffset
        let target = focusedColumnScrollTarget(workspace: workspace, settings: Self.rules)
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

    /// The width within its limits, nil if it is not a width at all.
    static func validWidth(_ width: Double?) -> Double? {
        guard let width, width.isFinite, width > 0 else { return nil }
        return min(max(width, minimumWidth), 1)
    }
}

extension Column {
    /// Our strips only hold shares; Defi also knows widths in points.
    var share: Double {
        switch width {
            case .fraction(let share): share
            case .pixels: 1
        }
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
