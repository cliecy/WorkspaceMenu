@testable import AppBundle
import AppKit
import Testing

private func row(_ id: Int, _ frame: CGRect, pid: Int = 10, layer: Int = 0, isOnScreen: Bool? = true) -> [String: Any] {
    var row: [String: Any] = [
        kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
        kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowName as String: "a title",
    ]
    if let isOnScreen { row[kCGWindowIsOnscreen as String] = isOnScreen }
    return row
}
private func source(_ rows: [[String: Any]]?) -> WindowListSource { WindowListSource(onScreen: { rows }, only: { _ in rows }) }

private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let left = CGRect(x: 3, y: 36, width: 752, height: 942)
private let right = CGRect(x: 758, y: 36, width: 751, height: 942)

@Suite
struct SeenWindowsTest {
    @Test func windowsComeWithFrameLayerOrderAndOwner() {
        let seen = SeenWindows.readAll(from: source([row(7, right, pid: 3), row(5, left, layer: 3)])).seenOrNil
        #expect(seen?.windows == [SeenWindow(id: 7, pid: 3, layer: 0, frame: right), SeenWindow(id: 5, pid: 10, layer: 3, frame: left)])
        #expect(seen?[5]?.frame == left && seen?[6] == nil)
    }

    @Test func aFailedEmptyOrBrokenReadingIsUnknown() {
        var broken = row(5, left)
        broken[kCGWindowBounds as String] = nil
        for rows in [nil, [], [broken], [row(7, right), broken]] as [[[String: Any]]?] {
            #expect(SeenWindows.readAll(from: source(rows)) == .unknown(.noAnswer))
            #expect(SeenWindows.read(only: [5, 7], from: source(rows)) == .unknown(.noAnswer))
        }
    }

    /// The question for single windows also answers for those on no screen. The window server leaves the value out then.
    @Test func awaitedWindowsOffScreenAreNotSeen() {
        let rows = source([row(5, left, isOnScreen: nil), row(6, left, isOnScreen: false), row(7, right)])
        #expect(SeenWindows.read(only: [5, 6, 7], from: rows).seenOrNil?.windows.map(\.id) == [7])
        #expect(SeenWindows.read(only: [5], from: source([row(5, left, isOnScreen: nil)])).seenOrNil?.windows == [])
    }

    @Test func missionControlIsRecognizedByTheDock() {
        let signs = MissionControlSigns(dock: 99, displays: [display])
        func reading(_ dockWindow: [String: Any]) -> SeenReading { SeenWindows.readAll(signs, from: source([dockWindow, row(5, left)])) }
        #expect(reading(row(1, display, pid: 99, layer: 18)) == .unknown(.missionControl))
        let bar = Int(CGWindowLevelForKey(.dockWindow))
        #expect(reading(row(1, display, pid: 99, layer: bar)).seenOrNil != nil) // Its bar
        #expect(reading(row(1, display, pid: 99, layer: -20)).seenOrNil != nil) // The wallpaper
        #expect(reading(row(1, display, pid: 98, layer: 18)).seenOrNil != nil) // Another program's overlay
        #expect(reading(row(1, CGRect(x: 0, y: 900, width: 300, height: 82), pid: 99, layer: 18)).seenOrNil != nil)
    }

    @Test func missionControlIsRecognizedByWindowsThatShrankInProportion() {
        func scaled(_ rect: CGRect, _ scale: CGFloat) -> CGRect {
            CGRect(x: rect.minX + 100, y: rect.minY + 90, width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        }
        let signs = MissionControlSigns(knownSizes: [5: left.size, 7: right.size, 8: left.size])
        func isDropped(_ frames: [Int: CGRect]) -> Bool {
            SeenWindows.read(only: [5, 7, 8], signs, from: source(frames.map { row($0.key, $0.value) })) == .unknown(.missionControl)
        }
        for scale in stride(from: 0.1, through: 0.9, by: 0.05) {
            #expect(isDropped([5: scaled(left, scale), 7: scaled(right, scale)]))
        }
        #expect(!isDropped([5: left, 7: right, 8: left]))
        #expect(!isDropped([5: scaled(left, 0.5), 7: right, 8: left])) // The user resized one
        var narrower = left, narrow = right
        narrower.size.width = 500
        narrow.size.width = 400
        #expect(!isDropped([5: narrower, 7: narrow])) // A new layout
        #expect(!isDropped([5: scaled(left, 0.5)])) // One window alone proves nothing
    }

    @Test func inPlaceAllowsThreePointsSidewaysAndTwelveVertically() {
        #expect(left.isInPlace(left))
        for (dx, dy, isIn) in [(3, 12, true), (-3, -12, true), (4, 0, false), (-4, 0, false), (0, 13, false), (0, -13, false)] as [(CGFloat, CGFloat, Bool)] {
            #expect(left.offsetBy(dx: dx, dy: dy).isInPlace(left) == isIn)
            #expect(CGRect(x: 3, y: 36, width: 752 + dx, height: 942 + dy).isInPlace(left) == isIn)
        }
        let took = CGRect(x: 3, y: 36, width: 820, height: 942)
        #expect(!took.isInPlace(left) && took.isInPlace(CGRect(origin: left.origin, size: took.size)))
    }

    @Test func parkedMeansAtMostTwoPointsVisibleOnAnyDisplay() {
        let size = left.size
        func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }
        #expect(at(1511, 950).isParked(on: [display]) && at(1510, 40).isParked(on: [display]))
        #expect(at(40, 980).isParked(on: [display]) && at(-750, 40).isParked(on: [display]) && at(4000, 4000).isParked(on: [display]))
        #expect(!at(1509, 950).isParked(on: [display]) && !at(1480, 940).isParked(on: [display]) && !left.isParked(on: [display]))
        // Out of the way on one display and in full view on the next
        let second = display.offsetBy(dx: 1512, dy: 0)
        #expect(!at(1511, 950).isParked(on: [display, second]) && at(1511, 981).isParked(on: [display, second]))
    }
}
