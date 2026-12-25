@testable import AppBundle
import Common
import CoreGraphics
import Foundation
import Strip
import Testing

/// Direction keys over several displays: what the commands do besides picking the display, and what can come in between.
@MainActor
@Suite(.serializedGlobally)
struct DirectionCommandsTest {
    init() { setUpWorkspacesForTests() }

    static let left = CGRect(x: 0, y: 0, width: 1920, height: 1080), right = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
    static let over = "--boundaries all-monitors-outer-frame"

    private func world(_ a: DirectionContent, _ b: DirectionContent, _ c: DirectionContent? = nil) -> DirectionWorld {
        DirectionWorld([Self.left, Self.right] + (c == nil ? [] : [CGRect(x: 0, y: 1080, width: 1920, height: 1080)]), [a, b] + (c.map { [$0] } ?? []))
    }

    /// Runs these, and says where the focus is after each.
    private func go(_ world: DirectionWorld, _ commands: String...) async -> [String] {
        var result: [String] = []
        for command in commands {
            world.seconds += 1
            await world.run(command.replacing("over", with: Self.over))
            result.append(world.now)
        }
        return result
    }

    // MARK: Full screen

    /// The window list says which Space is in front.
    private func showsSpaces(of windows: @escaping @MainActor () -> [(Window, CGRect)]) {
        var outside = SwitchDriver.Outside.none
        outside.list.only = { ids in
            windows().filter { ids.contains($0.0.number) }.map { window, frame in
                [kCGWindowNumber as String: Int(window.number), kCGWindowOwnerPID as String: 1, kCGWindowLayer as String: 0,
                 kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowIsOnscreen as String: true]
            }
        }
        outside.list.displays = { [Self.left, Self.right] }
        outside.list.onScreen = { outside.list.only(windows().map(\.0.number)) }
        SwitchDriver.shared = SwitchDriver(outside)
    }

    @Test(arguments: [true, false], ["focus over", "focus-monitor"]) func theWayBackIntoMacOSFullScreen(isStillThere: Bool, command: String) async {
        let world = world(.h("video", "a"), "b")
        let video = world.window("video")
        video.bind(to: world.workspace(0).macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        var isInFront = true
        showsSpaces { isInFront ? [(video, Self.left)] : [] }
        world.focus("video")
        #expect(await go(world, "\(command) right") == ["B:b"])
        if !isStillThere { isInFront = false } // The user has gone back to the desktop with a swipe
        #expect(await go(world, "\(command) left") == [isStillThere ? "A:video" : "A:a"])
        DirectionWorld.clear()
    }

    /// Without a way back it lies on top just the same.
    @Test func intoMacOSFullScreen() async {
        let world = world(.h("video", "a"), "b")
        let video = world.window("video")
        video.bind(to: world.workspace(0).macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        showsSpaces { [(video, Self.left)] }
        world.focus("b")
        #expect(await go(world, "focus over left") == ["A:video"])
        DirectionWorld.clear()
    }

    @Test func fromAMaximizedWindowStraightBack() async {
        let world = world("a", .full("f", in: .h("c1", "f", "c2")))
        world.focus("f")
        world.focus("a")
        #expect(await go(world, "focus over right", "focus over left") == ["B:f", "A:a"])
        // Without a way back its neighbours count, as in one workspace. Also if the key doesn't cross displays
        world.focus("f")
        world.window("f").isFullscreen = true
        world.focus("a")
        #expect(await go(world, "focus over right") == ["B:f"])
        #expect(await go(world, "focus left") == ["B:c1"])
        world.focus("f")
        world.window("f").isFullscreen = true
        world.seconds += 10
        #expect(await go(world, "focus over left") == ["B:c1"])
        DirectionWorld.clear()
    }

    /// Only the next layout pass ends the full screen of a window that has another one in front.
    @Test func aMaximizedWindowBehindAnotherIsATile() async {
        let world = world(.h("w1", .v("w4", "w5")), "b")
        world.window("w5").isFullscreen = true
        for name in ["w5", "w4", "w1", "b"] { world.focus(name) }
        #expect(Surroundings(world.window("w5"), in: world.workspace(0)).from.cgRect == CGRect(x: 960, y: 540, width: 960, height: 540))
        #expect(await go(world, "focus over left") == ["A:w4"])
        DirectionWorld.clear()
    }

    // MARK: Swap

    private func keep(_ layout: WorkspaceMenuTilingLayout) { workspaceMenuSetTilingLayouts(default: layout, workspaces: [:]); conformWorkspaceLayouts() }
    private func widths(_ world: DirectionWorld, _ display: Int) -> [String] {
        let frames = FramePlan.tiles(of: world.workspace(display))
        return world.ids.compactMap { name, id in frames[id].map { ($0.minX, $0.minY, "\(name) \(Int($0.width.rounded()))x\(Int($0.height.rounded()))") } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    @Test(arguments: [WorkspaceMenuTilingLayout.free, .shaped(.columns)]) func swapKeepsTheSizesOfBothPlaces(_ layout: WorkspaceMenuTilingLayout) async {
        let world = world(.h("a1", "a2"), .h("b1", "b2", "b3"))
        keep(layout)
        await world.run("resize --window-id \(world.ids["a2"]!) width 500")
        await world.run("resize --window-id \(world.ids["b1"]!) width 900")
        conformWorkspaceLayouts()
        let before = [widths(world, 0), widths(world, 1)]
        #expect(before[0] == ["a1 1420x1080", "a2 500x1080"] && before[1][0] == "b1 900x1080")
        world.focus("a2")
        #expect(await go(world, "swap over right") == ["B:a2"])
        conformWorkspaceLayouts()
        #expect([widths(world, 0), widths(world, 1)] == before.map { $0.map { $0.replacing("a2", with: "?").replacing("b1", with: "a2").replacing("?", with: "b1") } })
        // And back, with the same window
        #expect(await go(world, "swap over left") == ["A:a2"])
        conformWorkspaceLayouts()
        #expect([widths(world, 0), widths(world, 1)] == before)
        DirectionWorld.clear()
    }

    @Test func swapKeepsTheWidthsInRows() async {
        let world = world(.row([("a1", 960), ("a2", 1200)], showing: "a2"), .row([("b1", 700), ("b2", 960)], showing: "b1"))
        world.focus("b1")
        world.focus("a2")
        #expect(await go(world, "swap over right") == ["B:a2"])
        conformWorkspaceLayouts()
        func row(_ display: Int) -> [String] {
            strips[world.workspace(display).name]!.strip.columns.map { column in "\(world.ids.first { $0.value.rawId == column.windows[0] }!.key) \(Int((column.width * 1920).rounded()))" }
        }
        #expect(row(0) == ["a1 960", "b1 1200"] && row(1) == ["a2 700", "b2 960"])
        DirectionWorld.clear()
    }

    /// Where `focus` with the same options stays, `swap` stays too.
    @Test func swapStaysInTheWorkspaceUnlessItIsTold() async {
        let world = world(.h("a1", "a2"), "b")
        world.focus("a2")
        let tree = world.workspace(0).rootTilingContainer.layoutDescription
        #expect(await !world.run("swap right"))
        #expect(world.now == "A:a2" && world.workspace(0).rootTilingContainer.layoutDescription == tree)
        #expect(await world.run("swap --wrap-around right"))
        #expect(world.now == "A:a2" && world.workspace(0).rootTilingContainer.layoutDescription != tree)
        // With both it crosses as long as there is a display
        #expect(await world.run("swap --wrap-around left"))
        #expect(await go(world, "swap over --wrap-around right") == ["B:a2"])
        #expect(await go(world, "swap over --wrap-around right") == ["B:a2"])
        DirectionWorld.clear()
    }

    /// A script names a window, and the user is in the one that it changes places with.
    @Test(arguments: [false, true]) func swapOfANamedWindowLeavesTheFocus(swapsFocus: Bool) async {
        let world = world(.h("a1", "a2"), "terminal")
        world.focus("terminal")
        let id = world.ids["a2"]!
        await world.run("swap \(Self.over) \(swapsFocus ? "--swap-focus " : "")--window-id \(id) right")
        #expect(world.now == "A:terminal")
        #expect(world.window("a2").nodeWorkspace === world.workspace(1))
        settleFocus()
        #expect(world.now == "A:terminal")
        DirectionWorld.clear()
    }

    /// What lies on top of the tiles on the other display doesn't matter, also right after one has come from there.
    @Test func swapTakesATile() async {
        let world = world(.h("a1", "a2"), .float("calculator", CGRect(x: 2500, y: 300, width: 300, height: 400), over: .h("b1", "b2")))
        world.focus("b2")
        world.focus("calculator")
        world.focus("a2")
        #expect(await go(world, "swap over right") == ["B:a2"])
        #expect(world.window("b1").nodeWorkspace === world.workspace(0))

        world.focus("calculator")
        #expect(await go(world, "focus over left", "swap over right") == ["A:b1", "B:b1"])
        #expect(world.window("calculator").isFloating)

        // The maximized one stays where it is
        world.focus("a1")
        world.window("b2").isFullscreen = true
        world.window("b2").markAsMostRecentChild()
        #expect(await world.run("swap \(Self.over) right"))
        #expect(world.window("b2").nodeWorkspace === world.workspace(1))
        DirectionWorld.clear()
    }

    @Test func swapSaysWhyItDoesNothing() async {
        func says(_ world: DirectionWorld) async -> String {
            let result = await parseCommand("swap \(Self.over) right").cmdOrDie.run(.defaultEnv, .emptyStdin)
            #expect(result.exitCode.rawValue != 0)
            return result.stderr.joined()
        }
        var world = world("a", .none)
        world.focus("a")
        #expect(await says(world).contains("no tiled window on 'B'"))
        world = self.world("a", .float("f", CGRect(x: 2500, y: 300, width: 300, height: 400), over: .none))
        world.focus("a")
        #expect(await says(world).contains("no tiled window on 'B'"))
        world = self.world(.full("a", in: "a"), "b")
        world.focus("a")
        #expect(await says(world).contains("Only a tiled window"))
        world = self.world(.float("f", CGRect(x: 500, y: 300, width: 300, height: 400), over: .none), "b")
        world.focus("f")
        #expect(await says(world).contains("Only a tiled window"))
        DirectionWorld.clear()
    }

    // MARK: Keep layout off

    private func floating(_ a: [String: CGRect], _ b: [String: CGRect]) -> DirectionWorld {
        func content(_ frames: [String: CGRect]) -> DirectionContent {
            frames.sorted { $0.key < $1.key }.reduce(.none) { .float($1.key, $1.value, over: $0) }
        }
        let world = world(content(a), content(b))
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: [:])
        return world
    }

    @Test func withKeepLayoutOffTheWindowBesideCounts() async {
        let half = CGSize(width: 960, height: 540)
        func cell(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: half) }
        let world = floating(["a": CGRect(x: 960, y: 0, width: 960, height: 540)],
                             ["b1": cell(1920, 0), "b2": cell(2880, 0), "b3": cell(1920, 540), "b4": cell(2880, 540)])
        world.focus("b3")
        world.focus("b4")
        world.focus("a")
        #expect(await go(world, "focus over right", "focus over right", "focus over left", "focus over left") == ["B:b1", "B:b2", "B:b1", "A:a"])
        DirectionWorld.clear()
    }

    /// Of windows on top of each other, the one that can be seen.
    @Test func withKeepLayoutOffAWindowBehindOthersDoesntCount() async {
        let world = floating(["a": Self.left], ["small": CGRect(x: 1930, y: 300, width: 500, height: 400), "big": Self.right.insetBy(dx: 8, dy: 8), "other": CGRect(x: 3000, y: 300, width: 500, height: 400)])
        world.focus("other")
        world.focus("small")
        world.focus("big")
        world.focus("a")
        #expect(await go(world, "focus over right") == ["B:big"])
        world.seconds += 60
        world.focus("small") // Now it lies in front
        world.focus("a")
        #expect(await go(world, "focus over right") == ["B:small"])
        DirectionWorld.clear()
    }

    // MARK: The way back

    @Test func anotherTabInBetween() async {
        // B below A, C to the right of both. From C the way left by the frames is to A
        let world = DirectionWorld([CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 1080, width: 1512, height: 982), CGRect(x: 1920, y: 200, width: 1080, height: 1920)], ["a", "b", "tab"])
        world.focus("b")
        #expect(await go(world, "focus over right") == ["C:tab"])
        let old = world.window("tab"), new = TestWindow.new(id: 50, parent: world.workspace(2).rootTilingContainer)
        old.unbindFromParent()
        DisplayPath.shared.replace(old.windowId, by: new.windowId)
        _ = new.focusWindow()
        #expect(await go(world, "focus over left") == ["B:b"])
        DirectionWorld.clear()
    }

    /// The first key waits for an app that hangs. The second one goes elsewhere and is the newer one.
    @Test func aKeyThatANewerOneHasOverruledLeavesNoTrace() async throws {
        // D lies to the left of both A and E, mostly beside E
        let world = DirectionWorld([Self.left, Self.right, CGRect(x: -1920, y: -1000, width: 1920, height: 1080), CGRect(x: 0, y: -1080, width: 1920, height: 1080)], ["a", "b", "d", "e"])
        world.focus("a")
        let old = FocusTurn(picksWorkspace: nil, picksFocus: true, closes: false), new = FocusTurn(picksWorkspace: nil, picksFocus: true, closes: false)
        await old.run {
            await new.run { _ = await world.run("focus \(Self.over) left") }
            await world.run("focus-monitor right")
        }
        old.end()
        new.end()
        #expect(world.now == "C:d")
        #expect(await go(world, "focus over right") == ["A:a"])
        DirectionWorld.clear()
    }

    @Test func theWindowUsedLastOfAllNotOfItsColumn() async {
        let world = DirectionWorld([Self.left, CGRect(x: 0, y: -1080, width: 1920, height: 1080)], [.h(.v("a", "b"), .v("c", "d")), "above"])
        for name in ["a", "c", "b", "above"] { world.focus(name) }
        world.seconds += 60
        #expect(await go(world, "focus over down") == ["A:c"])
        DirectionWorld.clear()
    }

    /// The front window of an accordion is moved in on both sides.
    @Test(arguments: [0, 30, 60, 200]) func accordionsWithAnyPadding(_ padding: Int) async {
        let world = DirectionWorld([Self.left, Self.right], [.v("a", "a2"), .v(.stack(["s2", "s1", "s3"]), "single")], stacks: .h)
        config.accordionPadding = padding
        for name in ["s1", "single", "a"] { world.focus(name) } // Of three, the middle one is in front
        #expect(await go(world, "focus over right") == ["B:s1"])
        DirectionWorld.clear()
    }

    // MARK: Around the end

    @Test(arguments: ["focus-monitor --wrap-around", "focus --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors"]) func aroundTheEndEveryDisplayComesInTurn(_ command: String) async {
        let world = DirectionWorld([CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 50, y: -1080, width: 1920, height: 1080), CGRect(x: 100, y: 1080, width: 1920, height: 1080)], ["m", "t", "b"])
        world.focus("m")
        #expect(await go(world, "\(command) down", "\(command) down", "\(command) down", "\(command) down") == ["C:b", "B:t", "A:m", "C:b"])
        #expect(await go(world, "\(command) up", "\(command) up", "\(command) up") == ["A:m", "B:t", "C:b"])
        DirectionWorld.clear()
    }

    @Test func aroundTheWorkspaceAndStop() async {
        let world = world(.h("a1", "a2"), .h("b1", "b2"))
        world.focus("b2")
        #expect(await go(world, "focus --boundaries-action wrap-around-the-workspace right", "focus right", "focus right") == ["B:b1", "B:b2", "B:b2"])
        #expect(await go(world, "focus over --boundaries-action wrap-around-the-workspace right") == ["B:b1"])
        #expect(await go(world, "focus over --boundaries-action stop left", "focus over --boundaries-action stop left", "focus over --boundaries-action stop left") == ["A:a2", "A:a1", "A:a1"])
        #expect(await !world.run("focus \(Self.over) --boundaries-action fail left"))
        DirectionWorld.clear()
    }
}
