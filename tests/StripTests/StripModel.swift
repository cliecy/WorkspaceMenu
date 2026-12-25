import CoreGraphics
import DefiModel
@testable import Strip

/// What a strip should be, worked out from the commands alone.
///
/// It never asks the strip. Where a rule leaves more than one answer open, as for the place of a window that comes back
/// after its neighbours were moved, the test checks what is certain and then goes on from the strip's answer (`adopt`).
struct StripModel {
    struct Column: Equatable {
        var windows: [UInt64]
        /// Nil for one the user never chose, which is that of a new column on the display it is on.
        var width: Double?
        /// The width to go back to from full width. The inner nil is again "never chosen".
        var before: Double??
        /// Whether the user chose the width while the column was alone.
        var ownAlone = false
        /// The window that has the focus when the column does. Nil when the rules leave it open.
        var focused: UInt64?
    }

    enum View: Equatable { case free, centered(UInt64), held }

    /// The arrangement with the windows that are away.
    var all: [Column] = []
    var here: Set<UInt64> = []
    var away: Set<UInt64> = []
    /// Windows that are away and whose place the rules leave open.
    var unplaced: Set<UInt64> = []
    var focused: UInt64?
    var view = View.free
    private var heldFor: UInt64?

    /// The screen and the smallest sizes the strip was last told, of windows that were there then and still are.
    var screen: StripScreen
    var limits: [UInt64: CGSize] = [:]

    init(screen: StripScreen) { self.screen = screen }

    // MARK: What there is

    /// The columns as they are kept: only windows that are here.
    var columns: [Column] {
        all.compactMap { column in
            var column = column
            column.windows.removeAll { !here.contains($0) }
            return column.windows.isEmpty ? nil : column
        }
    }

    /// The columns as they show: a stack that is too tall for the screen takes several.
    var shown: [Column] {
        columns.flatMap { column in
            var parts: [Column] = [], rest = column.windows
            while !rest.isEmpty {
                var count = rest.count
                while count > 1, lowest(Array(rest[..<count])).reduce(0, +) > screen.area.height + 0.001 { count -= 1 }
                var part = column
                part.windows = Array(rest[..<count])
                if parts.isEmpty, count == rest.count { return [column] }
                part.focused = part.windows.contains { $0 == focused } ? focused : count == 1 ? part.windows[0] : nil
                parts.append(part)
                rest.removeFirst(count)
            }
            return parts
        }
    }

    var isSplit: Bool { shown.count != columns.count }

    /// The lowest slots of a stack, gaps included. No window gets below 60 points.
    func lowest(_ windows: [UInt64]) -> [Double] {
        windows.indices.map { row in
            let gaps = (row > 0 ? 0.5 : 0) + (row < windows.count - 1 ? 0.5 : 0)
            return max(min(limits[windows[row]]?.height ?? 0, screen.area.height), 60) + gaps * screen.stackGap
        }
    }

    func narrowest(_ column: Column) -> Double {
        column.windows.map { window in
            guard let width = limits[window]?.width, width > 0 else { return 0 }
            return min((width + screen.columnGap) / (screen.area.width + screen.columnGap), 1)
        }.max()!
    }

    var isPortrait: Bool { screen.frame.height > screen.frame.width }
    var newWidth: Double { isPortrait ? 1 : 0.5 }

    /// The shares of the screen that `shown` take.
    var widths: [Double] {
        let shown = shown
        return shown.map { shown.count == 1 && !$0.ownAlone ? 1 : max($0.width ?? newWidth, narrowest($0)) }
    }

    func index(of window: UInt64?, in columns: [Column]) -> Int? { columns.firstIndex { $0.windows.contains { $0 == window } } }

    /// Left and right end of the focused column, and of the whole strip, in screens.
    var edges: (left: Double, right: Double, end: Double) {
        let widths = widths, index = index(of: focused, in: shown) ?? 0
        let left = widths[..<index].reduce(0, +)
        return (left, left + (widths.isEmpty ? 0 : widths[index]), widths.reduce(0, +))
    }

    /// Where the view has to be to show the focused column without leaving anything empty at the end, moved as little
    /// as possible.
    func offset(near offset: Double) -> Double {
        let (left, right, end) = edges
        return min(max(offset, right - 1, 0), left, max(end - 1, 0))
    }

    // MARK: Commands

    /// One pass of the engine. False when the rules leave open where something is.
    mutating func sync(_ next: [UInt64], away floating: Set<UInt64>, focused window: UInt64?) -> Bool {
        let live = Set(next), known = here.union(away)
        var anchor = focused
        if let focused, live.contains(focused), let window, here.contains(window), live.contains(window) { anchor = window }
        // Where the anchor is, or what remains of its surroundings
        let place = index(of: anchor, in: all), stays = { (column: Column) in column.windows.last { live.contains($0) } }
        let left = place.flatMap { all[...$0].reversed().lazy.compactMap(stays).first }
        let right = place.flatMap { all[($0 + 1)...].lazy.compactMap(stays).first }
        let back = away.intersection(live), anchorMates = place.map { all[$0].windows } ?? []

        // One after the other leaves the same as all at once, but for the focus
        let gone = known.subtracting(live).subtracting(floating), leaving = here.intersection(floating)
        let certainFocus = gone.intersection(here).count + leaving.count < 2
        close(gone)
        leave(leaving)
        if !certainFocus, focused.map(live.contains) != true { focused = nil }
        let isCertain = comeBack(back)
        if !isCertain { all.append(contentsOf: back.map { Column(windows: [$0]) }); tidy() }
        var new = next.filter { !known.contains($0) }
        // Whether the focused one is alone in its column is open while the place of one that is away is
        let isBelowOpen = isPortrait && !new.isEmpty && !unplaced.isEmpty
        if isPortrait { // Upright: one goes below a window that is alone, the rest in pairs
            var below = place.flatMap { _ in anchorMates.first(where: here.contains) }
            var column: [Column] = []
            for window in new {
                if let it = column.last, it.windows.count == 1, fits(it.windows + [window]) { column[column.count - 1].windows.append(window); column[column.count - 1].focused = nil }
                else if column.isEmpty, let mate = below, let index = index(of: mate, in: all), all[index].windows == [mate], fits([mate, window]) {
                    all[index].windows.append(window); here.insert(window); below = nil; unplaced = away
                } else { column.append(Column(windows: [window], focused: window)); below = nil }
            }
            let at = left.flatMap { index(of: $0, in: all) }.map { $0 + 1 } ?? right.flatMap { index(of: $0, in: all) } ?? all.count
            all.insert(contentsOf: column, at: at)
            here.formUnion(new); if !new.isEmpty { unplaced = away }
            tidy()
            new = []
        }
        if let left { add(new, after: left) }
        else if let right, let first = index(of: right, in: all) {
            all.insert(contentsOf: new.map { Column(windows: [$0], focused: $0) }, at: first)
            here.formUnion(new); if !new.isEmpty { unplaced = away }
            tidy()
        } else { add(new, after: nil) }
        forgetFocus(of: back)
        focus(window)
        return isCertain && !isBelowOpen
    }

    /// Edits the columns that are here. Those of windows that are away stay beside what was left of them.
    /// Afterwards the places of windows that are away count as open.
    private mutating func edit(_ change: (inout [Column]) -> Void) {
        var columns = columns
        change(&columns)
        all = columns.filter { !$0.windows.isEmpty }
        unplaced = away
        tidy()
    }

    mutating func tidy() {
        if columns.count > 1 {
            for index in all.indices where !here.isDisjoint(with: all[index].windows) { all[index].ownAlone = false }
        }
        limits = limits.filter { here.contains($0.key) }
        let columns = columns
        for index in all.indices {
            if let window = all[index].focused, !here.contains(window), !away.contains(window) { all[index].focused = nil }
        }
        if index(of: focused, in: columns) == nil { focused = nil }
        remember()
    }

    /// The focused window is the one its column gives the focus to later.
    private mutating func remember() {
        if let index = index(of: focused, in: all) { all[index].focused = focused }
    }

    mutating func focus(_ window: UInt64?) {
        guard let window, here.contains(window) else { return }
        focused = window
        remember()
    }

    /// Whether these can stand over each other, as far as their smallest sizes are known.
    func fits(_ windows: [UInt64]) -> Bool { lowest(windows).reduce(0, +) <= screen.area.height + 0.001 }

    /// One window that opens or is brought along. On an upright display it goes below the focused one if that is alone and it has no width of its own.
    /// False when the rules leave open where.
    mutating func open(_ window: UInt64, width: Double?) -> Bool {
        let isCertain = !isPortrait || width != nil || unplaced.isEmpty
        if isPortrait, width == nil, let focused, let index = index(of: focused, in: all),
           all[index].windows == [focused], fits([focused, window]) {
            all[index].windows.append(window)
            here.insert(window); away.remove(window); unplaced = away
            tidy()
        } else { add([window], width: width, after: focused) }
        return isCertain
    }

    mutating func add(_ windows: [UInt64], width: Double? = nil, after: UInt64?) {
        let columns = windows.map { Column(windows: [$0], width: width, focused: $0) }
        here.formUnion(windows); away.subtract(windows); unplaced.subtract(windows)
        let index = index(of: after, in: all).map { $0 + 1 } ?? all.count
        all.insert(contentsOf: columns, at: index)
        if !windows.isEmpty { unplaced = away } // On which side of it a window comes back is open
        tidy()
    }

    /// Windows close, and the places kept for them go.
    mutating func close(_ windows: Set<UInt64>) {
        guard !windows.isEmpty else { return }
        let next = focused.map(windows.contains) == true ? heir(without: windows) : focused
        keepCentered(without: windows)
        here.subtract(windows); away.subtract(windows); unplaced.subtract(windows)
        for index in all.indices { all[index].windows.removeAll(where: windows.contains) }
        all.removeAll { $0.windows.isEmpty }
        focused = next
        tidy()
    }

    /// Windows that were away are back. False when the rules leave open where.
    mutating func comeBack(_ windows: Set<UInt64>) -> Bool {
        here.formUnion(windows); away.subtract(windows)
        guard unplaced.isDisjoint(with: windows) else { unplaced.subtract(windows); return false }
        tidy()
        forgetFocus(of: windows)
        return true
    }

    /// Whether a stack prefers a window that came back is open.
    private mutating func forgetFocus(of windows: Set<UInt64>) {
        for index in all.indices where !windows.isDisjoint(with: all[index].windows) { all[index].focused = nil }
    }

    mutating func leave(_ windows: Set<UInt64>) {
        let next = focused.map(windows.contains) == true ? heir(without: windows) : focused
        keepCentered(without: windows)
        here.subtract(windows); away.formUnion(windows)
        focused = next
        tidy()
    }

    /// A column is still the centred one after a window of it went.
    private mutating func keepCentered(without windows: Set<UInt64>) {
        guard case .centered(let window) = view, windows.contains(window), let column = index(of: window, in: shown) else { return }
        if let mate = shown[column].windows.first(where: { !windows.contains($0) }) { view = .centered(mate) }
    }

    /// The focus after the focused window went, when one alone went and the answer is certain.
    private func heir(without windows: Set<UInt64>) -> UInt64? {
        guard windows.intersection(here).count == 1, let column = index(of: focused, in: columns) else { return nil }
        let stack = columns[column].windows, row = stack.firstIndex(of: focused!)!
        if stack.count > 1 { return row + 1 < stack.count ? stack[row + 1] : stack[row - 1] }
        let others = columns.enumerated().filter { $0.offset != column }.map(\.element)
        guard !others.isEmpty else { return nil }
        return others[min(column, others.count - 1)].focused
    }

    mutating func rename(_ old: UInt64, to new: UInt64) {
        for index in all.indices {
            all[index].windows = all[index].windows.map { $0 == old ? new : $0 }
            if all[index].focused == old { all[index].focused = new }
        }
        if here.remove(old) != nil { here.insert(new) }
        if away.remove(old) != nil { away.insert(new) }
        if unplaced.remove(old) != nil { unplaced.insert(new) }
        limits[old] = nil
        if view == .centered(old) { view = .centered(new) }
        if focused == old { focused = new }
        tidy()
    }

    mutating func swap(_ first: UInt64, _ second: UInt64) {
        guard first != second, here.contains(first), here.contains(second) else { return }
        for index in all.indices {
            all[index].windows = all[index].windows.map { $0 == first ? second : $0 == second ? first : $0 }
            if let window = all[index].focused { all[index].focused = window == first ? second : window == second ? first : window }
        }
        remember()
    }

    mutating func flatten() {
        // A window whose stack is away already stands alone, so its width stays the one chosen for it
        all = all.flatMap { column in
            let present = column.windows.filter(here.contains)
            return column.windows.map {
                Column(windows: [$0], width: column.width, before: column.before,
                       ownAlone: column.ownAlone && (column.windows.count == 1 || present == [$0]), focused: $0)
            }
        }
        tidy()
    }

    mutating func balance() {
        for index in all.indices { all[index].width = nil; all[index].before = nil; all[index].ownAlone = false }
    }

    /// Whether something changed. For windows that are not in a stack that is too tall for the screen.
    @discardableResult
    mutating func moveColumn(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal, let index = index(of: focused, in: columns) else { return false }
        let target = direction == .left ? index - 1 : index + 1
        guard columns.indices.contains(target) else { return false }
        edit { $0.swapAt(index, target) }
        return true
    }

    @discardableResult
    mutating func move(_ direction: StripDirection) -> Bool {
        guard let index = index(of: focused, in: columns) else { return false }
        let stack = columns[index].windows
        if direction.isHorizontal { return stack.count > 1 ? takeOut(direction) : moveColumn(direction) }
        let row = stack.firstIndex(of: focused!)!, target = direction == .up ? row - 1 : row + 1
        guard stack.indices.contains(target) else { return false }
        edit { $0[index].windows.swapAt(row, target) }
        return true
    }

    @discardableResult
    mutating func takeOut(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal, let window = focused, let index = index(of: window, in: columns), columns[index].windows.count > 1 else { return false }
        edit { columns in
            let row = columns[index].windows.firstIndex(of: window)!
            columns[index].windows.remove(at: row)
            columns[index].focused = columns[index].windows[min(row, columns[index].windows.count - 1)]
            var new = columns[index]
            new.windows = [window]; new.focused = window
            columns.insert(new, at: direction == .left ? index : index + 1)
        }
        return true
    }

    @discardableResult
    mutating func join(_ direction: StripDirection) -> Bool {
        guard direction.isHorizontal, let window = focused, let index = index(of: window, in: columns) else { return false }
        let target = direction == .left ? index - 1 : index + 1
        guard columns.indices.contains(target),
              lowest(columns[target].windows + [window]).reduce(0, +) <= screen.area.height + 0.001 else { return false }
        edit { columns in
            let row = columns[index].windows.firstIndex(of: window)!
            columns[index].windows.remove(at: row)
            columns[index].focused = columns[index].windows.isEmpty ? nil : columns[index].windows[min(row, columns[index].windows.count - 1)]
            columns[target].windows.append(window)
            columns[target].focused = window
        }
        return true
    }

    /// A width command for the column of a window, given what it makes of the width that shows and the narrowest one.
    mutating func resize(_ window: UInt64, _ width: (_ shown: Double, _ narrowest: Double) -> Double) {
        guard let index = index(of: window, in: columns), !isSplit else { return }
        let shown = widths[index], new = width(shown, narrowest(columns[index]))
        guard abs(new - shown) > 1e-9 else { return }
        setWidth(of: window) { $0.width = new; $0.before = nil }
    }

    private mutating func setWidth(of window: UInt64, _ change: (inout Column) -> Void) {
        let isAlone = columns.count == 1
        guard let index = index(of: window, in: all) else { return }
        change(&all[index])
        all[index].ownAlone = isAlone
    }

    mutating func toggleFullWidth() {
        guard let window = focused, let index = index(of: window, in: columns), !isSplit else { return }
        let column = columns[index], isFull = widths[index] > 1 - 1e-9
        func shows(_ width: Double?) -> Double { max(width ?? newWidth, narrowest(column)) }
        let other: Double? = column.before ?? nil
        if columns.count == 1 {
            if !isFull {
                all[self.index(of: window, in: all)!].ownAlone = false
            } else if column.width == 1 {
                if shows(other) < 1 - 1e-9 { setWidth(of: window) { $0.width = other; $0.before = nil } }
            } else if shows(column.width) < 1 - 1e-9 {
                setWidth(of: window) { _ in }
            }
        } else if column.width == 1 {
            if shows(other) < 1 - 1e-9 { setWidth(of: window) { $0.width = other; $0.before = nil } }
        } else if !isFull {
            setWidth(of: window) { $0.width = 1; $0.before = .some(column.width) }
        }
    }

    // MARK: The view

    /// Where the view starts after a command that by itself would leave it at `offset`, given how many columns showed
    /// before. Afterwards `view` says why it is there. `mayHold` false: the view was not held any more on the way there.
    mutating func settleView(from offset: Double, columnsBefore: Int, mayHold: Bool = true) -> Double {
        let plain = plainView(from: offset, columnsBefore: columnsBefore, mayHold: mayHold)
        if case .centered = view { return plain }
        guard let better = fuller(than: plain) else { return plain }
        view = .free
        fuller += 1
        return better
    }

    /// How often the view did not stay where the least movement puts it.
    var fuller = 0

    /// Where a column is parked something stays empty: beside another display if it has too little on this one, or without separate
    /// Spaces if it is not all here, and everywhere if only a sliver of it would be seen. The view goes where the most is filled.
    private func fuller(than offset: Double) -> Double? {
        let widths = widths, unit = screen.area.width + screen.columnGap
        guard widths.count > 1, widths.reduce(0, +) > 1 + 1e-9 else { return nil }
        let isCutLeft = screen.sharesLeftEdge, isCutRight = screen.sharesRightEdge
        /// The points that are filled, half a gap at each side of a column included.
        func filled(_ offset: Double) -> Double {
            var x = -offset * unit, sum = 0.0
            for width in widths {
                defer { x += width * unit }
                let window = CGRect(x: screen.area.minX + x, y: screen.area.minY, width: width * unit - screen.columnGap, height: 10)
                let part = window.intersection(screen.visible)
                let isCut = isCutLeft && window.minX < screen.frame.minX - 0.01 || isCutRight && window.maxX > screen.frame.maxX + 0.01
                if part.isNull || part.width < 40 || isCut && (!screen.clipsWindows || window.intersection(screen.frame).width < 0.51 * window.width) { continue }
                sum += max(0, min(x + width * unit, unit) - max(x, 0))
            }
            return sum
        }
        let (left, right, end) = edges, first = max(0, right - 1), last = max(min(left, end - 1), first)
        var ways = [offset, first, last], x = 0.0
        for width in widths {
            let points = width * unit - screen.columnGap
            // At its left end, at its right end, and where only just enough of it is here at either side
            var least = 40.1, most = screen.visible.maxX - 40.1
            let here = screen.clipsWindows ? points * 0.51 + 0.1 : points
            if isCutRight { most = min(most, screen.frame.maxX - here) }
            if isCutLeft { least = max(least, screen.frame.minX - screen.visible.minX + here) }
            ways += [x, x + width - 1, x - (most - screen.area.minX) / unit, x + (points - least - screen.visible.minX + screen.area.minX) / unit]
            x += width
        }
        ways = ways.filter { $0 >= first - 1e-9 && $0 <= last + 1e-9 }
        let most = ways.map(filled).max()!
        let better = most <= (right - left) * unit + 1 ? (left + right - 1) / 2 : ways.filter { filled($0) >= most - 1 }.min {
            abs(abs($0 - offset) - abs($1 - offset)) < 1e-7 ? $0 < $1 : abs($0 - offset) < abs($1 - offset)
        }!
        return abs(better - offset) < 1e-9 ? nil : better
    }

    private mutating func plainView(from offset: Double, columnsBefore: Int, mayHold: Bool) -> Double {
        let shown = shown
        if shown.isEmpty { view = .free; return 0 }
        let (left, right, _) = edges
        let middle = (left + right) / 2 - 0.5
        if shown.count == 1 { view = .free; return middle }
        let column = shown[index(of: focused, in: shown)!]
        if case .centered(let window) = view {
            if column.windows.contains(window) { view = .centered(focused!); return middle }
            view = .held
        }
        if shown.count < columnsBefore || !mayHold { view = .free }
        if view == .held {
            if left >= offset - 1e-7, right <= offset + 1 + 1e-7 { heldFor = focused; return offset }
            if column.windows.contains(where: { $0 == heldFor }) { heldFor = focused; return min(max(offset, right - 1), left) }
            view = .free
        }
        return self.offset(near: offset)
    }

    /// Takes over what the strip made of a command the rules leave open.
    mutating func adopt(_ strip: ColumnStrip) {
        all = strip.arrangement.compactMap { place in
            let windows = place.slots.map(\.key).filter(here.contains)
            return windows.isEmpty ? nil : Column(
                windows: windows, width: place.width.chosen, before: place.widthBefore.map(\.chosen), ownAlone: place.ownWidthAlone,
            )
        }
        unplaced = away
        focused = strip.focusedWindow
        tidy()
    }
}

extension ColumnWidth {
    fileprivate var chosen: Double? { if case .fraction(let share) = self { share } else { nil } }
}
