@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FramePlanTest {
    // MARK: Against today's pass

    @Test func thePlanHasTheRecordedFramesAndStoresWhatThePassStores() async throws {
        var differences: [String] = []
        for golden in GoldenCase.all {
            // The plan
            let bench = try await golden.makeBench()
            try await golden.prepare(bench)
            try await beforeThePlan(bench)
            let known = Self.known(bench)
            let before = TreePicture(), logged = bench.log.events.count
            let plan = FramePlan.make(known), again = FramePlan.make(known)
            differences += TreePicture().differences(from: before).map { "\(golden.name): planning changed \($0)" }
            if bench.log.events.count != logged { differences.append("\(golden.name): planning asked an app") }
            if text(plan) != text(again) { differences.append("\(golden.name): the second plan is another one") }
            differences += GoldenFrames.differences(golden.name, Self.asked(plan, bench))
            differences += faults(plan, known, bench).map { "\(golden.name): \($0)" }
            if !plan.store() { differences.append("\(golden.name): not stored") }
            let stored = layoutState()
            // Stored, the plan is still the same, apart from windows that were fullscreen until now
            if plan.endFullscreen.isEmpty { differences += frameDifferences(FramePlan.make(known), plan).map { "\(golden.name): \($0)" } }
            try await bench.finish()

            // Today's pass, from the same start
            let other = try await golden.makeBench()
            try await golden.prepare(other)
            try await other.onePass()
            let passed = layoutState()
            if stored != passed {
                differences += zip(stored, passed).filter { $0 != $1 }.map { "\(golden.name): stored \($0), the pass \($1)" }
                if stored.count != passed.count { differences.append("\(golden.name): other nodes") }
            }
            try await other.finish()
        }
        #expect(differences.isEmpty, "\(differences.prefix(40).joined(separator: "\n"))")
    }

    // MARK: Free windows

    private static func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Rect {
        Rect(topLeftX: x, topLeftY: y, width: width, height: height)
    }

    private static let left = Point(x: 0.25, y: 0.5), size = CGSize(width: 600, height: 400)
    /// As a window waits in the corner of `.wide`.
    private static let corner = rect(1919, 1079, 600, 400)

    /// "w from home 480,540" and so on, for every shown window of the plan.
    private func shown(_ plan: FramePlan) -> [String] {
        plan.displays.flatMap(\.windows).map { "\($0.window) from \($0.source) \(benchText($0.topLeft, $0.size))" }
    }

    @Test func twoFreeWindowsGoAndComeBack() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1", floating: true), b = bench.window("b", on: "1", floating: true)
        let display = bench.displays[0]
        let frames = [a.windowId: Self.rect(100, 100, 700, 500), b.windowId: Self.rect(900, 400, 500, 300)]
        var known = frames.mapValues { FramePlan.Known(sight: .stays, seen: $0, home: .init($0, on: display.rect)) }
        var plan = FramePlan.make(known)
        #expect(shown(plan) == [] && plan.displays[0].stays.map(\.sight) == [.inSight, .inSight])

        #expect(display.setVisibleWorkspace(Workspace.get(byName: "2")))
        plan = FramePlan.make(known)
        #expect(plan.hidden.map { "\($0.window) \(benchText($0.topLeft, $0.size))" } == ["a 1919,1079", "b 1919,1079"])
        for hidden in plan.hidden { // Where the plan sent them
            known[hidden.window.windowId]?.sight = .returns
            known[hidden.window.windowId]?.seen?.topLeftX = hidden.topLeft.x
            known[hidden.window.windowId]?.seen?.topLeftY = hidden.topLeft.y
        }
        #expect(FramePlan.make(known).hidden.map(\.topLeft) == plan.hidden.map(\.topLeft)) // They are in the list each time

        #expect(display.setVisibleWorkspace(Workspace.get(byName: "1")))
        #expect(shown(FramePlan.make(known)) == ["a from home 100,100", "b from home 900,400"])
        try await bench.finish()
    }

    @Test func aFreeWindowThatComesBackAlwaysGetsAPlace() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        let home = FramePlan.Home(position: Self.left, size: Self.size), saved = FramePlan.Home(position: Point(x: 0.5, y: 0.25), size: Self.size)
        func plan(_ known: FramePlan.Known?) -> [String] { shown(FramePlan.make(known.map { [window.windowId: $0] } ?? [:])) }
        #expect(plan(.init(sight: .returns, seen: Self.corner, home: home, saved: saved)) == ["w from home 480,540"])
        #expect(plan(.init(sight: .returns, seen: nil, home: home)) == ["w from home 480,540"])
        #expect(plan(.init(sight: .returns, seen: Self.rect(700, 300, 600, 400), home: home)) == ["w from home 480,540"]) // macOS moved it
        #expect(plan(.init(sight: .returns, seen: Self.corner, saved: saved)) == ["w from saved 960,270"])
        #expect(plan(.init(sight: .returns, seen: Self.corner)) == ["w from middle 660,352.5"])
        window.lastFloatingSize = nil // Now nobody knows its size
        #expect(plan(.init(sight: .returns)) == ["w from middle 320,200.8"])
        try await bench.finish()
    }

    /// A dialog is in the tree before the window list was read. It stays where its app opened it.
    @Test func aWindowNobodyHasLookedAtIsLeftAlone() async throws {
        for paused in [false, true] {
            let bench = try await PassBench()
            let window = bench.window("w", on: "1", floating: true)
            let home = FramePlan.Home(position: Self.left, size: Self.size)
            func plan(_ known: FramePlan.Known?) -> FramePlan { FramePlan.make(known.map { [window.windowId: $0] } ?? [:], paused: paused) }
            for known in [nil, .init(), .init(home: home), .init(saved: home), .init(ask: .init(size: Self.size)), .init(sight: .stays, home: home)] as [FramePlan.Known?] {
                #expect(shown(plan(known)) == [] && plan(known).displays[0].stays.map(\.sight) == [.unknown])
            }
            // Now it has been seen
            let there = plan(.init(seen: Self.rect(200, 150, 500, 300)))
            #expect(shown(there) == [] && there.displays[0].stays.map(\.sight) == [.inSight])
            #expect(shown(plan(.init(seen: Self.corner, saved: home))) == ["w from saved 480,540"])
            try await bench.finish()
        }
    }

    /// The owner looked before the app had carried out the way to the corner, or macOS tells of the corner late. Whatever
    /// it is called, a window in its corner comes back.
    @Test func aHiddenWindowNeverStays() async throws {
        for (displays, corner) in [([BenchDisplay].one, Self.corner), (.one, Self.rect(1918, 1078, 600, 400)),
                                   (.dock(.left), Self.rect(-520, 1040, 600, 400))] { // Beside the Dock an app stops above the corner
            let bench = try await PassBench(displays)
            let window = bench.window("w", on: "1", floating: true)
            let home = FramePlan.Home(position: Self.left, size: Self.size)
            for paused in [false, true] {
                for sight in [FramePlan.Sight.stays, .returns, .appears] {
                    let plan = FramePlan.make([window.windowId: .init(sight: sight, seen: corner, home: home)], paused: paused)
                    #expect(shown(plan) == ["w from home 480,540"], "\(corner) \(sight)")
                }
            }
            // A little more of it in sight, and the user may have put it there
            let strip = Self.rect(displays[0].visibleRect.maxX - 3, displays[0].visibleRect.maxY - 3, 600, 400)
            #expect(shown(FramePlan.make([window.windowId: .init(sight: .stays, seen: strip, home: home)])) == [])
            #expect(shown(FramePlan.make([window.windowId: .init(sight: .appears, seen: strip, home: home)])) == ["w from home 480,540"])
            try await bench.finish()
        }
    }

    @Test func aFreeWindowThatIsShownIsNotCorrected() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        for (seen, sight) in [(Self.rect(1860, 300, 600, 400), FramePlan.Staying.Sight.onlyAStrip),
                              (Self.rect(100, 0, 600, 400), .inSight), (nil, .unknown)] {
            let plan = FramePlan.make([window.windowId: .init(sight: .stays, seen: seen, home: home)])
            #expect(shown(plan) == [])
            #expect(plan.displays[0].stays.map(\.sight) == [sight])
            #expect(plan.displays[0].stays[0].frame.map { benchText($0.topLeftCorner, $0.size) } == seen.map { benchText($0.topLeftCorner, $0.size) })
        }
        // On no display at all, as after its display went away
        let plan = FramePlan.make([window.windowId: .init(sight: .stays, seen: Self.rect(2500, 300, 600, 400), home: home)])
        #expect(shown(plan) == ["w from home 480,540"])
        try await bench.finish()
    }

    @Test func aFreeWindowThatAppearsInSightStaysThere() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        func plan(_ seen: Rect) -> [String] {
            let plan = FramePlan.make([window.windowId: .init(sight: .appears, seen: seen, home: home)])
            return shown(plan) + plan.displays[0].stays.map { "stays \($0.sight)" }
        }
        #expect(plan(Self.rect(700, 300, 600, 400)) == ["stays inSight"])
        #expect(plan(Self.rect(1500, 300, 600, 400)) == ["stays inSight"]) // Over the edge, as before the Mac was locked
        #expect(plan(Self.rect(1860, 300, 60, 50)) == ["stays inSight"]) // Small, but all of it
        #expect(plan(Self.rect(1860, 300, 600, 400)) == ["w from home 480,540"])
        #expect(plan(Self.corner) == ["w from home 480,540"])
        try await bench.finish()
    }

    /// The first plan after a crash or an update: the windows still wait where the last run put them.
    @Test func afterARestartWindowsInTheCornerAreInSight() async throws {
        for paused in [false, true] { // Pausing and quitting before anything else was seen
            let bench = try await PassBench()
            bench.window("free", on: "1", floating: true)
            bench.window("saved", on: "1", floating: true)
            bench.window("tiled", on: "1")
            bench.window("away", on: "2", floating: true)
            var known: FramePlan.Knowledge = [:]
            for window in bench.windows { known[window.windowId] = .init(seen: Self.corner) }
            known[bench.windows[1].windowId]?.saved = .init(position: Self.left, size: Self.size)
            let plan = FramePlan.make(known, paused: paused)
            #expect(shown(plan) == ["tiled from slot 0,25 1920x1054", "free from middle 660,352.5", "saved from saved 480,540"]
                + (paused ? ["away from middle 660,352.5"] : []))
            #expect(plan.hidden.map { "\($0.window)" } == (paused ? [] : ["away"]))
            try await bench.finish()
        }
    }

    @Test func whatACommandAskedForGoesBeforeTheHome() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        func plan(_ sight: FramePlan.Sight, _ topLeft: Point?, _ size: CGSize?) -> [String] {
            shown(FramePlan.make([window.windowId: .init(sight: sight, seen: Self.rect(700, 300, 600, 400), home: home, ask: .init(topLeft: topLeft, size: size))]))
        }
        let place = Point(x: 10, y: 40), wide = CGSize(width: 900, height: 500)
        for sight in [FramePlan.Sight.stays, .returns, .appears] {
            #expect(plan(sight, place, wide) == ["w from ask 10,40 900x500"])
            #expect(plan(sight, place, nil) == ["w from ask 10,40"])
        }
        #expect(plan(.stays, nil, wide) == ["w from ask 700,300 900x500"])
        #expect(plan(.returns, nil, wide) == ["w from home 480,540 900x500"])
        #expect(plan(.stays, Point(x: 5000, y: 40), wide) == ["w from ask 1020,40 900x500"]) // On a display that is gone
        // Pushed out to the left until a strip is in sight. That small it would be gone
        let known = FramePlan.Known(sight: .stays, seen: Self.rect(-540, 300, 600, 400), home: home, ask: .init(size: CGSize(width: 500, height: 400)))
        #expect(shown(FramePlan.make([window.windowId: known])) == ["w from home 480,540 500x400"])
        try await bench.finish()
    }

    /// Arranged on a large display, hidden, and shown on a small one: as asked there it would be a strip at the edge.
    @Test func anOpenAskIsFittedToTheDisplay() async throws {
        let bench = try await PassBench([BenchDisplay(1, "Large", 2560, 1440)])
        let window = bench.window("w", on: "1", floating: true), large = bench.displays[0].rect
        func plan(_ sight: FramePlan.Sight, _ ask: FramePlan.Ask) -> [String] {
            shown(FramePlan.make([window.windowId: .init(sight: sight, seen: Self.rect(1511, 981, 600, 400), ask: ask)]))
        }
        let lowerThird = FramePlan.Ask(topLeft: Point(x: 0, y: 968.3), size: CGSize(width: 2560, height: 471.7), display: large)
        let right = FramePlan.Ask(topLeft: Point(x: 1280, y: 360), size: CGSize(width: 700, height: 500), display: large)
        #expect(plan(.returns, lowerThird) == ["w from ask 0,968.3 2560x471.7"])
        bench.setDisplays([BenchDisplay(1, "Small", 1512, 982)])
        FramePlan.prepareDisplays()
        for sight in [FramePlan.Sight.stays, .returns, .appears] {
            #expect(plan(sight, lowerThird) == ["w from ask 0,510.3 1512x471.7"])
            #expect(plan(sight, right) == ["w from ask 756,245.5 700x500"])
        }
        try await bench.finish()

        // The same on a second display: the workspace is on the first one by now
        let two = try await PassBench(.sideBySide)
        let other = two.window("w", on: "1", floating: true)
        for display in [two.displays[1].rect, nil] {
            let ask = FramePlan.Ask(topLeft: Point(x: 2720, y: 450), size: CGSize(width: 600, height: 400), display: display)
            #expect(shown(FramePlan.make([other.windowId: .init(sight: .returns, seen: Self.corner, ask: ask)])) == ["w from ask 960,540 600x400"])
        }
        // Mostly on the second one, it would be sent back as soon as the ask has ended
        let across = FramePlan.Ask(topLeft: Point(x: 1700, y: 300), size: CGSize(width: 600, height: 400), display: two.displays[0].rect)
        #expect(shown(FramePlan.make([other.windowId: .init(sight: .stays, seen: Self.rect(300, 300, 600, 400), ask: across)])) == ["w from ask 1320,300 600x400"])
        try await two.finish()
    }

    /// A terminal rounds what it is asked for. That is its place from then on, and where the user drags it later too.
    @Test func whatTheAppMadeOfAnAskIsItsPlace() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true), display = bench.displays[0]
        for taken in [Self.rect(0, 25, 1912, 1048), Self.rect(300, 200, 1912, 1048)] {
            var known: FramePlan.Knowledge = [window.windowId: .init(sight: .stays, seen: taken, home: .init(taken, on: display.rect))] // The ask has ended
            #expect(shown(FramePlan.make(known)) == [])
            known[window.windowId]?.sight = .returns
            known[window.windowId]?.seen = Self.rect(1919, 1079, 1912, 1048)
            let back = shown(FramePlan.make(known))
            #expect(back == [taken.minX == 0 ? "w from home 0,25" : "w from home 8,32"]) // All of it on the display
        }
        try await bench.finish()
    }

    /// A free window is made fullscreen by one plan. The next ones must not bring it back home before it is there.
    @Test func fullscreenOutlivesTheNextPlan() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        window.isFullscreen = true
        var known: FramePlan.Knowledge = [window.windowId: .init(sight: .returns, seen: Self.corner, home: .init(position: Self.left, size: Self.size))]
        let plan = FramePlan.make(known)
        #expect(shown(plan) == ["w from fullscreen 0,25 1920x1055"])
        #expect(plan.store() && !window.isFullscreen)
        let sent = plan.displays[0].windows[0]
        known[window.windowId]?.ask = .init(topLeft: sent.topLeft, size: sent.size) // As the caller must
        #expect(shown(FramePlan.make(known)) == ["w from ask 0,25 1920x1055"])
        try await bench.finish()
    }

    /// The same home on the display the workspace is on by then.
    @Test func theHomeOfAFreeWindowOnTheSecondDisplay() async throws {
        let bench = try await PassBench(.sideBySide)
        let second = Workspace.get(byName: "2")
        #expect(bench.displays[1].setVisibleWorkspace(second))
        let window = bench.window("w", on: "2", floating: true)
        let home = FramePlan.Home(Self.rect(2100, 200, 500, 400), on: bench.displays[1].rect)
        #expect(benchText(home.position, home.size) == benchText(Point(x: 0.1125, y: 200.0 / 900), CGSize(width: 500, height: 400)))
        let known: FramePlan.Knowledge = [window.windowId: .init(sight: .returns, seen: Self.rect(3519, 899, 500, 400), home: home)]
        let there = FramePlan.make(known)
        #expect(shown(there) == ["w from home 2100,200"] && there.displays[1].windows.count == 1 && there.displays[1].id == 2)

        #expect(bench.displays[0].setVisibleWorkspace(second)) // Moved to the first one
        let here = FramePlan.make(known)
        #expect(shown(here) == ["w from home 216,240"] && here.displays[0].windows.count == 1 && here.displays[0].id == 1)
        try await bench.finish()
    }

    // MARK: Displays

    @Test func aDisplayThatGoes() async throws {
        let bench = try await PassBench(.sideBySide)
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        let shownThere = bench.window("shown", on: "2", floating: true), tiled = bench.window("tiled", on: "2")
        let home = FramePlan.Home(Self.rect(2100, 200, 500, 400), on: bench.displays[1].rect)
        var known: FramePlan.Knowledge = [
            shownThere.windowId: .init(sight: .stays, seen: Self.rect(2100, 200, 500, 400), home: home),
            tiled.windowId: .init(sight: .stays, seen: Self.rect(1920, 25, 1600, 874)),
        ]
        bench.setDisplays(.one)
        let before = FramePlan.make(known) // The tree has not heard of it
        #expect(reasons(before) == ["shown": .displayGone, "tiled": .displayGone])
        #expect(before.hidden.isEmpty)

        FramePlan.prepareDisplays()
        let hidden = FramePlan.make(known)
        #expect(hidden.hidden.map { "\($0.window) on \($0.display) \(benchText($0.topLeft, $0.size))" }.sorted()
            == ["shown on 1 1919,1079", "tiled on 1 1919,1079 1920x1054"])

        #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: "2")))
        for sight in [FramePlan.Sight.stays, .returns, .appears] { // `stays`: it was not hidden in between, and nothing shows it now
            known[shownThere.windowId]?.sight = sight
            #expect(shown(FramePlan.make(known)) == ["tiled from slot 0,25 1920x1054", "shown from home 216,240"])
        }
        try await bench.finish()
    }

    @Test func aDisplayThatTurnsOrGetsSmaller() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1", floating: true)
        var known: FramePlan.Knowledge = [window.windowId: .init(sight: .returns, seen: Self.corner, home: .init(Self.rect(1200, 600, 600, 400), on: bench.displays[0].rect))]
        #expect(shown(FramePlan.make(known)) == ["w from home 1200,600"])
        bench.setDisplays(.portrait)
        #expect(shown(FramePlan.make(known)) == ["w from home 480,1066.7"]) // Moved to the left, so that all of it is there
        bench.setDisplays([BenchDisplay(1, "Small", 1280, 720)])
        #expect(shown(FramePlan.make(known)) == ["w from home 680,320"])
        // Larger than the display: it gets a size, and its title bar is not under the menu bar
        known[window.windowId]?.seen = Self.rect(1279, 719, 1800, 1000)
        #expect(shown(FramePlan.make(known)) == ["w from home 0,25 1280x695"])
        known[window.windowId]?.home = .init(position: Point(x: 0.1, y: 0), size: Self.size)
        known[window.windowId]?.seen = Self.rect(1279, 719, 600, 400)
        #expect(shown(FramePlan.make(known)) == ["w from home 128,25"])
        try await bench.finish()
    }

    /// The layout follows the shape of the display before it is planned, not one refresh later.
    @Test func theRowTurnsWithItsDisplay() async throws {
        let bench = try await PassBench()
        for i in 1 ... 2 { bench.window("w\(i)", on: "1") }
        let root = Workspace.get(byName: "1").rootTilingContainer
        #expect(root.orientation == .h && root.autoRootOrientation == .h)
        bench.setDisplays(.portrait)
        FramePlan.prepareDisplays()
        #expect(root.orientation == .v)
        #expect(FramePlan.make([:]).rows.map(\.orientation) == [.v])
        try await bench.finish()
    }

    /// Another resolution at the same place. The tree still has the old rect until the change has settled.
    @Test func aNewResolutionCountsAtOnce() async throws {
        let bench = try await PassBench(gaps: Gaps(inner: .init(vertical: 10, horizontal: 10), outer: .init(left: 8, bottom: 8, top: 8, right: 8)))
        bench.window("a", on: "1")
        bench.window("b", on: "1").isFullscreen = true
        bench.window("away", on: "2")
        bench.windows[0].markAsMostRecentChild()
        bench.setDisplays([BenchDisplay(1, "Wide", 2560, 1440, dock: .bottom)])
        func frames() -> [String] {
            let plan = FramePlan.make([:])
            return shown(plan) + plan.hidden.map { "\($0.window) hides \(benchText($0.topLeft, $0.size))" }
        }
        let early = frames()
        #expect(early == ["a from slot 8,33 1267x1318", "b from slot 1285,33 1267x1318", "away hides 2559,1359 2544x1318"])
        FramePlan.prepareDisplays()
        #expect(frames() == early)
        bench.windows[1].isFullscreen = true
        bench.windows[1].markAsMostRecentChild()
        #expect(frames()[1] == "b from fullscreen 8,33 2544x1319")
        try await bench.finish()
    }

    /// macOS lists no display for a moment, for example behind a KVM switch.
    @Test func withoutADisplayThereIsNothingToDo() async throws {
        let bench = try await PassBench(.sideBySide)
        let free = bench.window("free", on: "1", floating: true)
        bench.window("tiled", on: "1")
        bench.window("away", on: "3")
        FramePlan.prepareDisplays()
        let known = Self.known(bench), before = TreePicture()
        unsafe testMonitorInfos = []
        FramePlan.prepareDisplays()
        for paused in [false, true] {
            let plan = FramePlan.make(known, paused: paused)
            #expect(plan.displays.isEmpty && plan.hidden.isEmpty && Set(reasons(plan).values) == [.displayGone])
            #expect(plan.store())
        }
        unsafe testMonitorInfos = bench.displays
        FramePlan.prepareDisplays()
        #expect(TreePicture().differences(from: before) == [])
        #expect(FramePlan.make(known).displays[0].stays.map(\.window) == [free])
        try await bench.finish()
    }

    @Test func planningCreatesNoWorkspace() async throws {
        let bench = try await PassBench(.sideBySide)
        let shown = bench.displays[1].visibleWorkspace
        let window = bench.window("w", on: shown.name)
        #expect(bench.displays[0].bindWorkspace(shown)) // The second display shows nothing now
        bench.window("there", on: "3")
        Workspace.get(byName: "3").bind(to: bench.displays[1].toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate(), adaptiveWeight: 1, index: 0)
        let before = TreePicture()
        let plan = FramePlan.make(Self.known(bench))
        #expect(TreePicture().differences(from: before) == [])
        #expect(plan.displays[1].workspace == nil)
        #expect(reasons(plan) == ["there": .displayShowsNothing])
        #expect(plan.hidden.map(\.window) == [window])
        FramePlan.prepareDisplays()
        #expect(FramePlan.make(Self.known(bench)).displays.allSatisfy { $0.workspace != nil })
        try await bench.finish()
    }

    // MARK: Left alone

    /// The tab in front takes the place, tiled or free. The ones behind it are not windows to move. Hidden, all wait.
    @Test func aTabGroup() async throws {
        let bench = try await PassBench()
        bench.server.fails = true // The bench has no tabs, so it must not say what these are
        for floating in [false, true] {
            let name = floating ? "free" : "tiled"
            bench.window("\(name)Front", on: "1", app: name, floating: floating, at: Self.rect(300, 300, 600, 400))
            bench.window("\(name)Behind", on: "1", app: name, floating: floating, at: Self.rect(300, 300, 600, 400)).lifeStatus = .invisible
        }
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        let known = Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.windowId, FramePlan.Known(sight: .returns, seen: Self.corner, home: home)) })
        let plan = FramePlan.make(known)
        #expect(shown(plan) == ["tiledFront from slot 0,25 1920x1054", "freeFront from home 480,540"])
        #expect(reasons(plan) == ["tiledBehind": .takesNoSpace, "freeBehind": .takesNoSpace])
        #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: "2")))
        #expect(FramePlan.make(known).hidden.map { "\($0.window) \(benchText($0.topLeft, $0.size))" }.sorted()
            == ["freeBehind 1919,1079", "freeFront 1919,1079", "tiledBehind 1919,1079", "tiledFront 1919,1079 1920x1054"])
        try await bench.finish()
    }

    /// Another tab comes to the front after the group was moved. With the entry of the old one it stays there.
    @Test func anotherTabOfAGroupKeepsItsPlace() async throws {
        let bench = try await PassBench()
        bench.server.fails = true
        let old = bench.window("old", on: "1", app: "tabs", floating: true), new = bench.window("new", on: "1", app: "tabs", floating: true)
        new.lifeStatus = .invisible
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        var known: FramePlan.Knowledge = [old.windowId: .init(sight: .stays, seen: Self.rect(100, 100, 600, 400), home: home)]
        (old.lifeStatus, new.lifeStatus) = (.invisible, .alive)
        known[new.windowId] = known.removeValue(forKey: old.windowId)
        let plan = FramePlan.make(known)
        #expect(shown(plan) == [] && plan.displays[0].stays.map(\.window) == [new])
        // Also if the group is hidden meanwhile
        known[new.windowId]?.sight = .returns
        #expect(shown(FramePlan.make(known)) == ["new from home 480,540"])
        try await bench.finish()
    }

    @Test func aDraggedWindowIsNotPlaced() async throws {
        let bench = try await PassBench()
        let tiled = bench.window("tiled", on: "1"), other = bench.window("other", on: "1"), free = bench.window("free", on: "1", floating: true)
        let slot = FramePlan.make([:]).displays[0].windows.first { $0.window === other }?.topLeft
        for window in [tiled, free] {
            for sight in [FramePlan.Sight.stays, .returns, .appears] {
                let known = [window.windowId: FramePlan.Known(sight: sight, seen: Self.corner, ask: .init(topLeft: Point(x: 10, y: 40)))]
                for paused in [false, true] {
                    let plan = FramePlan.make(known, held: window.windowId, paused: paused)
                    #expect(reasons(plan) == [window.label: .heldByMouse])
                    #expect(plan.displays[0].windows.first { $0.window === other }?.topLeft == slot) // The others keep their slots
                }
            }
            // Another workspace is shown while it is dragged. It is hidden once it is let go
            #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: "2")))
            let plan = FramePlan.make([:], held: window.windowId)
            #expect(reasons(plan) == [window.label: .heldByMouse] && plan.hidden.count == 2)
            #expect(FramePlan.make([:]).hidden.count == 3)
            #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: "1")))
        }
        try await bench.finish()
    }

    // MARK: Hidden windows

    /// An app that never answers: nobody has seen its windows since the start. They are planned like any others.
    @Test func aSilentApp() async throws {
        let bench = try await PassBench(.wideAndTall) // Hidden windows wait in the left corner, which needs their width
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        bench.window("free", on: "1", floating: true)
        bench.window("tiled", on: "1")
        bench.window("hiddenFree", on: "3", floating: true)
        bench.window("hiddenTiled", on: "3")
        for window in bench.windows { window.lastFloatingSize = nil }
        Workspace.get(byName: "3").bind(to: bench.displays[0].toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate(), adaptiveWeight: 1, index: 0)
        let plan = FramePlan.make([:])
        #expect(shown(plan) == ["tiled from slot 0,25 1920x1054"])
        #expect(plan.displays[0].stays.map(\.sight) == [.unknown])
        // As far out as the display is wide, not in the right corner: that would show the whole window on the other display
        #expect(plan.hidden.map { "\($0.window) on \($0.display) \(benchText($0.topLeft, $0.size))" } == ["hiddenFree on 1 -1919,1079", "hiddenTiled on 1 -1919,1079 1920x1054"])
        try await bench.finish()
    }

    @Test func theLeftCornerUsesTheLargerWidth() async throws {
        let bench = try await PassBench(FramePlanTest.displayBehindTheCorner)
        let free = bench.window("free", on: "2", floating: true)
        free.lastFloatingSize = CGSize(width: 500, height: 400)
        func x(_ known: FramePlan.Known?) -> CGFloat? { FramePlan.make(known.map { [free.windowId: $0] } ?? [:]).hidden.first { $0.window === free }?.topLeft.x }
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        #expect(x(.init(seen: Self.rect(100, 100, 600, 400))) == -599)
        #expect(x(.init(seen: Self.rect(100, 100, 600, 400), ask: .init(size: CGSize(width: 900, height: 400)))) == -899)
        #expect(x(.init(seen: Self.rect(100, 100, 1000, 400), ask: .init(size: CGSize(width: 900, height: 400)))) == -999)
        #expect(x(.init(home: home)) == -599)
        #expect(x(nil) == -499)
        let tiled = bench.window("tiled", on: "2")
        for (seen, wanted) in [(CGFloat(600), CGFloat(-1919)), (2500, -2499)] { // It is to be 1920 wide
            let plan = FramePlan.make([tiled.windowId: .init(seen: Self.rect(100, 100, seen, 400))])
            #expect(plan.hidden.first { $0.window === tiled }?.topLeft == Point(x: wanted, y: 1079))
        }
        try await bench.finish()
    }

    /// Nobody sees a hidden window change its size, so it gets the one of its slot there.
    @Test func hiddenTilesHaveTheSizeOfTheirSlot() async throws {
        let bench = try await PassBench()
        for i in 1 ... 2 { bench.window("w\(i)", on: "2") }
        bench.window("free", on: "2", floating: true)
        func hidden() -> [String] { FramePlan.make(Self.known(bench)).hidden.map { "\($0.window) \(benchText(nil, $0.size))" } }
        let before = hidden()
        #expect(before == ["w1 960x1054", "w2 960x1054", "free \(benchText(nil, nil))"])
        let state = layoutState()
        #expect(FramePlan.make(Self.known(bench)).store())
        #expect(layoutState() == state) // Hidden workspaces are not stored
        bench.window("w3", on: "2") // The layout changes while nobody sees it
        #expect(hidden() == ["w1 640x1054", "w2 640x1054", "w3 640x1054", "free \(benchText(nil, nil))"])
        let slots = FramePlan.make(Self.known(bench)).hidden.compactMap(\.slot)
        #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: "2")))
        let windows = FramePlan.make(Self.known(bench)).displays[0].windows
        #expect(zip(windows, slots).allSatisfy { $0.topLeft == $1.topLeftCorner && $0.size == $1.size } && windows.count == 3)
        try await bench.finish()
    }

    /// The layout changes while nobody sees it, then Keep layout is switched off, and the workspace is shown. The windows are
    /// side by side, as the layout had them last.
    @Test func hiddenTilesThatBecomeFreeKeepTheirSlots() async throws {
        let bench = try await PassBench()
        for i in 1 ... 3 { bench.window("w\(i)", on: "2") }
        var known: FramePlan.Knowledge = [:]
        for hidden in FramePlan.make(Self.known(bench)).hidden { // Its slot is its home, and it has the size
            guard let slot = hidden.slot else { continue }
            known[hidden.window.windowId] = .init(
                sight: .returns, seen: Self.rect(hidden.topLeft.x, hidden.topLeft.y, slot.width, slot.height), home: .init(slot, on: bench.displays[0].rect),
            )
        }
        for window in bench.windows { window.bindAsFloatingWindow(to: Workspace.get(byName: "2")) }
        #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: "2")))
        #expect(shown(FramePlan.make(known)) == ["w1 from home 0,25", "w2 from home 640,25", "w3 from home 1280,25"])
        try await bench.finish()
    }

    @Test func zoomWaitsWithoutTheOnePoint() async throws {
        for (displays, zoom, other) in [([BenchDisplay].one, Point(x: 1920, y: 1080), Point(x: 1919, y: 1079)),
                                        (FramePlanTest.displayBehindTheCorner, Point(x: -600, y: 1080), Point(x: -599, y: 1079))] {
            let bench = try await PassBench(displays)
            bench.server.fails = true
            let app = OtherApp(bundleId: "us.zoom.xos")
            let window = PlanWindow(900, app), plain = PlanWindow(901)
            for window in [window, plain] { window.bindAsFloatingWindow(to: Workspace.get(byName: "2")) }
            let known = [window, plain].map { ($0.windowId, FramePlan.Known(seen: Self.rect(100, 100, 600, 400))) }
            #expect(FramePlan.make(Dictionary(uniqueKeysWithValues: known)).hidden.map(\.topLeft) == [zoom, other])
            for window in [window, plain] { window.unbindFromParent() }
            try await bench.finish()
        }
    }

    @Test func aDisplayBehindTheCornerCountsMoreThanOneBesideIt() async throws {
        let bench = try await PassBench(Self.displayBehindTheCorner)
        let window = bench.window("w", on: "2", at: Self.rect(100, 100, 1920, 400))
        #expect(FramePlan.make(Self.known(bench)).hidden.map(\.topLeft) == [Point(x: -1919, y: 1079)])
        #expect(window.nodeMonitorInfo?.isMain == true)
        try await bench.finish()
    }

    /// "w on 1 1919,1079" for every hidden window.
    private func waiting(_ plan: FramePlan) -> [String] { plan.hidden.map { "\($0.window) on \($0.display) \(benchText($0.topLeft, nil))" } }

    /// A window of 600 x 400 on a hidden workspace of each display, "w1" on the first and so on.
    private func hideOneOnEach(_ displays: [BenchDisplay]) async throws -> (PassBench, FramePlan.Knowledge) {
        let bench = try await PassBench(displays)
        FramePlan.prepareDisplays()
        var known: FramePlan.Knowledge = [:]
        for (index, display) in displays.enumerated() {
            let workspace = Workspace.get(byName: "hidden\(index + 1)")
            #expect(display.bindWorkspace(workspace))
            let window = bench.window("w\(index + 1)", on: workspace.name, floating: true)
            known[window.windowId] = .init(sight: .stays, seen: Self.rect(display.rect.minX + 100, display.rect.minY + 100, 600, 400))
        }
        return (bench, known)
    }

    private static let upper = BenchDisplay(2, "Upper", x: 160, y: -900, 1600, 900)

    /// The lower one covers both bottom corners of the upper one, and would show its hidden windows whole.
    @Test func twoDisplaysAboveEachOther() async throws {
        let (bench, known) = try await hideOneOnEach([.wide, Self.upper])
        #expect(waiting(FramePlan.make(known)) == ["w1 on 1 1919,1079", "w2 on 1 1919,1079"])
        // A tile keeps the size of its slot on its own display
        bench.window("tiled", on: "hidden2")
        let tiled = FramePlan.make(known).hidden.first { "\($0.window)" == "tiled" }
        #expect(tiled?.display == 1 && tiled?.size == CGSize(width: 1600, height: 874))
        try await bench.finish()
    }

    /// One above the main display and one on its right, so windows wait in the left corner, by their width.
    @Test func threeDisplaysInAnL() async throws {
        let (bench, known) = try await hideOneOnEach([.wide, Self.upper, BenchDisplay(3, "Right", x: 1920, y: 0, 1920, 1080)])
        #expect(waiting(FramePlan.make(known)) == ["w1 on 1 -599,1079", "w2 on 1 -599,1079", "w3 on 3 3839,1079"])
        var wider = known
        wider[bench.windows[1].windowId]?.ask = .init(size: CGSize(width: 900, height: 400))
        #expect(waiting(FramePlan.make(wider))[1] == "w2 on 1 -899,1079")
        try await bench.finish()
    }

    @Test func aWideDisplayBelowTwoNarrowOnes() async throws {
        func narrow(_ id: Int, _ x: CGFloat) -> BenchDisplay { BenchDisplay(id, "Narrow \(id)", x: x, y: -1000, 1700, 1000) }
        // The lower one is wider than both together
        let (bench, known) = try await hideOneOnEach([BenchDisplay(1, "Low", 3840, 1440), narrow(2, 220), narrow(3, 1920)])
        #expect(waiting(FramePlan.make(known)) == ["w1 on 1 3839,1439", "w2 on 1 3839,1439", "w3 on 1 3839,1439"])
        try await bench.finish()
        // As wide as both together: each has its outer corner, with one point in sight
        let (other, there) = try await hideOneOnEach([BenchDisplay(1, "Low", 3400, 1440), narrow(2, 0), narrow(3, 1700)])
        #expect(waiting(FramePlan.make(there)) == ["w1 on 1 3399,1439", "w2 on 2 -599,-1", "w3 on 3 3399,-1"])
        try await other.finish()
    }

    /// The windows of the upper display that wait on the lower one get a corner of their own display, and come home.
    @Test func theLowerDisplayIsUnpluggedWhileWindowsWaitThere() async throws {
        for lowerIsMain in [true, false] {
            let displays = lowerIsMain ? [.wide, Self.upper]
                : [BenchDisplay(1, "Lower", x: -160, y: 900, 1920, 1080), BenchDisplay(2, "Upper", x: 0, y: 0, 1600, 900)]
            var (bench, known) = try await hideOneOnEach(displays)
            let window = bench.windows[1], id = window.windowId, home = FramePlan.Home(known[id]!.seen!, on: displays[1].rect)
            let before = FramePlan.make(known).hidden.first { $0.window === window }
            #expect(before?.display == 1)
            let corner = before?.topLeft ?? .zero
            // macOS leaves it there, or brings it to the display that is left
            for seen in [Self.rect(corner.x, corner.y, 600, 400), Self.rect(500, 300, 600, 400)] {
                known[id] = .init(sight: .returns, seen: seen, home: home)
                bench.setDisplays([BenchDisplay(2, "Upper", 1600, 900)])
                if !lowerIsMain { // It has not moved, so it counts before the tree has heard of the change
                    #expect(waiting(FramePlan.make(known)).contains("w2 on 2 1599,899"))
                }
                FramePlan.prepareDisplays()
                #expect(waiting(FramePlan.make(known)).contains("w2 on 2 1599,899"))
                let paused = shown(FramePlan.make(known, paused: true))
                #expect(paused.contains("w2 from home 100,100"))
            }
            try await bench.finish()
        }
    }

    /// However large the window and wherever the displays are: nothing is right of the display that reaches furthest right,
    /// so its right corner is free. Only a Dock there could take that away.
    @Test func aHugeWindowFindsAFreeCornerToo() async throws {
        var (bench, known) = try await hideOneOnEach([
            BenchDisplay(1, "Upper", 1000, 1000), BenchDisplay(2, "Lower", x: -4000, y: 1000, 9000, 1000), BenchDisplay(3, "Lowest", x: -9000, y: 2000, 20000, 500),
        ])
        for id in known.keys { known[id]?.seen = Self.rect(100, 100, 30000, 9000) }
        #expect(waiting(FramePlan.make(known)) == ["w1 on 3 10999,2499", "w2 on 3 10999,2499", "w3 on 3 10999,2499"])
        try await bench.finish()
    }

    /// One on the left, and one that touches the main display only at its bottom right corner.
    fileprivate static let displayBehindTheCorner: [BenchDisplay] = [
        .wide, BenchDisplay(2, "Left", x: -1512, y: 98, 1512, 982), BenchDisplay(3, "Diagonal", x: 1920, y: 1080, 1600, 900),
    ]

    // MARK: Pausing and storing

    /// Pausing and quitting ask for the frames the workspace gets when it is shown.
    @Test func pausedEveryWorkspaceIsAsItIsWhenShown() async throws {
        let bench = try await PassBench()
        for name in ["1", "2"] {
            for i in 1 ... 2 { bench.window("tiled\(name)\(i)", on: name) }
            bench.window("free\(name)", on: name, floating: true)
        }
        let home = FramePlan.Home(position: Self.left, size: Self.size)
        let known = Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.windowId, FramePlan.Known(sight: .returns, seen: Self.corner, home: home)) })
        let paused = FramePlan.make(known, paused: true)
        #expect(paused.hidden.isEmpty)
        var one: [String] = []
        for name in ["1", "2"] {
            #expect(bench.displays[0].setVisibleWorkspace(Workspace.get(byName: name)))
            one += shown(FramePlan.make(known))
        }
        #expect(shown(paused).sorted() == one.sorted() && one.count == 6)
        try await bench.finish()
    }

    /// The user hides an app or minimizes a window, switches away or not, and quits. What waits in a corner has to come out,
    /// though nobody can see it: later nobody is there to do it.
    @Test func beforeQuittingAlsoWindowsOutOfSightComeOut() async throws {
        let bench = try await PassBench(.sideBySide)
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        let other = Workspace.get(byName: "3")
        #expect(bench.displays[1].bindWorkspace(other) && bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        let home = FramePlan.Home(Self.rect(2100, 200, 500, 400), on: bench.displays[1].rect), corner = Self.rect(3519, 899, 500, 400)
        var known: FramePlan.Knowledge = [:]
        let sights: [(String, FramePlan.Known)] = [
            ("parked", .init(sight: .returns, home: home)), // Nobody sees it, so the list doesn't have it
            ("seen in the corner", .init(sight: .appears, seen: corner, home: home)),
            ("without a home", .init(sight: .returns, seen: corner)),
            ("in sight", .init(sight: .stays, seen: Self.rect(2100, 200, 500, 400), home: home)),
            ("never seen", .init()),
        ]
        for (name, it) in sights {
            for (place, parent) in [("app", other.macOsNativeHiddenAppsWindowsContainer), ("shown app", Workspace.get(byName: "2").macOsNativeHiddenAppsWindowsContainer),
                                    ("dock", macosMinimizedWindowsContainer), ("popup", macosPopupWindowsContainer),
                                    ("native", other.macOsNativeFullscreenWindowsContainer)] as [(String, NonLeafTreeNodeObject)] {
                let window = bench.window("\(name), \(place)", on: "3")
                window.lastFloatingSize = CGSize(width: 500, height: 400)
                window.bind(to: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                known[window.windowId] = it
            }
        }
        let plan = FramePlan.make(known, paused: true)
        #expect(plan.hidden.isEmpty && shown(plan) == [])
        // Minimized windows that other suites leave behind have the same numbers
        let out = plan.broughtOut.filter { one in bench.windows.contains { $0 === one.window } }
        #expect(out.map { "\($0.window) from \($0.source) \(benchText($0.topLeft, $0.size))" }.sorted() == [
            "parked, app from home 2100,200", "parked, dock from home 216,240", "parked, shown app from home 2100,200",
            "seen in the corner, app from home 2100,200", "seen in the corner, dock from home 216,240", "seen in the corner, shown app from home 2100,200",
            "without a home, app from middle 2470,262.5", "without a home, dock from middle 710,352.5", "without a home, shown app from middle 2470,262.5",
        ])
        #expect(FramePlan.make(known).broughtOut.isEmpty) // Only then
        try await bench.finish()
    }

    /// A tiled window that waits in the corner on a workspace whose windows float by now.
    @Test func pausedATileOfAWorkspaceThatFloatsComesOut() async throws {
        let bench = try await PassBench()
        let window = bench.window("w", on: "1")
        workspaceMenuSetWindowModes(default: .automatic, workspaces: ["1": .native])
        let known: FramePlan.Knowledge = [window.windowId: .init(sight: .returns, seen: Self.corner, home: .init(position: Self.left, size: Self.size))]
        #expect(reasons(FramePlan.make(known)) == ["w": .workspaceFloats])
        #expect(FramePlan.make(known, paused: true).broughtOut.map { benchText($0.topLeft, $0.size) } == ["480,540"])
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:])
        try await bench.finish()
    }

    /// 1/3 of 2560 and its like have no exact number. A plan that was stored must not move its own windows.
    @Test func aStoredPlanIsExactlyTheNextOne() async throws {
        for width in [CGFloat(944), 1080, 1512, 1920, 2560, 3440] {
            let bench = try await PassBench([BenchDisplay(1, "Any", width, 1080)])
            for count in 1 ... 7 {
                bench.window("w\(count)", on: "1")
                for round in 1 ... 3 {
                    let plan = FramePlan.make([:])
                    #expect(plan.store())
                    #expect(frameDifferences(FramePlan.make([:]), plan) == [], "\(count) windows on \(width) points, round \(round)")
                }
            }
            try await bench.finish()
        }
    }

    /// Sizes from a larger display. Spreading the difference evenly, as today, gives the small window less than nothing.
    @Test func noTileGetsLessThanNothing() async throws {
        for (stored, wanted) in [([1700, 200], [966.3, 113.7]), ([5000, 100], [980, 100]), ([700, 460], [660, 420]),
                                 ([3000, 40, 30, 1000], [660, 100, 100, 220]), ([-50, 1000], [100, 980])] as [([CGFloat], [CGFloat])] {
            for orientation in [Orientation.h, .v] {
                // 1080 points for the tiles on both axes: one point less than the display for a column
                let bench = try await PassBench([BenchDisplay(1, "Square", 1080, 1081, menuBar: 0)])
                for i in stored.indices { bench.window("w\(i)", on: "1") }
                let root = Workspace.get(byName: "1").rootTilingContainer
                root.changeOrientation(orientation)
                for (window, weight) in zip(root.children, stored) { window.setWeight(orientation, weight) }
                let plan = FramePlan.make([:])
                func lengths(_ plan: FramePlan) -> [CGFloat] { plan.displays[0].windows.map { (orientation == .h ? $0.size!.width : $0.size!.height) } }
                #expect(zip(lengths(plan), wanted).allSatisfy { abs($0 - $1) < 0.1 }, "\(stored) \(orientation): \(lengths(plan))")
                #expect(abs(lengths(plan).reduce(0, +) - 1080) < 0.01)
                #expect(plan.store())
                #expect(root.children.map { $0.getWeight(orientation) } == plan.rows[0].weights)
                let next = FramePlan.make([:])
                #expect(frameDifferences(next, plan) == [] && next.rows[0].weights == plan.rows[0].weights)
                try await bench.finish()
            }
        }
    }

    /// Too many windows for the smallest size: they are all the same, and there is something of each.
    @Test func twentyWindowsInASmallRow() async throws {
        let bench = try await PassBench([BenchDisplay(1, "Small", 1000, 800)])
        for i in 0 ..< 20 { bench.window("w\(i)", on: "1") }
        let root = Workspace.get(byName: "1").rootTilingContainer
        for (i, window) in root.children.enumerated() { window.setWeight(root.orientation, i == 0 ? 900 : 5) }
        let plan = FramePlan.make([:])
        #expect(plan.displays[0].windows.allSatisfy { abs($0.size!.width - 50) < 0.01 } && plan.store())
        #expect(frameDifferences(FramePlan.make([:]), plan) == [])
        try await bench.finish()
    }

    @Test func anOldPlanIsNotStored() async throws {
        let changes: [@MainActor (PassBench) -> Void] = [
            { $0.windows[1].unbindFromParent() },
            { ($0.windows[0].parent as? TilingContainer)?.layout = .accordion },
            { ($0.windows[0].parent as? TilingContainer)?.changeOrientation(.v) },
            { $0.window("new", on: "1") },
            { $0.windows[2].bindAsFloatingWindow(to: Workspace.get(byName: "2")) },
        ]
        for (index, change) in changes.enumerated() {
            let bench = try await PassBench()
            for i in 1 ... 2 { bench.window("w\(i)", on: "1") }
            bench.window("free", on: "1", floating: true)
            let plan = FramePlan.make([:])
            change(bench)
            let before = TreePicture()
            #expect(!plan.store(), "change \(index)")
            #expect(TreePicture().differences(from: before) == [])
            #expect(FramePlan.make([:]).store())
            try await bench.finish()
        }
    }

    // MARK: Random trees

    /// Each tree is planned as it is, then the window modes are applied and the plan is compared with today's pass.
    ///
    /// Before changing FramePlan.swift for good, run ten thousand: WM_PLAN_TREES sets the number of trees, WM_PLAN_SEED
    /// the first seed, so several runs can share them.
    @Test func everyWindowOfARandomTreeHasOnePlace() async throws {
        let environment = ProcessInfo.processInfo.environment
        let count = environment["WM_PLAN_TREES"].flatMap(Int.init) ?? 1000
        let first = environment["WM_PLAN_SEED"].flatMap(UInt64.init) ?? 1
        let bench = try await PassBench()
        bench.server.fails = true // Else native tabs would take these windows, which are not the bench's, for closed tabs
        let trees = RandomTrees()
        var found: [String] = []
        for seed in first ..< first + UInt64(count) {
            let known = trees.arrange(seed: seed, bench)
            let paused = seed % 10 == 0
            let before = TreePicture()
            let plan = FramePlan.make(known, held: trees.held, paused: paused)
            var wrong = faults(plan, known, bench, held: trees.held, paused: paused)
            wrong += TreePicture().differences(from: before).map { "planning changed \($0)" }
            if text(FramePlan.make(known, held: trees.held, paused: paused)) != text(plan) { wrong.append("the second plan is another one") }
            if paused, !plan.hidden.isEmpty { wrong.append("hides while paused") }
            if !paused, !plan.broughtOut.isEmpty { wrong.append("brings out what nobody can see") }
            wrong += lostOnTheWay(after: plan, known, bench, held: trees.held, paused: paused)
            wrong += try await trees.differencesFromTodaysPass(paused: paused)
            for shown in plan.displays.flatMap(\.windows) { trees.seen["from \(shown.source)", default: 0] += 1 }
            for staying in plan.displays.flatMap(\.stays) { trees.seen["stays, \(staying.sight)", default: 0] += 1 }
            trees.seen["hidden", default: 0] += plan.hidden.count
            trees.seen["brought out", default: 0] += plan.broughtOut.count
            for one in plan.leftAlone { trees.seen[one.reason.rawValue, default: 0] += 1 }
            found += wrong.map { "seed \(seed): \($0)" }
            if found.count > 20 { break }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        // The trees reach every outcome
        let outcomes = FramePlan.Reason.allCases.map(\.rawValue) + FramePlan.Shown.Source.allCases.map { "from \($0)" }
            + FramePlan.Staying.Sight.allCases.map { "stays, \($0)" } + RandomTrees.Difference.allCases.map(\.rawValue) + ["hidden", "brought out"]
        let missing = Set(outcomes).subtracting(trees.seen.keys)
        #expect(count < 1000 || missing.isEmpty, "Never happened: \(missing.sorted())")
        print("\(count) trees: " + trees.seen.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        trees.clear()
        try await bench.finish()
    }

    // MARK: Time

    /// Prints numbers and checks none: they depend on the machine and on the build.
    @Test func theTimeForSixtyWindowsOnNineWorkspaces() async throws {
        let bench = try await PassBench(.sideBySide, gaps: Gaps(inner: .init(vertical: 10, horizontal: 10), outer: .init(left: 8, bottom: 8, top: 8, right: 8)))
        workspaceMenuSetTilingLayouts(default: .free, workspaces: Dictionary(uniqueKeysWithValues: (1 ... 9).map {
            ("\($0)", .shaped([.followScreen, .grid(stacked: nil), .centered(stacked: nil)][$0 % 3]))
        }))
        for i in 0 ..< 60 { bench.window("w\(i)", on: "\(i % 9 + 1)", app: "app\(i % 12)", floating: i % 10 == 9) }
        conformWorkspaceLayouts()
        let known = Self.known(bench)
        var times: [Double] = []
        for _ in 0 ..< 1000 {
            let start = ContinuousClock.now
            let plan = FramePlan.make(known)
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            #expect(plan.hidden.count + plan.displays.map { $0.windows.count + $0.stays.count }.reduce(0, +) == 60)
        }
        times.sort()
        print(String(format: "A plan for 60 windows on 9 workspaces (%@ build): median %.3f ms, p95 %.3f ms, longest %.3f ms",
                     isDebug ? "debug" : "release", times[500], times[950], times[999]))
        try await bench.finish()
    }
}

// MARK: - Helpers

extension FramePlanTest {
    /// What a pass does before it computes frames.
    private func beforeThePlan(_ bench: PassBench) async throws {
        FramePlan.prepareDisplays()
        await refreshModel_nonCancellable()
        guard TrayMenuModel.shared.isEnabled else { return }
        var result: Result<Void, any Error>?
        let task = Task { @MainActor in
            do { try await enforceWorkspaceWindowModes(); result = .success(()) } catch { result = .failure(error) }
        }
        try await bench.until("the modes are applied") { result != nil }
        await task.value
        try result?.get()
        conformWorkspaceLayouts()
    }

    /// What the caller knows about the windows of the bench, with today's homes.
    private static func known(_ bench: PassBench) -> FramePlan.Knowledge {
        var known: FramePlan.Knowledge = [:]
        for window in bench.windows where !window.isClosed {
            let seen = window.place.end
            let home = window.hiddenProportionalPosition.map { FramePlan.Home(position: $0, size: window.lastFloatingSize ?? seen.size) }
            known[window.windowId] = .init(sight: home == nil ? .stays : .returns, seen: seen, home: home)
        }
        return known
    }

    /// As `GoldenFrames.asked`: what each window of the bench would be asked for. The golden frames say nothing about the
    /// size of a hidden window, which today's pass leaves alone.
    private static func asked(_ plan: FramePlan, _ bench: PassBench) -> [String: GoldenFrame] {
        var frames = Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.label, GoldenFrame()) })
        for shown in plan.displays.flatMap(\.windows) { frames["\(shown.window)"] = GoldenFrame(topLeft: shown.topLeft, size: shown.size) }
        for hidden in plan.hidden { frames["\(hidden.window)"] = GoldenFrame(topLeft: hidden.topLeft) }
        return frames
    }

    /// Of the windows on workspaces. Other suites leave minimized windows and popups behind, which are in every plan too.
    private func reasons(_ plan: FramePlan) -> [String: FramePlan.Reason] {
        Dictionary(uniqueKeysWithValues: plan.leftAlone.filter { $0.window.nodeWorkspace != nil }.map { ("\($0.window)", $0.reason) })
    }

    /// Every number of the plan, unrounded.
    private func text(_ plan: FramePlan) -> String {
        func id(_ node: TreeNode) -> String { "\(ObjectIdentifier(node))" }
        var lines: [String] = []
        for display in plan.displays {
            lines.append("display \(display.id) \(display.rect) \(display.visibleRect) \(display.workspace?.name ?? "-")")
            lines += display.windows.map { "shown \(id($0.window)) \($0.workspace.name) \($0.topLeft) \(String(describing: $0.size)) \($0.source)" }
            lines += display.stays.map { "stays \(id($0.window)) \($0.workspace.name) \(String(describing: $0.frame)) \($0.sight)" }
        }
        lines += plan.hidden.map { "hidden \(id($0.window)) \($0.display) \($0.topLeft) \(String(describing: $0.slot))" }
        lines += plan.leftAlone.map { "left \(id($0.window)) \($0.reason)" }
        lines += plan.broughtOut.map { "out \(id($0.window)) \($0.topLeft) \(String(describing: $0.size)) \($0.source)" }
        lines += plan.rows.map { "row \(id($0.container)) \($0.orientation) \($0.children.map(id)) \($0.weights)" }
        lines += plan.rects.map { "rect \(id($0.node)) \(String(describing: $0.physical)) \(String(describing: $0.virtual))" }
        lines += plan.endFullscreen.map { "ends \(id($0))" }
        return lines.joined(separator: "\n")
    }

    /// Down to the last digit.
    private func frameDifferences(_ new: FramePlan, _ old: FramePlan) -> [String] {
        let new = new.displays.flatMap(\.windows), old = old.displays.flatMap(\.windows)
        guard new.map(\.window) == old.map(\.window) else { return ["other windows after storing"] }
        return zip(new, old).filter { $0.topLeft != $1.topLeft || $0.size != $1.size }
            .map { "\($0.window) moves from \($1.topLeft) \(String(describing: $1.size)) to \($0.topLeft) \(String(describing: $0.size)) after storing" }
    }

    /// Follows the windows of a plan as their owner does, which hands the plan's own values into the next one: each window
    /// is where it was sent, and keeps its home. The next plan asks for the same frames, and once everything is shown every
    /// free window that was hidden is home.
    private func lostOnTheWay(after plan: FramePlan, _ known: FramePlan.Knowledge, _ bench: PassBench, held: OpaqueWindowId?, paused: Bool) -> [String] {
        let sizes = known.mapValues { $0.seen?.size }
        var known = known, homes: [(window: Window, home: FramePlan.Home)] = [], found: [String] = []
        for shown in plan.displays.flatMap(\.windows) {
            let id = shown.window.windowId, size = shown.size ?? known[id]?.seen?.size
            var it = known[id] ?? .init()
            it.sight = .stays
            it.ask = shown.source == .fullscreen ? .init(topLeft: shown.topLeft, size: shown.size) : nil
            it.seen = size.map { Rect(topLeftX: shown.topLeft.x, topLeftY: shown.topLeft.y, width: $0.width, height: $0.height) }
            known[id] = it
        }
        for hidden in plan.hidden {
            let id = hidden.window.windowId
            var it = known[id] ?? .init()
            if it.sight != .returns, let seen = it.seen, let display = bench.displays.first(where: { showing(seen, on: $0) >= 100 }) {
                it.home = .init(seen, on: display.rect) // Asked away from a place in sight
            }
            it.sight = .returns // An ask stays open while the window is hidden
            let size = hidden.size ?? it.seen?.size
            it.seen = size.map { Rect(topLeftX: hidden.topLeft.x, topLeftY: hidden.topLeft.y, width: $0.width, height: $0.height) }
            known[id] = it
            if hidden.window.isFloating, !hidden.window.isFullscreen, hidden.window.lifeStatus == .alive, it.ask == nil, let home = it.home { homes.append((hidden.window, home)) }
        }

        let next = FramePlan.make(known, held: held, paused: paused)
        let shown = Dictionary(uniqueKeysWithValues: plan.displays.flatMap(\.windows).map { (ObjectIdentifier($0.window), $0) })
        for again in next.displays.flatMap(\.windows) {
            guard let old = shown[ObjectIdentifier(again.window)] else { found.append("\(again.window) was not planned before"); continue }
            // A title bar under the menu bar and the like are only put right when a window comes back
            if !isNear(old.topLeft, again.topLeft) || !isNear(old.size, again.size) {
                found.append("\(again.window) is sent from \(old.topLeft) \(String(describing: old.size)) to \(again.topLeft) \(String(describing: again.size)) \(again.source)")
            }
        }
        if next.hidden.map(\.window) != plan.hidden.map(\.window) { found.append("other windows are hidden") }
        for (new, old) in zip(next.hidden, plan.hidden) where !isNear(new.topLeft, old.topLeft) {
            // Smaller than before it may fit in a better corner
            if let was = sizes[old.window.windowId] ?? nil, let size = new.size, size.width < was.width || size.height < was.height { continue }
            // In the left corner a window that was wider than its slot comes closer once it has the new size
            if new.topLeft.y != old.topLeft.y || new.topLeft.x < old.topLeft.x || new.size == nil { found.append("\(new.window) waits elsewhere: \(old.topLeft), \(new.topLeft)") }
        }

        let all = Dictionary(uniqueKeysWithValues: FramePlan.make(known, paused: true).displays.flatMap { display in
            display.windows.map { (ObjectIdentifier($0.window), (display.id, $0)) }
        })
        for (window, home) in homes {
            guard let (id, back) = all[ObjectIdentifier(window)] else { found.append("\(window) has a home and does not come back"); continue }
            guard let display = bench.displays.first(where: { $0.monitorAppKitNsScreenScreensId == Int(id) }) else { found.append("\(window) comes back to no display"); continue }
            let wanted = atHome(home, known[window.windowId]?.seen?.size ?? home.size, on: display)
            if back.source != .home || !isNear(back.topLeft, wanted) { found.append("\(window) comes back from \(back.source) to \(back.topLeft), its home is \(wanted)") }
        }
        return found
    }

    /// Where a window with this home belongs, worked out apart from the plan.
    private func atHome(_ home: FramePlan.Home, _ size: CGSize, on display: BenchDisplay) -> Point {
        let rect = display.rect, area = display.visibleRect
        let width = size.width > rect.width ? area.width : size.width, height = size.height > rect.height ? area.height : size.height
        let x = min(rect.minX + home.position.x * rect.width, rect.maxX - width), y = min(rect.minY + home.position.y * rect.height, rect.maxY - height)
        return Point(x: max(x, rect.minX), y: max(y, area.minY))
    }

    private func isNear(_ a: Point, _ b: Point) -> Bool { max(abs(a.x - b.x), abs(a.y - b.y)) < 0.01 }
    private func isNear(_ a: CGSize?, _ b: CGSize?) -> Bool {
        if let a, let b { max(abs(a.width - b.width), abs(a.height - b.height)) < 0.01 } else { a == nil && b == nil }
    }

    /// How much of a frame a display shows, on the axis where it shows less.
    private func showing(_ frame: Rect, on display: BenchDisplay) -> CGFloat {
        showing(frame, in: display.rect)
    }

    private func showing(_ frame: Rect, in rect: Rect) -> CGFloat {
        max(0, min(min(frame.maxX, rect.maxX) - max(frame.minX, rect.minX), min(frame.maxY, rect.maxY) - max(frame.minY, rect.minY)))
    }

    /// No more than two points in the usable area of any display.
    private func isHidden(_ frame: Rect, _ bench: PassBench) -> Bool { bench.displays.allSatisfy { showing(frame, in: $0.visibleRect) <= 2 } }

    /// What is wrong with a plan whatever the tree. It uses the displays of the bench and the tree, not the plan's.
    private func faults(_ plan: FramePlan, _ known: FramePlan.Knowledge, _ bench: PassBench, held: OpaqueWindowId? = nil, paused: Bool = false) -> [String] {
        var found: [String] = []
        // Every window has one place
        var places: [ObjectIdentifier: Int] = [:]
        let shown = plan.displays.flatMap(\.windows).map(\.window) + plan.displays.flatMap(\.stays).map(\.window)
        for window in shown + plan.hidden.map(\.window) + plan.leftAlone.map(\.window) + plan.broughtOut.map(\.window) { places[ObjectIdentifier(window), default: 0] += 1 }
        let windows = TreePicture.roots.flatMap(\.allLeafWindowsRecursive)
        found += windows.filter { places[ObjectIdentifier($0)] != 1 }.map { "\($0) has \(places[ObjectIdentifier($0)] ?? 0) places" }
        if places.count != windows.count { found.append("\(places.count) windows are planned, \(windows.count) are in the tree") }

        // The displays are the ones there are
        func text(_ id: Int, _ rect: Rect, _ visible: Rect) -> String { "\(id) \(rect) \(visible)" }
        let real = bench.displays.map { text($0.monitorAppKitNsScreenScreensId, $0.rect, $0.visibleRect) }
        if plan.displays.map({ text(Int($0.id), $0.rect, $0.visibleRect) }) != real { found.append("other displays") }
        func ownDisplay(_ window: Window) -> BenchDisplay? {
            window.nodeWorkspace?.nodeMonitorInfo.flatMap { monitor in bench.displays.first { $0.rect.topLeftCorner == monitor.rect.topLeftCorner } }
        }

        for row in plan.rows { // Nobody gets less than the smallest size, or than an even share of a room too small for that
            let smallest = min(100, row.weights.reduce(0, +) / CGFloat(row.weights.count) / 2)
            if row.weights.min()! < smallest - 0.01 { found.append("a row has a window too small: \(row.weights)") }
        }
        for (planned, display) in zip(plan.displays, bench.displays) {
            for window in planned.windows.map(\.window) + planned.stays.map(\.window) where ownDisplay(window)?.monitorAppKitNsScreenScreensId != display.monitorAppKitNsScreenScreensId {
                found.append("\(window) is planned for display \(planned.id)")
            }
            let noRoom = Set(planned.windows.filter { $0.source == .slot && ($0.size?.width == 0 || $0.size?.height == 0) }.map(\.workspace.name))
            for one in planned.windows {
                let it = known[one.window.windowId] ?? .init()
                if one.workspace !== one.window.nodeWorkspace { found.append("\(one.window) is planned for workspace \(one.workspace.name)") }
                let size = one.size ?? it.seen?.size ?? it.home?.size ?? it.saved?.size ?? one.window.lastFloatingSize ?? CGSize(width: 100, height: 100)
                let frame = Rect(topLeftX: one.topLeft.x, topLeftY: one.topLeft.y, width: size.width, height: size.height)
                let isOut = showing(frame, on: display) < min(100, frame.width, frame.height) - 0.01
                switch one.source {
                    case .slot: // Too many windows with gaps in a small place get less than nothing, as they always have
                        if isOut, !noRoom.contains(one.workspace.name) { found.append("\(one.window) has a slot out of sight: \(frame)") }
                    case .ask:
                        if let topLeft = it.ask?.topLeft {
                            if isOut { found.append("\(one.window) is asked out of sight: \(frame)") }
                            let asked = Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height)
                            if "\(it.ask?.display ?? display.rect)" == "\(display.rect)", showing(asked, on: display) >= min(100, size.width, size.height),
                               display.rect.contains(asked.center), one.topLeft != topLeft {
                                found.append("\(one.window) was asked to \(topLeft), and is sent to \(one.topLeft)")
                            }
                        } else if it.sight != .stays, isOut {
                            found.append("\(one.window) gets a size out of sight: \(frame)")
                        }
                    case .fullscreen, .home, .saved, .otherDisplay, .middle:
                        if isOut { found.append("\(one.window) is out of sight from \(one.source): \(frame)") }
                        if frame.minY < display.visibleRect.minY { found.append("\(one.window) has its title bar under the menu bar") }
                }
                if one.window.isFloating, it.sight == .returns, it.ask == nil, !one.window.isFullscreen, let home = it.home {
                    let wanted = atHome(home, it.seen?.size ?? home.size, on: display)
                    if one.source != .home || !isNear(one.topLeft, wanted) { found.append("\(one.window) comes from \(one.source) to \(one.topLeft), its home is \(wanted)") }
                }
            }
            for staying in planned.stays {
                let it = known[staying.window.windowId]
                if let seen = it?.seen { // Else nobody has looked yet
                    let most = bench.displays.map { showing(seen, on: $0) }.max() ?? 0
                    if it?.sight == .returns || it?.sight == .appears && most < min(100, seen.width, seen.height) || isHidden(seen, bench) {
                        found.append("\(staying.window) is out of sight, and gets no place")
                    }
                } else if it?.sight == .returns { found.append("\(staying.window) was asked away, and gets no place") }
                if it?.ask != nil, it?.seen != nil { found.append("\(staying.window) was asked for something, and stays") }
                if staying.frame.map({ "\($0)" }) != it?.seen.map({ "\($0)" }) { found.append("\(staying.window) stays elsewhere") }
            }
        }

        for one in plan.broughtOut {
            let it = known[one.window.windowId] ?? .init()
            if it.sight != .returns, it.seen.map({ !isHidden($0, bench) }) ?? true { found.append("\(one.window) was not hidden, and is brought out") }
            let size = one.size ?? it.seen?.size ?? it.home?.size ?? it.saved?.size ?? one.window.lastFloatingSize ?? CGSize(width: 100, height: 100)
            let frame = Rect(topLeftX: one.topLeft.x, topLeftY: one.topLeft.y, width: size.width, height: size.height)
            if !bench.displays.contains(where: { showing(frame, on: $0) >= min(100, frame.width, frame.height) - 0.01 }) { found.append("\(one.window) is brought out of sight: \(frame)") }
        }
        for one in plan.leftAlone where [.hiddenApp, .minimized, .workspaceFloats].contains(one.reason) && paused && one.window.windowId != held {
            let it = known[one.window.windowId]
            if it?.sight == .returns || it?.seen.map({ isHidden($0, bench) }) ?? false { found.append("\(one.window) stays hidden") }
        }

        for hidden in plan.hidden {
            guard let own = ownDisplay(hidden.window), let there = bench.displays.first(where: { $0.monitorAppKitNsScreenScreensId == Int(hidden.display) }) else {
                found.append("\(hidden.window) hides on display \(hidden.display)"); continue
            }
            // With the size it has, and with the one it will have
            for size in [known[hidden.window.windowId]?.seen?.size, hidden.size].compactMap({ $0 }) {
                func isSeen(at topLeft: Point) -> Bool {
                    bench.displays.contains { showing(Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height), on: $0) > 2 }
                }
                func corners(_ display: BenchDisplay) -> [Point] {
                    let area = display.visibleRect
                    return [Point(x: area.maxX - 1, y: area.maxY - 1), Point(x: area.minX + 1 - size.width, y: area.maxY - 1)]
                }
                if isSeen(at: hidden.topLeft), let free = bench.displays.flatMap(corners).first(where: { !isSeen(at: $0) }) {
                    // The larger of two sizes counts, so a corner may be free for one of them only
                    let largest = CGSize(width: max(size.width, known[hidden.window.windowId]?.seen?.width ?? 0, known[hidden.window.windowId]?.ask?.size?.width ?? 0, hidden.size?.width ?? 0),
                                         height: max(size.height, known[hidden.window.windowId]?.seen?.height ?? 0, known[hidden.window.windowId]?.ask?.size?.height ?? 0, hidden.size?.height ?? 0))
                    if largest == size { found.append("\(hidden.window) hides in sight at \(hidden.topLeft) with \(size), and \(free) is free") }
                }
            }
            let area = there.visibleRect
            if abs(hidden.topLeft.y - area.maxY) > 1 || hidden.topLeft.x > area.minX + 1 && abs(hidden.topLeft.x - area.maxX) > 1 { found.append("\(hidden.window) is in no corner of \(there.name)") }
            // On another display only if both corners of its own show it
            if there.monitorAppKitNsScreenScreensId != own.monitorAppKitNsScreenScreensId {
                let it = known[hidden.window.windowId], sizes = [it?.seen?.size, it?.ask?.size, hidden.size].compactMap { $0 }
                if let width = sizes.map(\.width).max(), let height = sizes.map(\.height).max() {
                    let free = [own.visibleRect.maxX - 1, own.visibleRect.minX + 1 - width].contains { x in
                        bench.displays.allSatisfy { showing(Rect(topLeftX: x, topLeftY: own.visibleRect.maxY - 1, width: width, height: height), on: $0) <= 1 }
                    }
                    if free { found.append("\(hidden.window) waits on \(there.name), and a corner of \(own.name) is free") }
                }
            }
        }
        return found
    }
}

extension FramePlan {
    fileprivate static func make(_ known: Knowledge, paused: Bool = !TrayMenuModel.shared.isEnabled) -> FramePlan { make(known, held: nil, paused: paused) }
}

/// An app that is only a bundle id.
private final class OtherApp: AbstractApp {
    let pid: Int32 = 77
    let rawAppBundleId: String?
    var name: String? { rawAppBundleId }
    var execPath: String? { nil }
    var bundlePath: String? { nil }
    init(bundleId: String) { rawAppBundleId = bundleId }
    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? { nil }
}

/// The sizes and rects in the tree, rounded, by place in the tree. With a plan: as they will be once it is stored.
@MainActor
private func layoutState(storing plan: FramePlan? = nil, without other: Set<ObjectIdentifier> = []) -> [String] {
    let weights = Dictionary(uniqueKeysWithValues: (plan?.rows ?? []).flatMap { zip($0.children.map { ObjectIdentifier($0) }, $0.weights) })
    let rects = Dictionary(uniqueKeysWithValues: (plan?.rects ?? []).map { (ObjectIdentifier($0.node), $0) })
    let ended = Set((plan?.endFullscreen ?? []).map { ObjectIdentifier($0) })
    func text(_ rect: Rect?) -> String { rect.map { benchText($0.topLeftCorner, $0.size) } ?? "-" }
    func visit(_ node: TreeNode, _ path: String) -> [String] {
        let id = ObjectIdentifier(node), rect = rects[id]
        if other.contains(id) { return ["\(path) is another one"] }
        var line = "\(path) \(node is Window ? "\(node)" : "\(type(of: node))") "
        line += text(rect == nil ? node.lastAppliedLayoutPhysicalRect : rect?.physical) + " | " + text(rect == nil ? node.lastAppliedLayoutVirtualRect : rect?.virtual)
        if let parent = node.parent as? TilingContainer { line += " weight \(benchText(nil, CGSize(width: weights[id] ?? node.getWeight(parent.orientation), height: 0)))" }
        // A free tab behind another one is left alone, and keeps this for when it comes to the front
        if let window = node as? Window, window.isFullscreen, !ended.contains(id), !window.isFloating || window.lifeStatus == .alive { line += " fullscreen" }
        return [line] + node.children.enumerated().flatMap { visit($1, "\(path).\($0)") }
    }
    // Without empty containers: which of them exist already depends on who asked for them
    return Workspace.all.flatMap { visit($0, $0.name) }.filter { !$0.contains("Container -") }
}

// MARK: - The tree in one picture

/// Every stored property of every node, private ones and new ones included, read by reflection.
@MainActor
struct TreePicture {
    private var fields: [String: String] = [:]

    static var roots: [TreeNode] {
        Monitor.all.sorted { $0.info.monitorAppKitNsScreenScreensId < $1.info.monitorAppKitNsScreenScreensId } + [macosMinimizedWindowsContainer, macosPopupWindowsContainer]
    }

    init() {
        fields["workspaces"] = Workspace.all.map(\.name).joined(separator: ", ")
        fields["focus"] = "\(globalFocus.workspace.name) \(globalFocus.windowOrNil.map(Self.text) ?? "-")"
        for root in Self.roots { add(root) }
    }

    /// The fields that are not the same, with their values.
    func differences(from old: TreePicture) -> [String] {
        Set(fields.keys).union(old.fields.keys).filter { fields[$0] != old.fields[$0] }.sorted()
            .map { "\($0) from \(old.fields[$0] ?? "nothing") to \(fields[$0] ?? "nothing")" }
    }

    private mutating func add(_ node: TreeNode) {
        var mirror: Mirror? = Mirror(reflecting: node)
        while let current = mirror {
            for (label, value) in current.children { fields["\(Self.text(node)).\(label ?? "?")"] = Self.text(value) }
            mirror = current.superclassMirror
        }
        for child in node.children { add(child) }
    }

    private static func text(_ value: Any) -> String {
        switch value {
            case let node as TreeNode: "\(type(of: node)) \(ObjectIdentifier(node).hashValue)"
            case let nodes as [TreeNode]: nodes.map(text).joined(separator: ", ")
            case let stack as MruStack<TreeNode>: stack.map(text).joined(separator: ", ")
            default: String(describing: value)
        }
    }
}

// MARK: - Random trees

/// Takes every frame at once and remembers what it was asked for.
private final class PlanWindow: Window, CustomStringConvertible, @unchecked Sendable {
    @MainActor var frame = Rect(topLeftX: 0, topLeftY: 0, width: 120, height: 80)
    @MainActor var asked = GoldenFrame()

    @MainActor init(_ id: UInt64, _ app: any AbstractApp = TestApp.shared) {
        super.init(id: OpaqueWindowId(id), app, lastFloatingSize: nil, parent: macosPopupWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    nonisolated var description: String { "window \(windowId.rawId)" }

    @MainActor override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        asked = GoldenFrame(topLeft: topLeft ?? asked.topLeft, size: size ?? asked.size)
        // Like any app it has a smallest size
        frame = Rect(topLeftX: topLeft?.x ?? frame.minX, topLeftY: topLeft?.y ?? frame.minY, width: max(size?.width ?? frame.width, 120), height: max(size?.height ?? frame.height, 80))
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { frame }
    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { frame.size }
}

/// Arrangements a real session may never reach, but the types allow. The windows are made once and then moved around.
@MainActor
private final class RandomTrees {
    private static let displays: [[BenchDisplay]] = [
        .one, .portrait, .dock(.left), .dock(.right), .dock(.bottom), .sideBySide, .wideAndTall,
        [.wide, BenchDisplay(2, "Below", x: 200, y: 1080, 1512, 982)],
        [.wide, BenchDisplay(2, "Left", x: -1512, y: 0, 1512, 982), BenchDisplay(3, "Right", x: 1920, y: 100, 1080, 1920)],
        FramePlanTest.displayBehindTheCorner,
        [.wide, BenchDisplay(2, "Upper", x: 160, y: -900, 1600, 900), BenchDisplay(3, "Right", x: 1920, y: 0, 1920, 1080)],
        [BenchDisplay(1, "Low", 3840, 1440), BenchDisplay(2, "Narrow", x: 220, y: -1000, 1700, 1000), BenchDisplay(3, "Narrow too", x: 1920, y: -1000, 1700, 1000)],
        [BenchDisplay(7, "Main", 1920, 1080), BenchDisplay(3, "Above", x: 100, y: -900, 1600, 900)], // Their numbers are not their places in the list
    ]
    /// What the plan does otherwise than today's pass, on purpose.
    enum Difference: String, CaseIterable {
        case backgroundTab = "today places a background tab"
        case titleBar = "today leaves a title bar under the menu bar"
        case tooLarge = "today a window stays larger than its display"
        case widerInTheCorner = "today a hidden tile waits by its old width"
        case alreadyThere = "today says nothing about a window that is in its corner"
        case tooSmall = "today a tile gets less than 100 points or less than nothing"
        case freeCorner = "today a hidden window is in sight on another display"
        case onNoDisplay = "today a shown window stays on no display, or in its corner"
        case pausedInPlace = "today pausing pushes a free window out from under the Dock and the menu bar"
    }
    var seen: [String: Int] = [:]
    private(set) var held: OpaqueWindowId?
    /// Others on the second of two displays.
    private static let ownGaps = Gaps(
        inner: .init(vertical: .perMonitor([.init(description: .secondary, value: 40)], default: 10), horizontal: .constant(6)),
        outer: .init(left: .constant(8), bottom: .constant(0), top: .perMonitor([.init(description: .main, value: 30)], default: 5), right: .constant(8)),
    )
    private static let names = (1 ... 5).map(String.init)
    private var windows: [PlanWindow] = []
    private var used: ArraySlice<PlanWindow> = []

    func arrange(seed: UInt64, _ bench: PassBench) -> FramePlan.Knowledge {
        var random = BenchRandom(seed: seed)
        func chance(_ percent: Int) -> Bool { random.number(0 ... 99) < percent }
        clear()
        // New displays every few trees, as in life: most trees meet the ones that are there
        if seed % 8 == 1 {
            bench.setDisplays(random.pick(Self.displays))
            FramePlan.prepareDisplays()
        }
        config.gaps = random.pick([.zero, Gaps(inner: .init(vertical: 10, horizontal: 14), outer: .init(left: 8, bottom: 6, top: 12, right: 20)), Self.ownGaps])
        config.accordionPadding = random.pick([0, 30, 55])
        workspaceMenuSetWindowModes(default: .automatic, workspaces: Dictionary(uniqueKeysWithValues: Self.names.filter { _ in chance(12) }.map { ($0, .native) }))

        for name in Self.names { check(random.pick(bench.displays).bindWorkspace(Workspace.get(byName: name))) }
        for display in bench.displays {
            let own = display.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().children.filterIsInstance(of: Workspace.self)
            if !own.isEmpty, chance(90) { check(display.setVisibleWorkspace(random.pick(own))) }
            // Else it keeps what it showed, which may be on another display now
        }
        var next = 0
        func window(in parent: NonLeafTreeNodeObject) {
            guard next < 24 else { return }
            if next == windows.count { windows.append(PlanWindow(UInt64(next + 1000))) }
            let window = windows[next]
            next += 1
            window.bind(to: parent, adaptiveWeight: CGFloat(random.number(1 ... 900)), index: INDEX_BIND_LAST)
            window.lifeStatus = chance(85) ? .alive : random.pick([.dead, .invisible])
            window.isFullscreen = chance(8)
            window.noOuterGapsInFullscreen = chance(50)
            window.lastFloatingSize = chance(70) ? CGSize(width: random.number(200 ... 2500), height: random.number(100 ... 1500)) : nil
        }
        func fill(_ container: TilingContainer, _ depth: Int) {
            for _ in 0 ..< random.number(depth == 0 ? 0 ... 4 : 1 ... 3) {
                if depth < 3, chance(30) {
                    fill(TilingContainer(parent: container, adaptiveWeight: CGFloat(random.number(1 ... 900)), random.pick([.h, .v]),
                                         random.pick([.tiles, .tiles, .accordion]), index: INDEX_BIND_LAST), depth + 1)
                } else {
                    window(in: container)
                }
            }
            if depth == 0 { return }
            let alive = container.inhabitedChildren.count
            container.lifeStatus = alive == 0 ? .deadOrInvisible : alive == 1 ? .mustBeFlattened : .alive
        }
        for workspace in Self.names.map({ Workspace.get(byName: $0) }) where chance(85) {
            fill(TilingContainer(parent: workspace, adaptiveWeight: 1, random.pick([.h, .v]), random.pick([.tiles, .accordion]), index: INDEX_BIND_LAST), 0)
            for _ in 0 ..< random.number(0 ... 2) { window(in: workspace.floatingWindowsContainer) }
            if chance(15) { window(in: workspace.macOsNativeFullscreenWindowsContainer) }
            if chance(15) { window(in: workspace.macOsNativeHiddenAppsWindowsContainer) }
        }
        if chance(20) { window(in: macosMinimizedWindowsContainer) }
        if chance(20) { window(in: macosPopupWindowsContainer) }
        used = windows[..<next]
        for _ in 0 ..< 3 where !used.isEmpty { random.pick(Array(used)).markAsMostRecentChild() }
        held = chance(15) ? used.randomElement(using: &random)?.windowId : nil

        var known: FramePlan.Knowledge = [:]
        for window in used where chance(95) {
            func size() -> CGSize { CGSize(width: random.number(100 ... 2500), height: random.number(100 ... 1500)) }
            func home() -> FramePlan.Home { .init(position: Point(x: CGFloat(random.number(-10 ... 110)) / 100, y: CGFloat(random.number(0 ... 100)) / 100), size: size()) }
            func point() -> Point { Point(x: CGFloat(random.number(-2000 ... 3500)), y: CGFloat(random.number(-400 ... 2000))) }
            var it = FramePlan.Known(sight: random.pick([.stays, .returns, .appears]))
            if chance(85) { let place = point(), size = size(); it.seen = Rect(topLeftX: place.x, topLeftY: place.y, width: size.width, height: size.height) }
            if it.sight != .stays, chance(70), let area = window.nodeMonitorInfo?.visibleRect { // In its corner, or as close to it as it goes
                it.seen = Rect(topLeftX: area.maxX - 1 - CGFloat(random.number(0 ... 90)), topLeftY: area.maxY - 1, width: 700, height: 500)
            }
            if chance(60) { it.home = home() }
            if chance(30) { it.saved = home() }
            if chance(15) {
                let gone = Rect(topLeftX: -2560, topLeftY: 0, width: 2560, height: 1440)
                it.ask = .init(topLeft: chance(70) ? point() : nil, size: chance(70) ? size() : nil, display: chance(70) ? random.pick(bench.displays.map(\.rect) + [gone]) : nil)
            }
            known[window.windowId] = it
        }
        if bench.displays.count > 1, chance(5) { bench.setDisplays(.one) } // Gone, and the tree has not heard of it
        return known
    }

    /// Today's whole pass and the plan, on the same tree with the same windows. The windows stay hidden from one tree
    /// to the next, so many come back or wait in a corner that is no longer the right one.
    func differencesFromTodaysPass(paused: Bool) async throws -> [String] {
        TrayMenuModel.shared.isEnabled = !paused
        defer { TrayMenuModel.shared.isEnabled = true }
        FramePlan.prepareDisplays()
        if !paused {
            try await enforceWorkspaceWindowModes()
            conformWorkspaceLayouts()
        }
        // Today a free window under the mouse is still placed, and a tile is hidden. The plan leaves both alone on purpose
        if used.contains(where: { $0.windowId == held && ($0.isFloating || $0.nodeWorkspace?.isVisible != true && !paused) }) { held = nil }
        currentlyManipulatedWithMouseWindowId = held
        var known: FramePlan.Knowledge = [:]
        for window in used {
            window.asked = GoldenFrame()
            // For half a second today's code doubts a frame in the corner a window has just left. Here frames are taken at once
            window.clearCornerRestore()
            // Today it is noted when the window is hidden, and the trees write any number there afterwards
            if window.isHiddenInCorner { window.lastFloatingSize = window.frame.size }
            let home = window.hiddenProportionalPosition.map { FramePlan.Home(position: $0, size: window.lastFloatingSize ?? window.frame.size) }
            // In sight it makes no difference whether it was there before
            let isInSight = globalUnsortedMonitorInfos.contains {
                min(window.frame.maxX, $0.rect.maxX) - max(window.frame.minX, $0.rect.minX) >= 100 && min(window.frame.maxY, $0.rect.maxY) - max(window.frame.minY, $0.rect.minY) >= 100
            }
            let sight = home != nil ? FramePlan.Sight.returns : isInSight && window.windowId.rawId % 2 == 0 ? .appears : .stays
            known[window.windowId] = .init(sight: sight, seen: window.frame, home: home)
        }
        let frames = Dictionary(uniqueKeysWithValues: used.map { (ObjectIdentifier($0), $0.frame) })
        let plan = FramePlan.make(known, held: held)
        var wanted: [ObjectIdentifier: GoldenFrame] = [:]
        for shown in plan.displays.flatMap(\.windows) { wanted[ObjectIdentifier(shown.window)] = GoldenFrame(topLeft: shown.topLeft, size: shown.size) }
        for hidden in plan.hidden { wanted[ObjectIdentifier(hidden.window)] = GoldenFrame(topLeft: hidden.topLeft) }
        let slots = Dictionary(uniqueKeysWithValues: plan.hidden.map { (ObjectIdentifier($0.window), $0.slot) })
        // Rows where spreading the difference evenly leaves a window too little. What is inside gets other rooms than today
        var other: Set<ObjectIdentifier> = [], found: [String] = []
        for row in plan.rows {
            let stored = row.children.map { $0.getWeight(row.orientation) }, length = row.weights.reduce(0, +)
            let even = stored.map { $0 + (length - stored.reduce(0, +)) / CGFloat(stored.count) }
            if zip(row.weights, even).allSatisfy({ abs($0 - $1) < 0.01 }) { continue }
            if even.min()! >= 160 { found.append("a row with room for all is shared otherwise: \(even), planned \(row.weights)") } // 100 and the largest gap
            seen[Difference.tooSmall.rawValue, default: 0] += 1
            func add(_ node: TreeNode) { other.insert(ObjectIdentifier(node)); node.children.forEach(add) }
            row.children.forEach(add)
        }
        let state = layoutState(storing: plan, without: other)

        try await layoutWorkspaces()

        func far(_ a: CGFloat?, _ b: CGFloat?) -> Bool { if let a, let b { abs(a - b) > 0.01 } else { (a == nil) != (b == nil) } }
        /// The frame today's pass would ask for with the difference taken out, and the name of the difference.
        func onPurpose(_ window: PlanWindow, _ old: GoldenFrame, _ new: GoldenFrame) -> (GoldenFrame, Difference)? {
            let id = ObjectIdentifier(window)
            guard let frame = frames[id], let display = window.nodeMonitorInfo else { return nil }
            if slots.keys.contains(id), let now = new.topLeft {
                func isSeen(_ topLeft: Point) -> Bool {
                    let size = CGSize(width: max(frame.width, (slots[id] ?? nil)?.width ?? 0), height: max(frame.height, (slots[id] ?? nil)?.height ?? 0))
                    return globalUnsortedMonitorInfos.contains { min(topLeft.x + size.width, $0.rect.maxX) - max(topLeft.x, $0.rect.minX) > 1.01 && min(topLeft.y + size.height, $0.rect.maxY) - max(topLeft.y, $0.rect.minY) > 1.01 }
                }
                if isSeen(old.topLeft ?? frame.topLeftCorner), !isSeen(now) { return (new, .freeCorner) }
            }
            if slots.keys.contains(id), old == GoldenFrame(), let there = new.topLeft, known[window.windowId]?.sight == .returns {
                let wider = there.x < display.rect.minX ? max(0, ((slots[id] ?? nil)?.width ?? 0) - frame.width) : 0
                return max(abs(there.x + wider - frame.minX), abs(there.y - frame.minY)) <= 100 ? (new, .alreadyThere) : nil
            }
            if let slot = slots[id] ?? nil, let x = old.topLeft?.x, x <= display.visibleRect.minX, slot.width > frame.width {
                return (GoldenFrame(topLeft: old.topLeft.map { Point(x: $0.x - (slot.width - frame.width), y: $0.y) }), .widerInTheCorner)
            }
            guard window.isFloating else { return nil }
            if window.lifeStatus != .alive { return (GoldenFrame(), .backgroundTab) }
            let shown = plan.displays.flatMap(\.windows).first { $0.window === window }
            if paused, let topLeft = old.topLeft { // Showing a workspace doesn't, so the plan has no other rule for pausing
                let from = shown?.topLeft ?? frame.topLeftCorner, area = display.visibleRect
                func push(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(value, high)) }
                let pushed = Point(x: push(from.x, area.minX, area.maxX - frame.width), y: push(from.y, area.minY, area.maxY - frame.height))
                if !far(topLeft.x, pushed.x), !far(topLeft.y, pushed.y), shown?.size == nil { return (new, .pausedInPlace) }
            }
            if known[window.windowId]?.sight == .stays {
                let isThere = globalUnsortedMonitorInfos.map(\.visibleRect).contains {
                    min(frame.maxX, $0.maxX) - max(frame.minX, $0.minX) > 2 && min(frame.maxY, $0.maxY) - max(frame.minY, $0.minY) > 2
                }
                if !isThere { return (new, .onNoDisplay) } // `faults` checks where it goes
            }
            guard let topLeft = old.topLeft, shown?.source != .fullscreen else { return nil }
            let rect = display.rect, area = display.visibleRect
            if frame.width > rect.width || frame.height > rect.height {
                if shown?.source == .home { return (new, .tooLarge) } // `faults` checks the place
                // The other axis is as today
                let size = CGSize(width: frame.width > rect.width ? area.width : frame.width, height: frame.height > rect.height ? area.height : frame.height)
                return (GoldenFrame(topLeft: Point(x: frame.width > rect.width ? new.topLeft?.x ?? .nan : topLeft.x,
                                                   y: frame.height > rect.height ? area.minY : max(topLeft.y, area.minY)), size: size), .tooLarge)
            }
            return topLeft.y < area.minY ? (GoldenFrame(topLeft: Point(x: topLeft.x, y: area.minY)), .titleBar) : nil
        }
        func isSame(_ old: GoldenFrame, _ new: GoldenFrame) -> Bool {
            // A size below zero is asked for as it is today, and as zero by the plan
            !far(old.topLeft?.x, new.topLeft?.x) && !far(old.topLeft?.y, new.topLeft?.y)
                && !far(old.size.map { max($0.width, 0) }, new.size?.width) && !far(old.size.map { max($0.height, 0) }, new.size?.height)
        }
        found += used.compactMap { window -> String? in
            if other.contains(ObjectIdentifier(window)) { return nil }
            seen["compared with today", default: 0] += 1
            let old = window.asked, new = wanted[ObjectIdentifier(window)] ?? GoldenFrame()
            if isSame(old, new) { return nil }
            if let (expected, difference) = onPurpose(window, old, new), isSame(expected, new) { seen[difference.rawValue, default: 0] += 1; return nil }
            return "\(window): today \(GoldenFrames.text(old)), planned \(GoldenFrames.text(new)), known \(known[window.windowId] as Any), size \(frames[ObjectIdentifier(window)]?.size as Any), \(plan.displays.flatMap(\.windows).first { $0.window === window }.map { "\($0.source)" } ?? "-")"
        }
        found += zip(state, layoutState(without: other)).filter { $0 != $1 }.map { "planned \($0), today \($1)" }
        return found
    }

    /// Whole trees go at once: unbinding a window looks up the names in its call stack.
    func clear() {
        (held, currentlyManipulatedWithMouseWindowId) = (nil, nil)
        for node in Workspace.all.flatMap(\.children) + macosMinimizedWindowsContainer.children + macosPopupWindowsContainer.children { node.unbindFromParent() }
    }
}
