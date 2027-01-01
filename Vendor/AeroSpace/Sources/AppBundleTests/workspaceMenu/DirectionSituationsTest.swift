@testable import AppBundle
import Common
import CoreGraphics
import Foundation
import Testing

/// Direction keys over several displays: what stands on them, displays that come and go, and many of them.
@MainActor
@Suite(.serializedGlobally)
struct DirectionSituationsTest {
    init() { setUpWorkspacesForTests() }

    private static let over = "--boundaries all-monitors-outer-frame"
    private static let left = CGRect(x: 0, y: 0, width: 1920, height: 1080), right = CGRect(x: 1920, y: 0, width: 1920, height: 1080)

    private func go(_ world: DirectionWorld, _ commands: String...) async -> [String] {
        var result: [String] = []
        for command in commands {
            world.seconds += 1
            await world.run(command.replacing("over", with: Self.over))
            result.append(world.now)
        }
        return result
    }

    private func expect(_ places: [String], _ world: DirectionWorld, _ commands: String..., here: SourceLocation = #_sourceLocation) async {
        var result: [String] = []
        for command in commands { result += await go(world, command) }
        #expect(result == places, "\(result)", sourceLocation: here)
    }

    // MARK: What stands there

    /// It lies at the bottom, beside the lower window of the other display. Its tile fills the whole display.
    @Test func fromAFloatingWindowByItsOwnPlace() async {
        let world = DirectionWorld([Self.left, Self.right], [.float("f", CGRect(x: 1000, y: 700, width: 600, height: 300), over: "a"), .v("b1", "b2")])
        world.window("a").lastAppliedLayoutVirtualRect = Rect(Self.left)
        for name in ["b2", "b1", "f"] { world.focus(name) }
        await expect(["B:b2", "A:f"], world, "focus over right", "focus over left")
        DirectionWorld.clear()
    }

    @Test func ontoAFloatingWindowOnlyIfItWasUsedLast() async {
        let world = DirectionWorld([Self.left, Self.right], ["a", .float("f", CGRect(x: 2500, y: 100, width: 600, height: 300), over: .h("b1", "b2"))])
        for name in ["b1", "f", "a"] { world.focus(name) }
        await expect(["B:f"], world, "focus over right")
        world.seconds += 60
        for name in ["b2", "a"] { world.focus(name) }
        await expect(["B:b1"], world, "focus over right")
        DirectionWorld.clear()
    }

    @Test func gapsChangeNothing() async {
        for gap in [0, 8, 40] {
            let world = DirectionWorld([Self.left, Self.right], [.v("a1", "a2"), .h(.v("b1", "b2"), "b3")])
            config.gaps = Gaps(inner: .init(vertical: .constant(gap), horizontal: .constant(gap)), outer: .init(left: .constant(gap), bottom: .constant(gap), top: .constant(gap), right: .constant(gap)))
            for name in ["b2", "b1", "a2"] { world.focus(name) }
            await expect(["B:b2", "B:b3", "B:b2", "B:b1", "A:a1"], world, "focus over right", "focus over right", "focus over left", "focus over up", "focus over left")
        }
        DirectionWorld.clear()
    }

    /// The upper one is in the Dock, or its app is hidden. The lower one has the whole display then.
    @Test(arguments: [false, true]) func whatIsNotToBeSeenIsNoTarget(isInDock: Bool) async {
        let world = DirectionWorld([Self.left, Self.right], [.v("a1", "a2"), .v("b1", "b2")])
        for name in ["b2", "b1", "a1"] { world.focus(name) }
        let away = world.window("b1")
        away.bind(to: isInDock ? macosMinimizedWindowsContainer : world.workspace(1).macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        await expect(["B:b2", "A:a1"], world, "focus over right", "focus over left")
        // The way back leads to a window that has gone meanwhile
        await expect(["B:b2"], world, "focus over right")
        let a1 = world.window("a1")
        a1.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        await expect(["A:a2"], world, "focus over left")
        DirectionWorld.clear()
    }

    @Test func overEmptyDisplays() async {
        let world = DirectionWorld([Self.left, Self.right, CGRect(x: 3840, y: 0, width: 1920, height: 1080)], ["a", .none, .none])
        world.focus("a")
        await expect(["B:-", "C:-", "C:-", "B:-", "A:a"], world, "focus over right", "focus over right", "focus over right", "focus over left", "focus over left")
        await expect(["B:a", "C:a", "B:-", "A:-", "B:-", "C:a"], world, "move over right", "move over right", "focus over left", "focus over left", "focus over right", "focus over right")
        DirectionWorld.clear()
    }

    @Test(arguments: ["focus", "move", "swap"]) func withOneDisplayNothingHappensAtTheEdge(_ command: String) async {
        let world = DirectionWorld([Self.left], [.h("a", "b")])
        for direction in ["left", "right", "up", "down"] {
            world.focus(direction == "right" ? "b" : "a")
            _ = await world.run("\(command) \(Self.over) \(command == "swap" ? "" : "--boundaries-action stop") \(direction)")
            #expect(world.now == (direction == "right" ? "A:b" : "A:a"))
            #expect(world.workspace(0).rootTilingContainer.allLeafWindowsRecursive.count == 2)
        }
        DirectionWorld.clear()
    }

    /// Keys that come so fast that no layout pass runs in between.
    @Test func moveAndFocusAtOnce() async {
        let world = DirectionWorld([Self.left, Self.right], [.v("a1", "a2"), .v("b1", "b2")])
        for name in ["b2", "a1", "a2"] { world.focus(name) }
        await expect(["B:a2", "A:a1", "B:a2", "A:a2"], world, "move over right", "focus over left", "focus over right", "move over left")
        #expect(world.workspace(0).rootTilingContainer.allLeafWindowsRecursive.count == 2)
        DirectionWorld.clear()
    }

    /// The keys as they stand in the config that a new installation gets.
    @Test func theStarterConfigGoesOverAllDisplays() async throws {
        var folder = URL(filePath: #filePath)
        while !FileManager.default.fileExists(atPath: folder.appending(path: "WorkspaceMenu/default-config.toml").path) { folder.deleteLastPathComponent() }
        let starter = parseConfig(try String(contentsOf: folder.appending(path: "WorkspaceMenu/default-config.toml"), encoding: .utf8))
        #expect(starter.errors.isEmpty)
        let world = DirectionWorld([Self.left, Self.right], [.h("a1", "a2"), "b"])
        for name in ["a1", "a2"] { world.focus(name) }
        func press(_ key: String) async throws -> String {
            world.seconds += 1
            let binding = try #require(starter.config.modes["main"]?.bindings.values.first { $0.descriptionWithKeyNotation == key })
            _ = await binding.commands.run(.defaultEnv, .emptyStdin)
            return world.now
        }
        #expect(try await press("alt-l") == "B:b")
        #expect(try await press("alt-h") == "A:a2")
        #expect(try await press("alt-shift-l") == "B:a2")
        #expect(try await press("alt-shift-h") == "A:a2")
        #expect(try await press("alt-h") == "A:a1")
        DirectionWorld.clear()
    }

    // MARK: Displays come and go

    @Test(arguments: [false, true]) func theDisplayOneCameFromIsUnplugged(heard: Bool) async {
        let above = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
        let world = DirectionWorld([Self.left, above, Self.right], ["a", "b", "c"])
        world.focus("b")
        await expect(["A:a"], world, "focus over down")
        world.replug([("A", Self.left), ("C", Self.right)], heard: heard)
        await expect(["A:a"], world, "focus over up") // Nothing is there any more
        await expect(["C:c", "A:a"], world, "focus over right", "focus over left")
        DirectionWorld.clear()
    }

    /// The one with the focus goes, the others move up to another corner.
    @Test(arguments: [false, true]) func theDisplayWithTheFocusIsUnplugged(heard: Bool) async {
        let world = DirectionWorld([Self.left, Self.right, CGRect(x: 3840, y: 0, width: 1920, height: 1080)], ["a", "b", "c"])
        world.focus("a")
        await expect(["B:b"], world, "focus over right")
        world.replug([("A", Self.left), ("C", Self.right)], heard: heard)
        let now = await go(world, "focus over left")
        #expect(now.allSatisfy { $0.hasPrefix("A:") || $0.hasPrefix("C:") }, "\(now)")
        #expect(await go(world, "focus over right").last?.hasPrefix("C:") == true)
        #expect(await go(world, "focus over left").last?.hasPrefix("A:") == true)
        DirectionWorld.clear()
    }

    /// The same displays elsewhere: the old way back would lead to the wrong side.
    @Test func displaysAreRearrangedInBetween() async {
        let world = DirectionWorld([Self.left, Self.right], ["a", "b"])
        world.focus("a")
        await expect(["B:b"], world, "focus over right")
        world.replug([("A", Self.left), ("B", CGRect(x: -1920, y: 0, width: 1920, height: 1080))])
        world.focus("b")
        await expect(["B:b"], world, "focus over left")
        await expect(["A:a", "B:b"], world, "focus over right", "focus over left")
        DirectionWorld.clear()
    }

    /// Unplugged and plugged in again without a key in between, as when it sleeps for a moment.
    @Test func aDisplayBlinks() async {
        // From B the key left goes to A, but one came from C
        let low = CGRect(x: 0, y: 1080, width: 1920, height: 1080), side = CGRect(x: 1920, y: 0, width: 1200, height: 1920)
        let rects = [Self.left, side, low]
        let world = DirectionWorld(rects, ["a", "b", "c"])
        world.focus("c")
        await expect(["B:b"], world, "focus over right")
        world.replug([("A", rects[0]), ("B", rects[1])])
        world.replug([("A", rects[0]), ("B", rects[1]), ("C", rects[2])])
        world.focus("b")
        #expect(await go(world, "focus over left").last?.hasPrefix("C:") == true)
        world.focus("b")
        world.seconds += 60
        await expect(["A:a"], world, "focus over left")
        DirectionWorld.clear()
    }

    /// Whatever happens to the displays between two keys: the focus is on one of those there are, and no window gets lost.
    @Test func displaysChangeAtRandomBetweenKeys() async {
        var random = BenchRandom(seed: 26_12)
        for round in 0 ..< 150 {
            var rects = Self.arrangement(of: Int.random(in: 1 ... 6, using: &random), &random)
            let contents = rects.indices.map { DirectionContent.h(.one("w\($0)"), .one("v\($0)")) }
            let world = DirectionWorld(rects, contents)
            world.focus("w0")
            for step in 0 ..< 12 {
                if Int.random(in: 0 ..< 3, using: &random) == 0 {
                    rects = Self.arrangement(of: Int.random(in: 1 ... 6, using: &random), &random)
                    world.replug(rects.enumerated().map { (String(UnicodeScalar(UInt8(65 + $0))), $1) }, heard: Bool.random(using: &random))
                }
                let command = ["focus", "move", "swap", "focus-monitor", "move-node-to-monitor"].randomElement(using: &random)!
                let direction = ["left", "right", "up", "down"].randomElement(using: &random)!
                world.seconds += 1
                await world.run("\(command) \(command.contains("monitor") ? "" : Self.over) \(direction)")
                rearrangeMonitorsForTests()
                let what: Comment = "round \(round), step \(step): \(command) \(direction)"
                #expect(!world.now.hasPrefix("?"), what)
                #expect(Workspace.all.flatMap(\.allLeafWindowsRecursive).count == contents.count * 2, what)
            }
        }
        DirectionWorld.clear()
    }

    // MARK: Many displays

    /// From every display some keys lead to every other one, although of several equal displays it may be any, and the opposite key
    /// only leads back.
    @Test func nobodyIsCutOffWithUpToSixteenDisplays() {
        var random = BenchRandom(seed: 7)
        for _ in 0 ..< 400 {
            let rects = Self.arrangement(of: Int.random(in: 2 ... 16, using: &random), &random).map { Rect($0) }
            #expect(Self.cutOff(rects).isEmpty, "\(rects.map(\.cgRect))")
        }
    }

    private struct Arrival: Hashable { let display: Int, key: CardinalDirection? }

    private static func cutOff(_ displays: [Rect]) -> [(Int, Int)] {
        let next = displays.indices.map { here in
            Dictionary(uniqueKeysWithValues: CardinalDirection.allCases.map { ($0, DisplayRule.targets(displays, from: here, DisplayRule.start(displays[here], on: displays[here], $0), $0)) })
        }
        return displays.indices.flatMap { target in
            var good: Set<Arrival> = Set(([nil] + CardinalDirection.allCases).map { Arrival(display: target, key: $0) }), before = 0
            while good.count > before {
                before = good.count
                for here in displays.indices {
                    for key in [nil] + CardinalDirection.allCases where CardinalDirection.allCases.contains(where: { direction in
                        let ways = next[here][direction]!
                        return direction != key?.opposite && !ways.isEmpty && ways.allSatisfy { good.contains(Arrival(display: $0, key: direction)) }
                    }) { good.insert(Arrival(display: here, key: key)) }
                }
            }
            return displays.indices.filter { !good.contains(Arrival(display: $0, key: nil)) }.map { ($0, target) }
        }
    }

    /// Each one touches one of those before it, as macOS wants it.
    private static func arrangement(of count: Int, _ random: inout BenchRandom) -> [CGRect] {
        let sizes = [(1920, 1080), (1512, 982), (2560, 1440), (1080, 1920), (3440, 1440), (1440, 2560), (1280, 800)]
        func size(_ random: inout BenchRandom) -> CGSize { let it = sizes.randomElement(using: &random)!; return CGSize(width: it.0, height: it.1) }
        var result = [CGRect(origin: .zero, size: size(&random))]
        while result.count < count {
            let beside = result.randomElement(using: &random)!, size = size(&random)
            let x = CGFloat(Int.random(in: Int(beside.minX - size.width) + 1 ..< Int(beside.maxX), using: &random))
            let y = CGFloat(Int.random(in: Int(beside.minY - size.height) + 1 ..< Int(beside.maxY), using: &random))
            let origin = switch Int.random(in: 0 ..< 4, using: &random) {
                case 0: CGPoint(x: beside.maxX, y: y)
                case 1: CGPoint(x: beside.minX - size.width, y: y)
                case 2: CGPoint(x: x, y: beside.maxY)
                default: CGPoint(x: x, y: beside.minY - size.height)
            }
            let new = CGRect(origin: origin, size: size)
            if !result.contains(where: { $0.intersects(new) }) { result.append(new) }
        }
        return result
    }
}
