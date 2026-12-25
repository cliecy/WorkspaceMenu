@testable import AppBundle
import AppKit
import Common
import Testing

/// What `SwitchDriver` passes on between the plan, the owner and the Mac, and what it keeps to itself.
@MainActor
@Suite(.serializedGlobally)
struct SwitchDriverTest {
    private func free(_ bench: PassBench, _ label: String = "free", on workspace: String = "1", x: CGFloat = 100, _ y: CGFloat = 100, _ width: CGFloat = 600, _ height: CGFloat = 400) -> BenchWindow {
        bench.window(label, on: workspace, floating: true, at: Rect(topLeftX: x, topLeftY: y, width: width, height: height))
    }

    // MARK: Asks

    /// The second one comes long after the first is done, with nothing in between.
    @Test func everyResizeOfAFreeWindowCounts() async throws {
        let bench = try await PassBench()
        let window = free(bench)
        try await bench.onePass()
        bench.click(window)
        for width in [650, 700, 750] as [CGFloat] {
            bench.command("resize width +50"); try await bench.settle()
            await bench.pass(2000)
            #expect(window.frame.width == width)
        }
        try await bench.finish()
    }

    /// The next step starts from what the app has made of the last one.
    @Test func resizingCountsFromTheSizeTheAppTook() async throws {
        let bench = try await PassBench()
        let window = free(bench, x: 100, 100, 820)
        window.smallest = CGSize(width: 820, height: 100)
        try await bench.onePass()
        bench.click(window)
        for _ in 0 ..< 3 { bench.command("resize width -50"); try await bench.settle(); await bench.pass(2000) }
        #expect(window.frame.width == 820)
        bench.command("resize width +50"); try await bench.settle(); await bench.pass(2000)
        #expect(window.frame.width == 870)
        try await bench.finish()
    }

    /// The real writer asks twice within some milliseconds, both times too early. The app says which size it has, or claims
    /// the one it was asked for. Up, down, and from a tall display to the wide one below it.
    @Test(arguments: 0 ..< 3, [false, true]) func aSizeCutTwiceByTheOldDisplayIsMendedSoon(way: Int, claims: Bool) async throws {
        let large = BenchDisplay(1, "Large", 1920, 1080), builtIn = BenchDisplay(2, "Built-in", x: 190, y: 1080, 1512, 982)
        let tall = BenchDisplay(1, "Tall", 1080, 1920), wide = BenchDisplay(2, "Wide", x: 0, y: 1920, 1920, 1080)
        let bench = try await PassBench(way == 2 ? [tall, wide] : [large, builtIn])
        let upper = bench.displays[0].visibleWorkspace.name, lower = bench.displays[1].visibleWorkspace.name
        let (from, to) = way == 0 ? (lower, upper) : (upper, lower)
        let there = bench.window("there", on: to), moves = bench.window("moves", on: from)
        try await bench.onePass()
        bench.click(moves)
        try await bench.settle(); await bench.pass(3000)
        (moves.benchApp.callTakes, moves.benchApp.cutsFor, moves.benchApp.claimsItsSize) = (1, 15, claims)
        bench.command("move-node-to-workspace --focus-follows-window \(to)")
        let start = bench.clock.now
        if way != 1 { try await bench.until("it is cut") { moves.frame.width == (way == 0 ? 742 : 120) } }
        await bench.pass(150 - (bench.clock.now - start))
        let target = bench.displays[way == 0 ? 0 : 1]
        #expect(moves.frame.width == target.width / 2 && abs(moves.frame.height - target.visibleRect.height) <= 1, "\(moves.frame)")
        #expect(there.frame.width == target.width / 2)
        try await bench.settle()
        try await bench.finish()
    }

    /// It takes no other size, so it only goes to the corner of the workspace. The next press brings it back.
    @Test func aWindowWithAFixedSizeComesBackFromFullscreen() async throws {
        let bench = try await PassBench()
        let window = free(bench, x: 200, 200)
        window.refusesSizes = true
        try await bench.onePass()
        bench.click(window)
        let before = window.frame.cgRect
        for _ in 0 ..< 2 {
            bench.command("fullscreen"); try await bench.settle(); await bench.pass(3000)
            #expect(window.frame.topLeftX == 0 && window.frame.width == 600)
            bench.click(window); try await bench.settle(); await bench.pass(1000) // Any click has the engine look again
            bench.command("fullscreen"); try await bench.settle(); await bench.pass(3000)
            #expect(window.frame.cgRect == before)
        }
        try await bench.finish()
    }

    // MARK: Free windows stay

    /// Its workspace has never been shown, so nobody has seen them side by side.
    @Test func hiddenTilesThatBecomeFreeComeOutSideBySide() async throws {
        let bench = try await PassBench()
        let tiles = (1 ... 3).map { bench.window("w\($0)", on: "2") }
        try await bench.onePass(); try await bench.settle(); await bench.pass(2000)
        for tile in tiles { tile.bindAsFloatingWindow(to: Workspace.get(byName: "2")) }
        try await bench.onePass(); try await bench.settle(); await bench.pass(2000)
        bench.command("workspace 2"); try await bench.settle(); await bench.pass(2000)
        #expect(tiles.map(\.frame.topLeftX) == [0, 640, 1280])
        try await bench.finish()
    }

    /// Its middle is on the first display, and the tall one beside it shows more of it.
    @Test func aFreeWindowOverTheEdgeComesBackThere() async throws {
        let bench = try await PassBench([BenchDisplay(1, "Main", 1512, 982), BenchDisplay(2, "Upright", x: 1512, y: -458, 1080, 1920)])
        let window = free(bench, x: 1040, 500, 900, 700)
        try await bench.onePass(); try await bench.settle(); await bench.pass(2000)
        bench.click(window)
        for _ in 0 ..< 2 {
            bench.command("workspace 3"); try await bench.settle(); await bench.pass(2000)
            bench.command("workspace 1"); try await bench.settle(); await bench.pass(2000)
            // All of it on its own display, as every window that comes back, and so in that corner
            #expect(window.frame.cgRect == CGRect(x: 612, y: 282, width: 900, height: 700))
        }
        try await bench.finish()
    }

    /// Its centre is on the first display, and most of what shows of it is on the second.
    @Test func aFreeWindowAcrossTwoDisplaysStays() async throws {
        let left = BenchDisplay(1, "Left", x: 0, y: 0, 1512, 982), right = BenchDisplay(2, "Right", x: 1512, y: -458, 2560, 1440)
        let bench = try await PassBench([left, right])
        let window = free(bench, x: 700, 100, 700, 500)
        try await bench.onePass()
        bench.forgetAsked()
        window.movesItself(to: Point(x: 982, y: -250))
        window.resizesItself(to: CGSize(width: 1000, height: 1200))
        for _ in 0 ..< 3 { try await bench.onePass(); await bench.pass(1000) }
        #expect(window.asked.topLeft == nil && window.asked.size == nil)
        #expect(window.frame.topLeftCorner == Point(x: 982, y: -250) && window.nodeWorkspace?.name == "1")
        try await bench.finish()
    }

    /// The Dock comes, and the window reaches under it and over the edge.
    @Test func aFreeWindowStaysWhenTheDockComes() async throws {
        let bench = try await PassBench([BenchDisplay(1, "One", x: 0, y: 0, 1512, 982)])
        let window = free(bench, x: 900, 100, 800, 880)
        try await bench.onePass()
        bench.forgetAsked()
        bench.setDisplays([BenchDisplay(1, "One", x: 0, y: 0, 1512, 982, dock: .bottom)])
        for _ in 0 ..< 3 { try await bench.onePass(); await bench.pass(1000) }
        #expect(window.asked.topLeft == nil && window.asked.size == nil && window.frame.topLeftCorner == Point(x: 900, y: 100))
        try await bench.finish()
    }

    /// The command that follows the window to the other display runs before anybody has seen it there. While the button is
    /// down nobody writes, and after that it stays where it was let go.
    @Test func aFreeWindowUnderTheMouseIsLeftAlone() async throws {
        let bench = try await PassBench(.sideBySide)
        let window = free(bench, x: 1500, 200, 700, 500)
        let other = try #require(bench.displays.last)
        try await bench.onePass()
        bench.forgetAsked()
        window.movesItself(to: Point(x: 1800, y: 260))
        bench.session("drag") {
            currentlyManipulatedWithMouseWindowId = window.windowId
            window.bindAsFloatingWindow(to: other.visibleWorkspace)
        }
        try await bench.settle()
        #expect(window.asked.topLeft == nil)
        window.movesItself(to: Point(x: 1900, y: 300))
        currentlyManipulatedWithMouseWindowId = nil
        bench.session("let go") {}
        try await bench.settle(); await bench.pass(2000)
        #expect(window.asked.topLeft == nil && window.frame.topLeftCorner == Point(x: 1900, y: 300))
        try await bench.finish()
    }

    // MARK: Paused, asleep and fullscreen

    @Test(arguments: ["wake", "lock", "displays"]) func whilePausedNothingPutsWindowsBack(_ event: String) async throws {
        let bench = try await PassBench()
        let tile = bench.window("tile", on: "1"), window = free(bench)
        try await bench.onePass()
        _ = bench.pause()
        try await bench.settle()
        bench.forgetAsked()
        tile.movesItself(to: Point(x: 300, y: 300))
        window.movesItself(to: Point(x: 500, y: 350))
        switch event {
            case "wake": SwitchDriver.shared.woke()
            case "lock": SwitchDriver.shared.locked(); SwitchDriver.shared.woke()
            default: bench.setDisplays([BenchDisplay(1, "One", x: 0, y: 0, 1920, 1080, dock: .bottom)]); SwitchDriver.shared.takeDisplays()
        }
        await bench.pass(5000)
        #expect(tile.asked.topLeft == nil && window.asked.topLeft == nil)
        _ = bench.resume()
        try await bench.settle(); await bench.pass(2000)
        #expect(tile.frame.topLeftCorner == Point(x: 0, y: 25) && window.frame.topLeftCorner == Point(x: 500, y: 350))
        try await bench.finish()
    }

    /// A free window goes to native fullscreen, the Mac sleeps, and the user leaves fullscreen.
    @Test func aFreeWindowComesBackFromFullscreenAsItWas() async throws {
        let bench = try await PassBench()
        bench.window("tile", on: "1")
        let window = free(bench)
        try await bench.onePass(); await bench.pass(3000)
        let before = window.frame
        // It grows first, and the engine looks meanwhile
        window.movesItself(to: Point(x: 0, y: 0)); window.resizesItself(to: CGSize(width: 1920, height: 1080)); window.refusesSizes = false
        try await bench.onePass()
        try await bench.away(window, .nativeFullscreen)
        try await bench.onePass()
        #expect(SwitchDriver.shared.home(of: window)?.size == before.size)
        SwitchDriver.shared.locked(); SwitchDriver.shared.woke()
        try await bench.onePass()
        window.movesItself(to: before.topLeftCorner); window.resizesItself(to: before.size); window.refusesSizes = false
        bench.forgetAsked()
        try await bench.away(window, nil)
        await bench.pass(2000); try await bench.onePass()
        #expect(window.asked.size ?? before.size == before.size && window.frame.cgRect == before.cgRect, "\(window.asked)")
        try await bench.finish()
    }

    // MARK: Who is waited for

    /// One of the new windows is on another Space.
    @Test func aWindowThatIsNotOnScreenHoldsNothingUp() async throws {
        let bench = try await PassBench()
        let old = bench.window("old", on: "1"), elsewhere = bench.window("elsewhere", on: "2")
        bench.window("new", on: "2")
        elsewhere.isElsewhere = true
        try await bench.show("2"); try await bench.show("1")
        await bench.pass(2000)
        let start = bench.clock.now
        bench.command("workspace 2")
        try await bench.until("the old one is gone") { old.isInCorner }
        #expect(bench.clock.now - start < 60)
        try await bench.settle()
        // It comes to this Space, and gets its place
        elsewhere.isElsewhere = false
        try await bench.onePass()
        #expect(!elsewhere.isInCorner && elsewhere.frame.width == 960)
        try await bench.finish()
    }

    /// The first visit too: the app says at once that it won't take the size.
    @Test func aRefusedSizeHoldsNothingUp() async throws {
        let bench = try await PassBench()
        let old = bench.window("old", on: "1"), stubborn = bench.window("stubborn", on: "2")
        bench.window("new", on: "2")
        stubborn.smallest = CGSize(width: 1100, height: 300)
        try await bench.onePass()
        let start = bench.clock.now
        bench.command("workspace 2")
        try await bench.until("the old one is gone") { old.isInCorner }
        #expect(bench.clock.now - start < 60)
        try await bench.settle()
        try await bench.finish()
    }

    // MARK: Looks

    /// A new window has to be found while the next look is due already. That one is dropped, and doesn't bring on another.
    @Test func aLookThatComesFirstReplacesTheNextOne() async throws {
        let bench = try await PassBench()
        for number in 1 ... 4 { bench.window("w\(number)", on: "2", app: "a") }
        bench.window("b", on: "1", app: "b")
        try await bench.onePass()
        bench.app("a").answers = .after(60)
        bench.server.reads = []
        /// Each command looks once by itself whether a window has gone to the Dock (`FocusOwner.looksIntoDock`).
        var commands: [Int] = []
        for number in 1 ... 8 {
            commands.append(bench.clock.now)
            bench.command("workspace \(number % 2 + 1)")
            await bench.pass(4)
            currentlyManipulatedWithMouseWindowId = number % 2 == 0 ? bench["b"].windowId : nil
            commands.append(bench.clock.now)
            bench.command("workspace \(number % 2 + 1)")
            await bench.pass(5)
        }
        currentlyManipulatedWithMouseWindowId = nil
        var looks = bench.server.reads
        for time in commands { if let index = looks.firstIndex(of: time) { looks.remove(at: index) } }
        let atOnce = Dictionary(grouping: looks, by: { $0 }).values.map(\.count).max() ?? 0
        #expect(atOnce == 1, "\(bench.server.reads), commands at \(commands)")
        bench.app("a").answers = .after(0)
        try await bench.settle()
        try await bench.finish()
    }

    /// A video keeps its shape when the user makes it smaller, just as every window does in Mission Control.
    @Test func aSmallerVideoIsKnownSoon() async throws {
        let bench = try await PassBench()
        let video = free(bench, x: 100, 100, 1280, 720)
        bench.window("b", on: "1"); bench.window("c", on: "1")
        try await bench.onePass(); try await bench.onePass()
        video.resizesItself(to: CGSize(width: 640, height: 360)); video.refusesSizes = false
        try await bench.onePass()
        bench.click(video)
        bench.command("resize width +50"); try await bench.settle()
        await bench.pass(2000)
        #expect(video.frame.width == 690)
        try await bench.finish()
    }

    /// The window server has the new displays before the engine hears of them.
    @Test func aLookMadeForOtherDisplaysMovesNoHome() async throws {
        let big = BenchDisplay(1, "Big", x: 0, y: 0, 2560, 1440), small = BenchDisplay(2, "Small", x: -1512, y: 458, 1512, 982)
        let bench = try await PassBench([big, small])
        let window = free(bench, on: small.visibleWorkspace.name, x: -1200, 700)
        try await bench.onePass()
        await bench.pass(1000)
        let alone = BenchDisplay(2, "Small", x: 0, y: 0, 1512, 982)
        bench.server.displays = [alone.rect.cgRect]
        window.movesItself(to: Point(x: 312, y: 242))
        try await bench.onePass()
        bench.server.displays = nil
        bench.forgetAsked()
        bench.setDisplays([alone])
        window.movesItself(to: Point(x: 312, y: 242))
        try await bench.show(window.nodeWorkspace.orDie().name); await bench.pass(1000)
        #expect(window.asked.topLeft == nil && window.frame.topLeftCorner == Point(x: 312, y: 242))
        try await bench.finish()
    }
}
