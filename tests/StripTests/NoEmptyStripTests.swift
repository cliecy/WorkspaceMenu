import CoreGraphics
import Foundation
@testable import Strip
import Testing

/// The widest part of the area where nothing is seen, though a column is not completely in view.
func emptyStrip(_ placements: [StripPlacement], on screen: StripScreen) -> Double {
    if placements.allSatisfy({ $0.stripFrame.minX >= screen.area.minX - 1 && $0.stripFrame.maxX <= screen.area.maxX + 1 }) { return 0 }
    var end = screen.area.minX, widest = 0.0
    for place in placements.filter({ !$0.isParked }).sorted(by: { $0.frame.minX < $1.frame.minX }) {
        widest = max(widest, place.frame.minX - end)
        end = max(end, place.frame.maxX)
    }
    return max(widest, screen.area.maxX - end)
}

/// At rest nothing stays empty that a real window could fill with the focused column completely in view. Tries every second point.
func emptyProblem(_ strip: ColumnStrip, _ placements: [StripPlacement], on screen: StripScreen) -> String? {
    if strip.isPanned || strip.holdsView || strip.workspace.scrollFocus?.pinned == true { return nil }
    let empty = emptyStrip(placements, on: screen), unit = screen.area.width + screen.columnGap
    if empty <= screen.columnGap + 1.5 { return nil }
    var frames: [CGRect] = [] // The columns
    for place in placements where frames.last?.minX != place.stripFrame.minX { frames.append(place.stripFrame) }
    func filled(_ shift: Double) -> Double {
        frames.map { frame -> Double in
            let window = frame.offsetBy(dx: shift, dy: 0), part = min(window.maxX, screen.visible.maxX) - max(window.minX, screen.visible.minX)
            let isCut = screen.sharesLeftEdge && window.minX < screen.frame.minX - 0.01 || screen.sharesRightEdge && window.maxX > screen.frame.maxX + 0.01
            let here = min(window.maxX, screen.frame.maxX) - max(window.minX, screen.frame.minX)
            if part < 40 || isCut && (!screen.clipsWindows || here < 0.51 * window.width) { return 0 }
            return max(min(window.maxX + screen.columnGap, screen.area.minX + unit) - max(window.minX, screen.area.minX), 0)
        }.reduce(0, +)
    }
    guard let focused = placements.first(where: { $0.window == strip.focusedWindow })?.stripFrame, let first = frames.first, let last = frames.last else { return nil }
    let now = filled(0)
    for shift in stride(from: (screen.area.minX - focused.minX).rounded(.up), through: screen.area.maxX - focused.maxX, by: 2) {
        // Nothing beyond the ends of the row
        if first.minX + shift > screen.area.minX + 0.01 || last.maxX + shift < screen.area.maxX - 0.01 { continue }
        if filled(shift) > max(now, focused.width + screen.columnGap) + 2 { return "\(empty) points are empty, and \(shift) further the columns fill \(filled(shift)) instead of \(now)" }
    }
    return nil
}

/// The desk of 26 December, 05:04: five wide columns on a display of 1920 points, and nothing may stay empty beside the one with
/// the focus.
@Suite struct NoEmptyStripTests {
    private static let widths: [Double] = [1456, 956, 1756, 1856, 1556] // ChatGPT, Tursora, Claude, Orca, cmux
    private static let left = CGRect(x: -1080, y: -400, width: 1080, height: 1920), right = CGRect(x: 1920, y: -400, width: 1080, height: 1920)

    private func screen(_ others: [CGRect], gap: Double, clips: Bool = true) -> StripScreen {
        let visible = CGRect(x: 0, y: 25, width: 1920, height: 1055)
        return StripScreen(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visible: visible, area: visible.insetBy(dx: 3, dy: 3),
                           others: others, clipsWindows: clips, columnGap: gap, stackGap: gap)
    }

    private func desk(on screen: StripScreen, focused: UInt64) -> ColumnStrip {
        var s = ColumnStrip()
        for (index, width) in Self.widths.enumerated() { s.add(UInt64(index + 1), width: (width + screen.columnGap) / (1914 + screen.columnGap), portrait: false) }
        s.focus(focused)
        s.fit(on: screen, minimumSizes: [:])
        return s
    }

    /// Their exact way: from Orca to the left. Claude stands at the edge to the other display, and Tursora fills the rest.
    @Test func theOneWithTheFocusStandsAtTheSharedEdge() {
        let on = screen([Self.right], gap: 0)
        var s = desk(on: on, focused: 5)
        s.focus(.left)
        #expect(s.placements(on: on)[3].frame.minX.rounded() == 61)
        s.focus(.left)
        let places = s.placements(on: on)
        #expect(places[2].frame.minX.rounded() == 161 && places[2].frame.maxX.rounded() == 1917)
        #expect(!places[1].isParked && places[1].frame.maxX.rounded() == 161)
        #expect(places.map(\.isParked) == [true, false, false, true, true])
        #expect(places.map { $0.frame.width.rounded() } == Self.widths.map { CGFloat($0) })
    }

    /// The Dock is between the row and the other display. A column may pass below it as long as it doesn't reach that display. J's 60485.
    @Test func overTheDockIsNotOverTheEdge() {
        let frame = CGRect(x: 0, y: 0, width: 1920, height: 1080), visible = CGRect(x: 80, y: 25, width: 1840, height: 1055)
        let on = StripScreen(frame: frame, visible: visible, area: visible, others: [Self.left], clipsWindows: false, columnGap: 0, stackGap: 0)
        var s = ColumnStrip(order: [1, 2, 3], focused: 1, portrait: false)
        s.fit(on: on, minimumSizes: [:])
        s.beginPan()
        for points in [10.0, 40, 79] {
            s.movePan(to: points / 1840)
            #expect(!s.placements(on: on)[0].isParked, "\(points)")
        }
        s.movePan(to: 400.0 / 1840)
        #expect(s.placements(on: on).filter { !$0.isParked }.allSatisfy { $0.frame.minX >= 0 })
    }

    @Test(arguments: [[], [left], [right], [left, right]], [0, 6.0]) func fromLeftToRightAndBack(_ others: [CGRect], _ gap: Double) {
        for clips in [true, false] {
            let on = screen(others, gap: gap, clips: clips)
            var s = desk(on: on, focused: 1), empty: [Int] = []
            for direction in [nil, .right, .right, .right, .right, .left, .left, .left, .left] as [StripDirection?] {
                if let direction { s.focus(direction) }
                #expect(problem(s, windows: [1, 2, 3, 4, 5], on: on) == nil, "\(problem(s, windows: [1, 2, 3, 4, 5], on: on) ?? "")")
                empty.append(Int(max(emptyStrip(s.placements(on: on), on: on) - gap, 0).rounded()))
            }
            // What real windows cannot fill. The one with the focus stands in the middle then, half of it at each side
            print("empty \(others.map(\.minX)) \(gap) \(clips): \(empty)")
            if others.isEmpty { #expect(empty.allSatisfy { $0 <= 1 }) }
        }
    }
}
