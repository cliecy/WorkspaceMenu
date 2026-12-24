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

public struct StripPlacement: Equatable, Sendable {
    public let window: UInt64
    /// Where the window goes. Parked: its own size, just outside a free edge.
    public let frame: CGRect
    /// Where the strip has the window, also when that is off the screen. Motion slides its picture from and to here.
    public let stripFrame: CGRect
    public let isParked: Bool
}

extension ColumnStrip {
    /// Where every window goes, in the order of `order`. The same strip and screen always give the same frames.
    ///
    /// A column is parked when nothing of it shows, and when it would hang over an edge shared with another
    /// display. Over a free edge it may hang. The focused column is always completely visible.
    public func placements(on screen: StripScreen) -> [StripPlacement] {
        var settings = Self.rules
        // Defi puts its gap on both sides of a window, so half of ours; at the ends the area takes it back.
        settings.innerHorizontalGap = screen.columnGap / 2
        settings.innerVerticalGap = screen.stackGap / 2
        let others = screen.others.map(Rect.init)
        let visible = screen.visible
        let tolerance = 0.01
        let sharesLeft = screen.sharesLeftEdge, sharesRight = screen.sharesRightEdge

        return computeLayout(workspace: workspace, viewport: Rect(screen.area), settings: settings).map { assignment in
            let frame = CGRect(assignment.frame)
            let shows = min(frame.maxX, visible.maxX) - max(frame.minX, visible.minX)
            let isParked = shows <= parkedSliverWidth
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

extension Rect {
    init(_ rect: CGRect) { self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height) }
}

extension CGRect {
    init(_ rect: Rect) { self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}
