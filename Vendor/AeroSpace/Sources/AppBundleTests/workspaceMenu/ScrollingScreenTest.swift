@testable import AppBundle
import AppKit
import Common
import Strip
import Testing

// WorkspaceMenu: a scrolling workspace on the screen (`FramePlan`, `SwitchDriver`), with the bench's apps and displays.
@MainActor
@Suite(.serializedGlobally)
struct ScrollingScreenTest {
    private func bench(_ displays: [BenchDisplay] = .one, windows: [String] = ["a", "b", "c", "d"]) async throws -> PassBench {
        let bench = try await PassBench(displays)
        bench.refreshesFollow = true
        scroll(["1", "11"])
        for label in windows { bench.window(label, on: "1") }
        try await bench.onePass()
        return bench
    }

    private func scroll(_ names: [String]) {
        workspaceMenuSetTilingLayouts(default: .free, workspaces: Dictionary(uniqueKeysWithValues: names.map { ($0, .scrolling) }))
    }

    private func places(_ bench: PassBench, _ name: String = "1") -> [UInt64: StripPlacement] {
        let ws = Workspace.get(byName: name)
        return Dictionary(uniqueKeysWithValues: strips[name]!.strip.placements(on: ws.stripScreen).map { ($0.window, $0) })
    }

    /// What is wrong with the windows of a scrolling workspace that is shown.
    private func faults(_ bench: PassBench, _ name: String = "1") -> [String] {
        let places = places(bench, name)
        return Workspace.get(byName: name).rootTilingContainer.allLeafWindowsRecursive.compactMap { $0 as? BenchWindow }.compactMap { window in
            guard let place = places[window.windowId.rawId] else { return "\(window) has no place" }
            if place.isParked { return window.isInCorner ? nil : "\(window) is at \(window.frame), but out of view" }
            let (is_, wanted) = (window.frame.cgRect, place.stripFrame)
            let isThere = abs(is_.minX - wanted.minX) <= 1 && abs(is_.minY - wanted.minY) <= 1 && abs(is_.width - wanted.width) <= 1 && abs(is_.height - wanted.height) <= 1
            return isThere ? nil : "\(window) is at \(is_), not \(wanted)"
        }
    }

    private func inSight(_ bench: PassBench) -> [String] { bench.windows.filter { !$0.isInCorner }.map(\.label) }

    /// Two are seen over each other, the third one starts the next column. One that comes with a direction stands at that end.
    @Test func onAnUprightDisplayTwoWindowsAreSeenOverEachOther() async throws {
        let bench = try await PassBench(.wideAndTall)
        bench.refreshesFollow = true
        let name = bench.displays[1].visibleWorkspace.name
        scroll(["1", name])
        bench.window("x", on: "1")
        try await bench.settle()
        for (label, stacks, seen) in [("a", [1], ["a"]), ("b", [2], ["a", "b"]), ("c", [2, 1], ["c"]), ("d", [2, 2], ["c", "d"])] {
            bench.window(label, on: name).focusWindow()
            bench.command("workspace \(name)")
            try await bench.settle()
            #expect(strips[name]!.strip.columns.map(\.windows.count) == stacks, "\(label)")
            #expect(inSight(bench).filter { $0 != "x" } == seen && faults(bench, name) == [], "\(label): \(faults(bench, name))")
        }
        #expect(abs(bench["c"].frame.height - bench["d"].frame.height) <= 1 && bench["c"].frame.maxY <= bench["d"].frame.minY + 1)
        bench["x"].focusWindow()
        bench.command("move-node-to-monitor --focus-follows-window right")
        try await bench.settle()
        #expect(strips[name]!.strip.columns.map(\.windows).first == [bench["x"].windowId.rawId] && inSight(bench) == ["x"] && faults(bench, name) == [])
        try await bench.finish()
    }

    @Test func theFocusedColumnIsAlwaysOnScreen() async throws {
        let bench = try await bench()
        for command in ["focus left", "focus left", "focus left", "focus right", "focus right", "focus right"] {
            bench.command(command)
            try await bench.settle()
            #expect(faults(bench) == [], "after \(command)")
            #expect((globalFocus.windowOrNil as? BenchWindow)?.isInCorner == false)
            #expect(inSight(bench).count == 2)
            // What the panel says: the ones before and after those in view
            let first = bench.windows.firstIndex { !$0.isInCorner }!, aside = workspaceMenuWindowsAside()["1"]
            #expect(aside?.left == first && aside?.right == 2 - first)
        }
        bench.pause()
        try await bench.settle()
        #expect(workspaceMenuWindowsAside().isEmpty)
        try await bench.finish()
    }

    /// `on-focus-changed = ['move-mouse window-lazy-center']` runs before the pass that scrolls. The pointer goes where the
    /// column will be, not to where it was on the strip: that may be on the next display.
    @Test func thePointerGoesWhereTheColumnWillBe() async throws {
        for displays in [[BenchDisplay].one, .sideBySide] {
            let bench = try await bench(displays)
            for label in ["a", "d", "b", "c", "a"] {
                let window = bench[label]
                #expect(window.focusWindow())
                let target = try #require(await mouseTargetRect(window)).cgRect
                bench.session("focus \(label)") {}
                try await bench.settle()
                #expect(faults(bench) == [])
                let frame = window.frame.cgRect
                #expect(abs(target.midX - frame.midX) <= 1 && abs(target.midY - frame.midY) <= 1, "\(label): \(target), but it is at \(frame)")
            }
            // One out of view that hasn't the focus: never beside the display
            let target = try #require(await mouseTargetRect(bench["d"])).cgRect
            #expect(bench["d"].isInCorner && displays[0].visibleRect.cgRect.contains(target))
            try await bench.finish()
        }
    }

    /// The columns [a], [b over c], [d]: the mouse finds the window that it is over, also right of the stack.
    @Test func theMouseFindsEveryWindowBesideAStack() async throws {
        let bench = try await bench()
        for command in ["focus left", "join-with left", "resize width -300", "focus left", "resize width -300"] { bench.command(command); try await bench.settle() }
        let root = Workspace.get(byName: "1").rootTilingContainer
        assertEquals(strips["1"]!.strip.columns.map(\.windows.count), [1, 2, 1])
        #expect(inSight(bench).count == 4)
        for window in bench.windows {
            for virtual in [false, true] {
                let found = window.frame.center.findWindowRecursively(in: root, virtual: virtual, fullscreenCoversAll: true)
                #expect(found === window, "over \(window): \(found as Any)")
            }
        }
        let gap = Point(x: bench["b"].frame.center.x, y: (bench["b"].frame.maxY + bench["c"].frame.minY) / 2)
        let stack = try #require(bench["b"].parent as? TilingContainer?), rect = try #require(stack?.lastAppliedLayoutPhysicalRect)
        #expect(rect.contains(gap) && !rect.contains(bench["d"].frame.center) && !rect.contains(bench["a"].frame.center))
        try await bench.finish()
    }

    /// The other columns follow the edge while it is dragged, nobody writes to the window under the mouse, and in the end
    /// every column is in its place.
    @Test func theOthersFollowADraggedEdge() async throws {
        let bench = try await bench()
        let window = bench["c"], ws = Workspace.get(byName: "1")
        for command in ["focus left", "focus left", "focus right"] { bench.command(command); try await bench.settle() } // b and c are in view
        bench.forgetAsked()
        var frame = window.frame.cgRect
        let right = frame.maxX
        for _ in 0 ..< 10 {
            frame = CGRect(x: frame.minX - 15, y: frame.minY, width: frame.width + 15, height: frame.height)
            let now = frame
            window.movesItself(to: Point(x: now.minX, y: now.minY))
            window.resizesItself(to: now.size)
            bench.session("drag") {
                currentlyManipulatedWithMouseWindowId = window.windowId
                dragEdge(of: window, to: now, in: ws)
            }
            try await bench.settle()
            #expect(abs(bench["b"].frame.maxX - now.minX) <= 1)
        }
        #expect(window.asked.size == nil && window.asked.topLeft == nil)
        currentlyManipulatedWithMouseWindowId = nil
        releaseEdge()
        bench.session("let go") {}
        try await bench.settle()
        #expect(faults(bench) == [] && abs(window.frame.maxX - right) <= 1)
        try await bench.finish()
    }

    /// Nothing moves when nothing has changed, and a parked column is not asked again and again.
    @Test func anotherPassAsksNobody() async throws {
        let bench = try await bench()
        bench.forgetAsked()
        try await bench.onePass()
        #expect(bench.windows.allSatisfy { $0.asked.topLeft == nil && $0.asked.size == nil }, "\(bench.windows.map { "\($0) \($0.asked)" }) \(bench.log.text)")
        try await bench.finish()
    }

    /// Pictures of the columns slide by what the strip scrolls. A wider column that scrolls nothing has none.
    @Test func theStripSlidesWhenItScrolls() async throws {
        let host = FakeHost([1: CGRect(x: 0, y: 25, width: 1920, height: 1055)]), blur = FakeBlur()
        SwitchMotion.style = .slide
        let bench = try await PassBench(motion: { $0.makeMotion(host: host, blur: blur) })
        host.liftsAtOnce = true
        bench.refreshesFollow = true
        scroll(["1"])
        for label in ["a", "b", "c", "d"] { bench.window(label, on: "1") }
        try await bench.onePass()
        await bench.pass(3000) // Not right after the displays have changed
        #expect(!blur.log.contains { $0.hasPrefix("press") }, "\(blur.log)")
        blur.log = []
        let start = host.begun.count, old = places(bench)
        for _ in 0 ..< 2 {
            bench.command("focus left")
            try await bench.settle()
        }
        #expect(host.begun.count == start + 1) // The first one only moves the focus, the second scrolls
        let plan = try #require(host.begun.last?.first), new = places(bench)
        for window in bench.windows {
            let id = window.windowId.rawId
            let role = plan.windows.first { $0.id == window.number }?.role
            switch (old[id]!.isParked, new[id]!.isParked) {
                case (true, true): #expect(role == nil)
                case (true, false): #expect(role == .arrives)
                case (false, true): #expect(role == .leaves)
                case (false, false): #expect(role == .moves)
            }
        }
        guard case .strip(let travel) = plan.kind else { Issue.record("\(plan.kind)"); return }
        let shift = new[bench["b"].windowId.rawId]!.stripFrame.minX - old[bench["b"].windowId.rawId]!.stripFrame.minX
        #expect(travel.dy == 0 && abs(travel.dx - shift) <= 1 && shift > 100)
        #expect(!host.isCovered(1) && blur.log.isEmpty && faults(bench) == [])
        try await bench.finish()
    }

    private func sliding(_ displays: [BenchDisplay] = .one, _ windows: [String] = ["a", "b", "c"], widthOfB: CGFloat = 0) async throws -> (PassBench, FakeHost) {
        let host = FakeHost(Dictionary(uniqueKeysWithValues: displays.map { (CGDirectDisplayID($0.monitorAppKitNsScreenScreensId), $0.visibleRect.cgRect) }))
        SwitchMotion.style = .slide
        let bench = try await PassBench(displays, motion: { $0.makeMotion(host: host, blur: FakeBlur()) })
        host.liftsAtOnce = true
        bench.refreshesFollow = true
        scroll(["1"])
        for label in windows { bench.window(label, on: "1").smallest = CGSize(width: label == "b" ? widthOfB : 0, height: 0) }
        try await bench.onePass()
        await bench.pass(3000) // Not right after the displays have changed
        bench.log.clear()
        return (bench, host)
    }

    /// macOS says that a window has the focus only after the engine has it in the row, or before. It is never asked to the corner,
    /// nothing waits for pictures, and the row makes room for it at once.
    // MARK: The soft style: the windows themselves glide

    private func soft(_ displays: [BenchDisplay] = .one, _ style: WorkspaceMenuSwitchStyle? = nil, windows: [String] = ["a", "b", "c", "d"]) async throws -> PassBench {
        let host = FakeHost(Dictionary(uniqueKeysWithValues: displays.map { (CGDirectDisplayID($0.monitorAppKitNsScreenScreensId), $0.visibleRect.cgRect) }))
        host.liftsAtOnce = true
        SwitchMotion.style = style
        let bench = try await PassBench(displays, motion: { $0.makeMotion(host: host, blur: FakeBlur()) })
        bench.refreshesFollow = true
        scroll(["1", "11"])
        for label in windows { bench.window(label, on: "1") }
        try await bench.onePass()
        await bench.pass(3000) // Not right after the displays have changed
        return bench
    }

    /// Left ends of a window from now until nothing moves any more, each once.
    private func way(_ bench: PassBench, _ label: String) async throws -> [CGFloat] {
        var way: [CGFloat] = [bench[label].frame.minX]
        await bench.pass(400) { let x = bench[label].frame.minX; if x != way.last { way.append(x) } }
        try await bench.settle()
        #expect(faults(bench) == [] && RowGlides.shared.displays.isEmpty)
        return way
    }

    /// Never a step back, and none that is half of the way.
    private func isSmooth(_ way: [CGFloat], from: CGFloat, to: CGFloat) -> Bool {
        let steps = zip(way, way.dropFirst()).map { $1 - $0 }
        return way.count >= 6 && way.first == from && abs(way.last! - to) <= 1 && steps.allSatisfy { ($0 > 0) == (to > from) && abs($0) < abs(to - from) / 2 }
    }

    @Test(arguments: [nil, .soft, .off, .slide] as [WorkspaceMenuSwitchStyle?]) func theRowGlidesToTheNextColumn(_ style: WorkspaceMenuSwitchStyle?) async throws {
        for isReduced in [false, true] {
            let bench = try await soft(.one, style) // c and d are in view
            SwitchMotion.reducesMotion = { isReduced }
            for (key, label, from, to) in [("focus left", "c", 0, 0), ("focus left", "c", 0, 960)] as [(String, String, CGFloat, CGFloat)] {
                bench.command(key)
                let way = try await way(bench, label)
                if style == .off || style == .slide || isReduced { #expect(way.count <= 2, "\(way)") } else { #expect(from == to ? way.count == 1 : isSmooth(way, from: from, to: to), "\(way)") }
            }
            try await bench.finish()
        }
    }

    @Test func aNewWindowIsAtItsPlaceWhileTheOthersGlide() async throws {
        let bench = try await soft(windows: ["a", "b"])
        bench.window("c", on: "1").focusWindow()
        bench.command("workspace 1")
        var ways: [String: [CGFloat]] = [:]
        await bench.pass(400) { for label in ["b", "c"] { let x = bench[label].frame.minX; if ways[label]?.last != x { ways[label, default: []].append(x) } } }
        try await bench.settle()
        #expect(isSmooth(ways["b"]!, from: 960, to: 0), "\(ways)")
        #expect(ways["c"]!.count <= 2 && ways["c"]!.last == 960, "\(ways)")
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    /// A terminal takes only whole characters. What it made of the size is known from before, so on the way nobody asks for it again. J's 60011.
    @Test func onTheWayNobodyAsksForASizeAgain() async throws {
        let bench = try await soft(windows: ["a", "b", "c", "d"])
        for label in ["a", "b", "c", "d"] { bench[label].snapsTo = 19 }
        for command in ["resize width 900", "focus left", "resize width 900", "focus left", "resize width 900", "focus left", "resize width 900"] {
            bench.command(command)
            try await bench.settle()
        }
        await bench.pass(2000)
        for command in ["focus right", "focus right", "focus right", "focus left", "focus left", "focus left"] {
            bench.log.clear()
            bench.command(command)
            await bench.pass(400)
            try await bench.settle()
            let sizes = bench.log.all("sized").count, places = bench.log.all("moved").count
            #expect(sizes <= 4 && places <= 4 * 16, "\(command): \(sizes) sizes, \(places) places") // At the most once for each window
        }
        #expect(faults(bench) == [] || bench.windows.allSatisfy { $0.frame.width.truncatingRemainder(dividingBy: 19) < 0.01 })
        try await bench.finish()
    }

    /// The same while the window has its new size on the way for the first time: once its app has said that it has it, only the place is missing.
    /// An app that insists on another size gets a second request.
    @Test(arguments: [false, true]) func aNewSizeOnTheWayIsAskedForOnce(_ insists: Bool) async throws {
        let bench = try await soft(windows: ["a", "b", "c"])
        if insists { bench["a"].smallest = CGSize(width: 860, height: 100) } else { bench["a"].snapsTo = 19 }
        bench.command("focus left")
        bench.command("focus left")
        try await bench.settle()
        await bench.pass(2000)
        for command in ["resize width 900", "resize width 700", "resize width 1000"] {
            bench.log.clear()
            bench.command(command)
            await bench.pass(400)
            try await bench.settle()
            let sizes = bench.log.all("sized").count
            #expect(sizes <= 6, "\(command): \(sizes) sizes") // The first step, one more before its app has answered, for each window
        }
        try await bench.finish()
    }

    /// One that comes from another workspace is no new window, and pictures take the row along as ever.
    @Test func withSlideAWindowThatWasThereBeforeComesWithPictures() async throws {
        let bench = try await soft(.one, .slide, windows: ["a", "b"])
        let other = bench.window("c", on: "2")
        try await bench.onePass()
        try await bench.settle()
        #expect(SwitchDriver.shared.hasHad(other.windowId.rawId))
        bench.command("move-node-to-workspace --window-id \(other.windowId.rawId) --focus-follows-window 1")
        var steps = 0
        await bench.pass(400) { if !RowGlides.shared.displays.isEmpty { steps += 1 } }
        try await bench.settle()
        #expect(steps == 0 && bench["c"].frame.minX == 960)
    }

    /// There is no picture of a window that has just opened. With Slide its place stayed bare until the pictures of the others were gone.
    @Test func withSlideANewWindowIsSeenAtOnceToo() async throws {
        let bench = try await soft(.one, .slide, windows: ["a", "b"])
        bench.window("c", on: "1").focusWindow()
        bench.command("workspace 1")
        var way: [CGFloat] = []
        await bench.pass(400) {
            #expect(SwitchDriver.shared.state.stages.allSatisfy { $0.cover == nil })
            let x = bench["b"].frame.minX
            if way.last != x { way.append(x) }
        }
        try await bench.settle()
        #expect(isSmooth(way, from: 960, to: 0) && bench["c"].frame.minX == 960, "\(way)")
        // With the next key the pictures slide again
        bench.command("focus left"); bench.command("focus left")
        await bench.pass(1)
        #expect(RowGlides.shared.displays.isEmpty)
        try await bench.settle()
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    @Test func whenTheLastOneClosesTheRowGlidesBack() async throws {
        let bench = try await soft(windows: ["a", "b", "c"])
        bench.close(bench["c"])
        let way = try await way(bench, "b")
        #expect(isSmooth(way, from: 0, to: 960), "\(way)")
        try await bench.finish()
    }

    /// Each key goes on from where the row is seen, and the focus is there at once.
    @Test func manyKeysMakeOneWay() async throws {
        let bench = try await soft(windows: ["a", "b", "c", "d", "e", "f"])
        for label in ["e", "d", "c", "b", "a"] {
            bench.command("focus left")
            var last = bench["e"].isInCorner ? nil : bench["e"].frame.minX
            await bench.pass(60) {
                let now = bench["e"].isInCorner ? nil : bench["e"].frame.minX
                if let now, let last { #expect(now >= last && now - last < 500) }
                last = now ?? last
            }
            #expect((globalFocus.windowOrNil as? BenchWindow)?.label == label)
        }
        try await bench.settle()
        #expect(faults(bench) == [] && !bench["a"].isInCorner)
        try await bench.finish()
    }

    @Test(arguments: ["pause", "lock", "switch", "quit", "drag", "swipe"]) func theGlideIsCutShort(_ by: String) async throws {
        let bench = try await soft()
        bench.command("focus left"); try await bench.settle()
        bench.command("focus left")
        await bench.pass(60)
        #expect(!RowGlides.shared.displays.isEmpty)
        let seen = bench["c"].frame.minX
        switch by {
            case "pause": bench.pause()
            case "lock": SwitchDriver.shared.locked()
            case "switch": bench.command("workspace 2")
            case "drag": currentlyManipulatedWithMouseWindowId = bench["b"].windowId; SwitchDriver.shared.wish(isCommand: false)
            case "quit": SwitchDriver.shared.askForQuit([:])
            default:
                #expect(workspaceMenuStripPan(.began, translation: 0, velocity: 0, at: CGPoint(x: 900, y: 500)) == .taken)
                await bench.pass(200)
                #expect(abs(bench["c"].frame.minX - seen) <= 80, "\(seen), then \(bench["c"].frame.minX)") // Two steps may have been on their way
                workspaceMenuStripPan(.cancelled, translation: 0, velocity: 0, at: .zero)
        }
        await bench.pass(30)
        #expect(RowGlides.shared.displays.isEmpty)
        if by == "drag" { currentlyManipulatedWithMouseWindowId = nil; SwitchDriver.shared.wish(isCommand: false) }
        if by == "lock" { SwitchDriver.shared.woke() }
        try await bench.settle()
        if by == "switch" || by == "quit" || by == "pause" { try await bench.finish(); return }
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    /// With the neighbour on either side, and with separate Spaces or without, nothing of the row is ever drawn over there.
    @Test(arguments: [true, false]) func aGlideStaysOnItsDisplay(_ clips: Bool) async throws {
        for displays in [[BenchDisplay].sideBySide, .wideAndTall, [.wide, BenchDisplay(2, "Left", x: -1600, y: 0, 1600, 900)]] {
            let bench = try await soft(displays, windows: ["a", "b", "c", "d", "e"])
            displaysClipWindows = { clips }
            try await bench.onePass(); await bench.pass(400)
            let other = displays[1].rect.cgRect
            for key in ["focus left", "focus left", "focus left", "focus left", "focus right", "focus right", "focus right", "focus right"] {
                bench.command(key)
                await bench.pass(400) {
                    for window in bench.windows {
                        let frame = window.frame.cgRect, part = frame.intersection(other)
                        if part.isNull || part.width <= 2 || part.height <= 2 || clips && part.width < frame.width / 2 { continue }
                        Issue.record("\(key): \(window) at \(frame) on \(other)")
                    }
                }
                try await bench.settle()
                #expect(faults(bench) == [])
            }
            try await bench.finish()
        }
    }

    @Test(arguments: ["first", "soon", "late", "never"], [false, true])
    func aWindowThatOpensGoesStraightToItsPlace(_ focus: String, _ isFull: Bool) async throws {
        let (bench, host) = try await sliding()
        if isFull { // Then nothing fits beside the focused column
            bench.command("fullscreen")
            try await bench.settle()
        }
        await bench.pass(1000)
        bench.log.clear()
        let start = host.begun.count
        let new = bench.open("new", inFront: focus == "first")
        switch focus {
            case "soon": await bench.pass(5)
            case "late": await bench.pass(150)
            default: break
        }
        if focus == "soon" || focus == "late" { bench.mac.bringToFrontForTests(new) }
        await bench.pass(200)
        if focus != "never" || !isFull {
            #expect(new.frame.cgRect == places(bench)[new.windowId.rawId]?.stripFrame && !new.isInCorner)
            #expect(!bench.log.has(.hide("new")), "\(bench.log.text)")
        } else {
            #expect(!new.isInCorner)
        }
        #expect(host.begun.count == start)
        await bench.pass(1000)
        try await bench.settle()
        // One that opens in the background with no room beside the focus waits out of view in the end
        #expect(new.isInCorner == (focus == "never" && isFull) && faults(bench) == [], "\(bench.log.text)")
        try await bench.finish()
    }

    /// The second one comes between the focus and the first, which then has no room in view. The one that gets the focus has
    /// never been away.
    @Test func twoThatOpenAtOnceEndWithTheFocusedOneInPlace() async throws {
        for isFull in [false, true] {
            let (bench, host) = try await sliding()
            if isFull { bench.command("fullscreen"); try await bench.settle(); await bench.pass(1000) }
            bench.log.clear()
            let start = host.begun.count
            bench.open("one", inFront: false)
            let two = bench.open("two", inFront: false)
            await bench.pass(50)
            #expect(!two.isInCorner)
            bench.mac.bringToFrontForTests(two)
            await bench.pass(200)
            #expect(two.frame.cgRect == places(bench)[two.windowId.rawId]?.stripFrame && !bench.log.has(.hide("two")) && host.begun.count == start, "\(bench.log.text)")
            await bench.pass(1000)
            try await bench.settle()
            #expect(faults(bench) == [])
            try await bench.finish()
        }
    }

    /// It has its old place in the row, out of view, and gets the focus only after that.
    @Test func aWindowThatComesBackFromTheDockGoesStraightToItsPlace() async throws {
        let (bench, host) = try await sliding(.one, ["a", "b", "c", "d"])
        for _ in 0 ..< 3 { bench.command("focus left"); try await bench.settle() }
        try await bench.away(bench["a"], .minimized)
        try await bench.settle()
        for _ in 0 ..< 2 { bench.command("focus right"); try await bench.settle() }
        await bench.pass(1000)
        bench.log.clear()
        let start = host.begun.count
        let window = bench["a"]
        window.nativeState = .normal
        window.movesItself(to: Point(x: 160, y: 390))
        bench.refresh()
        await bench.pass(50)
        #expect(!bench.log.has(.hide("a")), "\(bench.log.text)")
        bench.mac.bringToFrontForTests(window)
        await bench.pass(200)
        #expect(!window.isInCorner && !bench.log.has(.hide("a")) && host.begun.count == start, "\(bench.log.text)")
        try await bench.settle()
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    /// The user goes on before the new window has the focus: it doesn't stay on top of what they went to.
    @Test func aNewWindowOutOfViewDoesNotStayInTheWay() async throws {
        let (bench, _) = try await sliding()
        bench.command("fullscreen")
        try await bench.settle()
        await bench.pass(1000)
        let new = bench.open("new", inFront: false)
        await bench.pass(50)
        #expect(!new.isInCorner && !bench.log.has(.hide("new")))
        bench.command("focus left")
        await bench.pass(100)
        #expect(new.isInCorner, "\(bench.log.text)")
        try await bench.settle()
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    @Test(arguments: ["2", "11"], [true, false]) func aWindowFromElsewhereGoesStraightToItsPlace(_ from: String, _ follows: Bool) async throws {
        let (bench, host) = try await sliding(.sideBySide)
        let other = bench.window("other", on: from)
        if from == "11" { bench.command("focus-monitor right"); try await bench.settle(); bench.command("workspace 11"); try await bench.settle(); bench.command("workspace 1") }
        try await bench.onePass()
        try await bench.settle()
        await bench.pass(1000)
        bench.log.clear()
        let start = host.begun.count
        bench.command("move-node-to-workspace \(follows ? "--focus-follows-window " : "")--window-id \(other.windowId.rawId) 1")
        await bench.pass(200)
        #expect(other.frame.cgRect == places(bench)[other.windowId.rawId]?.stripFrame && !other.isInCorner, "\(bench.log.text)")
        #expect(!bench.log.has(.hide("other")) && host.begun.count == start, "\(bench.log.text)")
        try await bench.settle()
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    @Test func aSwitchHidesAllAndBringsTheSameBack() async throws {
        let bench = try await bench()
        bench.command("focus left")
        try await bench.settle()
        let before = bench.windows.map(\.frame.cgRect)
        try await bench.show("2")
        #expect(inSight(bench) == [])
        try await bench.show("1")
        #expect(bench.windows.map(\.frame.cgRect) == before)
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    /// The engine lets go: every column is in sight, and as it was once it takes over again.
    @Test func pauseAndQuitBringEveryColumnBack() async throws {
        for quits in [false, true] {
            for displays in [[BenchDisplay].one, .sideBySide, .wideAndTall, .dock(.left)] {
                let bench = try await bench(displays)
                if quits { bench.quit() } else {
                    bench.pause()
                    try await bench.settle()
                }
                for window in bench.windows {
                    let own = displays[0].visibleRect.cgRect.insetBy(dx: -1, dy: -1)
                    #expect(own.contains(window.frame.cgRect), "\(quits ? "quit" : "pause"): \(window) is at \(window.frame)")
                }
                if !quits {
                    bench.resume()
                    try await bench.settle()
                    #expect(faults(bench) == [])
                }
                try await bench.finish()
            }
        }
    }

    /// A window that opened or closed while paused is not in the strip yet.
    @Test func whatCameAndWentWhilePausedIsShownToo() async throws {
        let bench = try await bench()
        bench.pause()
        try await bench.settle()
        bench.close(bench["b"])
        bench.open("e")
        try await bench.settle()
        #expect(inSight(bench).contains("e"))
        bench.resume()
        try await bench.settle()
        #expect(faults(bench) == [])
        assertEquals(places(bench).count, 4)
        try await bench.finish()
    }

    /// Where windows show on both displays, a column goes to the corner instead of onto the neighbour.
    @Test func nothingStandsOnTheNeighbourDisplay() async throws {
        let bench = try await PassBench(.sideBySide)
        displaysClipWindows = { false }
        bench.refreshesFollow = true
        scroll(["1"])
        for label in ["a", "b", "c", "d"] { bench.window(label, on: "1").smallest = CGSize(width: label == "b" ? 1100 : 0, height: 0) }
        try await bench.onePass()
        for command in ["focus left", "focus left", "focus left", "focus right", "focus right", "focus right"] {
            bench.command(command)
            try await bench.settle()
            for window in bench.windows where !window.isInCorner {
                #expect(!window.frame.cgRect.intersects(bench.displays[1].rect.cgRect.insetBy(dx: 2, dy: 2)), "\(command): \(window) \(window.frame)")
            }
            #expect(faults(bench) == [])
        }
        try await bench.finish()
    }

    // MARK: Columns that macOS cuts off at the edge to another display

    /// The owner's row: `b` gets no narrower than 1100 of 1920 points. With `a` in focus it hangs over to the right.
    private func cut(_ displays: [BenchDisplay] = .sideBySide) async throws -> (PassBench, FakeHost) {
        let (bench, host) = try await sliding(displays, widthOfB: 1100)
        for command in ["focus left", "focus left"] {
            bench.command(command)
            try await bench.settle()
        }
        #expect(faults(bench) == [])
        return (bench, host)
    }

    @Test(arguments: [false, true]) func theNextColumnShowsWhatFitsOfItBesideTheNeighbour(_ isTall: Bool) async throws {
        let (bench, host) = try await cut(isTall ? .wideAndTall : .sideBySide)
        let own = bench.displays[0].rect.cgRect
        for (command, wanted) in [("", ["a", "b"]), ("focus right", ["a", "b"]), ("focus right", ["b", "c"]), ("focus left", ["b", "c"]), ("focus left", ["a", "b"])] {
            let start = host.begun.count
            if !command.isEmpty { bench.command(command) }
            try await bench.settle()
            #expect(faults(bench) == [] && inSight(bench) == wanted, "\(command): \(inSight(bench))")
            let focused = try #require(globalFocus.windowOrNil as? BenchWindow)
            #expect(own.contains(focused.frame.cgRect))
            // Together they fill the screen, and each belongs to it
            let parts = bench.windows.filter { !$0.isInCorner }.map { $0.frame.cgRect.intersection(own).width / $0.frame.width }
            #expect(parts.allSatisfy { $0 >= 0.505 } && parts.contains { $0 < 0.99 }, "\(parts)")
            #expect(bench.windows.allSatisfy { $0.nodeWorkspace?.name == "1" })
            let aside = workspaceMenuWindowsAside()["1"]
            #expect((aside?.left ?? 0) + (aside?.right ?? 0) == 1)
            // The pictures end where the windows stand
            if host.begun.count > start {
                for (id, way) in host.ways(1) {
                    guard let window = bench.windows.first(where: { $0.number == id }), !window.isInCorner else { continue }
                    #expect(abs(way.to.minX - window.frame.minX) <= 1 && abs(way.to.width - window.frame.width) <= 1, "\(window): \(way)")
                }
            }
        }
        #expect(host.begun.flatMap { $0 }.allSatisfy { $0.display == 1 })
        try await bench.finish()
    }

    /// `a` gets wider until less than 51 % of `b` would be here. Then `b` waits in the corner, and only at the end `a` goes to the middle.
    @Test func nothingJumpsWhileAnEdgeIsDragged() async throws {
        let (bench, _) = try await sliding(.sideBySide, widthOfB: 1700)
        for command in ["focus left", "focus left", "resize width -150"] { bench.command(command); try await bench.settle() }
        let window = bench["a"], ws = Workspace.get(byName: "1")
        #expect(inSight(bench) == ["a", "b"])
        var frame = window.frame.cgRect
        for _ in 0 ..< 12 {
            frame.size.width += 25
            let now = frame
            window.resizesItself(to: now.size)
            bench.session("drag") {
                currentlyManipulatedWithMouseWindowId = window.windowId
                dragEdge(of: window, to: now, in: ws)
            }
            try await bench.settle()
            let slot = try #require(places(bench)[window.windowId.rawId]).stripFrame
            #expect(abs(slot.minX - now.minX) <= 1 && abs(slot.width - now.width) <= 1, "\(slot), not \(now)")
        }
        #expect(inSight(bench) == ["a"])
        currentlyManipulatedWithMouseWindowId = nil
        releaseEdge()
        bench.session("let go") {}
        try await bench.settle()
        #expect(faults(bench) == [] && abs(window.frame.cgRect.midX - bench.displays[0].rect.cgRect.midX) <= 1, "\(window.frame)")
        try await bench.finish()
    }

    /// Without separate Spaces a window over the edge would show on both displays. So a column is here with all of it or not at all,
    /// whatever happens, and one that is alone in view stands in the middle.
    @Test(arguments: [nil, .slide, .off] as [WorkspaceMenuSwitchStyle?], [0, 1, 2]) func withoutSeparateSpacesNothingIsOverTheEdge(_ style: WorkspaceMenuSwitchStyle?, _ kind: Int) async throws {
        let displays = [[BenchDisplay].sideBySide, .wideAndTall, [.wide, BenchDisplay(2, "Left", x: -1600, y: 0, 1600, 900)]][kind]
        let bench = try await soft(displays, style, windows: ["a", "b", "c", "d", "e"])
        displaysClipWindows = { false }
        try await bench.onePass(); await bench.pass(400)
        let other = displays[1].rect.cgRect
        func over() -> [String] {
            bench.windows.filter { !$0.isClosed && $0.nodeWorkspace?.name == "1" }.compactMap { window in
                let part = window.frame.cgRect.intersection(other)
                return part.isNull || part.width <= 2 || part.height <= 2 ? nil : "\(window) at \(window.frame)"
            }
        }
        for command in ["focus left", "resize width +200", "focus left", "move left", "resize width -200", "join-with right", "focus right", "fullscreen", "focus left", "focus left",
                        "fullscreen", "focus right", "workspace 2", "workspace 1", "swap right", "balance-sizes", "focus right", "focus right", "layout floating", "layout tiling"] {
            bench.command(command)
            await bench.pass(500) { #expect(over() == [], "\(command)") }
            try await bench.settle()
            #expect(faults(bench) == [], "\(command)")
            #expect(workspaceMenuWindowsAside()["1"].map { $0.left + $0.right } == bench.windows.count { $0.isInCorner && $0.nodeWorkspace?.name == "1" }, "\(command)")
        }
        bench.pause(); try await bench.settle()
        #expect(over() == [] && bench.windows.allSatisfy { !$0.isInCorner })
        bench.resume(); try await bench.settle()
        #expect(over() == [] && faults(bench) == [])
        // A narrower one that is alone in view. With the other display on the left the next one may hang over the right edge
        for label in ["c", "d", "e"] { bench.close(bench[label]) }
        try await bench.settle()
        bench["b"].smallest = CGSize(width: 1500, height: 0); bench["a"].focusWindow()
        for command in ["balance-sizes", "focus left", "focus right", "resize width +50", "focus left", "resize width +50", "resize width +50"] { bench.command(command); try await bench.settle() }
        let shown = bench.windows.filter { !$0.isClosed && !$0.isInCorner }
        #expect(kind == 2 || shown.count == 1 && abs(shown[0].frame.cgRect.midX - displays[0].rect.cgRect.midX) <= 1, "\(shown.map(\.frame))")
        try await bench.finish()
    }

    @Test func aClickOnThePartInViewScrollsTheRestIn() async throws {
        let (bench, _) = try await cut()
        #expect(bench["b"].frame.maxX > 1921 && globalFocus.windowOrNil == bench["a"])
        bench.click(bench["b"])
        try await bench.settle()
        #expect(globalFocus.windowOrNil == bench["b"] && bench["b"].frame.maxX <= 1921 && faults(bench) == [])
        #expect(inSight(bench) == ["a", "b"])
        try await bench.finish()
    }

    @Test func thePointerGoesToThePartOnThisDisplay() async throws {
        let (bench, _) = try await cut()
        let target = try #require(await mouseTargetRect(bench["b"])).cgRect
        #expect(bench.displays[0].rect.cgRect.contains(CGPoint(x: target.midX, y: target.midY)), "\(target)")
        try await bench.finish()
    }

    @Test(arguments: [false, true]) func pauseAndQuitBringACutColumnBackWhole(_ quits: Bool) async throws {
        let (bench, _) = try await cut()
        if quits { bench.quit() } else { bench.pause(); try await bench.settle() }
        for window in bench.windows { #expect(bench.displays[0].rect.cgRect.contains(window.frame.cgRect), "\(window) \(window.frame)") }
        if !quits {
            bench.resume()
            try await bench.settle()
            #expect(faults(bench) == [] && inSight(bench) == ["a", "b"])
        }
        try await bench.finish()
    }

    /// To the display it hangs over to, to another workspace, and back.
    /// There is no row any more to scroll to the rest of it, so it comes in whole. Also if its workspace isn't shown then.
    @Test(arguments: ["manual", "by layout", "manual, hidden", "layout floating"]) func aCutColumnLeavesTheRowWhole(_ way: String) async throws {
        let (bench, _) = try await cut()
        let own = bench.displays[0].visibleRect.cgRect
        let window = try #require(bench.windows.first { !$0.isInCorner && !own.contains($0.frame.cgRect) }), others = inSight(bench)
        if way.hasSuffix("hidden") { bench.command("workspace 3"); try await bench.settle() }
        if way == "layout floating" {
            #expect(window.focusWindow())
            // Without the pass that would scroll it in
            bench.session(way) { _ = await parseCommand(way).cmdOrDie.run(.defaultEnv, .emptyStdin) }
        } else {
            workspaceMenuSetWindowModes(default: .automatic, workspaces: ["1": way.hasPrefix("manual") ? .native : .onDemand])
            bench.session(way, .menuBarButton) {}
        }
        try await bench.settle()
        if way.hasSuffix("hidden") { bench.command("workspace 1"); try await bench.settle() }
        #expect(window.isFloating && own.contains(window.frame.cgRect), "\(window.frame) \(bench.log.text)")
        if way != "layout floating" { #expect(others.allSatisfy { own.insetBy(dx: -1, dy: -1).contains(bench[$0].frame.cgRect) }) }
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:])
        try await bench.finish()
    }

    @Test(arguments: ["move-node-to-monitor --focus-follows-window next", "move-node-to-workspace 3"]) func aCutColumnMoves(_ command: String) async throws {
        let (bench, _) = try await cut()
        let b = bench["b"], b_ = b.windowId
        bench.command("\(command) --window-id \(b.windowId.rawId)")
        try await bench.settle()
        let name = try #require(b.nodeWorkspace?.name)
        #expect(name != "1" && faults(bench) == [] && inSight(bench).contains("a") && inSight(bench).contains("c"), "\(name) \(b_)")
        if command.contains("monitor") { #expect(bench.displays[1].rect.cgRect.insetBy(dx: -2, dy: -2).contains(b.frame.cgRect), "\(b.frame)") }
        bench.command("move-node-to-workspace --window-id \(b.windowId.rawId) 1")
        try await bench.settle()
        #expect(b.nodeWorkspace?.name == "1" && faults(bench) == [])
        try await bench.finish()
    }

    /// Its smallest width is only known once it was asked for less. The one with the focus doesn't move for that.
    @Test func aWidthLearntLateMovesOnlyTheOthers() async throws {
        let (bench, _) = try await sliding(.sideBySide)
        for command in ["focus left", "focus left"] {
            bench.command(command)
            try await bench.settle()
        }
        let place = bench["a"].frame.cgRect
        bench["b"].smallest = CGSize(width: 1100, height: 0)
        bench.command("resize --window-id \(bench["b"].windowId.rawId) width -50")
        try await bench.settle()
        #expect(bench["a"].frame.cgRect == place && bench["b"].frame.width == 1100 && faults(bench) == [])
        try await bench.finish()
    }

    @Test func aWindowThatStaysWiderGetsAWiderColumn() async throws {
        let bench = try await bench(windows: ["a", "b", "c"])
        bench["b"].smallest = CGSize(width: 1100, height: 0)
        bench.command("balance-sizes")
        for command in ["focus left", "resize width -50"] {
            bench.command(command)
            try await bench.settle()
        }
        #expect(smallestSizes[bench["b"].windowId.rawId]?.width == 1100)
        #expect(faults(bench) == [])
        #expect(places(bench)[bench["b"].windowId.rawId]?.stripFrame.width == 1100)
        try await bench.finish()
    }

    /// Every bench counts its windows from 1. What a window of the test before took is not known of these.
    @Test func eachTestStartsWithoutSmallestSizes() async throws {
        smallestSizes = [2: CGSize(width: 1100, height: 0)]
        let bench = try await bench()
        #expect(smallestSizes.isEmpty && places(bench).values.allSatisfy { $0.stripFrame.width == 960 }, "\(smallestSizes) \(places(bench).values.map(\.stripFrame))")
        try await bench.finish()
    }

    /// How small a window gets can depend on what it shows. Whoever asks for less is not refused because of what it took once.
    @Test func aSmallestSizeIsTriedAgainWhenTheUserAsksForLess() async throws {
        var refused: [WorkspaceMenuStripRefusal] = []
        workspaceMenuStripRefused = { refused.append($0) }
        defer { workspaceMenuStripRefused = nil }
        for command in ["resize width -50", "resize width 850", "balance-sizes"] {
            let bench = try await bench(windows: ["a", "b", "c"])
            let b = bench["b"], id = b.windowId.rawId
            b.smallest = CGSize(width: 1100, height: 0)
            for command in ["balance-sizes", "focus left", "resize width -50"] { bench.command(command); try await bench.settle() }
            #expect(places(bench)[id]?.stripFrame.width == 1100)
            refused = []

            // It still doesn't: the column is as it was, and the user hears why
            bench.command(command)
            try await bench.settle()
            #expect(places(bench)[id]?.stripFrame.width == 1100 && faults(bench) == [], "\(command)")
            assertEquals(refused, command == "balance-sizes" ? [] : [.smallest])
            refused = []

            // Its sidebar is closed now
            b.smallest = .zero
            bench.command(command)
            try await bench.settle()
            let width = try #require(places(bench)[id]?.stripFrame.width)
            #expect(abs(width - ["resize width -50": 1050, "resize width 850": 850][command, default: 960]) <= 1, "\(command): \(width)")
            #expect(faults(bench) == [] && refused == [], "\(command): \(faults(bench)) \(refused)")
            try await bench.finish()
        }
    }

    /// The same for the height in a stack
    @Test func aSmallestHeightIsTriedAgainToo() async throws {
        let bench = try await bench(windows: ["a", "b", "c"])
        let c = bench["c"], id = c.windowId.rawId
        bench.command("join-with left")
        try await bench.settle()
        c.smallest = CGSize(width: 0, height: 500)
        bench.command("resize height -200")
        try await bench.settle()
        #expect(places(bench)[id]?.stripFrame.height == 500 && smallestSizes[id]?.height == 500)
        c.smallest = .zero
        bench.command("resize height -100")
        try await bench.settle()
        #expect(abs((places(bench)[id]?.stripFrame.height ?? 0) - 400) <= 1 && faults(bench) == [])
        try await bench.finish()
    }

    /// An app that answers late still has its old size for a while. That is no smallest size.
    @Test func aLateAppHasNoSmallestSize() async throws {
        let bench = try await bench()
        bench["a"].benchApp.answers = .after(200)
        bench.command("focus left"); bench.command("focus left"); bench.command("focus left")
        bench.command("resize width -200")
        try await bench.settle()
        #expect(smallestSizes[bench["a"].windowId.rawId] == nil)
        #expect(faults(bench) == [])
        try await bench.finish()
    }

    /// Whatever the user does and in whatever order, the windows end where the strip says.
    @Test func afterRandomChangesEveryColumnIsInItsPlace() async throws {
        let seed = ProcessInfo.processInfo.environment["WM_STRIP_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 0 ... 999_999_999)
        print("ScrollingScreenTest: WM_STRIP_SEED=\(seed)")
        let commands = [
            "focus left", "focus right", "focus left", "focus right", "focus up", "focus down", "move left", "move right", "join-with left", "join-with right",
            "resize width +150", "resize width -150", "resize height +80", "fullscreen", "balance-sizes", "swap left", "swap right", "workspace 1",
            "workspace 2", "workspace 11", "move-node-to-workspace 11", "move-node-to-workspace --focus-follows-window 1", "layout floating tiling",
            "focus-monitor --wrap-around next", "flatten-workspace-tree",
        ]
        var parked = 0, checked = 0
        let only = ProcessInfo.processInfo.environment["WM_STRIP_ONLY"].flatMap { UInt64($0) }
        for sequence in 0 ..< UInt64(60) where only == nil || only == sequence {
            var random = BenchRandom(seed: seed &+ sequence)
            let bench = try await bench(random.pick([.one, .sideBySide, .wideAndTall, .portrait]))
            if random.number(0 ... 2) == 0 { displaysClipWindows = { false } }
            var next = 0, log: [String] = []
            func act(_ what: String, _ body: () async throws -> Void) async throws { log.append(what); try await body() }
            for step in 0 ..< 25 {
                switch random.number(0 ... 14) {
                    case 0: next += 1; try await act("open w\(next)") { bench.open("w\(next)") }
                    case 1:
                        let open = bench.windows.filter { !$0.isClosed }
                        if !open.isEmpty { let window = random.pick(open); try await act("close \(window)") { bench.close(window) } }
                    case 2: try await act("pause and resume") { bench.pause(); try await bench.settle(); bench.resume() }
                    case 3: try await act("click") {
                        let shown = bench.windows.filter { !$0.isClosed && $0.isBound && !$0.isInCorner }
                        if !shown.isEmpty { bench.click(random.pick(shown)) }
                    }
                    default: let raw = random.pick(commands); try await act(raw) { bench.command(raw) }
                }
                if random.number(0 ... 2) == 0 { continue } // The next one comes at once
                try await bench.settle()
                for name in ["1", "11"] where Workspace.get(byName: name).isVisible && strips[name]?.strip.isEmpty == false {
                    let faults = faults(bench, name)
                    if !faults.isEmpty { Issue.record("seed \(seed), sequence \(sequence), step \(step), workspace \(name): \(faults)\nafter \(log.joined(separator: ", "))"); if only != nil { print(bench.log.text) }; try await bench.finish(); return }
                    parked += places(bench, name).values.count(where: \.isParked)
                    checked += 1
                }
            }
            try await bench.finish()
        }
        #expect(parked > 200 && checked > 500, "\(parked) \(checked)")
    }
}
