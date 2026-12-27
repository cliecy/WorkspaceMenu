@testable import AppBundle
import AppKit
import Common
import Testing

private final class News: @unchecked Sendable {
    var all: [WriteNews] = []
    func of(_ number: Int) -> [WriteNews.What] { all.filter { $0.number == number }.map(\.what) }
    func ends(_ number: Int) -> [WriteEnd] {
        of(number).compactMap { if case .ended(let end, _) = $0 { end } else { nil } }
    }
    func before(_ number: Int) -> CGRect? {
        of(number).lazy.compactMap { if case .ended(_, let before) = $0 { before } else { nil } }.first
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

private let parked = CGRect(x: 1511, y: 950, width: 1506, height: 942)
private let corner = WantedFrame(topLeft: Point(x: 1511, y: 950), size: nil)
private let home = WantedFrame(topLeft: Point(x: 3, y: 36), size: nil)
private let half = WantedFrame(topLeft: Point(x: 3, y: 36), size: CGSize(width: 752, height: 942))
private let otherHalf = WantedFrame(topLeft: Point(x: 758, y: 36), size: CGSize(width: 752, height: 942))
private func rect(_ frame: WantedFrame) -> CGRect { CGRect(origin: frame.topLeft!.asCGPoint, size: frame.size ?? parked.size) }
private func windows(_ count: UInt32) -> [UInt32: CGRect] { Dictionary(uniqueKeysWithValues: (1 ... count).map { ($0, parked) }) }

private struct World {
    let clock = FakeClock()
    let news = News()
    let app: FakeWriterApp
    let writer: AppWriter
    let isAssisted = Box(false)

    init(flag: Bool, windows count: UInt32 = 3, takes: Duration = .microseconds(200)) {
        app = FakeWriterApp(clock, flag: flag, windows: windows(count))
        app.takes = { _ in takes }
        writer = AppWriter(app: app, thread: clock, isAssisted: { [isAssisted] in isAssisted.value }, news: { [news] in news.all.append($0) })
        clock.pass(.seconds(3)) // Registering the windows is over
        app.forgetHistory()
    }

    /// The requests for what `body` asks, without giving the flag back.
    func requests(_ body: () -> Void) -> [String] {
        app.forgetHistory()
        body()
        clock.pass(.milliseconds(200))
        return app.requests.map(\.name)
    }
    func changes(_ body: () -> Void) -> [String] { requests(body).filter { !$0.hasSuffix("?") } }
    /// When the app handled the first request with that name.
    func time(_ name: String, since start: ContinuousClock.Instant) -> Duration? {
        app.handled.first { $0.name == name }.map { $0.at - start }
    }
}

@Suite
struct AppWriterTest {
    // MARK: - The order of requests

    @Test func aSlowPairNeedsLeadButStillChecksEveryMove() {
        let world = World(flag: false, takes: .milliseconds(5))
        #expect(!world.writer.needsLead(for: .milliseconds(8)))
        for frame in [home, corner] {
            #expect(world.requests { world.writer.ask(1, frame) } == ["on?", "position1"])
        }
        #expect(world.writer.needsLead(for: .milliseconds(8)))
        #expect(!world.writer.needsLead(for: .milliseconds(16)))
        world.app.takes = { _ in .milliseconds(1) }
        #expect(world.requests { world.writer.ask(1, home) } == ["on?", "position1"])
        #expect(!world.writer.needsLead(for: .milliseconds(8)))
    }

    @Test func slowMovesCountEvenWhenFlagQueriesAreFast() {
        let world = World(flag: false)
        world.app.takes = { $0 == "position1" ? .milliseconds(40) : .milliseconds(1) }
        for frame in [home, corner, home] {
            #expect(!world.writer.needsLead(for: .milliseconds(16)))
            #expect(world.requests { world.writer.ask(1, frame) } == ["on?", "position1"])
        }
        #expect(world.writer.needsLead(for: .milliseconds(16)))
        #expect(world.writer.needsLead(for: .milliseconds(32)))
        #expect(!world.writer.needsLead(for: .milliseconds(50)))
        world.app.takes = { _ in .milliseconds(1) }
        #expect(world.requests { world.writer.ask(1, corner) } == ["on?", "position1"])
        #expect(!world.writer.needsLead(for: .milliseconds(16)))
    }

    /// An in-flight hint only opens one opportunity to replace a pending
    /// move. Neither the request nor its flag check is satisfied by the hint.
    @Test(arguments: [false, true])
    func returningToAnUnconfirmedPosition(_ changeAgain: Bool) {
        let world = World(flag: false)
        let writer = world.writer
        var seen = false
        world.app.onRequest = { name in
            guard name == "position1", !seen else { return }
            seen = true
            #expect(!writer.repeatsPosition(1))
            writer.ask(1, corner)
            #expect(!writer.repeatsPosition(1))
            writer.ask(1, home)
            #expect(writer.repeatsPosition(1))
            #expect(!writer.repeatsPosition(2))
            if changeAgain { writer.ask(1, corner) }
        }
        #expect(world.requests { writer.ask(1, home) } == ["on?", "position1", "on?", "position1"])
        #expect(seen && world.app.frames[1] == rect(changeAgain ? corner : home))
        #expect(world.news.all.count { $0.what == .placed } == 1)
        #expect(!writer.repeatsPosition(1))
    }

    @Test func anUnconfirmedHintIsOnlyForPendingPureMoves() {
        let world = World(flag: false)
        let writer = world.writer
        var seen = false
        world.app.onRequest = { name in
            guard name == "position1", !seen else { return }
            seen = true
            writer.ask(1, corner)
            writer.ask(1, home, wantsFrameBefore: true)
            #expect(!writer.repeatsPosition(1))
            writer.ask(1, half)
            #expect(!writer.repeatsPosition(1))
            writer.ask(1, home, canWait: .size)
            #expect(!writer.repeatsPosition(1))
            writer.ask(1, home)
            #expect(writer.repeatsPosition(1))
            writer.withdraw(1)
            writer.ask(1, home)
            #expect(!writer.repeatsPosition(1))
        }
        #expect(world.requests { writer.ask(1, home) } == ["on?", "position1", "on?", "position1"])
        #expect(seen && world.app.frames[1] == rect(home))
    }

    @Test func aFailedMoveDropsItsHintBeforeTheReadBack() {
        let world = World(flag: false)
        let writer = world.writer
        var read = false
        world.app.fault = { !read && $0 == "position1" ? .refused : nil }
        world.app.onRequest = { name in
            if name == "position1" && !read {
                writer.ask(1, corner)
                writer.ask(1, home)
                #expect(writer.repeatsPosition(1))
            } else if name == "frame1?" {
                read = true
                #expect(!writer.repeatsPosition(1))
            }
        }
        #expect(world.requests { writer.ask(1, home) } == ["on?", "position1", "frame1?", "on?", "position1"])
        #expect(read && world.app.frames[1] == rect(home))
    }

    @Test func thePositionIsTheSecondRequest() {
        let on = World(flag: true), off = World(flag: false)
        #expect(on.requests { on.writer.ask(1, home) } == ["off", "position1"])
        // When it hasn't said for a while that its flag is on, it is asked first
        on.clock.pass(AppWriter.expectsFlag)
        #expect(on.requests { on.writer.ask(1, corner) } == ["on?", "off", "position1"])
        #expect(on.requests { on.writer.ask(1, half) } == ["off", "position1", "off", "size1", "frame1?"])
        #expect(off.requests { off.writer.ask(1, home) } == ["on?", "position1"])
        #expect(off.requests { off.writer.ask(1, corner, wantsFrameBefore: true) } == ["frame1?", "on?", "position1"])
        #expect(off.requests { off.writer.ask(1, half) } == ["on?", "position1", "on?", "size1", "frame1?"])
        #expect(off.app.frames[1] == rect(half) && on.app.slides == 0)
    }

    @Test func positionsThenTheRaiseThenSizes() {
        for flag in [false, true] {
            let world = World(flag: flag)
            let sent = world.changes {
                world.writer.ask(1, otherHalf)
                world.writer.ask(2, half, isFocused: true)
                world.writer.raise(2)
                world.writer.ask(3, corner)
            }
            #expect(sent.filter { $0 != "off" } == ["position2", "position1", "position3", "raise2", "size2", "size1"])
            #expect(world.app.front == 2)
        }
    }

    /// J's keysLate-30403: an app of 100 ms, two hidden windows that get another size, and then a window that somebody waits for.
    /// Whenever it comes, at most what the app is at work on goes before it, and what each write asks right before its position.
    @Test(arguments: [AppWriter.Waiting.size, .all]) func whatNobodySeesGivesWay(_ waiting: AppWriter.Waiting) {
        for index in 0 ... 14 {
            let world = World(flag: true, takes: .milliseconds(100))
            var hasMoved = false
            world.app.onRequest = { [app = world.app, writer = world.writer] name in
                if name == "frame1?", !hasMoved { // It has moved with its new size, as many do in the corner
                    hasMoved = true
                    app.move(1, to: app.frames[1]!.offsetBy(dx: 40, dy: 0))
                }
                if app.requests.count == index { writer.ask(3, home, isFocused: true) }
            }
            world.writer.ask(1, WantedFrame(topLeft: corner.topLeft, size: half.size), canWait: waiting)
            world.writer.ask(2, WantedFrame(topLeft: corner.topLeft, size: half.size), canWait: waiting)
            world.clock.pass(.seconds(10))
            let before = index
            guard world.app.frames[3]?.origin != parked.origin else { continue } // It was done before
            let after = world.app.requests.map(\.name).dropFirst(before)
            #expect(after.prefix { $0 != "position3" }.count <= 3, "\(index): \(world.app.requests.map(\.name))")
            #expect(world.app.frames[1]?.size == half.size && world.app.frames[2]?.size == half.size && world.app.frames[3]?.origin == rect(home).origin)
            #expect(Set(world.news.all.map(\.number)).allSatisfy { world.news.ends($0).count == 1 })
        }
    }

    /// Waiting sizes come in the end, each window whole before the next, and they hold no other job up.
    @Test func whatNobodySeesComesLast() {
        let world = World(flag: false)
        let sent = world.changes {
            world.writer.ask(1, WantedFrame(topLeft: corner.topLeft, size: half.size), canWait: .all)
            world.writer.ask(2, half)
            world.writer.raise(2)
        }
        #expect(sent == ["position2", "raise2", "size2", "position1", "size1"])
    }

    /// J's oldOverNew-60402: a refresh has begun with its questions.
    @Test func aMoveGoesBetweenTwoQuestions() {
        let world = World(flag: false, takes: .milliseconds(70))
        world.clock.run { [writer = world.writer, app = world.app] in
            for id in 1 ... 3 as ClosedRange<UInt32> {
                writer.letPass()
                _ = app.readFrame(id, limit: .seconds(1))
                if id == 1 { writer.ask(2, home); writer.ask(3, half, canWait: .all) }
            }
        }
        world.clock.pass(.seconds(3))
        let names = world.app.requests.map(\.name).filter { $0 != "on?" }
        #expect(names.prefix(4) == ["frame1?", "position2", "frame2?", "frame3?"], "\(names)")
        #expect(world.app.frames[3] == rect(half) && world.news.all.count { if case .ended = $0.what { true } else { false } } == 2)
    }

    /// J's writes-60415: an app that stands 30 points lower than asked and refuses its size says so once, and that is what counts.
    @Test func anAppWithAPlaceAndASizeOfItsOwnIsAskedTwice() {
        let world = World(flag: false)
        world.app.fault = { $0 == "size1" ? .refused : nil }
        world.app.move(1, to: CGRect(x: 100, y: 100, width: 300, height: 300))
        world.app.onRequest = { [app = world.app] in
            if $0 == "frame1?" { app.move(1, to: CGRect(origin: rect(half).offsetBy(dx: 0, dy: 30).origin, size: CGSize(width: 300, height: 300))) }
        }
        var number = 0
        let sent = world.changes { number = world.writer.ask(1, half) }
        #expect(sent == ["position1", "size1", "position1", "size1"], "\(sent)")
        #expect(world.news.ends(number) == [.taken(frame: CGRect(x: 3, y: 66, width: 300, height: 300))])
    }

    @Test func aNewerFrameTakesTheOldPlaceInTheQueue() {
        let world = World(flag: false)
        let sent = world.changes {
            world.writer.ask(1, half)
            world.writer.ask(2, home)
            world.writer.ask(1, otherHalf)
        }
        #expect(sent == ["position1", "position2", "size1"])
        #expect(world.app.positions.first?.topLeft == rect(otherHalf).origin)
    }

    /// The frame that is wanted when the position goes out counts, not the one from when the app was asked for its flag.
    @Test(arguments: 0 ..< 2) func theNewestFrameIsSentWheneverItComes(_ index: Int) {
        let world = World(flag: true)
        world.app.onRequest = { [app = world.app, writer = world.writer] _ in
            if app.requests.count == index { writer.ask(1, otherHalf) }
        }
        let sent = world.changes { world.writer.ask(1, home) }
        #expect(sent.filter { $0 == "position1" }.count == (index == 1 ? 2 : 1), "\(sent)")
        #expect(world.app.frames[1] == rect(otherHalf) && world.app.slides == 0)
    }

    @Test func aPositionThatOnlyFitsTheNewSizeIsSentAgain() {
        let world = World(flag: true)
        world.app.onRequest = { [app = world.app] in if $0 == "size1" { app.move(1, to: parked.offsetBy(dx: -1508, dy: -950)) } }
        #expect(world.changes { world.writer.ask(1, half) } == ["off", "position1", "off", "size1", "off", "position1"])
        #expect(world.app.frames[1] == rect(half))
    }

    // MARK: - What it doesn't remember (W1)

    @Test func onlyAnOpenRequestIsJoined() {
        let world = World(flag: true)
        var first = 0
        let changes = world.changes {
            first = world.writer.ask(1, half)
            #expect(world.writer.ask(1, half) == first)
        }
        #expect(changes == ["off", "position1", "off", "size1"])
        #expect(world.news.of(first) == [.placed, .ended(.taken(frame: rect(half)))])
        world.app.move(1, to: parked)
        var second = 0
        #expect(world.changes { second = world.writer.ask(1, half) } == ["off", "position1", "off", "size1"] && second != first)
        // Pulled out of the corner by macOS
        _ = world.changes { world.writer.ask(1, corner) }
        world.app.move(1, to: rect(half))
        #expect(world.changes { world.writer.ask(1, corner) } == ["off", "position1"])
        #expect(world.app.frames[1]?.origin == parked.origin)
    }

    /// It is asked for twice at most, because the first time can be too early (`aSizeCutAtTheOldDisplayIsSentAgainAtOnce`).
    @Test func aRefusedSizeIsReportedEachTimeAndLeftToWhoeverAsks() {
        let world = World(flag: false)
        world.app.smallestSize = CGSize(width: 820, height: 0)
        let took = CGRect(x: 3, y: 36, width: 820, height: 942)
        for _ in 0 ..< 3 {
            var number = 0
            #expect(world.changes { number = world.writer.ask(1, half) } == ["position1", "size1", "size1"])
            #expect(world.news.of(number) == [.placed, .ended(.taken(frame: took))])
        }
    }

    // MARK: - From one display to another

    private static let large = CGRect(x: 0, y: 0, width: 1920, height: 1080), builtIn = CGRect(x: 190, y: 1080, width: 1512, height: 982)
    /// As recorded: right half of the large display.
    private static let slot = WantedFrame(topLeft: Point(x: 961, y: 33), size: CGSize(width: 955, height: 1043))

    /// The window's old place, and the size it has then.
    private func twoDisplays(from old: CGRect, cutFor time: Duration, count: UInt32 = 1) -> World {
        let world = World(flag: true, windows: count, takes: .milliseconds(1))
        world.app.displays = [Self.large, Self.builtIn]
        world.app.staysOnOldDisplay = time
        for window in 1 ... count { world.app.move(window, to: old) }
        return world
    }

    /// In sight on the built-in display, or parked in its corner.
    @Test(arguments: [CGRect(x: 193, y: 1113, width: 1506, height: 942), CGRect(x: 1701, y: 2030, width: 752, height: 942)])
    func aSizeCutAtTheOldDisplayIsSentAgainAtOnce(_ old: CGRect) {
        let world = twoDisplays(from: old, cutFor: .milliseconds(3))
        var number = 0
        let start = world.clock.now
        #expect(world.requests { number = world.writer.ask(1, Self.slot) } ==
            ["off", "position1", "off", "size1", "frame1?", "off", "size1", "frame1?"])
        #expect(world.news.of(number) == [.placed, .ended(.taken(frame: rect(Self.slot)))])
        #expect(world.app.handled.last.map { $0.at - start } == .milliseconds(8)) // No waiting in between
        // At home on that display a new size needs no second request
        let left = WantedFrame(topLeft: Point(x: 3, y: 33), size: CGSize(width: 800, height: 1043))
        #expect(world.changes { world.writer.ask(1, left) } == ["off", "position1", "off", "size1"])
    }

    /// Still cut the second time: no third request, and the answer says what it really is. The next one gets it right.
    @Test func aSizeIsNeverSentMoreThanTwice() {
        let world = twoDisplays(from: CGRect(x: 1701, y: 2030, width: 752, height: 942), cutFor: .milliseconds(30))
        var number = 0
        #expect(world.changes { number = world.writer.ask(1, Self.slot) } == ["off", "position1", "off", "size1", "off", "size1"])
        #expect(world.news.ends(number) == [.taken(frame: CGRect(x: 961, y: 33, width: 741, height: 1043))])
        #expect(world.changes { number = world.writer.ask(1, Self.slot) } == ["off", "position1", "off", "size1"])
        #expect(world.news.ends(number) == [.taken(frame: rect(Self.slot))])
    }

    /// A switch on one display, sizes unchanged: nobody asks for a size, and nothing is read.
    @Test func anUnchangedSizeCostsNoRequest() {
        let world = twoDisplays(from: CGRect(x: 1919, y: 1048, width: 955, height: 1043), cutFor: .milliseconds(3))
        #expect(world.requests { world.writer.ask(1, WantedFrame(topLeft: Self.slot.topLeft, size: nil)) } == ["off", "position1"])
    }

    /// The second request waits for the other windows' first ones, and a newer frame takes its place.
    @Test func theSecondRequestIsNoSpecialCaseInTheQueue() {
        let old = CGRect(x: 1701, y: 2030, width: 752, height: 942)
        let world = twoDisplays(from: old, cutFor: .milliseconds(5), count: 2)
        let sent = world.changes {
            world.writer.ask(1, Self.slot)
            world.writer.ask(2, Self.slot)
        }
        #expect([["position1", "position2", "size1", "size2", "size1"], ["position1", "position2", "size1", "size2", "size1", "size2"]].contains(sent.filter { $0 != "off" }))
        #expect(world.app.frames[1] == rect(Self.slot) && world.app.frames[2] == rect(Self.slot))

        let other = twoDisplays(from: old, cutFor: .milliseconds(3)), newer = Box(0)
        other.app.onRequest = { [app = other.app, writer = other.writer] name in
            if name == "frame1?", newer.value == 0, app.requests.contains(where: { $0.name == "size1" }) { newer.value = writer.ask(1, corner) }
        }
        let first = other.writer.ask(1, Self.slot)
        other.clock.pass(.milliseconds(200))
        #expect(other.app.requests.count { $0.name == "size1" } == 1)
        #expect(other.news.ends(first) == [.replaced] && other.news.ends(newer.value) == [.taken(frame: nil)])
    }

    /// Quitting right away, or in the middle of the write: before each of its requests.
    @Test(arguments: 0 ..< 11) func aCutSizeIsMendedWhenQuitting(_ index: Int) {
        let world = twoDisplays(from: CGRect(x: 1701, y: 2030, width: 752, height: 942), cutFor: .milliseconds(3))
        let flagAtTheEnd = Box<Bool?>(nil)
        world.writer.ask(1, Self.slot)
        world.clock.after(.milliseconds(index)) { [writer = world.writer, app = world.app] in
            writer.finish(within: .seconds(2)) { flagAtTheEnd.value = app.flag }
        }
        world.clock.pass(.seconds(3))
        #expect(world.app.frames[1] == rect(Self.slot) && flagAtTheEnd.value == true)
        #expect(world.app.requests.count { $0.name == "size1" } <= 3)
    }

    /// The app moves a window while it changes its size, right when WorkspaceMenu quits.
    @Test(arguments: 0 ..< 8) func aWindowThatMovedWithItsSizeIsMendedWhenQuitting(_ index: Int) {
        let world = World(flag: true, takes: .milliseconds(1)), hasMoved = Box(false)
        world.app.onRequest = { [app = world.app] in
            if $0 == "size1", !hasMoved.value { hasMoved.value = true; app.move(1, to: parked.offsetBy(dx: -1508, dy: -950)) }
        }
        world.writer.ask(1, half)
        world.clock.after(.milliseconds(index)) { [writer = world.writer] in writer.finish(within: .seconds(2)) }
        world.clock.pass(.seconds(3))
        #expect(hasMoved.value && world.app.frames[1] == rect(half) && world.app.flag)
    }

    // MARK: - Answers

    @Test func thePositionIsToldBeforeTheSizeIsSentAndAlsoWithoutOne() {
        let world = World(flag: false)
        let atSize = Box<[WriteNews.What]>([]), number = Box(0)
        world.app.onRequest = { [news = world.news] in if $0 == "size1" { atSize.value = news.of(number.value) } }
        number.value = world.writer.ask(1, half)
        let withoutSize = world.writer.ask(2, home)
        world.clock.pass(.seconds(1))
        #expect(atSize.value == [.placed])
        #expect(world.news.of(withoutSize) == [.placed, .ended(.taken(frame: nil))])
    }

    /// Moved by the app itself, and no notice came.
    @Test func parkingTellsWhereTheWindowWas() {
        for flag in [false, true] {
            let world = World(flag: flag)
            let moved = CGRect(x: 400, y: 300, width: 500, height: 400)
            world.app.move(1, to: moved)
            var number = 0
            #expect(world.requests { number = world.writer.ask(1, corner, wantsFrameBefore: true) }.first == "frame1?")
            #expect(world.news.before(number) == moved)
            // The next one doesn't get this answer
            number = world.writer.ask(1, home)
            world.clock.pass(.seconds(1))
            #expect(world.news.before(number) == nil)
        }
    }

    /// Before each request, and once the write has ended. Each has one end, the last one too.
    @Test(arguments: 0 ..< 8) func withdrawnAtAnyTime(_ index: Int) {
        let world = World(flag: true)
        let others = Box(0)
        world.app.onRequest = { [app = world.app, writer = world.writer] _ in
            guard app.requests.count == index else { return }
            writer.withdraw(1)
            others.value = app.requests.count
        }
        let first = world.writer.ask(1, half), second = world.writer.ask(1, otherHalf), raise = world.writer.raise(1)
        world.clock.pass(.seconds(1))
        #expect(world.news.ends(first) == [.replaced])
        #expect(world.news.ends(second).count == 1 && world.news.ends(raise).count == 1)
        // Nothing for the window after that, except the request it interrupted
        #expect(world.app.requests.dropFirst(others.value + 1).allSatisfy { !$0.name.hasSuffix("1") } || world.news.ends(second) != [.withdrawn])
        #expect(world.app.flag)
    }

    /// Frame, native fullscreen and minimize in one turn: the direct requests come after `withdraw`.
    @Test func nothingFollowsADirectRequest() {
        let world = World(flag: true)
        let number = world.writer.ask(1, half)
        world.writer.withdraw(1)
        world.clock.run { [app = world.app] in _ = app.raise(1, limit: .seconds(1)) } // Stands for the direct request
        world.clock.pass(.seconds(1))
        #expect(world.app.requests.map(\.name) == ["raise1"])
        #expect(world.news.of(number) == [.ended(.withdrawn)])
    }

    @Test func aReadAfterTheRequestsSeesTheLastFrames() {
        let world = World(flag: true, windows: 4, takes: .milliseconds(5))
        let seen = Box<[CGRect?]>([])
        for window in 1 ... 4 as ClosedRange<UInt32> { world.writer.ask(window, half) }
        for window in 1 ... 4 as ClosedRange<UInt32> {
            world.writer.afterWrites(of: window) { [app = world.app] in seen.value.append(app.frames[window]) }
        }
        world.writer.afterWrites(of: 9) { seen.value.append(nil) } // Nothing is open for it
        world.clock.pass(.seconds(2))
        #expect(seen.value.compactMap(\.self) == Array(repeating: rect(half), count: 4) && seen.value.count == 5)
    }

    /// Some apps answer with an error and do it all the same.
    @Test func anErrorIsNotBelievedBeforeLooking() {
        let world = World(flag: true)
        world.app.fault = { $0.hasSuffix("?") ? nil : .refusedButDone }
        let number = world.writer.ask(1, half)
        world.clock.pass(.seconds(1))
        #expect(world.news.ends(number) == [.taken(frame: rect(half))])
        #expect(world.app.flag && !world.writer.owesFlag && world.app.slides == 0)
        world.app.fault = { $0.hasPrefix("position") ? .refused : nil }
        let refused = world.writer.ask(1, corner)
        world.clock.pass(.seconds(1))
        #expect(world.news.of(refused) == [.ended(.failed)])
    }

    @Test func aClosedWindowOrDeadAppHoldsUpNothing() {
        let world = World(flag: true)
        world.app.closeWindow(1)
        let first = world.writer.ask(1, half), second = world.writer.ask(2, half)
        world.clock.pass(.seconds(1))
        #expect(world.news.ends(first) == [.gone] && world.news.ends(second) == [.taken(frame: rect(half))])
        world.app.quit()
        let start = world.clock.now
        let late = (1 ... 3).map { world.writer.ask($0, corner) }
        world.clock.pass(.milliseconds(10))
        #expect(late.allSatisfy { world.news.ends($0) == [.failed] } && world.clock.now - start <= .milliseconds(11))
    }

    // MARK: - Streams of frames (threads-1, 3, 4)

    private struct Stream {
        var positions: [UInt32: Int]
        var longestGap: Duration
        var sizes: Int
    }

    /// Both windows get a new frame every 16.7 ms for 3 seconds, as while a border is dragged.
    private func stream(perCall: Duration, flag: Bool, withSizes: Bool) -> Stream {
        let clock = FakeClock()
        let app = FakeWriterApp(clock, flag: flag, windows: windows(2))
        app.takes = { _ in perCall }
        let writer = AppWriter(app: app, thread: clock, isAssisted: { false }, news: { _ in })
        let length = Duration.seconds(3)
        clock.pass(.seconds(1))
        app.forgetHistory()
        let start = clock.now
        for index in 0 ..< 180 {
            clock.at(start + .microseconds(16700) * index) {
                let width = 700 + CGFloat(index % 60) * 6
                for window in [1, 2] as [UInt32] {
                    let frame = WantedFrame(
                        topLeft: Point(x: window == 1 ? 3 + CGFloat(index) * 6 : 9 + width, y: 36),
                        size: withSizes ? CGSize(width: width, height: 942) : nil,
                    )
                    writer.ask(window, frame, isFocused: window == 1)
                }
            }
        }
        clock.pass(length)
        var positions: [UInt32: Int] = [1: 0, 2: 0], gap = Duration.zero
        for window in [1, 2] as [UInt32] {
            let times = app.positions.filter { $0.window == window }.map(\.at)
            positions[window] = times.count
            for (a, b) in zip([start] + times, times + [start + length]) { gap = max(gap, b - a) }
        }
        #expect(app.slides == 0)
        return Stream(positions: positions, longestGap: gap, sizes: app.handled.count { $0.name.hasPrefix("size") })
    }

    @Test(arguments: [3, 5, 8, 15], [false, true])
    func bothWindowsFollowAStreamEvenly(_ milliseconds: Int, _ flag: Bool) {
        for withSizes in [false, true] {
            let new = stream(perCall: .milliseconds(milliseconds), flag: flag, withSizes: withSizes)
            #expect(new.positions.values.min()! >= 30, "\(withSizes) \(new)")
            #expect(new.positions.values.max()! - new.positions.values.min()! <= 2)
            #expect(new.longestGap <= .milliseconds(milliseconds * 14 + 17), "\(withSizes) \(new)")
            #expect(!withSizes || new.sizes >= 15)
        }
    }

    /// Window 1 is asked once, window 2 all the time.
    @Test(arguments: [2, 5, 15, 40]) func aSizeWaitsForOtherWindowsAtMostAHundredMilliseconds(_ milliseconds: Int) {
        let world = World(flag: true, takes: .milliseconds(milliseconds))
        let start = world.clock.now
        world.writer.ask(1, half)
        for index in 0 ..< 180 {
            world.clock.at(start + .microseconds(16700) * index) { [writer = world.writer] in
                writer.ask(2, WantedFrame(topLeft: Point(x: CGFloat(index), y: 36), size: nil), isFocused: true)
            }
        }
        world.clock.pass(.seconds(3))
        let position = world.time("position1", since: start) ?? .zero, size = world.time("size1", since: start)
        // Its own question and request, and the one it had to let finish
        #expect(size.map { $0 - position } ?? .seconds(99) <= AppWriter.patience + .milliseconds(milliseconds * 4))
        #expect(world.app.positions.count { $0.window == 2 } > 20)
    }

    @Test func aRaiseIsNotHeldUpByAStreamButNeverOvertakesAnOlderPosition() {
        let world = World(flag: false, takes: .milliseconds(30))
        let start = world.clock.now
        for index in 0 ..< 60 {
            world.clock.at(start + .microseconds(16700) * index) { [writer = world.writer] in
                writer.ask(1, WantedFrame(topLeft: Point(x: CGFloat(index), y: 36), size: nil), isFocused: true)
            }
        }
        world.writer.ask(2, home)
        world.writer.ask(3, home)
        world.writer.raise(3)
        world.clock.pass(.seconds(2))
        let names = world.app.handled.map(\.name)
        #expect(names.filter { ["position2", "position3", "raise3"].contains($0) } == ["position2", "position3", "raise3"])
        #expect(world.time("raise3", since: start) ?? .seconds(99) <= .milliseconds(400))
    }

    /// The engine's other questions to a slow app come through while a stream runs.
    @Test func otherJobsOnTheThreadGetATurn() {
        let world = World(flag: false, takes: .milliseconds(30))
        let start = world.clock.now, ranAt = Box<ContinuousClock.Instant?>(nil)
        for index in 0 ..< 60 {
            world.clock.at(start + .microseconds(16700) * index) { [writer = world.writer] in
                writer.ask(1, WantedFrame(topLeft: Point(x: CGFloat(index), y: 36), size: nil))
            }
        }
        world.clock.at(start + .milliseconds(20)) { [clock = world.clock] in clock.run { ranAt.value = clock.now } }
        world.clock.pass(.seconds(1))
        #expect(ranAt.value.map { $0 - start <= .milliseconds(200) } == true)
    }

    /// Three slow windows and the keys: a refresh's questions, which came first of all, wait for what someone sees. Sizes
    /// can wait for them.
    @Test func aRefreshWaitsForPositionsAndTheRaiseButNotForSizes() {
        let world = World(flag: false, windows: 3, takes: .milliseconds(60))
        let ran = Box<[String]>([])
        for window in 1 ... 3 as ClosedRange<UInt32> { world.writer.ask(window, half) }
        world.writer.raise(1)
        world.clock.after(.milliseconds(30)) { [clock = world.clock, app = world.app] in clock.run { ran.value = app.handled.map(\.name).filter { $0 != "on?" } } }
        world.clock.pass(.seconds(3))
        #expect(ran.value == ["position1", "position2", "position3", "raise1"], "\(ran.value)")
        #expect(world.app.frames.values.allSatisfy { $0.size == rect(half).size })
    }

    // MARK: - The flag

    /// Another program switches it on right before any single request. Only right before the position it can't be noticed.
    @Test(arguments: [home, half], 0 ..< 12) func anotherProgramSwitchesItOnOnce(_ wanted: WantedFrame, _ index: Int) {
        for flag in [false, true] {
            let world = World(flag: flag)
            let isTheOpenGap = Box(false)
            world.app.onRequest = { [app = world.app] name in
                guard app.requests.count == index else { return }
                app.switchFlagOn()
                isTheOpenGap.value = name == "position1"
            }
            world.writer.ask(1, wanted)
            world.clock.pass(.seconds(2))
            #expect(world.app.slides == 0 || isTheOpenGap.value)
            #expect(world.app.positions.allSatisfy { !$0.wasKnownToSlide })
            #expect(world.app.frames[1] == rect(wanted) && !world.writer.owesFlag)
            #expect(world.app.flag == world.app.hasFlagEverBeenOn)
        }
    }

    @Test func aProgramThatKeepsSwitchingItOnCannotHoldUpTheWindow() {
        let world = World(flag: true)
        world.app.onRequest = { [app = world.app] _ in app.switchFlagOn() }
        #expect(world.requests { world.writer.ask(1, home) } == ["off", "position1"])
        #expect(world.requests { world.writer.ask(1, half) }.prefix(4) == ["off", "position1", "off", "size1"])
        // The program has ended and has switched it off for good. After a while the app is asked, and left alone
        world.app.onRequest = { _ in }
        world.clock.pass(AppWriter.expectsFlag)
        world.app.switchFlagOff()
        #expect(world.requests { world.writer.ask(1, home) } == ["on?", "position1"])
        world.clock.pass(.seconds(1))
        #expect(!world.app.flag && !world.writer.owesFlag)
    }

    /// As in the judge's seeds 310 and 365: another program asks for it 30 ms after each "off", and each call takes 70 ms.
    @Test func aFlagThatComesBackCostsASlowAppLittle() {
        let world = World(flag: true, takes: .milliseconds(70))
        world.app.onRequest = { [app = world.app, clock = world.clock] in if $0 == "off" { clock.after(.milliseconds(30)) { app.askForFlagOn() } } }
        let start = world.clock.now
        world.writer.ask(1, home)
        world.clock.pass(.seconds(1))
        #expect(world.time("position1", since: start)! <= .milliseconds(140))
        let second = world.clock.now
        world.writer.ask(2, home)
        world.clock.pass(.seconds(2))
        #expect(world.time("position2", since: second)! <= .milliseconds(140) && world.app.slides == 0)
        #expect(!world.writer.owesFlag && world.app.flag)
    }

    /// VoiceOver starts, or the program ends, while nobody asks for the flag.
    @Test func whatIsExpectedOfTheFlagDoesNotOutliveItsReason() {
        let isAssisted = Box(false)
        let clock = FakeClock(), app = FakeWriterApp(clock, flag: true, windows: windows(1))
        let writer = AppWriter(app: app, thread: clock, isAssisted: { isAssisted.value }, news: { _ in })
        app.onRequest = { _ in app.switchFlagOn() }
        writer.ask(1, home)
        clock.pass(.milliseconds(100))
        app.onRequest = { _ in }
        isAssisted.value = true
        app.forgetHistory()
        writer.ask(1, half)
        clock.pass(.seconds(1))
        #expect(!app.requests.contains { $0.name == "off" } && app.flag && !writer.owesFlag)
    }

    /// Tries every moment, in steps of a millisecond, at which another program's "on" can come. Returns those after which
    /// the window slid.
    private func slidingMoments(_ range: Range<Int>, _ prepare: (World) -> Void) -> [Int] {
        range.filter { moment in
            let world = World(flag: true, takes: .milliseconds(3))
            world.clock.after(.milliseconds(moment)) { [app = world.app] in app.askForFlagOn() }
            prepare(world)
            world.clock.pass(.seconds(2))
            #expect(world.app.frames[1] == rect(home) && world.app.flag && !world.writer.owesFlag, "\(moment)")
            #expect(world.app.positions.allSatisfy { !$0.wasKnownToSlide }, "\(moment)")
            return world.app.slides > 0
        }
    }

    /// Recorded on a real Mac, 13 times in 39 recordings: the app comes to the front while its window is on its way, and
    /// answers nothing for 200 and then for 110 ms. The other program's "on" waited behind our question, and our position
    /// behind that.
    @Test(arguments: [0, 4], [0, 4, 40]) func aFlagThatComesBackWhileTheAppComesToTheFrontMakesNothingSlide(_ begin: Int, _ pause: Int) {
        let moments = slidingMoments(0 ..< 400) { world in
            world.clock.after(.milliseconds(begin)) { [app = world.app] in app.hang(for: .milliseconds(200)) }
            world.clock.after(.milliseconds(200 + pause)) { [app = world.app] in app.hang(for: .milliseconds(110)) }
            world.writer.ask(1, home)
        }
        #expect(moments.count <= 1, "\(moments)")
    }

    /// Recorded with Chrome, Orca and QQ: another app comes to the front, the one that leaves is busy with that for 30 ms, and its
    /// window goes to the corner meanwhile. A program that watches the front switches the flag on in the one that leaves, too.
    /// Tried every tenth of a millisecond. Only what is sent between our "off" and our position can do harm.
    @Test func aFlagThatComesWhileTheAppLeavesTheFrontHasHardlyAnyTimeToDoHarm() {
        let slid = (0 ..< 400).filter { moment in
            let world = World(flag: true, takes: .microseconds(300))
            world.writer.ask(1, home)
            world.clock.pass(.milliseconds(560))
            #expect(world.app.flag) // Given back
            world.app.forgetHistory()
            world.app.hang(for: .milliseconds(30))
            world.clock.after(.microseconds(moment * 100)) { [app = world.app] in app.askForFlagOn() }
            world.writer.ask(1, corner, wantsFrameBefore: false)
            world.clock.pass(.seconds(2))
            #expect(world.app.frames[1]?.origin == parked.origin && world.app.flag && !world.writer.owesFlag)
            return world.app.slides > 0
        }
        #expect(slid.count <= 11, "\(slid)")
    }

    /// The same between two asks, the second at any time after the first: while we hold the flag, while we give it back, and
    /// while the app is too busy to take it back.
    @Test(arguments: [20, 200, 254, 256, 258, 262, 300, 380]) func aFlagThatComesBackBetweenTwoAsksMakesNothingSlide(_ second: Int) {
        let moments = slidingMoments(20 ..< 600) { world in
            world.writer.ask(1, corner)
            world.clock.after(.milliseconds(250)) { [app = world.app] in app.hang(for: .milliseconds(100)) }
            world.clock.after(.milliseconds(second)) { [app = world.app, writer = world.writer] in
                writer.ask(1, home)
                app.hang(for: .milliseconds(100))
            }
        }
        #expect(moments.count <= 1, "\(moments)")
    }

    /// An app whose flag was off so far is slow twice in a row: the first time is no reason to believe the second answer.
    @Test func aSlowAnswerAfterASlowAnswerIsCheckedToo() {
        let world = World(flag: false, takes: .milliseconds(3))
        world.app.hang(for: .milliseconds(200))
        world.writer.raise(1)
        world.clock.after(.milliseconds(202)) { [app = world.app] in app.hang(for: .milliseconds(110)) }
        world.clock.after(.milliseconds(250)) { [app = world.app] in app.askForFlagOn() }
        world.clock.pass(.milliseconds(10)) // The raise is under way
        world.writer.ask(1, home)
        world.clock.pass(.seconds(2))
        #expect(world.app.slides == 0 && world.app.frames[1] == rect(home) && world.app.flag && !world.writer.owesFlag)
    }

    @Test func oneAnswerMuchSlowerThanTheLastIsCheckedOnceMore() {
        let world = World(flag: false)
        var isSlow = true
        world.app.takes = { _ in
            defer { isSlow = false }
            return isSlow ? .milliseconds(40) : .microseconds(200)
        }
        #expect(world.requests { world.writer.ask(1, home) } == ["on?", "on?", "position1"])
    }

    @Test(arguments: [10, 12, 15, 30, 70]) func anEvenlySlowAppIsNotAskedAgain(_ milliseconds: Int) {
        for flag in [false, true] {
            let world = World(flag: flag, takes: .milliseconds(milliseconds))
            let start = world.clock.now
            world.writer.ask(1, home)
            world.clock.pass(.seconds(1))
            #expect(world.time("position1", since: start) == .milliseconds(milliseconds * 2))
        }
    }

    @Test func itIsGivenBackAQuarterSecondAfterTheLastWrite() {
        let world = World(flag: true)
        world.writer.ask(1, home)
        world.clock.pass(.milliseconds(200))
        world.writer.ask(2, home)
        world.clock.pass(.milliseconds(200))
        #expect(!world.app.flag && world.writer.owesFlag && !world.app.requests.contains { $0.name == "on" })
        world.clock.pass(.milliseconds(100))
        #expect(world.app.flag && !world.writer.owesFlag)
        world.app.forgetHistory()
        world.clock.pass(.seconds(60))
        #expect(world.app.requests.isEmpty)
    }

    /// An app that never said anything about its flag could have it on. Nobody would know to give it back.
    @Test func aFlagNobodyHeardOfIsNotSwitchedOff() {
        let world = World(flag: false)
        world.app.switchFlagOn()
        world.app.fault = { $0 == "on?" ? .lost : nil }
        #expect(world.changes { world.writer.ask(1, home); world.clock.pass(.seconds(3)) } == ["position1"])
        #expect(world.app.flag)
    }

    /// It said "on" once. Now it hangs: "off" and the position are in its queue right after each other, then "on".
    @Test func aHangingAppFindsTheRequestsInTheRightOrder() {
        let world = World(flag: true)
        world.app.hang(for: .seconds(5))
        let numbers = [world.writer.ask(1, home), world.writer.ask(2, home)]
        world.clock.pass(.seconds(40))
        #expect(world.app.handled.map(\.name).filter { !$0.hasSuffix("?") }.prefix(4) == ["off", "position1", "off", "position2"])
        #expect(numbers.allSatisfy { world.news.of($0) == [.ended(.failed)] })
        #expect(world.app.slides == 0 && world.app.flag && !world.writer.owesFlag)
    }

    /// Nobody has to ask for the size again when it wakes up.
    @Test func aHangingAppFindsPositionAndSize() {
        let world = World(flag: false)
        world.app.hang(for: .seconds(5))
        let numbers = [world.writer.ask(1, half), world.writer.ask(2, home)]
        world.clock.pass(.seconds(4))
        #expect(numbers.allSatisfy { world.news.of($0) == [.ended(.failed)] })
        world.clock.pass(.seconds(2))
        #expect(world.app.frames[1] == rect(half) && world.app.frames[2] == rect(home))
    }

    @Test(arguments: [FakeWriterApp.Fault.lost, .refused]) func givingItBackIsTriedAgain(_ fault: FakeWriterApp.Fault) {
        let world = World(flag: true)
        world.writer.ask(1, home)
        world.app.fault = { $0 == "on" ? fault : nil }
        world.clock.pass(.seconds(5))
        #expect(!world.app.flag && world.writer.owesFlag)
        // A write in between must not make it wait for the long timer
        world.app.fault = { _ in nil }
        world.writer.ask(1, corner)
        world.clock.pass(.milliseconds(300))
        #expect(world.app.flag && !world.writer.owesFlag)
    }

    /// VoiceOver starts right before any single request, also one that gets no answer. It needs the flag.
    @Test(arguments: 0 ..< 12) func voiceOverGetsItWheneverItStarts(_ index: Int) {
        for fault in [nil, .lost, .refused, .refusedButDone] as [FakeWriterApp.Fault?] {
            for flag in [false, true] {
                let world = World(flag: flag)
                world.app.onRequest = { [app = world.app, isAssisted = world.isAssisted] _ in
                    guard app.requests.count == index else { return }
                    isAssisted.value = true
                    app.switchFlagOn()
                }
                world.app.fault = { [app = world.app] _ in app.requests.count == index + 1 ? fault : nil }
                world.writer.ask(1, half)
                world.clock.pass(.seconds(40))
                let hasStarted = world.isAssisted.value
                #expect(world.app.flag == (flag || hasStarted) && !world.writer.owesFlag, "\(String(describing: fault)) \(flag)")
                #expect(!hasStarted || !world.app.requests.dropFirst(index + 1).contains { $0.name == "off" })
            }
        }
    }

    // MARK: - Quitting (W4)

    /// Runs `finish` with everything asked for just before. Returns how long it took and the flag at that moment, when
    /// WorkspaceMenu quits and no timer runs any more.
    private func finish(_ world: World, after delay: Duration = .zero) -> (took: Duration, flag: Bool)? {
        let start = world.clock.now + delay, end = Box<(took: Duration, flag: Bool)?>(nil)
        world.clock.at(start) { [writer = world.writer, clock = world.clock, app = world.app] in
            writer.finish(within: .seconds(2)) { end.value = (clock.now - start, app.flag) }
        }
        world.clock.pass(.seconds(3) + delay)
        return end.value
    }

    @Test(arguments: [(15, 100, false), (10, 30, true), (4, 36, true)] as [(UInt32, Int, Bool)])
    func slowAppsAreFinishedInTime(_ count: UInt32, _ milliseconds: Int, _ withSizes: Bool) {
        for flag in [false, true] {
            let world = World(flag: flag, windows: count, takes: .milliseconds(milliseconds))
            for window in 1 ... count { world.writer.ask(window, withSizes ? half : home) }
            // In the middle of the first windows: with the flag, "off" has been sent
            let delay = Duration.milliseconds(milliseconds * 5 / 2), start = world.clock.now + delay
            let end = finish(world, after: delay)
            #expect(!flag || world.app.requests.contains { $0.name == "off" })
            #expect(end.map { $0.took <= .seconds(2) && $0.flag == flag } == true)
            #expect(world.app.positions.count == Int(count) && world.app.positions.allSatisfy { $0.at - start <= .seconds(2) })
            #expect(world.app.flag == flag && !world.writer.owesFlag)
            #expect(!withSizes || world.app.frames.values.allSatisfy { $0.size == half.size })
        }
    }

    @Test func aDebtFromAnEarlierWriteIsPaidWithoutAnyNewFrame() {
        let world = World(flag: true)
        _ = world.requests { world.writer.ask(1, home) }
        #expect(!world.app.flag)
        #expect(finish(world).map { $0.took < .milliseconds(5) && $0.flag } == true)
        // Another app that owes nothing isn't bothered
        world.app.forgetHistory()
        _ = finish(world)
        #expect(world.app.requests.isEmpty)
    }

    /// It answers nothing until after WorkspaceMenu is gone. All it needs is in its queue by then.
    @Test(arguments: 0 ... 2) func aHangingAppIsLeftWithEverythingItNeeds(_ before: Int) {
        let world = World(flag: true)
        if before > 0 { _ = world.requests { world.writer.ask(3, home) } } // The flag is off already
        world.app.forgetHistory()
        let start = world.clock.now
        world.app.hang(for: .seconds(5))
        world.writer.ask(1, half)
        world.writer.ask(2, half)
        let delay = before == 2 ? Duration.milliseconds(10) : .zero // A request is under way
        let end = finish(world, after: delay)
        #expect(end.map { $0.took <= .seconds(2) + .milliseconds(20) } == true)
        let sent = world.app.requests.filter { $0.at - start - delay <= .seconds(2) }.map(\.name)
        #expect(sent.contains("position1") && sent.contains("position2"))
        if before > 0 { #expect(sent.last { !$0.hasPrefix("size") } == "on", "\(sent)") }
        world.clock.pass(.seconds(40))
        #expect(world.app.flag && world.app.frames[1]?.origin == rect(half).origin && world.app.frames[2]?.origin == rect(half).origin)
    }

    @Test func aWriterThatLivesOnAfterFinishingWorksAsBefore() {
        let world = World(flag: true)
        world.writer.ask(1, home)
        _ = finish(world)
        #expect(world.changes { world.writer.ask(1, corner) } == ["off", "position1"])
        world.clock.pass(.seconds(1))
        #expect(world.app.flag)
    }

    @Test(arguments: 0 ..< 12) func closeEndsEverythingAndGivesItBack(_ index: Int) {
        let world = World(flag: true)
        world.app.onRequest = { [app = world.app, writer = world.writer] _ in if app.requests.count == index { writer.close() } }
        let numbers = [world.writer.ask(1, half), world.writer.ask(2, half), world.writer.raise(1)]
        world.clock.pass(.milliseconds(100))
        world.writer.close()
        world.writer.close()
        world.clock.pass(.seconds(1))
        #expect(world.app.flag && !world.writer.owesFlag)
        #expect(numbers.allSatisfy { world.news.ends($0).count == 1 })
        world.app.forgetHistory()
        let late = world.writer.ask(1, home), raise = world.writer.raise(1), done = Box(false)
        world.writer.finish(within: .seconds(1)) { done.value = true }
        world.clock.pass(.seconds(60))
        #expect(world.news.ends(late) == [.gone] && world.news.ends(raise) == [.gone] && world.app.requests.isEmpty && done.value)
    }

    // MARK: - Every order

    /// Apps with every fault, others that switch the flag on at random and after activation, and all calls in any order.
    @Test func randomOrders() {
        var problems: [String] = [], lost = 0
        for seed in 1 ... 10_000 as ClosedRange<UInt64> {
            var random = FakeChance(seed)
            let clock = FakeClock(), news = News()
            let app = FakeWriterApp(clock, flag: random.chance(70), windows: windows(3))
            let isAssisted = Box(false)
            let writer = AppWriter(app: app, thread: clock, isAssisted: { isAssisted.value }, news: { news.all.append($0) })
            var moved: [UInt32: Int] = [:] // The request that was open when somebody else moved the window
            var numbers: Set<Int> = [], last: [UInt32: (number: Int, wanted: WantedFrame)] = [:], finishes = 0, isClosed = false
            let finished = Box(0)
            let faults = random.chance(50) ? 0 : random.next(40), switches = random.next(30)
            let perCall = [100, 100, 2_000, 15_000, 80_000][random.next(5)]
            app.takes = { _ in .microseconds(random.chance(5) ? perCall * 20 : perCall) }
            app.lag = { .milliseconds(random.next(261)) }
            app.flagAfterActivation = { random.chance(50) ? .milliseconds(5 + random.next(76)) : nil }
            app.fault = { _ in random.chance(faults) ? FakeWriterApp.Fault.allCases[random.next(3)] : nil }
            app.onRequest = { _ in if random.chance(switches) { app.switchFlagOn() } }
            app.displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -100, width: 1920, height: 1080)]
            app.staysOnOldDisplay = .milliseconds(random.next(40))
            let elsewhere = WantedFrame(topLeft: Point(x: 1515, y: -64), size: CGSize(width: 955, height: 1000))
            if random.chance(20) { app.smallestSize = CGSize(width: 820, height: 0) }

            for _ in 0 ..< random.next(14) + 1 {
                clock.after(.milliseconds(random.next(900))) {
                    let window = UInt32(random.next(3) + 1)
                    switch random.next(100) {
                        case ..<62:
                            let wanted = [corner, home, half, otherHalf, elsewhere][random.next(5)]
                            last[window] = (writer.ask(window, wanted, isFocused: random.chance(30), wantsFrameBefore: random.chance(30)), wanted)
                            numbers.insert(last[window]!.number)
                        case ..<70: numbers.insert(writer.raise(window)); app.activate()
                        case ..<76: writer.withdraw(window)
                        case ..<80: finishes += 1; writer.finish(within: .seconds(2)) { finished.value += 1 }
                        case ..<82: app.closeWindow(window)
                        case ..<83: app.quit()
                        case ..<85: isClosed = true; writer.close()
                        case ..<87: app.hang(for: .milliseconds(random.next(3000)))
                        case ..<88: isAssisted.value = true; app.switchFlagOn()
                        default: moved[window] = last[window]?.number; last[window] = nil; app.move(window, to: parked.offsetBy(dx: CGFloat(random.next(500)), dy: 0))
                    }
                }
            }
            clock.pass(.seconds(12))
            // Then nothing special happens any more, or it ends
            app.fault = { _ in nil }
            app.onRequest = { _ in }
            let wasClosedEarly = isClosed
            let isClosing = random.chance(30)
            if isClosing { writer.close() }
            clock.pass(.seconds(120))

            func check(_ isRight: Bool, _ what: String) { if !isRight { problems.append("seed \(seed): \(what) \(app.requests.suffix(8).map(\.name))") } }
            check(numbers.allSatisfy { news.ends($0).count == 1 }, "ends")
            check(Set(news.all.map(\.number)).isSubset(of: numbers), "unknown number")
            check(numbers.allSatisfy { number in
                let news = news.of(number)
                return news.count { $0 == .placed } <= 1 && news.last != .placed
            }, "placed after the end")
            for (window, last) in last {
                guard case .taken(let told)? = news.ends(last.number).first, let frame = app.frames[window] else { continue }
                if told == nil, moved[window] == last.number { continue } // Joined after that, and the app didn't say where it is
                check(frame.origin == last.wanted.topLeft?.asCGPoint && (told == nil || told == frame), "not where it was taken")
                check(app.screen[window] == frame, "never got there on the screen")
            }
            check(finished.value == finishes, "finish")
            check(app.positions.allSatisfy { !$0.wasKnownToSlide || isAssisted.value || finishes > 0 }, "known to slide")
            if !app.isDead {
                check(!writer.owesFlag, "debt")
                if app.flag != app.hasFlagEverBeenOn {
                    // Only an app that loses requests while nobody is left to ask again, or refuses six times
                    lost += 1
                    check(faults > 0 && wasClosedEarly || app.handled.count { $0.name == "on" } >= AppWriter.refusedGiveBacks, "flag lost")
                }
            }
        }
        #expect(problems.isEmpty, "\(problems.count): \(problems.prefix(12).joined(separator: "\n"))")
        #expect(lost < 100, "\(lost)")
    }

    // MARK: - Real threads

    /// The main thread waits in `finish`. A stuck app doesn't hold up the other one, and nothing needs the main thread.
    @Test @MainActor func finishBlocksOnlyTheMainThread() {
        let threads = [LoopThread(), LoopThread()]
        let apps = [BlockingApp(isStuck: false), BlockingApp(isStuck: true)]
        let writers = zip(apps, threads).map { app, thread in
            AppWriter(app: app, thread: thread.writerThread, isAssisted: { false }, news: { _ in })
        }
        for writer in writers { writer.ask(1, home) }
        for app in apps { app.hasBegun.wait() }
        #expect(AppWriter.finish(writers, within: .seconds(2)) == 1)
        #expect(apps[0].log.contains("position") && apps[0].flag && !apps[1].log.contains("position"))
        apps[1].release.signal()
        for (writer, thread) in zip(writers, threads) {
            writer.close()
            thread.stop()
        }
    }
}

/// For real threads. If it is stuck, its first request blocks until `release`.
private final class BlockingApp: WriterApp, @unchecked Sendable {
    let hasBegun = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let isStuck: Bool
    private let lock = NSLock()
    private var _flag = true
    private var _log: [String] = []
    var flag: Bool { lock.withLock { _flag } }
    var log: [String] { lock.withLock { _log } }
    init(isStuck: Bool) { self.isStuck = isStuck }

    private func answer<T>(_ name: String, _ body: () -> T) -> AppReply<T> {
        if log.isEmpty {
            hasBegun.signal()
            if isStuck { release.wait() }
        }
        return lock.withLock {
            _log.append(name)
            return .answer(body())
        }
    }
    func readFlag(limit _: Duration) -> AppReply<Bool> { answer("on?") { _flag } }
    func setFlag(_ value: Bool, limit _: Duration) -> AppReply<Void> { answer(value ? "on" : "off") { _flag = value } }
    func readFrame(_: UInt32, limit _: Duration) -> AppReply<CGRect> { answer("frame?") { parked } }
    func setTopLeft(_: UInt32, _: Point, limit _: Duration) -> AppReply<Void> { answer("position") {} }
    func setSize(_: UInt32, _: CGSize, limit _: Duration) -> AppReply<Void> { answer("size") {} }
    func raise(_: UInt32, limit _: Duration) -> AppReply<Void> { answer("raise") {} }
}

private final class LoopThread: @unchecked Sendable {
    private let thread: Thread
    var writerThread: RunLoopWriterThread { RunLoopWriterThread(thread: thread) }
    init() {
        thread = Thread {
            RunLoop.current.add(Port(), forMode: .common)
            CFRunLoopRun()
        }
        thread.start()
    }
    func stop() { writerThread.run { CFRunLoopStop(CFRunLoopGetCurrent()) } }
}
