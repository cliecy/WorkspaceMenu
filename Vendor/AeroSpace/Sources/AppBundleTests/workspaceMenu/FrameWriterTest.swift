@testable import AppBundle
import AppKit
import Common
import Testing

/// Follows AppKit: the attribute counts at the moment a write is handled, a write of 5 points or more slides while it
/// is on, and a later write doesn't stop a slide.
private final class SlidingApp: FrameTarget {
    var animates: Bool
    var frame: Rect
    /// Slides that moved the window. One that only changes its size in place is let through.
    var slides = 0
    var smallestWidth: CGFloat = 0
    var ignoresFirstPosition = false
    var calls: [String] = []
    /// Requests are still handled in order, but the answer doesn't come in time.
    var isAnswering = true
    /// Runs before the app handles a request, with the number of requests before it.
    var before: (Int, String) -> Void = { _, _ in }

    init(animates: Bool, frame: Rect = parked) {
        self.animates = animates
        self.frame = frame
    }

    private func handle(_ call: String) {
        before(calls.count, call)
        calls.append(call)
    }

    func readAnimates() -> Bool? { handle("on?"); return isAnswering ? animates : nil }
    func setAnimates(_ value: Bool) -> Bool { handle(value ? "on" : "off"); animates = value; return isAnswering }
    func readFrame() -> Rect? { handle("frame?"); return isAnswering ? frame : nil }
    func setSize(_ size: CGSize) -> Bool {
        handle("size")
        frame = Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: max(size.width, smallestWidth), height: size.height)
        return isAnswering
    }
    func setTopLeft(_ topLeft: Point) {
        handle("position")
        if ignoresFirstPosition { ignoresFirstPosition = false; return }
        if animates && max(abs(frame.minX - topLeft.x), abs(frame.minY - topLeft.y)) >= 5 { slides += 1 }
        frame = Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: frame.width, height: frame.height)
    }
}

private let parked = Rect(topLeftX: 1511, topLeftY: 950, width: 1506, height: 942)
private let place = Point(x: 3, y: 36)
private let size = CGSize(width: 1506, height: 942)
private let otherSize = CGSize(width: 750, height: 942)

@Suite
struct FrameWriterTest {
    private let writer = FrameWriter()
    private let job = RunLoopJob(.cancellable)

    @Test func anAppWithoutTheAttributeGetsTheSameRequestsAsBefore() throws {
        let app = SlidingApp(animates: false)
        var moved = false
        try writer.write(to: app, place, size, job, moved: { moved = true })
        #expect(app.calls == ["on?", "size", "position", "size"])
        #expect(moved && !app.animates && app.frame.topLeftCorner == place)
        app.calls = []
        try writer.write(to: app, Point(x: 1511, y: 950), nil, job) // Parking
        #expect(app.calls == ["on?", "position"])
    }

    @Test func thePositionFollowsOffAtOnceAndTheSizeComesAfterIt() throws {
        let app = SlidingApp(animates: true)
        try writer.write(to: app, place, size, job)
        #expect(app.calls == ["on?", "frame?", "off", "position", "size", "on"])
        #expect(app.slides == 0 && app.animates && app.frame.topLeftCorner == place)

        app.calls = []
        try writer.write(to: app, Point(x: 1511, y: 950), nil, job)
        #expect(app.calls == ["on?", "frame?", "off", "position", "on"])

        app.calls = []
        try writer.write(to: app, place, otherSize, job)
        #expect(app.calls == ["on?", "frame?", "off", "position", "size", "frame?", "on"])
        #expect(app.slides == 0 && app.animates && app.frame.width == otherSize.width)
    }

    /// Another program switches it on again before any one of our requests. Only the gap right before the position
    /// can't be closed from outside the app.
    @Test(arguments: [size, otherSize], 0 ..< 8)
    func anotherProgramSwitchesItOnAgain(_ size: CGSize, _ index: Int) throws {
        let app = SlidingApp(animates: true)
        var isTheOpenGap = false
        app.before = { count, call in
            guard count == index else { return }
            app.animates = true
            isTheOpenGap = call == "position"
        }
        try writer.write(to: app, place, size, job)
        #expect(app.slides == 0 || isTheOpenGap)
        #expect(app.animates && app.frame.topLeftCorner == place && app.frame.width == size.width)
    }

    @Test func aWindowInPlaceIsLeftAlone() throws {
        let app = SlidingApp(animates: true, frame: Rect(topLeftX: 3.4, topLeftY: 36, width: 1506, height: 942))
        var moved = false
        try writer.write(to: app, place, size, job, moved: { moved = true })
        #expect(app.calls == ["on?", "frame?"] && moved && app.animates)
    }

    @Test func aCanceledWriteSwitchesItOnAgain() throws {
        for index in 0 ..< 8 {
            let app = SlidingApp(animates: true), job = RunLoopJob(.cancellable)
            app.before = { count, _ in if count == index { job.cancel() } }
            try? writer.write(to: app, place, otherSize, job)
            #expect(app.animates, "\(index)")
            #expect(app.calls.count { $0 == "off" } == 0 || app.calls.last == "on")
        }
    }

    /// It handles "off" and "on" only after we stopped waiting for the answers.
    @Test func anAppThatAnswersTooLateDoesNotSlideAndEndsWithTheAttributeOn() throws {
        let app = SlidingApp(animates: true)
        try writer.write(to: app, place, size, job)
        app.isAnswering = false
        app.calls = []
        try writer.write(to: app, Point(x: 1511, y: 950), otherSize, job)
        // Not asked for its frame: each unanswered request takes a second
        #expect(app.calls == ["on?", "off", "position", "size", "on"])
        #expect(app.slides == 0 && app.animates)
    }

    @Test func anUnansweredOnIsMadeUpFor() throws {
        let app = SlidingApp(animates: true)
        app.before = { _, call in if call == "on" { app.isAnswering = false } }
        try writer.write(to: app, place, size, job)
        app.before = { _, _ in }
        app.animates = false // It got lost
        app.isAnswering = true
        app.calls = []
        var moved = false
        try writer.write(to: app, place, size, job, moved: { moved = true }) // Even though the window is in place
        #expect(app.calls.last == "on" && app.animates && moved)
        // And only once: from now on the attribute is the other programs' again
        app.animates = false
        try writer.write(to: app, Point(x: 1511, y: 950), nil, job)
        #expect(!app.animates)
    }

    @Test func theAppCountsAsMovedOnceItHasItsSizeToo() throws {
        let app = SlidingApp(animates: true)
        var atMoved: [[String]] = []
        try writer.write(to: app, place, otherSize, job, moved: { atMoved.append(app.calls) })
        #expect(atMoved == [["on?", "frame?", "off", "position", "size", "frame?"]])
        // With the right size already, the position is all there is to wait for
        app.frame = Rect(topLeftX: 1511, topLeftY: 950, width: otherSize.width, height: otherSize.height)
        app.calls = []
        atMoved = []
        try writer.write(to: app, place, otherSize, job, moved: { atMoved.append(app.calls) })
        #expect(atMoved == [["on?", "frame?", "off", "position"]])
    }

    @Test func aPositionThatOnlyFitsTheNewSizeIsSentAgain() throws {
        let app = SlidingApp(animates: true)
        app.ignoresFirstPosition = true
        try writer.write(to: app, place, otherSize, job)
        #expect(app.calls == ["on?", "frame?", "off", "position", "size", "frame?", "off", "position", "on"])
        #expect(app.frame.topLeftCorner == place && app.slides == 0)
    }

    // MARK: - An app that refuses the size

    private func request(_ size: CGSize = otherSize, display: CGFloat = 1512, layout: String = "tiles") -> SizeRequest {
        SizeRequest(window: OpaqueWindowId(1), topLeft: place, size: size,
                    display: CGRect(x: 0, y: 0, width: display, height: 982), layout: layout)
    }
    private func show(_ app: SlidingApp, _ request: SizeRequest) throws -> [String] {
        app.calls = []
        try writer.write(to: app, place, request.size, job, request: request)
        return app.calls
    }
    private func park(_ app: SlidingApp) throws { try writer.write(to: app, Point(x: 1511, y: 981), nil, job) }

    @Test func aRefusedSizeIsNotSentAgain() throws {
        let app = SlidingApp(animates: true)
        app.smallestWidth = 820
        #expect(try show(app, request()).contains("size"))
        #expect(try show(app, request()) == ["on?", "frame?", "off", "size", "frame?", "on"]) // Once more, to be sure
        #expect(try show(app, request()) == ["on?", "frame?"])
        try park(app)
        var moved = false
        app.calls = []
        try writer.write(to: app, place, otherSize, job, request: request(), moved: { moved = true })
        #expect(app.calls == ["on?", "frame?", "off", "position", "on"] && moved)
        #expect(app.frame.topLeftCorner == place && app.slides == 0)
    }

    @Test func aRefusedSizeIsForgottenWhenAnythingAboutItChanges() throws {
        let narrower = request(CGSize(width: 700, height: 942))
        for changed in [narrower, request(display: 1920), request(layout: "accordion")] {
            let app = SlidingApp(animates: true)
            app.smallestWidth = 820
            for _ in 0 ..< 3 { _ = try show(app, request()) }
            #expect(try show(app, request()) == ["on?", "frame?"])
            #expect(try show(app, changed).contains("size"))
            #expect(try show(app, request()).contains("size")) // Only the last request counts
        }
        // Something else changed its size, or it takes smaller ones now
        let app = SlidingApp(animates: true)
        app.smallestWidth = 820
        for _ in 0 ..< 3 { _ = try show(app, request()) }
        app.frame.width = 900
        app.smallestWidth = 0
        #expect(try show(app, request()).contains("size") && app.frame.width == otherSize.width)
    }

    /// A window that took the size and was then stretched back to an earlier one hasn't refused anything.
    @Test func aWindowThatTookTheSizeAlwaysGetsItBack() throws {
        let app = SlidingApp(animates: true)
        for _ in 0 ..< 4 {
            app.frame = Rect(topLeftX: place.x, topLeftY: place.y, width: 1506, height: 942)
            _ = try show(app, request())
            #expect(app.frame.width == otherSize.width)
        }
    }

    @Test func aSizeNobodyAnsweredIsNotRefused() throws {
        let app = SlidingApp(animates: true)
        app.smallestWidth = 820
        for _ in 0 ..< 3 {
            app.before = { _, call in app.isAnswering = call != "size" }
            #expect(try show(app, request()).contains("size"))
        }
    }

    @Test func anAppThatNeverAnswersIsNeverSwitchedOn() throws {
        let app = SlidingApp(animates: false)
        app.isAnswering = false
        try writer.write(to: app, place, size, job)
        #expect(app.calls == ["on?", "size", "position", "size"])
    }
}
