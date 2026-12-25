@testable import AppBundle
import AppKit
import Testing

private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let left = CGRect(x: 3, y: 36, width: 752, height: 942)
private let right = CGRect(x: 758, y: 36, width: 751, height: 942)
private let parked = CGRect(x: 1511, y: 950, width: 1476, height: 942)

/// A window server with a clock of its own.
@MainActor private final class FakeServer {
    struct Window {
        var frame: CGRect
        var isOnScreen = true
        var layer = 0
        var owner = "App"
    }

    /// Front to back.
    var windows: [(id: UInt32, window: Window)] = []
    var displays = [display]
    var now = ContinuousClock.now
    var takes = Duration.microseconds(500)
    var isAnswering = true
    var breaksRow: UInt32?
    private(set) var asked: [[UInt32]] = []

    init(_ windows: [UInt32: CGRect]) {
        for (id, frame) in windows.sorted(by: { $0.key < $1.key }) { self[id] = Window(frame: frame) }
    }
    subscript(_ id: UInt32) -> Window? {
        get { windows.first { $0.id == id }?.window }
        set {
            let index = windows.firstIndex { $0.id == id }
            switch (index, newValue) {
                case (let index?, let new?): windows[index].window = new
                case (let index?, nil): windows.remove(at: index)
                case (nil, let new?): windows.append((id, new))
                case (nil, nil): break
            }
        }
    }

    private func row(_ id: UInt32, _ window: Window) -> [String: Any] {
        var row: [String: Any] = [
            kCGWindowNumber as String: Int(id), kCGWindowOwnerPID as String: 10, kCGWindowLayer as String: window.layer,
            kCGWindowBounds as String: window.frame.dictionaryRepresentation, kCGWindowOwnerName as String: window.owner,
        ]
        if window.isOnScreen { row[kCGWindowIsOnscreen as String] = true } // Left out otherwise, as the real one does
        if breaksRow == id { row[kCGWindowBounds as String] = nil }
        return row
    }
    var source: WindowListSource {
        WindowListSource(
            onScreen: {
                self.now += self.takes
                return self.isAnswering ? self.windows.filter(\.window.isOnScreen).map { self.row($0.id, $0.window) } : nil
            },
            only: { ids in
                self.now += self.takes
                self.asked.append(ids)
                return self.isAnswering ? ids.compactMap { id in self[id].map { self.row(id, $0) } } : nil
            },
            displays: { self.displays },
            now: { self.now },
        )
    }
}

extension SeenReading {
    fileprivate var isMissionControl: Bool { self == .unusable(.missionControl) }
}

@Suite @MainActor
struct SeenWindowsTest {
    // MARK: - Answers per window

    @Test func bothWaysGiveTheSameFourAnswers() {
        let server = FakeServer([5: left, 6: left, 7: right])
        server[6]?.isOnScreen = false // Minimized
        let sight = WindowSight(from: server.source)
        for reading in [sight.look(at: [5, 6, 8]), sight.lookAtAll(and: [5, 6, 8])] {
            let seen = reading.seenOrNil
            #expect(seen?[5] == .here(SeenWindow(id: 5, pid: 10, layer: 0, frame: left)))
            #expect(seen?[6] == .offScreen && seen?[8] == .gone && seen?[9] == .notAsked)
            #expect(seen?.displays == [display])
        }
        #expect(sight.look(at: [5]).seenOrNil?[7] == .notAsked)
        #expect(sight.lookAtAll().seenOrNil?.windows.map(\.id) == [5, 7]) // Front to back
    }

    @Test func aWindowThatClosedIsGoneAlsoIfItWasTheOnlyOneAsked() {
        let server = FakeServer([5: left, 7: right])
        let sight = WindowSight(from: server.source)
        server[5] = nil
        #expect(sight.look(at: [5]).seenOrNil?[5] == .gone)
        #expect(sight.look(at: []).seenOrNil?.windows == [])
        server.isAnswering = false
        #expect(sight.look(at: [5]) == .unusable(.noAnswer) && sight.lookAtAll(and: [5]) == .unusable(.noAnswer))
        server.isAnswering = true
        server.windows = [] // Not even the menu bar: nobody can say that window 5 is gone
        #expect(sight.look(at: [5]) == .unusable(.noAnswer) && sight.lookAtAll() == .unusable(.noAnswer))
    }

    /// Also of a window that isn't on screen, and asked for anew each time: an app can change the layer.
    @Test func aGlanceSaysWhichLayerAWindowIsOnNow() {
        let server = FakeServer([5: left])
        let sight = WindowSight(from: server.source)
        server[5]?.layer = 1000
        #expect(sight.glance(at: 5) == WindowGlance(layer: 1000, isOnScreen: true))
        server[5]?.isOnScreen = false
        server[5]?.layer = 0
        #expect(sight.glance(at: 5) == WindowGlance(layer: 0, isOnScreen: false) && sight.glance(at: 6) == nil)
        server.isAnswering = false
        #expect(sight.glance(at: 5) == nil)
        let above = [-1, 0, 3, 4, 8, 25, 100, 101, 103, 1000].filter { WindowGlance(layer: $0, isOnScreen: true).isAboveAll }
        #expect(above == [4, 25, 100, 103, 1000])
    }

    @Test func oneBrokenRowMakesTheReadingUnusable() {
        let server = FakeServer([5: left, 7: right])
        server.breaksRow = 7
        let sight = WindowSight(from: server.source)
        #expect(sight.look(at: [5, 7]) == .unusable(.noAnswer) && sight.lookAtAll() == .unusable(.noAnswer))
        #expect(sight.look(at: [5]).seenOrNil != nil)
    }

    @Test func withoutDisplaysNothingIsJudged() {
        let server = FakeServer([5: left])
        server.displays = []
        #expect(WindowSight(from: server.source).look(at: [5]) == .unusable(.noDisplays))
        #expect(!parked.isParked(on: []) && !left.isParked(on: []))
    }

    @Test func thePauseIsAsLongAsTheLook() {
        let server = FakeServer([5: left])
        let sight = WindowSight(from: server.source)
        _ = sight.look(at: [5])
        #expect(sight.nextLook == server.now + .milliseconds(10))
        server.takes = .milliseconds(60)
        let start = server.now
        let seen = sight.look(at: [5]).seenOrNil
        #expect(seen?.at == start && seen?.took == .milliseconds(60) && sight.nextLook == server.now + .milliseconds(60))
    }

    // MARK: - Mission Control

    /// Every recorded window alone, at every recorded moment, from the first shrunken one until it rests.
    @Test func theRecordedBeginningIsRecognizedWithOneWindow() {
        for (index, window) in RecordedWindow.start.enumerated() {
            let server = FakeServer([1: window.parked])
            let sight = WindowSight(from: server.source)
            #expect(sight.look(at: [1]).seenOrNil != nil)
            let begin = server.now
            for step in window.steps {
                server.now = max(server.now, begin + .milliseconds(step.milliseconds))
                server[1]?.frame = step.frame
                #expect(sight.look(at: [1]).isMissionControl, "window \(index) \(step)")
            }
        }
    }

    /// The windows grow back in steps of a point. Until half a second after the last sign nothing is used, and then the
    /// sizes from before are still the known ones.
    @Test func theRecordedEndIsNotUsedEither() {
        let sizes = [CGSize(width: 820, height: 942), CGSize(width: 752, height: 942)]
        let server = FakeServer([1: CGRect(origin: RecordedWindow.end[0].parked.origin, size: sizes[0]), 2: CGRect(origin: RecordedWindow.end[1].parked.origin, size: sizes[1])])
        let sight = WindowSight(from: server.source)
        #expect(sight.lookAtAll().seenOrNil?.isProven == true)
        let begin = server.now
        for milliseconds in stride(from: 0, through: 480, by: 5) {
            server.now = max(server.now, begin + .milliseconds(milliseconds))
            for (index, window) in RecordedWindow.end.enumerated() { server[UInt32(index + 1)]?.frame = window.frame(at: milliseconds) }
            #expect(sight.look(at: [2], witnesses: [1]).isMissionControl, "\(milliseconds)")
        }
        server.now += .milliseconds(600)
        server[2]?.frame = CGRect(x: 757, y: 36, width: 752, height: 942)
        #expect(sight.look(at: [2], witnesses: [1]).seenOrNil?.isProven == true)
    }

    /// A window seen for the first time in the middle of it. The parked ones that are read along give it away.
    @Test func parkedWindowsAreReadAlong() {
        let recorded = RecordedWindow.start
        let server = FakeServer(Dictionary(uniqueKeysWithValues: recorded.indices.map { (UInt32($0 + 1), recorded[$0].parked) }))
        let ids = recorded.indices.map { UInt32($0 + 1) }
        let sight = WindowSight(from: server.source)
        _ = sight.look(at: Array(ids.dropFirst()))
        for (index, window) in recorded.enumerated() { server[UInt32(index + 1)]?.frame = window.frame(at: 200) }
        #expect(sight.look(at: [1], witnesses: ids).isMissionControl)
        #expect(server.asked.last == [1, 2, 3, 4]) // Three that are known, not itself
    }

    @Test func theBarIsASignInTheWholeList() {
        let server = FakeServer([5: left])
        let sight = WindowSight(from: server.source)
        #expect(sight.lookAtAll().seenOrNil?.isProven == true)
        let bar = FakeServer.Window(frame: CGRect(x: 0, y: 0, width: 1512, height: 60), layer: 20, owner: "WindowManager")
        server[90] = bar
        #expect(sight.lookAtAll().isMissionControl)
        server[90] = nil
        #expect(sight.look(at: [5]).isMissionControl) // Half a second more
        server.now += .milliseconds(500)
        #expect(sight.look(at: [5]).seenOrNil != nil)
        var others = [bar, bar, bar, bar]
        others[0].owner = "Other"
        others[1].layer = 0
        others[2].frame.size.height = 982
        others[3].frame.size.width = 700
        for other in others {
            server[90] = other
            #expect(sight.lookAtAll().seenOrNil != nil)
        }
    }

    @Test func otherChangesOfSizeAreNone() {
        let changes = [
            CGSize(width: 820, height: 942), // An app's smallest size
            CGSize(width: 500, height: 942), CGSize(width: 752, height: 470), // Another layout
            CGSize(width: 751, height: 941), CGSize(width: 900, height: 1100), CGSize(width: 500, height: 800),
        ]
        for size in changes {
            let server = FakeServer([5: left])
            let sight = WindowSight(from: server.source)
            _ = sight.look(at: [5])
            server[5]?.frame.size = size
            #expect(sight.look(at: [5]).seenOrNil != nil, "\(size)")
        }
    }

    /// From Maximize all to Grid: half as wide and half as high, and some apps are late.
    @Test func aWindowThatWasAskedForASizeProvesNothing() {
        let large = CGRect(x: 3, y: 36, width: 1506, height: 942), quarter = CGRect(x: 3, y: 36, width: 751, height: 469)
        let server = FakeServer([1: large, 2: large, 3: parked])
        let sight = WindowSight(from: server.source)
        _ = sight.lookAtAll()
        server[1]?.frame = quarter
        #expect(sight.look(at: [1, 2], resizing: [1, 2]).seenOrNil?.isProven == false)
        #expect(sight.look(at: [1, 2], witnesses: [3], resizing: [1, 2]).seenOrNil?.isProven == true)
        server[2]?.frame = quarter
        let seen = sight.look(at: [1, 2], witnesses: [3]).seenOrNil // They are at rest: now these are their sizes
        #expect(seen?[2] == .here(SeenWindow(id: 2, pid: 10, layer: 0, frame: quarter)))
        #expect(sight.look(at: [1]).seenOrNil?.isProven == true)
    }

    /// Learned in the middle of Mission Control, with nothing to compare it with.
    @Test func aSizeFromAnUnprovenReadingProvesNothing() {
        let server = FakeServer([1: RecordedWindow.start[1].frame(at: 410), 2: parked])
        let sight = WindowSight(from: server.source)
        #expect(sight.look(at: [1]).seenOrNil?.isProven == false)
        #expect(sight.look(at: [1]).seenOrNil?.isProven == false)
        server[1]?.frame = parked
        #expect(sight.look(at: [1]).seenOrNil?.isProven == false)
        #expect(sight.lookAtAll().seenOrNil?.isProven == true)
        #expect(sight.look(at: [1]).seenOrNil?.isProven == true)
    }

    /// Alone, a window that really became smaller in proportion can't be told from Mission Control. Its app can.
    @Test func itsAppIsAskedOnceItRests() {
        for answer in [CGSize(width: 376, height: 471), nil] {
            let server = FakeServer([5: left])
            let sight = WindowSight(from: server.source)
            func asked(after pause: Duration) -> [UInt32] {
                server.now += pause
                #expect(sight.look(at: [5]).isMissionControl)
                return sight.sizesToAsk
            }
            _ = sight.lookAtAll()
            server[5]?.frame.size = CGSize(width: 376, height: 471)
            #expect(asked(after: .zero) == [] && asked(after: .milliseconds(290)) == [])
            #expect(asked(after: .milliseconds(20)) == [5] && asked(after: .milliseconds(20)) == []) // Once
            #expect(asked(after: .seconds(2)) == [5]) // Unless nobody answered
            sight.appSays(5, answer)
            #expect(sight.look(at: [5]).seenOrNil?.isProven == (answer != nil))
        }
    }

    /// Seen on a real Mac: a program opened a window and made it smaller, and every reading was unusable from then on.
    @Test func oneSmallerWindowAmongOthersIsOnlyUnclearItself() {
        for answer in [CGSize(width: 376, height: 471), left.size, nil] {
            let server = FakeServer([1: left, 2: right, 3: parked, 5: left])
            let sight = WindowSight(from: server.source)
            _ = sight.lookAtAll()
            let small = CGRect(x: 3, y: 36, width: 376, height: 471)
            server[5]?.frame = small
            let seen = sight.look(at: [5, 1], witnesses: [2, 3]).seenOrNil
            #expect(seen?[5] == .unclear && seen?[1] == .here(SeenWindow(id: 1, pid: 10, layer: 0, frame: left)) && seen?.isProven == true)
            #expect(sight.lookAtAll().seenOrNil?[5] == .unclear)
            server.now += .milliseconds(310)
            _ = sight.lookAtAll()
            #expect(sight.sizesToAsk == [5])
            sight.appSays(5, answer)
            #expect(sight.lookAtAll().seenOrNil?[5] == .here(SeenWindow(id: 5, pid: 10, layer: 0, frame: small)))
        }
    }

    /// In the recording one window kept its size. It must not vouch for the others.
    @Test func aWindowThatStaysAsItIsDoesNotHideMissionControl() {
        let recorded = RecordedWindow.start[3]
        let server = FakeServer([1: recorded.parked, 2: CGRect(x: 1511, y: 930, width: 740, height: 770)])
        let sight = WindowSight(from: server.source)
        _ = sight.lookAtAll()
        server[1]?.frame = recorded.frame(at: 0)
        #expect(sight.look(at: [1], witnesses: [2]).isMissionControl)
    }

    @Test func appsThatInsistOnTheirOldSizeMeanMissionControl() {
        let ids: [UInt32] = [1, 2, 3, 4]
        let server = FakeServer(Dictionary(uniqueKeysWithValues: ids.map { ($0, left) }))
        let sight = WindowSight(from: server.source)
        _ = sight.lookAtAll()
        for id in ids { server[id]?.frame.size = CGSize(width: 376, height: 471) }
        _ = sight.look(at: ids)
        server.now += .milliseconds(310)
        _ = sight.look(at: ids)
        #expect(sight.sizesToAsk == ids)
        for id in ids { sight.appSays(id, left.size) }
        server.now += .seconds(10)
        #expect(sight.look(at: ids).isMissionControl)
        for id in ids { server[id]?.frame = left }
        #expect(sight.look(at: ids).isMissionControl) // Less than half a second since the last sign
        server.now += .seconds(1)
        #expect(sight.look(at: ids).seenOrNil?.isProven == true)
    }

    /// To the Dock, or behind a native fullscreen Space, while everything is small. Nobody asks for its size any more, and
    /// the looks end.
    @Test func aSmallWindowThatLeavesTheScreenIsNoSuspect() {
        let server = FakeServer([5: left, 7: right])
        let sight = WindowSight(from: server.source)
        _ = sight.lookAtAll()
        for id in [5, 7] as [UInt32] { server[id]?.frame.size = CGSize(width: 376, height: 471) }
        _ = sight.look(at: [5, 7])
        server.now += .milliseconds(310)
        _ = sight.look(at: [5, 7])
        #expect(sight.sizesToAsk == [5, 7])
        sight.appSays(5, left.size)
        for id in [5, 7] as [UInt32] { server[id]?.isOnScreen = false }
        _ = sight.look(at: [5, 7])
        #expect(!sight.hasSuspects)
        server.now += .seconds(3)
        #expect(sight.look(at: [5, 7]).seenOrNil?[5] == .offScreen && sight.sizesToAsk == [])
        // One that has closed, and that nobody asks for since
        for id in [5, 7] as [UInt32] { server[id]?.isOnScreen = true }
        _ = sight.look(at: [5, 7])
        #expect(sight.hasSuspects)
        sight.keepSuspects(among: [])
        #expect(!sight.hasSuspects)
    }

    @Test func aWindowOfOnePointIsNoSign() {
        let server = FakeServer([5: left])
        let sight = WindowSight(from: server.source)
        _ = sight.look(at: [5])
        server[5]?.frame.size = CGSize(width: 1, height: 1)
        #expect(sight.look(at: [5]).seenOrNil != nil)
    }

    // MARK: - Places

    @Test func inPlaceAllowsThreePointsSidewaysAndTwelveVertically() {
        #expect(left.isInPlace(left))
        for (dx, dy, isIn) in [(3, 12, true), (-3, -12, true), (4, 0, false), (-4, 0, false), (0, 13, false), (0, -13, false)] as [(CGFloat, CGFloat, Bool)] {
            #expect(left.offsetBy(dx: dx, dy: dy).isInPlace(left) == isIn)
            #expect(CGRect(x: 3, y: 36, width: 752 + dx, height: 942 + dy).isInPlace(left) == isIn)
        }
    }

    @Test func theWantedSizeCountsAlsoAfterTheAppNamedAnother() {
        let took = CGSize(width: 1476, height: 942)
        #expect(left.isInPlace(left, orTook: took)) // It was only late
        #expect(CGRect(origin: left.origin, size: took).isInPlace(left, orTook: took))
        #expect(!CGRect(origin: left.origin, size: took).isInPlace(left))
        #expect(!CGRect(origin: right.origin, size: took).isInPlace(left, orTook: took))
    }

    @Test func parkedMeansAtMostTwoPointsVisibleOnAnyDisplay() {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: left.size) }
        #expect(at(1511, 950).isParked(on: [display]) && at(1510, 40).isParked(on: [display]))
        #expect(at(40, 980).isParked(on: [display]) && at(-750, 40).isParked(on: [display]) && at(4000, 4000).isParked(on: [display]))
        #expect(!at(1509, 950).isParked(on: [display]) && !at(1480, 940).isParked(on: [display]) && !left.isParked(on: [display]))
        // Out of the way on one display and in full view on the next
        let second = display.offsetBy(dx: 1512, dy: 0)
        #expect(!at(1511, 950).isParked(on: [display, second]) && at(1511, 981).isParked(on: [display, second]))
    }
}
