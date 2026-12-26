import CoreGraphics
import DefiCore
import DefiModel

/// The display a strip is shown on. All rectangles are in the engine's coordinates: points, y grows downwards.
public struct StripScreen: Equatable, Sendable {
    /// The whole display.
    public var frame: CGRect
    /// Without the menu bar and the Dock.
    public var visible: CGRect
    /// What the layouts fill: `visible` without the outer gaps.
    public var area: CGRect
    /// The whole frames of all other displays.
    public var others: [CGRect]
    /// Whether macOS cuts a window off at the edge between two displays: it shows only on the one that has more than half
    /// of its width. So with "Displays have separate Spaces", measured on macOS 27.2.1. Otherwise it shows on both.
    public var clipsWindows: Bool
    /// Whether the picture of a column stands where the column itself can't. Then the view needs no other place because of that.
    public var showsPictures: Bool
    /// The inner gaps: between columns, and between the windows of a stack.
    public var columnGap: Double
    public var stackGap: Double

    public init(frame: CGRect, visible: CGRect, area: CGRect, others: [CGRect], clipsWindows: Bool = false, showsPictures: Bool = false, columnGap: Double, stackGap: Double) {
        self.frame = frame
        self.visible = visible
        self.area = area
        self.others = others
        self.clipsWindows = clipsWindows
        self.showsPictures = showsPictures
        self.columnGap = columnGap
        self.stackGap = stackGap
    }

    /// Whether the display is higher than wide, as the engine decides it.
    public var isPortrait: Bool { frame.width < frame.height }

    /// Whether another display lies beyond the left edge in any of this display's rows. One display that covers
    /// only part of the edge is enough, and it need not touch: a column reaches up to a screen width past the edge.
    /// Displays above, below or touching at a corner share no rows.
    public var sharesLeftEdge: Bool { others.contains { sharesRows($0) && $0.minX < frame.minX } }
    /// The same for the right edge.
    public var sharesRightEdge: Bool { others.contains { sharesRows($0) && $0.maxX > frame.maxX } }

    private func sharesRows(_ other: CGRect) -> Bool { min(other.maxY, frame.maxY) > max(other.minY, frame.minY) }

    /// The share of the screen that so many points are, for `ColumnStrip.resize(by:)`.
    public func share(ofPoints points: Double) -> Double { points / max(area.width + columnGap, 1) }

    /// The share of the screen's height, for `ColumnStrip.resizeHeight(by:)`.
    public func heightShare(ofPoints points: Double) -> Double { points / max(area.height, 1) }
}

/// The smallest sizes of a strip's windows on one screen.
struct StripLimits: Equatable, Sendable {
    /// As given, also when larger than this screen: another one may have the room.
    var minimumSizes: [WindowID: CGSize]
    /// How wide windows are that don't fill their column.
    var narrow: [WindowID: Double]
    /// What the layouts fill, and the gaps: all that matters of the screen here.
    private var area: CGSize
    private var columnGap: Double
    private var stackGap: Double
    /// The display and its visible part, and the edges beyond which another one lies, seen from the left end of `area`.
    private var display: ClosedRange<Double>
    private var visible: ClosedRange<Double>
    private var sharesLeft: Bool
    private var sharesRight: Bool
    private var clips: Bool
    let showsPictures: Bool

    init(_ screen: StripScreen, minimumSizes: [UInt64: CGSize], narrow: [UInt64: Double] = [:], windows: [UInt64]) {
        area = screen.area.size
        columnGap = screen.columnGap
        stackGap = screen.stackGap
        func range(_ rect: CGRect) -> ClosedRange<Double> { rect.minX - screen.area.minX ... rect.maxX - screen.area.minX }
        (display, visible) = (range(screen.frame), range(screen.visible))
        (sharesLeft, sharesRight, clips) = (screen.sharesLeftEdge, screen.sharesRightEdge, screen.clipsWindows)
        showsPictures = screen.showsPictures
        self.minimumSizes = [:]
        self.narrow = [:]
        for window in windows { self.narrow[WindowID(rawValue: window)] = narrow[window] }
        for window in windows {
            guard let size = minimumSizes[window] else { continue }
            let known = CGSize(width: size.width > 0 ? size.width : 0, height: size.height > 0 ? size.height : 0)
            if known != .zero { self.minimumSizes[WindowID(rawValue: window)] = known }
        }
    }

    func only(_ windows: [WindowID]) -> StripLimits {
        let windows = Set(windows)
        var limits = self
        limits.minimumSizes = minimumSizes.filter { windows.contains($0.key) }
        limits.narrow = narrow.filter { windows.contains($0.key) }
        return limits
    }

    /// Whether there is an edge that columns hang over only while enough of them is here, or not at all.
    var sharesEdge: Bool { sharesLeft || sharesRight }

    /// Whether a column that stands from here to there, seen from the left end of `area`, is parked. See `placements(on:)`.
    func isParked(minX: Double, maxX: Double) -> Bool {
        let tolerance = 0.01
        if min(maxX, visible.upperBound) - max(minX, visible.lowerBound) < ColumnStrip.leastShown { return true }
        guard sharesLeft && minX < display.lowerBound - tolerance || sharesRight && maxX > display.upperBound + tolerance else { return false }
        let isHere = min(maxX, display.upperBound) - max(minX, display.lowerBound)
        return !clips || isHere < (maxX - minX) * ColumnStrip.leastShareHere
    }

    /// The same in shares of the screen from the start of the view, gaps included.
    func isParked(from left: Double, to right: Double) -> Bool {
        let unit = area.width + columnGap
        return isParked(minX: left * unit, maxX: right * unit - columnGap)
    }

    func isParked(from left: Double, width: Double) -> Bool {
        let minX = left * (area.width + columnGap)
        return isParked(minX: minX, maxX: minX + width)
    }

    /// One point as a share of the screen.
    var point: Double { 1 / max(area.width + columnGap, 1) }

    /// The offsets with which only just enough of a column is in view, at the right and at the left.
    func lastOffsets(from left: Double, to right: Double) -> [Double] {
        let unit = area.width + columnGap, width = (right - left) * unit - columnGap
        let spare = 0.1, seen = ColumnStrip.leastShown + spare, here = clips ? width * ColumnStrip.leastShareHere + spare : width
        let minX = min(visible.upperBound - seen, sharesRight ? display.upperBound - here : .infinity)
        let maxX = max(visible.lowerBound + seen, sharesLeft ? display.lowerBound + here : -.infinity)
        return [left - minX / unit, left + (width - maxX) / unit]
    }

    /// The narrowest column this window fits in, gaps included.
    func minimumShare(_ window: WindowID) -> Double {
        guard let width = minimumSizes[window]?.width, width > 0 else { return 0 }
        return min((width + columnGap) / max(area.width + columnGap, 1), 1)
    }

    /// The lowest slots these windows fit in as a stack, gaps included, as shares of the screen's height.
    func leastHeights(_ windows: [WindowID]) -> [Double] {
        windows.enumerated().map { row, window in
            let gaps = (row == 0 ? 0 : stackGap / 2) + (row == windows.count - 1 ? 0 : stackGap / 2)
            let least = max(min(minimumSizes[window]?.height ?? 0, area.height), minimumManagedWindowHeight)
            return (least + gaps) / max(area.height, 1)
        }
    }

    var viewport: Rect { Rect(x: 0, y: 0, width: area.width, height: area.height) }
    var settings: LayoutSettings { ColumnStrip.settings(columnGap: columnGap, stackGap: stackGap) }

    /// The heights as Defi takes them. The widths are not here: Defi forgives an app 16 points, which would then
    /// lie on a neighbour or on the next display.
    var windows: [WindowID: Window] {
        minimumSizes.filter { $0.value.height > 0 }.reduce(into: [:]) { result, limit in
            result[limit.key] = Window(id: limit.key, appID: "", title: "", frame: Rect(x: 0, y: 0, width: 0, height: 0),
                                       minimumTiledHeight: min(limit.value.height, max(area.height, 1)))
        }
    }
}

public struct StripPlacement: Equatable, Sendable {
    public let window: UInt64
    /// Where the window goes. Parked: its own size, just outside a free edge.
    public let frame: CGRect
    /// Where the strip has the window, also when that is off the screen. Motion slides its picture from and to here.
    public let stripFrame: CGRect
    public let isParked: Bool
}

extension ColumnStrip {
    /// macOS moves a window back that shows less than this beyond a side edge. Measured on macOS 27.2.
    public static let leastShown: CGFloat = 40
    /// A window with less than half of its width on its display belongs to the next one and shows only there. This much
    /// has to be here before it hangs over to another display. Measured on macOS 27.2.1: with 50.5 % over the edge it isn't drawn
    /// here, with 49.5 % it is, also when it gets wider in place.
    static let leastShareHere = 0.51

    /// Where every window goes, in the order of `order`. The same strip and screen always give the same frames.
    ///
    /// The focused column is always completely visible, and the others show what fits of them. A column is parked when
    /// hardly anything of it shows. Over an edge shared with another display it hangs only if macOS cuts it off there
    /// (`StripScreen.clipsWindows`) and enough of it is on this display (`leastShareHere`), else it is parked too.
    ///
    /// Smallest sizes the strip was told with `fit` count here too, also on another screen.
    ///
    /// `lag`: windows that are drawn beside their places while the row scrolls. The same rules decide what is parked then.
    public func placements(on screen: StripScreen, _ lag: StripLag) -> [StripPlacement] {
        var all = placements(on: screen, shift: 0)
        for shift in Set(lag.shifts.values).sorted() {
            let shifted = placements(on: screen, shift: shift)
            for index in all.indices where lag.shifts[all[index].window] == shift { all[index] = shifted[index] }
        }
        return all
    }

    public func placements(on screen: StripScreen) -> [StripPlacement] { placements(on: screen, shift: 0) }

    private func placements(on screen: StripScreen, shift: Double) -> [StripPlacement] {
        var strip = self
        let narrow = Dictionary(uniqueKeysWithValues: (limits?.narrow ?? [:]).map { ($0.key.rawValue, $0.value) })
        strip.fit(on: screen, minimumSizes: Dictionary(
            uniqueKeysWithValues: (limits?.minimumSizes ?? [:]).map { ($0.key.rawValue, $0.value) }), narrow: narrow, holdsView: holdsView)
        let settings = Self.settings(columnGap: screen.columnGap, stackGap: screen.stackGap)
        let windows = Array(strip.limits!.windows.values) // `fit` has set them
        let others = screen.others.map(Rect.init)
        let visible = screen.visible

        var shown = strip.shownWorkspace
        if shift != 0 {
            let offset = strip.filledOffset(shown.scrollOffset - shift, home: shown.scrollOffset)
            (shown.scrollOffset, shown.targetScrollOffset) = (offset, offset)
        }
        let assignments = computeLayout(workspace: shown, viewport: Rect(screen.area), windows: windows, settings: settings)
        return assignments.map { assignment in
            let frame = CGRect(assignment.frame)
            let minX = frame.minX - screen.area.minX, width = min(narrow[assignment.windowID.rawValue] ?? frame.width, frame.width)
            let isParked = strip.limits!.isParked(minX: minX, maxX: minX + frame.width) || width < frame.width && strip.limits!.isParked(minX: minX, maxX: minX + width)
            return StripPlacement(
                window: assignment.windowID.rawValue,
                frame: isParked
                    ? CGRect(parkedFrame(assignment.frame, display: Rect(screen.frame), visibleFrame: Rect(visible),
                                         otherDisplays: others))
                    : frame,
                stripFrame: frame,
                isParked: isParked,
            )
        }
    }
}

extension ColumnStrip {
    /// Defi puts its gap on both sides of a window, so half of ours; at the ends the area takes it back.
    static func settings(columnGap: Double, stackGap: Double) -> LayoutSettings {
        var settings = rules
        settings.innerHorizontalGap = columnGap / 2
        settings.innerVerticalGap = stackGap / 2
        return settings
    }
}

extension Rect {
    init(_ rect: CGRect) { self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height) }
}

extension CGRect {
    init(_ rect: Rect) { self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}
