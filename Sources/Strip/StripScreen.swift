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
    /// The inner gaps: between columns, and between the windows of a stack.
    public var columnGap: Double
    public var stackGap: Double

    public init(frame: CGRect, visible: CGRect, area: CGRect, others: [CGRect], columnGap: Double, stackGap: Double) {
        self.frame = frame
        self.visible = visible
        self.area = area
        self.others = others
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
    /// What the layouts fill, and the gaps: all that matters of the screen here.
    private var area: CGSize
    private var columnGap: Double
    private var stackGap: Double

    init(_ screen: StripScreen, minimumSizes: [UInt64: CGSize], windows: [UInt64]) {
        area = screen.area.size
        columnGap = screen.columnGap
        stackGap = screen.stackGap
        self.minimumSizes = [:]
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
        return limits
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
    static let leastShown: CGFloat = 40

    /// Where every window goes, in the order of `order`. The same strip and screen always give the same frames.
    ///
    /// A column is parked when hardly anything of it shows, and when it would hang over an edge shared with another
    /// display. Over a free edge it may hang. The focused column is always completely visible.
    ///
    /// Smallest sizes the strip was told with `fit` count here too, also on another screen.
    public func placements(on screen: StripScreen) -> [StripPlacement] {
        var strip = self
        strip.fit(on: screen, minimumSizes: Dictionary(
            uniqueKeysWithValues: (limits?.minimumSizes ?? [:]).map { ($0.key.rawValue, $0.value) }))
        let settings = Self.settings(columnGap: screen.columnGap, stackGap: screen.stackGap)
        let windows = strip.limits.map { Array($0.windows.values) } ?? []
        let others = screen.others.map(Rect.init)
        let visible = screen.visible
        let tolerance = 0.01
        let sharesLeft = screen.sharesLeftEdge, sharesRight = screen.sharesRightEdge

        let assignments = computeLayout(workspace: strip.shownWorkspace, viewport: Rect(screen.area), windows: windows, settings: settings)
        return assignments.map { assignment in
            let frame = CGRect(assignment.frame)
            let shows = min(frame.maxX, visible.maxX) - max(frame.minX, visible.minX)
            let isParked = shows < Self.leastShown
                || sharesLeft && frame.minX < visible.minX - tolerance
                || sharesRight && frame.maxX > visible.maxX + tolerance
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
