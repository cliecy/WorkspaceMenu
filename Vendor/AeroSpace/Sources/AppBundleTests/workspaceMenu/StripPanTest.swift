@testable import AppBundle
import AppKit
import Common
import Strip
import Testing

// WorkspaceMenu: a scrolling row follows the fingers (`StripPanning`), with the bench's apps and displays. After a pan the row
// stands where the arrow keys can leave it, and at no moment is there a point of it on another display.
@MainActor
@Suite(.serializedGlobally)
struct StripPanTest {
    enum Screens: CaseIterable, CustomStringConvertible {
        case one, right, left, tall
        var displays: [BenchDisplay] {
            switch self {
                case .one: .one
                case .right: .sideBySide
                case .left: [.wide, BenchDisplay(2, "Left", x: -1600, y: 0, 1600, 900)]
                case .tall: .wideAndTall
            }
        }
        var description: String { "\(displays.map(\.name))" }
    }

    /// Two columns of half the screen are in view. The focus is on the first one.
    private func bench(_ screens: Screens = .one, _ windows: [String] = ["a", "b", "c", "d", "e"], slides: Bool = false, clips: Bool = true, focus: String = "a") async throws -> (PassBench, FakeHost) {
        let displays = screens.displays
        let host = FakeHost(Dictionary(uniqueKeysWithValues: displays.map { (CGDirectDisplayID($0.monitorAppKitNsScreenScreensId), $0.visibleRect.cgRect) }))
        SwitchMotion.style = slides ? .slide : .soft
        let bench = try await PassBench(displays, motion: { $0.makeMotion(host: host, blur: FakeBlur()) })
        displaysClipWindows = { clips }
        host.liftsAtOnce = true
        bench.refreshesFollow = true
        workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling])
        for label in windows { bench.window(label, on: "1") }
        try await bench.onePass()
        while (globalFocus.windowOrNil as? BenchWindow)?.label != windows[0] { bench.command("focus left"); try await bench.settle() }
        while (globalFocus.windowOrNil as? BenchWindow)?.label != focus { bench.command("focus right"); try await bench.settle() }
        await bench.pass(3000) // Not right after the displays have changed
        bench.log.clear()
        return (bench, host)
    }

    private var strip: ColumnStrip { strips["1"]!.strip }
    private var focused: String? { (globalFocus.windowOrNil as? BenchWindow)?.label }
    private var unit: CGFloat { let screen = Workspace.get(byName: "1").stripScreen; return screen.area.width + CGFloat(screen.columnGap) }
    private let middle = CGPoint(x: 900, y: 500)

    @discardableResult
    private func pan(_ phase: StripPanPhase, _ translation: CGFloat = 0, _ velocity: CGFloat = 0, at point: CGPoint? = nil) -> Bool {
        ask(phase, translation, velocity, at: point) == .taken
    }

    private func ask(_ phase: StripPanPhase, _ translation: CGFloat = 0, _ velocity: CGFloat = 0, at point: CGPoint? = nil) -> StripPanAnswer {
        workspaceMenuStripPan(phase, translation: translation, velocity: velocity, at: point ?? middle)
    }

    /// Windows that are not where the strip has them.
    private func faults(_ bench: PassBench) -> [String] {
        let places = Dictionary(uniqueKeysWithValues: strip.placements(on: Workspace.get(byName: "1").stripScreen).map { ($0.window, $0) })
        return Workspace.get(byName: "1").rootTilingContainer.allLeafWindowsRecursive.compactMap { $0 as? BenchWindow }.filter { !$0.isBackgroundTab }.compactMap { window in
            guard let place = places[window.windowId.rawId] else { return "\(window) has no place" }
            if place.isParked { return window.isInCorner ? nil : "\(window) is at \(window.frame), but out of view" }
            let (is_, wanted) = (window.frame.cgRect, place.stripFrame)
            let isThere = abs(is_.minX - wanted.minX) <= 1 && abs(is_.minY - wanted.minY) <= 1 && abs(is_.width - wanted.width) <= 1 && abs(is_.height - wanted.height) <= 1
            return isThere ? nil : "\(window) is at \(is_), not \(wanted)"
        }
    }

    /// Windows of which a point is drawn on another display. A window over the edge is cut there while the greater part of it is on
    /// its own one, and only with separate Spaces.
    private func trespassers(_ bench: PassBench) -> [String] {
        let own = bench.displays[0].rect.cgRect
        return bench.windows.filter { !$0.isClosed && $0.nodeWorkspace?.name == "1" }.compactMap { window in
            let frame = window.frame.cgRect
            for other in bench.displays.dropFirst() {
                let part = other.rect.cgRect.intersection(frame)
                if part.isNull || part.width <= 2 || part.height <= 2 { continue }
                if displaysClipWindows(), frame.intersection(own).width >= frame.width * 0.5 + 1 { continue }
                return "\(bench.clock.now): \(window) at \(frame) on \(other.name)"
            }
            return nil
        }
    }

    /// Every place that left and right lead to: the window with the focus and the offset.
    private func rests(_ strip: ColumnStrip) -> [(window: UInt64?, offset: Double)] {
        var all = [strip], next = 0
        while next < all.count {
            for direction in [StripDirection.left, .right] {
                var other = all[next]
                other.focus(direction)
                if !all.contains(where: { $0.focusedWindow == other.focusedWindow && abs($0.offset - other.offset) < 1e-5 }) { all.append(other) }
            }
            next += 1
        }
        return all.map { ($0.focusedWindow, $0.offset) }
    }

    /// Everything is over: the pan, the focus of macOS, and the windows.
    private func expectRest(_ bench: PassBench, from before: ColumnStrip? = nil, isFlush mustBeFlush: Bool = true, _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation) async throws {
        var found: [String] = []
        await bench.pass(800) { found += trespassers(bench) }
        try await bench.settle()
        #expect(found == [], "\(what)", sourceLocation: sourceLocation)
        #expect(pannedDisplay() == nil && !strip.isPanned, "\(what): it never ended", sourceLocation: sourceLocation)
        #expect(faults(bench) == [], "\(what)", sourceLocation: sourceLocation)
        #expect(strip.focusedWindow == globalFocus.windowOrNil?.windowId.rawId, "\(what)", sourceLocation: sourceLocation)
        if let before {
            #expect(rests(before).contains { $0.window == strip.focusedWindow && abs($0.offset - strip.offset) < 1e-5 },
                    "\(what): \(focused ?? "") at \(strip.offset)", sourceLocation: sourceLocation)
        } else if mustBeFlush, !strip.isEmpty { // Something else has changed the row: a column in view begins or ends with the screen, or the focused one is in the middle
            let area = Workspace.get(byName: "1").stripScreen.area, all = strip.placements(on: Workspace.get(byName: "1").stripScreen).filter { !$0.isParked }
            let isFlush = all.contains { abs($0.stripFrame.minX - area.minX) <= 1 || abs($0.stripFrame.maxX - area.maxX) <= 1 }
            let isCentered = all.contains { $0.window == strip.focusedWindow && abs($0.stripFrame.midX - area.midX) <= 1 }
            #expect(isFlush || isCentered, "\(what): \(focused ?? "") at \(strip.offset): \(all)", sourceLocation: sourceLocation)
        }
        let settled = bench.windows.map(\.frame.cgRect)
        try await bench.onePass() // Another pass finds nothing to do
        #expect(bench.windows.map(\.frame.cgRect) == settled, "\(what)", sourceLocation: sourceLocation)
    }

    private func drag(_ bench: PassBench, to end: CGFloat, steps: Int = 12) async {
        for step in 1 ... steps {
            pan(.changed, end * CGFloat(step) / CGFloat(steps))
            await bench.pass(16) { #expect(trespassers(bench) == []) }
        }
        await bench.pass(40)
    }

    private func run(_ command: String, _ bench: PassBench) {
        guard command == "center-column" else { bench.command(command); return }
        bench.session(command, picksFocus: true) { _ = workspaceMenuRunStripAction(.centerColumn, workspace: "1") }
    }

    /// The glide begins with the speed of the hand, goes only towards the goal, and gets there.
    @Test(arguments: [0.4, -0.4, 0.01], [0.0, 0.5, 2, 5.4, 9, -3]) func theGlideGoesOnAsFastAsTheHand(_ distance: Double, _ towards: Double) {
        let speed = distance > 0 ? -towards : towards, glide = PanGlide(distance: distance, speed: speed), moment = 1e-6
        let first = (glide.left(after: moment) - glide.left(after: 0)) / moment
        #expect(abs(first - (towards < 0 ? 0 : speed)) < 0.01)
        let all = (0 ... 100).map { glide.left(after: glide.time * Double($0) / 100) / distance }
        #expect(all[0] == 1 && all[100] == 0 && zip(all, all.dropFirst()).allSatisfy { $0 >= $1 - 1e-12 } && glide.time <= PanGlide.time)
    }

    // MARK: The four phases

    @Test(arguments: Screens.allCases, [true, false]) func theRowFollowsAndTheFocusChangesOnceAtTheEnd(_ screens: Screens, _ clips: Bool) async throws {
        let (bench, _) = try await bench(screens, clips: clips), before = strip
        #expect(pan(.began))
        for end in [-300.0, -900, -1500, -700] as [CGFloat] {
            await drag(bench, to: end)
            #expect(abs(strip.offset * unit + end) <= 1 && faults(bench) == [], "\(end): \(faults(bench))")
            #expect(focused == "a" && bench.log.all("ask focus").isEmpty)
        }
        #expect(pan(.ended, -900))
        try await expectRest(bench, from: before)
        // Half a screen is 960 points
        #expect(abs(strip.offset - 0.5) < 1e-6 && focused == "b" && bench.log.all("focused").count == 1, "\(bench.log.all("focused"))")
        #expect(!pan(.changed, -1000) && !pan(.ended, -1000))
        try await bench.finish()
    }

    @Test(arguments: [false, true]) func cancelledItGoesBack(_ slides: Bool) async throws {
        let (bench, _) = try await bench(slides: slides, focus: "c"), before = strip
        #expect(pan(.began))
        await drag(bench, to: -1300)
        #expect(pan(.cancelled, -1300, -4000))
        try await expectRest(bench, from: before)
        #expect(strip == before && focused == "c" && bench.log.all("ask focus").isEmpty)
        try await bench.finish()
    }

    /// `ended` never comes. After ten seconds the row goes to the nearest place, as if it had been let go without a swing.
    @Test(arguments: [(-600.0, 1.0), (-300, 0.5)] as [(CGFloat, Double)]) func anEndThatGetsLost(_ end: CGFloat, _ offset: Double) async throws {
        let (bench, _) = try await bench(focus: "c"), before = strip
        #expect(pan(.began))
        await drag(bench, to: end)
        await bench.pass(9000)
        #expect(pannedDisplay() == 1)
        await bench.pass(1500)
        try await expectRest(bench, from: before)
        #expect(abs(strip.offset - offset) < 1e-6 && focused == "c", "\(strip.offset)")
        try await bench.finish()
    }

    @Test func aTouchThatGoesNowhereChangesNothing() async throws {
        let (bench, _) = try await bench(focus: "b"), before = strip
        #expect(pan(.began) && pan(.ended, 0.5, 100))
        try await expectRest(bench, from: before)
        #expect(strip == before && bench.log.all("ask").isEmpty)
        #expect(pan(.began) && !pan(.changed, .nan) && !pan(.changed, 3, .infinity) && pan(.cancelled))
        try await expectRest(bench, from: before)
        try await bench.finish()
    }

    /// The end of the row gives way, and at the end the row is flush again.
    @Test(arguments: Screens.allCases, [true, false]) func beyondTheEnds(_ screens: Screens, _ clips: Bool) async throws {
        let (bench, _) = try await bench(screens, clips: clips), before = strip
        #expect(pan(.began))
        await drag(bench, to: 900)
        #expect(abs(strip.offset * unit + 300) <= 1 && faults(bench) == [])
        #expect(pan(.ended, 900, 3000))
        try await expectRest(bench, from: before)
        #expect(strip == before)
        #expect(pan(.began))
        await drag(bench, to: -4500)
        #expect(pan(.ended, -4500, -3000))
        try await expectRest(bench, from: before)
        #expect(abs(strip.offset - 1.5) < 1e-6)
        try await bench.finish()
    }

    // MARK: Swipes

    @Test(arguments: [false, true]) func aShortSwipeGoesOneColumnOn(_ slides: Bool) async throws {
        let (bench, host) = try await bench(slides: slides), before = strip
        for (way, label, offset) in [(-1.0, "b", 0.5), (-1, "c", 1), (-1, "d", 1.5), (-1, "e", 1.5), (1, "d", 1), (1, "c", 0.5), (1, "b", 0), (1, "a", 0)] as [(CGFloat, String, Double)] {
            let pictures = host.begun.count
            #expect(pan(.began))
            pan(.changed, 40 * way, 500 * way)
            await bench.pass(20)
            #expect(pan(.ended, 60 * way, 500 * way))
            try await expectRest(bench, from: before, label)
            #expect(focused == label && abs(strip.offset - offset) < 1e-6, "\(label): \(focused ?? "") at \(strip.offset)")
            #expect(host.begun.count == pictures || slides)
        }
        try await bench.finish()
    }

    /// The next one begins while the row still glides, and before the focus has changed: each counts.
    @Test(arguments: [0, 16, 50, 120, 230], [false, true]) func quickSwipesAddUp(_ pause: Int, _ slides: Bool) async throws {
        for answer in [0, 30] {
            let (bench, _) = try await bench(.one, ["a", "b", "c", "d", "e", "f", "g"], slides: slides), before = strip
            for app in bench.apps { app.answers = .after(answer) }
            for _ in 0 ..< 3 {
                #expect(pan(.began))
                for step in 1 ... 3 { pan(.changed, CGFloat(-20 * step), -800); await bench.pass(8) }
                #expect(pan(.ended, -70, -800))
                await bench.pass(pause) { #expect(trespassers(bench) == []) }
            }
            try await expectRest(bench, from: before)
            #expect(focused == "d" && abs(strip.offset - 1.5) < 1e-6, "\(focused ?? "") at \(strip.offset)")
            #expect(pan(.began) && pan(.ended, 70, 800))
            await bench.pass(pause)
            #expect(pan(.began) && pan(.ended, 70, 800))
            try await expectRest(bench, from: before)
            #expect(focused == "b" && abs(strip.offset - 0.5) < 1e-6, "\(focused ?? "") at \(strip.offset)")
            try await bench.finish()
        }
    }

    /// Again before the last one has ended for macOS: taken in the hand and held, the row stays under the fingers.
    @Test func takenAgainWhileItGlides() async throws {
        let (bench, _) = try await bench(), before = strip
        #expect(pan(.began) && pan(.ended, -70, -800))
        await bench.pass(60)
        let held = strip.offset
        #expect(held > 0.05 && held < 0.45, "\(held)")
        #expect(pan(.began))
        await bench.pass(400)
        #expect(abs(strip.offset - held) * unit <= 1 && pannedDisplay() == 1 && faults(bench) == [])
        #expect(pan(.cancelled))
        try await expectRest(bench, from: before)
        #expect(focused == "b" && abs(strip.offset - 0.5) < 1e-6) // Where the first one was going
        try await bench.finish()
    }

    /// The pictures of the scroll before are half way. The row goes on from where it is seen, and they go only when its windows are
    /// there as well: nothing jumps to the end first.
    @Test(arguments: [0, 20], [true, false]) func aSwipeWhileThePicturesStillSlide(_ answer: Int, _ isHeld: Bool) async throws {
        let (bench, host) = try await bench(slides: true), before = strip
        host.liftsAtOnce = false
        for _ in 0 ..< 2 { bench.command("focus right"); await bench.pass(30) }
        #expect(host.isCovered(1) && focused == "c" && abs(strip.offset - 0.5) < 1e-6)
        for app in bench.apps { app.answers = .after(answer) }
        host.shift = 480 // A quarter of a screen before the end
        #expect(pan(.began))
        var lifted: CGFloat?
        if isHeld {
            await bench.pass(300) { if lifted == nil, !host.isCovered(1) { lifted = bench["b"].frame.minX } }
            #expect(lifted.map { abs($0 - 480) <= 1 } == true, "\(lifted as Any)")
            #expect(abs(strip.offset - 0.25) * unit <= 1 && faults(bench) == [])
            await drag(bench, to: 200)
            #expect(abs(strip.offset * unit - 280) <= 1 && faults(bench) == [])
            #expect(pan(.cancelled))
            host.liftsAtOnce = true
            host.lift(1)
            try await expectRest(bench, from: before)
            #expect(focused == "c" && abs(strip.offset - 0.5) < 1e-6)
        } else {
            await bench.pass(30)
            #expect(pan(.ended, -60, -900))
            await bench.pass(30)
            #expect(host.isCovered(1)) // They bend to the new place
            host.liftsAtOnce = true
            host.lift(1)
            try await expectRest(bench, from: before)
            #expect(focused == "d" && abs(strip.offset - 1) < 1e-6)
        }
        try await bench.finish()
    }

    /// Let go, the row goes on at once, and not only when the app in front has answered and the focus has changed.
    @Test(arguments: [0, 60, 300]) func theRowGoesOnAtOnce(_ answer: Int) async throws {
        let (bench, host) = try await bench(slides: true), before = strip
        #expect(pan(.began))
        await drag(bench, to: -400)
        host.liftsAtOnce = false
        for app in bench.apps { app.answers = .after(answer) }
        let count = host.begun.count
        #expect(pan(.ended, -400, -900))
        #expect(abs(strip.offset - 0.5) < 1e-6)
        await bench.pass(5)
        #expect(host.begun.count == count + 1 && host.isCovered(1))
        await bench.pass(answer * 3 + 50)
        #expect(focused == "b" && host.isCovered(1))
        host.liftsAtOnce = true
        host.lift(1)
        try await expectRest(bench, from: before)
        #expect(focused == "b" && abs(strip.offset - 0.5) < 1e-6)
        try await bench.finish()
    }

    /// No pictures are taken ahead of time while the row moves: they would be old at once. After it they are.
    @Test func noPicturesAheadOfTimeInTheHand() async throws {
        let (bench, host) = try await bench(slides: true)
        await bench.pass(500)
        host.noted = []
        #expect(pan(.began))
        await drag(bench, to: -400)
        #expect(host.noted.isEmpty)
        #expect(pan(.ended, -400))
        await bench.pass(1500)
        #expect(!host.noted.isEmpty)
        try await bench.finish()
    }

    /// The display says nothing: it sleeps, or has gone. The row still comes to rest.
    @Test func aDisplayWithoutRefreshes() async throws {
        final class Silent: RowDisplayLink { var isPaused = true; func stop() {} }
        let (bench, _) = try await bench(), before = strip
        makeRowDisplayLink = { _, _ in Silent() }
        defer { makeRowDisplayLink = { _, _ in nil } }
        #expect(pan(.began) && pan(.changed, -300))
        await bench.pass(250)
        #expect(abs(strip.offset * unit - 300) <= 1)
        #expect(pan(.ended, -400))
        await bench.pass(600)
        #expect(pannedDisplay() == nil)
        try await expectRest(bench, from: before)
        try await bench.finish()
    }

    /// A key has sent the row on its way, and the fingers catch it there. Nothing comes of them: it goes where the key sent it.
    @Test(arguments: [40, 100, 160]) func theFingersCatchARowThatGlides(_ time: Int) async throws {
        let (bench, _) = try await bench(.one)
        bench.command("focus right"); await bench.pass(600)
        bench.command("focus right"); await bench.pass(time)
        #expect(pan(.began))
        await bench.pass(40)
        #expect(pan(.cancelled))
        try await expectRest(bench)
        #expect(focused == "c")
        try await bench.finish()
    }

    // MARK: On pictures

    private func onPictures(_ screens: Screens = .one, isSoft: Bool = false) async throws -> (PassBench, FakeHost) {
        let (bench, host) = try await bench(screens, slides: !isSoft)
        host.liftsAtOnce = false
        swipesPictures = true
        return (bench, host)
    }

    /// The soft style has pictures only for a row in the hand. A workspace comes with the blur, and a key moves the row as without them.
    @Test func withTheSoftStyleOnlyTheHandHasPictures() async throws {
        let (bench, host) = try await onPictures(isSoft: true)
        bench.command("focus right"); await bench.pass(1000)
        bench.command("focus right"); await bench.pass(1000)
        bench.command("workspace 2"); await bench.pass(1000)
        bench.command("workspace 1"); await bench.pass(1000)
        #expect(host.begun.isEmpty && host.held.isEmpty)
        #expect(pan(.began))
        await bench.pass(40)
        #expect(!host.held.isEmpty)
        bench.command("workspace 2"); await bench.pass(1500)
        #expect(host.begun.isEmpty && !SwitchDriver.shared.hasRowPictures(1))
        swipesPictures = false
        #expect(!host.enabled)
        try await bench.finish()
    }

    /// Whoever allows Screen Recording for the pictures in the panel, and has not chosen the slide, gets no other window pictured.
    @Test func withTheSoftStyleOnlyTheRowIsPictured() async throws {
        let (bench, host) = try await onPictures(isSoft: true)
        let row = Set(strip.placements(on: Workspace.get(byName: "1").stripScreen).map { UInt32($0.window) })
        bench.window("elsewhere", on: "2")
        try await bench.settle()
        bench.command("focus right"); await bench.pass(1000)
        #expect(host.enabled && !host.notesAll && row.count == 5)
        #expect(!host.noted.isEmpty && host.noted.allSatisfy { Set($0.map(\.id)).isSubset(of: row) }, "\(host.noted.map { $0.map(\.id) })")
        // The row goes out of view, and all of it is dropped
        let count = host.noted.count
        bench.command("workspace 2"); await bench.pass(1000)
        #expect(!host.enabled && !SwitchDriver.shared.hasRowPictures(1))
        workspaceMenuFingersDown(at: middle)
        #expect(host.noted.count == count && host.freshened.isEmpty)
        bench.command("workspace 1"); await bench.pass(1000)
        #expect(host.enabled && host.noted.count > count && host.noted.allSatisfy { Set($0.map(\.id)).isSubset(of: row) })
        try await bench.finish()
    }

    @Test(arguments: ["no gesture", "instant", "switched off", "less motion", "no row"]) func otherwiseNobodyIsPictured(_ why: String) async throws {
        let (bench, host) = try await onPictures(isSoft: true)
        switch why {
            case "no gesture": rowGestureIsOn = false
            case "instant": SwitchMotion.style = .off
            case "switched off": swipesPictures = false
            case "less motion": SwitchMotion.reducesMotion = { true }
            default: workspaceMenuSetTilingLayouts(default: .free, workspaces: [:])
        }
        bench.command("focus right"); await bench.pass(1000)
        let count = host.noted.count
        bench.command("workspace 2"); await bench.pass(1000)
        bench.command("workspace 1"); await bench.pass(1000)
        workspaceMenuFingersDown(at: middle)
        #expect(!host.enabled && host.noted.count == count && host.freshened.isEmpty && host.holds.isEmpty)
        try await bench.finish()
    }

    /// What only lies beside the row had its picture for the gesture. The next word to the host, which names the row alone, drops it.
    @Test(arguments: ["nothing", "a swipe", "a long hold"]) func theOthersArePicturedForTheGestureOnly(_ comes: String) async throws {
        let (bench, host) = try await onPictures(isSoft: true)
        let row = Set(strip.placements(on: Workspace.get(byName: "1").stripScreen).map { UInt32($0.window) })
        bench.command("focus right"); await bench.pass(3000)
        let count = host.noted.count
        workspaceMenuFingersDown(at: middle)
        #expect(host.freshened.count == 1)
        if comes != "nothing" {
            #expect(pan(.began))
            await drag(bench, to: -300)
            if comes == "a long hold" {
                for step in 1 ... 8 { await bench.pass(500); #expect(pan(.changed, -300 - CGFloat(step))) }
                #expect(host.held[1] != nil && host.noted.count == count, "The picture is still needed")
            }
            host.liftsAtOnce = true
            #expect(pan(.ended, -300, -900))
        }
        await bench.pass(4000)
        #expect(host.noted.count > count && !host.notesAll && host.noted.last.map { Set($0.map(\.id)).isSubset(of: row) } == true)
        let last = host.noted.count
        await bench.pass(5000)
        #expect(host.noted.count == last, "Once is enough")
        try await bench.finish()
    }

    /// The slide has them all, as before.
    @Test func withTheSlideAllArePictured() async throws {
        let (bench, host) = try await onPictures()
        rowGestureIsOn = false
        bench.command("focus right"); await bench.pass(1000)
        #expect(host.enabled && host.notesAll)
        try await bench.finish()
    }

    /// While the fingers are there no app is asked for anything. After that each goes to its last place, once.
    @Test(arguments: [0, 20, 100], [false, true]) func noWindowMovesInTheHand(_ answer: Int, _ isSoft: Bool) async throws {
        let (bench, host) = try await onPictures(isSoft: isSoft), before = strip, frames = bench.windows.map(\.frame.cgRect)
        for app in bench.apps { app.answers = .after(answer) }
        #expect(pan(.began))
        await bench.pass(40)
        bench.log.clear()
        await drag(bench, to: -500)
        #expect(bench.windows.map(\.frame.cgRect) == frames && bench.log.text == "", "\(bench.log.text)")
        #expect(host.travels.last.map { abs($0 + 500) <= 1 } == true, "\(host.travels)")
        #expect(host.held[1]?.count == 5) // Also the columns out of view, which come in under the fingers
        #expect(faults(bench) == [], "The strip has not moved for anybody else")
        #expect(pan(.ended, -500, -900))
        #expect(host.throwing.last.map { abs($0 + 900) <= 2 } == true, "\(host.throwing)")
        await bench.pass(5)
        #expect(host.isCovered(1) && host.held.isEmpty)
        host.liftsAtOnce = true
        try await expectRest(bench, from: before)
        #expect(focused == "b" || focused == "c")
        try await bench.finish()
    }

    /// Too small a way: the pictures go back, and no window has moved.
    @Test func thePicturesGoHome() async throws {
        let (bench, host) = try await onPictures(), before = strip, count = host.begun.count
        #expect(pan(.began))
        await drag(bench, to: -60)
        host.liftsAtOnce = true // No window has to move, so they are asked to go at once
        #expect(pan(.cancelled))
        await bench.pass(5)
        #expect(host.begun.count == count + 1 && host.held.isEmpty)
        try await expectRest(bench, from: before)
        #expect(!host.isCovered(1) && focused == "a" && strip.offset == before.offset)
        try await bench.finish()
    }

    /// Capture can finish after the last report. Its shift changes where the
    /// gesture starts, not how far the fingers have travelled since then.
    @Test(arguments: [false, true], [false, true])
    func aLatePictureIncludesTheWholeDrag(_ soft: Bool, _ cancel: Bool) async throws {
        let (bench, host) = try await onPictures(isSoft: soft), before = strip
        let frames = bench.windows.map(\.frame.cgRect), distance = unit * 0.06
        host.shift = -unit * 0.22
        host.mood = .waits
        #expect(pan(.began))
        await bench.pass(5)
        #expect(pan(.changed, -distance * 2) && pan(.changed, -distance))
        await bench.pass(15)
        #expect(host.travels.isEmpty)
        host.mood = .agrees
        host.goOn()
        await bench.pass(5)
        #expect(host.travels.count == 1 && abs((host.travels.last ?? 0) + distance) < 1)
        #expect(strip.offset == before.offset && bench.windows.map(\.frame.cgRect) == frames)
        host.liftsAtOnce = true
        #expect(pan(cancel ? .cancelled : .ended, -distance))
        try await expectRest(bench, from: before)
        #expect(focused == (cancel ? "a" : "b"))
        #expect(abs(strip.offset - (cancel ? before.offset : 0.5)) < 1e-6)
        #expect(host.held.isEmpty && !host.isCovered(1))
        try await bench.finish()
    }

    /// It is over before the first picture is up. The row goes there all the same.
    @Test(arguments: [true, false]) func aFlickBeforeThePictures(_ agrees: Bool) async throws {
        let (bench, host) = try await onPictures(), before = strip
        host.mood = .waits
        #expect(pan(.began))
        await bench.pass(10)
        #expect(pan(.changed, -80) && pan(.ended, -120, -1500))
        host.mood = agrees ? .agrees : .refuses
        host.goOn()
        host.liftsAtOnce = true
        try await expectRest(bench, from: before)
        #expect(focused == "b" && !host.isCovered(1))
        try await bench.finish()
    }

    /// No picture of a window, or macOS doesn't allow any: the windows move, and what the fingers did by then counts.
    @Test func withoutPicturesTheWindowsMove() async throws {
        let (bench, host) = try await onPictures(), before = strip
        host.mood = .refuses
        #expect(pan(.began))
        await drag(bench, to: -300)
        #expect(!host.isCovered(1) && abs(strip.offset * unit - 300) <= 1 && faults(bench) == [])
        host.mood = .agrees
        host.liftsAtOnce = true
        #expect(pan(.ended, -300, -900))
        try await expectRest(bench, from: before)
        #expect(focused == "b")
        try await bench.finish()
    }

    /// The pictures of the last swipe are still on their way. They are taken where they are seen, and the windows below stay.
    @Test(arguments: [50, 150, 250]) func theNextSwipeOnPictures(_ pause: Int) async throws {
        let (bench, host) = try await onPictures(), before = strip
        for (index, app) in bench.apps.enumerated() { app.answers = .after(index == 1 ? 100 : 1) }
        #expect(pan(.began))
        await drag(bench, to: -400)
        #expect(pan(.ended, -400, -900))
        await bench.pass(pause)
        #expect(host.isCovered(1))
        host.shift = 200
        #expect(pan(.began))
        await bench.pass(30)
        #expect(host.held[1] != nil)
        #expect(pan(.changed, 0))
        #expect(host.travels.last.map { abs($0) <= 1 } == true, "It starts where it is seen: \(host.travels)")
        await drag(bench, to: -100)
        #expect(host.travels.last.map { abs($0 + 100) <= 1 } == true, "\(host.travels)")
        #expect(pan(.ended, -300, -900))
        host.liftsAtOnce = true
        try await expectRest(bench, from: before)
        #expect(focused == "c")
        try await bench.finish()
    }

    enum Interruption: CaseIterable { case click, silence, command, opens, lock, pictures }
    /// Whatever ends it, no picture stays, and the row stands where the arrow keys can leave it.
    @Test(arguments: Interruption.allCases) func nothingHidesTheWindowsForLong(_ what: Interruption) async throws {
        let (bench, host) = try await onPictures()
        #expect(pan(.began))
        await drag(bench, to: -300)
        #expect(host.held[1] != nil)
        host.liftsAtOnce = true
        switch what {
            case .click: SwitchDriver.shared.pressed(); bench.click(bench["a"])
            case .silence: await bench.pass(1400); #expect(host.held[1] != nil)
            case .command: bench.command("focus right")
            case .opens: bench.open("n", inFront: true)
            case .lock: SwitchDriver.shared.locked()
            case .pictures: host.lift(1)
        }
        await bench.pass(200)
        #expect(host.held.isEmpty)
        await bench.pass(1000)
        #expect(!host.isCovered(1) && !SwitchDriver.shared.isHeld(1))
        if what == .lock { SwitchDriver.shared.woke() }
        #expect(ask(.changed, -400) == .busy) // The rest of the gesture counts for nothing
        try await expectRest(bench)
        try await bench.finish()
    }

    /// At the end of the row it gives way less and less, in pictures as with windows, and is thrown more slowly.
    @Test func theEndOfTheRowInPictures() async throws {
        let (bench, host) = try await onPictures(), before = strip
        #expect(pan(.began))
        await bench.pass(40)
        await drag(bench, to: 300)
        #expect(host.travels.last.map { abs($0 - 100) <= 2 } == true, "\(host.travels)")
        #expect(pan(.ended, 300, 900))
        #expect(host.throwing.last.map { abs($0 - 300) <= 5 } == true, "\(host.throwing)")
        host.liftsAtOnce = true
        try await expectRest(bench, from: before)
        #expect(focused == "a")
        try await bench.finish()
    }

    /// Only the windows in view, and only where a row scrolls.
    @Test func threeFingersComeDown() async throws {
        let (bench, host) = try await onPictures(.right)
        workspaceMenuFingersDown(at: middle)
        #expect(host.freshened.map(\.count) == [2])
        workspaceMenuFingersDown(at: CGPoint(x: 2500, y: 500))
        swipesPictures = false
        workspaceMenuFingersDown(at: middle)
        #expect(host.freshened.count == 1)
        try await bench.finish()
    }

    // MARK: Apps

    /// The steps don't wait in a line for it, and nobody else waits for it.
    @Test(arguments: [40, 250, 900]) func aSlowAppInTheRow(_ time: Int) async throws {
        let (bench, _) = try await bench(), before = strip
        bench["b"].app(bench).answers = .after(time)
        #expect(pan(.began))
        for step in 1 ... 60 {
            pan(.changed, CGFloat(-15 * step))
            await bench.pass(16)
            #expect(bench["b"].app(bench).openRequests <= 3, "\(step)")
            #expect(abs(bench["a"].frame.minX + CGFloat(15 * step)) <= 15 * 2 || bench["a"].isInCorner, "\(step): \(bench["a"].frame)")
        }
        #expect(pan(.ended, -900))
        await bench.pass(time * 4)
        try await expectRest(bench, from: before)
        #expect(focused == "b")
        try await bench.finish()
    }

    @Test func anAppThatHangs() async throws {
        let (bench, _) = try await bench()
        bench["b"].app(bench).answers = .held
        #expect(pan(.began))
        await drag(bench, to: -900)
        #expect(abs(bench["a"].frame.minX + 900) <= 1 || bench["a"].isInCorner)
        #expect(pan(.ended, -900))
        await bench.pass(2000)
        #expect(pannedDisplay() == nil)
        bench["b"].app(bench).answers = .after(0)
        try await expectRest(bench)
        try await bench.finish()
    }

    // MARK: Meanwhile

    @Test(arguments: [true, false], [true, false]) func aWindowOpens(_ inFront: Bool, _ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right)
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700, -900)) }
        bench.open("new", inFront: inFront)
        await bench.pass(30)
        if isHeld { pan(.changed, -800); await bench.pass(300); pan(.ended, -800) }
        try await expectRest(bench)
        #expect(strip.columns.count == 6)
        if inFront { #expect(focused == "new") }
        try await bench.finish()
    }

    @Test(arguments: ["a", "b", "c", "e"], [true, false]) func aWindowCloses(_ label: String, _ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right, focus: "b")
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700, -900)) }
        bench.close(bench[label])
        await bench.pass(30) { #expect(trespassers(bench) == []) }
        if isHeld { pan(.changed, -800); await bench.pass(300); pan(.ended, -800) }
        try await expectRest(bench)
        #expect(strip.columns.count == 4)
        try await bench.finish()
    }

    /// It was left of what is in view. The windows that are seen stay where they are.
    @Test(arguments: [true, false]) func aWindowOutOfViewCloses(_ isHeld: Bool) async throws {
        let (bench, _) = try await bench()
        #expect(pan(.began))
        await drag(bench, to: -1500)
        let seen = bench["c"].frame.minX
        #expect(bench["a"].isInCorner && !bench["c"].isInCorner)
        if !isHeld { #expect(pan(.ended, -1500)) }
        bench.close(bench["a"])
        var last = seen
        await bench.pass(400) {
            let now = bench["c"].frame.minX
            #expect(isHeld ? abs(now - seen) <= 1 : abs(now - last) < 400, "\(last), then \(now)")
            last = now
        }
        if isHeld { pan(.ended, -1500) }
        try await expectRest(bench)
        try await bench.finish()
    }

    @Test func theLastWindowCloses() async throws {
        let (bench, _) = try await bench(.one, ["a"])
        #expect(pan(.began))
        await drag(bench, to: -300)
        bench.close(bench["a"])
        await bench.pass(600)
        #expect(ask(.changed, -400) == .busy && pannedDisplay() == nil)
        #expect(ask(.began) == .noRow) // An empty row
        try await bench.finish()
    }

    /// A key during a pan wins, and the fingers are ignored until the next one.
    @Test(arguments: ["focus right", "focus left", "resize width +200", "center-column", "move right"], [true, false]) func aCommandMeanwhile(_ command: String, _ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right, focus: "b")
        #expect(pan(.began))
        await drag(bench, to: -500)
        if !isHeld { #expect(pan(.ended, -500)) }
        run(command, bench)
        await bench.pass(30)
        pan(.changed, -900)
        await bench.pass(100)
        pan(.ended, -900)
        try await expectRest(bench)
        try await bench.finish()
    }

    @Test(arguments: [true, false]) func aClickMeanwhile(_ isHeld: Bool) async throws {
        let (bench, _) = try await bench()
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700)) }
        bench.click(bench["c"])
        try await expectRest(bench)
        #expect(focused == "c")
        try await bench.finish()
    }

    /// The row takes no pan while the pictures of a switch are up, and every one after that.
    @Test(arguments: [false, true]) func rightAfterASwitch(_ slides: Bool) async throws {
        let (bench, host) = try await bench(.right, slides: slides), before = strip
        bench.window("other", on: "3")
        try await bench.onePass()
        bench.command("workspace 3")
        try await bench.settle()
        #expect(ask(.began) == .noRow) // Nothing scrolls here
        host.liftsAtOnce = false
        bench.command("workspace 1")
        var began = false, count = 0
        await bench.pass(400) {
            if began { return }
            let answer = ask(.began), size = strips["1"]?.strip.isPanned
            #expect(answer != .noRow || globalFocus.workspace.name != "1")
            if answer == .busy { #expect(size != true && pannedDisplay() == nil) } // It leaves nothing behind
            began = answer == .taken
            count += 1
            #expect(!began || !host.isCovered(1))
        }
        if slides {
            #expect(!began && host.isCovered(1))
            host.lift(1)
            await bench.pass(50)
            began = pan(.began)
        }
        #expect(began, "after \(count)")
        await drag(bench, to: -960)
        #expect(faults(bench) == [])
        #expect(pan(.ended, -960))
        host.liftsAtOnce = true
        host.lift(1)
        try await expectRest(bench, from: before)
        #expect(focused == "b")
        try await bench.finish()
    }

    /// The other way round: the workspace changes under the fingers. It comes back with a row at rest.
    @Test(arguments: [true, false], [true, false]) func aSwitchMeanwhile(_ isHeld: Bool, _ slides: Bool) async throws {
        let (bench, _) = try await bench(.right, slides: slides), before = strip
        bench.window("other", on: "3")
        try await bench.settle()
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700)) }
        bench.command("workspace 3")
        await bench.pass(20)
        pan(.changed, -800)
        await bench.pass(500)
        pan(.ended, -800, -2000)
        try await bench.settle()
        #expect(globalFocus.workspace.name == "3" && pannedDisplay() == nil)
        #expect(bench.windows.allSatisfy { ($0.label == "other") != $0.isInCorner })
        bench.command("workspace 1")
        try await expectRest(bench, from: before)
        try await bench.finish()
    }

    @Test(arguments: [true, false], [true, false]) func pausedMeanwhile(_ isHeld: Bool, _ slides: Bool) async throws {
        let (bench, _) = try await bench(.right, slides: slides, focus: "b"), before = strip
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700)) }
        _ = bench.pause()
        await bench.pass(20)
        #expect(!pan(.changed, -900) && !pan(.began))
        await bench.pass(600)
        try await bench.settle()
        #expect(pannedDisplay() == nil && !strip.isPanned)
        // Every window is whole on a display, as after any pause
        #expect(bench.windows.allSatisfy { window in bench.displays.contains { $0.rect.cgRect.insetBy(dx: -1, dy: -1).contains(window.frame.cgRect) } }, "\(bench.windows)")
        let paused = bench.windows.map(\.frame.cgRect)
        await bench.pass(12000)
        #expect(bench.windows.map(\.frame.cgRect) == paused)
        _ = bench.resume()
        try await expectRest(bench, from: before)
        try await bench.finish()
    }

    @Test(arguments: [true, false]) func lockedMeanwhile(_ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right, focus: "b"), before = strip
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700)) }
        SwitchDriver.shared.locked()
        #expect(pannedDisplay() == nil && !pan(.changed, -900) && !pan(.began))
        await bench.pass(5000)
        SwitchDriver.shared.woke()
        try await bench.onePass()
        try await expectRest(bench, from: before)
        try await bench.finish()
    }

    /// Nothing says that the screen is locked: all windows are gone at once, and come back.
    @Test func lockedWithoutAWord() async throws {
        let (bench, _) = try await bench(focus: "b")
        #expect(pan(.began))
        await drag(bench, to: -700)
        try await bench.lock()
        pan(.changed, -900)
        #expect(pannedDisplay() == nil)
        try await bench.unlock(["a", "b", "c", "d", "e"])
        await bench.pass(3000)
        try await expectRest(bench)
        #expect(strip.columns.count == 5)
        try await bench.finish()
    }

    @Test(arguments: [true, false]) func quitMeanwhile(_ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right, focus: "b"), before = strip
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700)) }
        try await bench.restart(meanwhile: { _ in displaysClipWindows = { true } }) { workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling]) }
        #expect(pannedDisplay() == nil)
        try await expectRest(bench, from: isHeld ? before : nil)
        if isHeld { #expect(abs(strip.offset - before.offset) < 1e-6) }
        try await bench.finish()
    }

    @Test func aDisplayGoesMeanwhile() async throws {
        let (bench, _) = try await bench(.right)
        #expect(pan(.began))
        await drag(bench, to: -700)
        bench.setDisplays([BenchDisplay(1, "Small", 1440, 900)])
        await bench.pass(50)
        pan(.changed, -800)
        pan(.ended, -800)
        await bench.pass(3000)
        try await expectRest(bench)
        try await bench.finish()
    }

    /// A swipe on a row that is there but not free must not become a change of the workspace.
    @Test func aRowThatIsNotFree() async throws {
        let (bench, _) = try await bench()
        currentlyManipulatedWithMouseWindowId = bench["a"].windowId
        #expect(ask(.began) == .busy)
        currentlyManipulatedWithMouseWindowId = nil
        unsafe mouseForTests = (true, Point(x: 900, y: 500))
        #expect(ask(.began) == .busy)
        unsafe mouseForTests = mouseAtRest
        _ = bench.pause()
        try await bench.settle()
        #expect(ask(.began) == .busy)
        _ = bench.resume()
        try await bench.settle()
        #expect(ask(.began) == .taken && ask(.cancelled) == .taken)
        try await expectRest(bench)
        try await bench.finish()
    }

    // MARK: What becomes of a swipe

    /// What the switch log would say while this runs.
    private func notes(_ body: () async throws -> Void) async rethrows -> [String] {
        let before = notesSwipe
        var notes: [String] = []
        notesSwipe = { notes.append($0) }
        defer { notesSwipe = before }
        try await body()
        return notes
    }

    enum PicturesFail: CaseIterable { case never, always, later }

    /// To and fro at the beginning of a row between two displays, as somebody has swiped it. macOS can stop giving pictures of a window
    /// at any time, and a busy Mac says everything late and at once.
    @Test(arguments: PicturesFail.allCases, [false, true]) func toAndFroBetweenTwoDisplays(_ fail: PicturesFail, _ isBurst: Bool) async throws {
        let displays = RowFillTest.both, host = FakeHost(Dictionary(uniqueKeysWithValues: displays.map { (CGDirectDisplayID($0.monitorAppKitNsScreenScreensId), $0.visibleRect.cgRect) }))
        SwitchMotion.style = .soft
        let bench = try await PassBench(displays, motion: { $0.makeMotion(host: host, blur: FakeBlur()) })
        displaysClipWindows = { true }
        let pictures = FakeRowPictures()
        RowFill.shared = RowFill(pictures)
        host.liftsAtOnce = true
        bench.refreshesFollow = true
        workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling])
        for label in ["a", "b", "c", "d", "e"] { bench.window(label, on: "1") }
        try await bench.onePass()
        while focused != "a" { bench.command("focus left"); try await bench.settle() }
        await bench.pass(3000)
        if fail == .always { pictures.protected = Set(bench.windows.map(\.number)) }
        for round in 1 ... 12 {
            if fail == .later, round == 5 { pictures.protected = Set(bench.windows.map(\.number)) }
            let isForth = round % 2 == 1, before = (focused, strip.offset)
            let ways: [CGFloat] = isForth ? [-13, -33, -81, -133, -187, -239, -277, -316] : [25, 71, 93, 117, 128, 139, 150]
            let notes = await notes {
                #expect(pan(.began), "\(round)")
                for way in ways {
                    #expect(pan(.changed, way, isForth ? -2651 : 944), "\(round)")
                    if !isBurst { await bench.pass(17) }
                }
                #expect(pan(.ended, ways.last!, isForth ? -2651 : 944), "\(round)")
                await bench.pass(1500)
            }
            #expect(notes == [], "\(round): \(notes)")
            #expect(focused != before.0 || abs(strip.offset - before.1) > 0.1, "\(round): \(focused ?? "") at \(strip.offset)")
            #expect(pannedDisplay() == nil && !strip.isPanned)
        }
        try await expectRest(bench)
        try await bench.finish()
    }

    /// Each swipe that comes to nothing says so, and one that moves the row says nothing.
    @Test func whatTheLogSays() async throws {
        let (bench, _) = try await bench()
        unsafe mouseForTests = (true, Point(x: 900, y: 500))
        var notes = await notes { for _ in 0 ..< 5 { #expect(ask(.began) == .busy); await bench.pass(16) } }
        #expect(notes == ["not taken: the left button is down"])
        unsafe mouseForTests = mouseAtRest
        notes = await self.notes { #expect(pan(.began) && pan(.ended)); await bench.pass(600) }
        #expect(notes.count == 1 && notes[0].hasPrefix("ended without a step"), "\(notes)")
        notes = await self.notes {
            #expect(pan(.began))
            await drag(bench, to: -600)
            #expect(pan(.ended, -600))
            await bench.pass(600)
        }
        #expect(notes == [])
        // The pointer is somewhere else than one thinks
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [:])
        try await bench.settle()
        notes = await self.notes { #expect(ask(.began) == .noRow) }
        #expect(notes == ["no row under the pointer, on display 1"])
        workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling])
        try await bench.settle()
        try await expectRest(bench)
        try await bench.finish()
    }

    /// The swipe has its window, but the app in front doesn't say yet which of its windows has the focus. A second touch that
    /// comes to nothing meanwhile takes nothing back.
    @Test(arguments: [false, true], [100, 400]) func aSecondTouchBeforeTheFocusIsThere(_ slides: Bool, _ pause: Int) async throws {
        let (bench, _) = try await bench(slides: slides), before = strip
        bench["a"].benchApp.answers = .held
        bench.pressCommand(held: 1200) // The user could just be on the way to another app, so what it says counts
        #expect(pan(.began) && pan(.ended, -70, -800))
        await bench.pass(pause)
        #expect(focused == "a")
        #expect(pan(.began))
        await bench.pass(30)
        #expect(pan(.cancelled))
        await bench.pass(500)
        #expect(focused == "a")
        bench["a"].benchApp.answers = .after(0)
        await bench.pass(1000)
        try await expectRest(bench, from: before)
        #expect(focused == "b" && abs(strip.offset - 0.5) < 1e-6, "\(focused ?? "") at \(strip.offset)")
        try await bench.finish()
    }

    /// The row goes to the other display under the fingers. It has another width there, so they have it no longer.
    @Test(arguments: [true, false]) func toAnotherDisplayMeanwhile(_ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right)
        #expect(pan(.began))
        await drag(bench, to: -700)
        if !isHeld { #expect(pan(.ended, -700)) }
        bench.command("move-workspace-to-monitor --wrap-around next")
        await bench.pass(20)
        #expect(Workspace.get(byName: "1").workspaceMonitorInfo.displayID == 2 && pannedDisplay() == nil)
        #expect(ask(.changed, -900) == .busy)
        await bench.pass(800)
        try await bench.settle()
        #expect(!strip.isPanned && faults(bench) == [], "\(faults(bench))")
        try await bench.finish()
    }

    /// `on-focus-changed = ['move-mouse window-lazy-center']` runs while the row still glides.
    @Test func thePointerGoesWhereTheWindowWillStand() async throws {
        let (bench, _) = try await bench(.right)
        #expect(pan(.began))
        await drag(bench, to: -300)
        #expect(pan(.ended, -300, -900))
        await bench.pass(40)
        #expect(focused == "b" && pannedDisplay() == 1)
        let target = try #require(await mouseTargetRect(bench["b"])).cgRect
        try await expectRest(bench)
        let frame = bench["b"].frame.cgRect
        #expect(abs(target.midX - frame.midX) <= 1 && abs(target.midY - frame.midY) <= 1, "\(target), but it is at \(frame)")
        try await bench.finish()
    }

    /// Focus follows mouse: a window that the row has put under the pointer doesn't get the focus by a small movement of it, also
    /// if one came while the row was on its way.
    @Test func thePointerMovesALittleMeanwhile() async throws {
        let (bench, _) = try await bench()
        let pointer = Point(x: 1500, y: 500)
        unsafe mouseForTests = (false, pointer)
        defer { unsafe mouseForTests = mouseAtRest }
        for point in [Point(x: 300, y: 500), pointer] {
            mouseMoved(to: point) { _ in .unknown }
            try await bench.settle()
        }
        #expect(focused == "b")
        bench.command("focus left"); try await bench.settle()
        mouseMoved(to: pointer) { _ in .unknown }; try await bench.settle()
        #expect(focused == "a") // The swipe goes on to b, and c comes below the pointer
        #expect(pan(.began))
        await drag(bench, to: -100)
        #expect(pan(.ended, -100, -900))
        let after = try #require(bench.windows.first { $0.windowId.rawId == strip.panWindow }?.label)
        for step in 1 ... 12 {
            mouseMoved(to: Point(x: pointer.x + CGFloat(step) / 2, y: pointer.y)) { _ in .unknown }
            await bench.pass(16)
        }
        try await expectRest(bench)
        #expect(focused == after && after == "b")
        mouseMoved(to: Point(x: pointer.x + 9, y: pointer.y)) { _ in .unknown }
        try await bench.settle()
        #expect(focused == after)
        mouseMoved(to: Point(x: 300, y: 500)) { _ in .unknown } // Into another window it does
        try await bench.settle()
        #expect(bench.windows.first { $0.frame.contains(Point(x: 300, y: 500)) }?.label == focused)
        try await bench.finish()
    }

    /// The app shows another tab of its window while the row is held or glides, as when a shell ends. J's 30033.
    @Test(arguments: ["a", "b", "d"], [true, false]) func aTabChangesMeanwhile(_ label: String, _ isHeld: Bool) async throws {
        let (bench, _) = try await bench(.right), before = strip.offset
        #expect(pan(.began))
        await drag(bench, to: -400)
        if !isHeld { #expect(pan(.ended, -400, -900)) }
        bench.selectTab("tab", insteadOf: bench[label])
        await bench.pass(60)
        if isHeld {
            #expect(pan(.changed, -900), "the fingers have lost the row")
            await bench.pass(100)
            #expect(abs((strip.offset - before) * unit - 900) <= 1)
            #expect(pan(.ended, -900))
        }
        try await expectRest(bench)
        #expect(strip.columns.count == 5 && strip.contains(bench["tab"].windowId.rawId) && strip.offset > 0)
        try await bench.finish()
    }

    /// Two columns fill the display, and the fingers are beyond the end when a third one comes and goes. J's 30168.
    @Test func aWindowComesWhileTheRowIsBeyondItsEnd() async throws {
        let (bench, _) = try await bench(.one, ["a", "b"])
        #expect(pan(.began))
        await drag(bench, to: -340)
        let seen = bench["a"].frame.minX
        #expect(abs(seen + 113) <= 2)
        bench.open("c", inFront: false)
        await bench.pass(200) { #expect(abs(bench["a"].frame.minX - seen) <= 1) }
        #expect(strip.columns.count == 3)
        bench.close(bench["c"])
        await bench.pass(200) { #expect(abs(bench["a"].frame.minX - seen) <= 1) }
        pan(.cancelled)
        try await expectRest(bench)
        try await bench.finish()
    }

    /// Every column is as wide as its display, and there is another one beside it. J's 30287 and 30238.
    @Test(arguments: [Screens.right, .left, .tall], [true, false]) func theDisplayIsNeverEmpty(_ screens: Screens, _ clips: Bool) async throws {
        for count in [1, 3] {
            let (bench, _) = try await bench(screens, ["a", "b", "c"].prefix(count).map { $0 }, clips: clips)
            for _ in 0 ..< count where count > 1 { bench.command("resize width +2000"); bench.command("focus right"); try await bench.settle() }
            for _ in 1 ..< count { bench.command("focus left"); try await bench.settle() }
            let own = bench.displays[0].rect.cgRect
            func seen() -> CGFloat { bench.windows.map { $0.frame.cgRect.intersection(own) }.filter { !$0.isNull && $0.height > 100 }.map(\.width).reduce(0, +) }
            for end in [126, -126, -880, 500, -1500, -2600] as [CGFloat] {
                #expect(pan(.began))
                for step in 1 ... 20 {
                    pan(.changed, end * CGFloat(step) / 20)
                    await bench.pass(16) { #expect(seen() >= own.width * 0.44, "\(count), \(end): \(seen())"); #expect(trespassers(bench) == []) }
                }
                #expect(pan(.ended, end))
                await bench.pass(800) { #expect(seen() >= own.width * 0.44, "\(count), \(end), after it: \(seen())") }
                try await expectRest(bench, isFlush: false)
            }
            try await bench.finish()
        }
    }

    /// A window that keeps its 640 points in a column of 960 leaves the display before its column does. J's 30216.
    @Test(arguments: [Screens.right, .left]) func aWindowNarrowerThanItsColumn(_ screens: Screens) async throws {
        let (bench, _) = try await bench(screens, ["a"], focus: "a")
        for label in ["b", "c", "d"] {
            let window = bench.window(label, on: "1", at: Rect(topLeftX: 100, topLeftY: 100, width: 640, height: 700))
            window.refusesSizes = label != "c"
        }
        try await bench.onePass(); await bench.pass(1000)
        while focused != "a" { bench.command("focus left"); try await bench.settle() }
        #expect(bench["b"].frame.width == 640)
        for end in [-1380, 1200, -300, 500] as [CGFloat] {
            #expect(pan(.began))
            for step in 1 ... 40 {
                pan(.changed, end * CGFloat(step) / 40)
                await bench.pass(16) { #expect(trespassers(bench) == [], "\(end)") }
            }
            #expect(pan(.ended, end))
            await bench.pass(800) { #expect(trespassers(bench) == [], "\(end), after it") }
            try await bench.settle()
        }
        try await bench.finish()
    }

    // MARK: Rows of other kinds

    @Test(arguments: Screens.allCases, [true, false]) func oneColumn(_ screens: Screens, _ clips: Bool) async throws {
        let (bench, _) = try await bench(screens, ["a"], clips: clips), before = strip
        #expect(pan(.began))
        await drag(bench, to: -600)
        #expect(abs(strip.offset * unit - (screens == .left && !clips ? 0 : 200)) <= 1) // Without separate Spaces it would go all at once
        #expect(pan(.ended, -600, -4000))
        try await expectRest(bench, from: before)
        #expect(strip == before)
        try await bench.finish()
    }

    /// Its app doesn't get smaller than 2400 points.
    @Test(arguments: Screens.allCases, [true, false]) func aColumnWiderThanTheDisplay(_ screens: Screens, _ clips: Bool) async throws {
        let (bench, _) = try await bench(screens, ["a", "b", "c"], clips: clips)
        bench["b"].smallest = CGSize(width: 2400, height: 0)
        for command in ["focus right", "focus right", "focus left", "focus left"] { bench.command(command); try await bench.settle() }
        for (from, to) in [("a", "b"), ("b", "c")] {
            #expect(focused == from)
            #expect(pan(.began))
            for step in 1 ... 10 { pan(.changed, CGFloat(-60 * step)); await bench.pass(16) }
            #expect(pan(.ended, -600, -800))
            await bench.pass(800)
            try await bench.settle()
            #expect(focused == to && pannedDisplay() == nil && !strip.isPanned, "\(focused ?? "")")
            #expect(rests(strip).contains { $0.window == strip.focusedWindow && abs($0.offset - strip.offset) < 1e-6 })
        }
        try await bench.finish()
    }

    @Test func theRowUnderThePointerWithoutTheFocus() async throws {
        let (bench, _) = try await bench(.right)
        workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling, "11": .scrolling])
        let other = try #require(globalUnsortedMonitorInfos.first { $0.rect.minX == 1920 }?.visibleWorkspace)
        workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling, other.name: .scrolling])
        for label in ["x", "y", "z"] { bench.window(label, on: other.name) }
        try await bench.onePass()
        #expect(focused == "a")
        let offset = strips[other.name]!.strip.offset
        #expect(pan(.began, at: CGPoint(x: 2500, y: 400)))
        #expect(pannedDisplay() == 2)
        for step in 1 ... 10 { pan(.changed, CGFloat(80 * step)); await bench.pass(16) }
        #expect(strips[other.name]!.strip.offset != offset && focused == "a")
        #expect(pan(.ended, 800))
        await bench.pass(800)
        try await bench.settle()
        #expect(globalFocus.workspace === other && !strips[other.name]!.strip.isPanned && pannedDisplay() == nil)
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    @Test func noRowNoPan() async throws {
        let (bench, _) = try await bench()
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [:])
        try await bench.onePass()
        #expect(ask(.began) == .noRow && ask(.changed, 5) == .busy && ask(.ended, 5) == .busy && ask(.cancelled) == .busy)
        try await bench.finish()
    }

    // MARK: Any order

    /// Even numbers leave the widths alone: after a change of those also the keys leave a row between two columns.
    /// Whatever comes in between, the row ends at a place of the keys, every window where the strip has it, and nothing was ever on
    /// the other display.
    @Test(arguments: 0 ..< (ProcessInfo.processInfo.environment["WM_PAN_SEEDS"].flatMap { Int($0) } ?? 24), [false, true]) func anyOrder(_ seed: Int, _ onPictures: Bool) async throws {
        var random = BenchRandom(seed: UInt64(4000 + seed))
        let screens = Screens.allCases[seed % 4]
        let (bench, host) = try await bench(screens, slides: onPictures || seed % 5 == 0, clips: seed % 3 != 0)
        swipesPictures = onPictures
        if onPictures, seed % 2 == 1 { SwitchMotion.style = .soft }
        BenchClock.running.name = "StripPanTest \(seed)"
        var log: [String] = [], at: CGFloat = 0, opened = 0
        for app in bench.apps { app.answers = .after([0, 0, 10, 40, 150].randomElement(using: &random)!) }
        for _ in 0 ..< 60 {
            let left = Workspace.get(byName: "1").rootTilingContainer.allLeafWindowsRecursive.compactMap { $0 as? BenchWindow }
            switch Int.random(in: 0 ..< 20, using: &random) {
                case 0 ... 3: at = 0; log.append("began \(pan(.began))")
                case 4 ... 10: at += .random(in: -500 ... 500, using: &random); log.append("changed \(at) \(pan(.changed, at))")
                case 11 ... 13:
                    let velocity = CGFloat.random(in: -2000 ... 2000, using: &random)
                    log.append("ended \(at) \(velocity) \(pan(.ended, at, velocity))")
                case 14: log.append("cancelled \(pan(.cancelled, at))")
                case 15:
                    let command = ["focus left", "focus right", "move left", "move right", "resize width -200", "resize width +300", "center-column"].prefix(seed % 2 == 0 ? 4 : 7).randomElement(using: &random)!
                    log.append(command)
                    run(command, bench)
                case 16 where left.count < 7: opened += 1; log.append("open"); bench.open("n\(opened)", inFront: .random(using: &random))
                case 17 where left.count > 2:
                    let window = left.randomElement(using: &random)!
                    log.append("close \(window.label)")
                    bench.close(window)
                case 18:
                    let window = left.randomElement(using: &random)
                    log.append("click \(window?.label ?? "")")
                    if let window { bench.click(window) }
                case 19 where onPictures:
                    host.mood = Bool.random(using: &random) ? .agrees : .refuses
                    log.append("pictures: \(host.mood)")
                default: break
            }
            let time = [0, 5, 16, 16, 40, 120, 400].randomElement(using: &random)!
            log.append("\(time) ms")
            var found: [String] = []
            await bench.pass(time) { if found.isEmpty { found = trespassers(bench) } }
            #expect(found == [], "\(seed): \(log)")
            if !found.isEmpty { break }
        }
        pan(.cancelled)
        await bench.pass(1500)
        #expect(!host.isCovered(1) && host.held.isEmpty && !SwitchDriver.shared.isHeld(1), "\(seed): \(log)")
        try await expectRest(bench, isFlush: seed % 2 == 0, "\(seed): \(log)")
        try await bench.finish()
    }
}

extension BenchWindow {
    fileprivate func app(_ bench: PassBench) -> BenchApp { benchApp }
}
