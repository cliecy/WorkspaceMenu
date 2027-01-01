@testable import AppBundle
import AppKit
import Common
import Testing

/// `move` over the edge of a display for windows that float.
@MainActor
@Suite(.serializedGlobally)
struct FloatingMoveTest {
    init() { setUpWorkspacesForTests() }

    // B is lower and higher than A, C stands upright to the right of it
    static let a = CGRect(x: 0, y: 0, width: 1920, height: 1080), b = CGRect(x: 1920, y: 0, width: 1512, height: 982)
    static let c = CGRect(x: 3432, y: 0, width: 1080, height: 1920)
    static let middle = CGRect(x: 960, y: 0, width: 960, height: 1080)

    private func world(_ frame: CGRect, on display: Int = 0, _ others: [DirectionContent] = [.none, .none, .none], keepsLayout: Bool = false) -> DirectionWorld {
        var contents = others
        contents[display] = .float("w", frame, over: others[display])
        let world = DirectionWorld([Self.a, Self.b, Self.c], contents)
        if keepsLayout {
            workspaceMenuSetTilingLayouts(default: .shaped(.columns), workspaces: [:])
            recordExplicitFloating(world.window("w").windowId)
        } else {
            workspaceMenuSetWindowModes(default: .onDemand, workspaces: [:])
        }
        world.focus("w")
        return world
    }

    /// The host's slots: two halves on every display
    private func halves() -> () -> [String] {
        final class Asked { var list: [String] = [] }
        let asked = Asked()
        workspaceMenuMoveSlotHandler = { direction, name in
            asked.list.append(direction)
            let workspace = Workspace.get(byName: name), area = workspace.workspaceMonitorInfo.visibleRect
            guard direction == "left" || direction == "right", let window = globalFocus.windowOrNil else { return false }
            let half = CGRect(x: area.minX + (direction == "left" ? 0 : area.width / 2), y: area.minY, width: area.width / 2, height: area.height)
            if SwitchDriver.shared.frame(of: window)?.cgRect == half { return false }
            window.setAxFrame(Point(x: half.minX, y: half.minY), half.size)
            return true
        }
        return { asked.list }
    }

    private func press(_ world: DirectionWorld, _ keys: String..., after seconds: Double = 1) async -> [String] {
        var result: [String] = []
        for key in keys {
            world.seconds += seconds
            #expect(await world.run("move --boundaries all-monitors-outer-frame \(key)"))
            result.append(world.now)
        }
        return result
    }

    private func frame(_ world: DirectionWorld, _ name: String = "w") -> CGRect? { SwitchDriver.shared.frame(of: world.window(name))?.cgRect }

    // MARK: Over the edge and back

    @Test(arguments: [1.0, 60]) func itComesInAtTheEdgeItCrossesAndGoesBackToItsOldPlace(_ pause: Double) async {
        let start = CGRect(x: 700, y: 480, width: 800, height: 600)
        let world = world(start)
        #expect(await press(world, "right") == ["B:w"])
        #expect(frame(world) == CGRect(x: 1920, y: 382, width: 800, height: 600)) // At the bottom, as before
        #expect(await press(world, "left", after: pause) == ["A:w"])
        #expect(frame(world) == start)
        DirectionWorld.clear()
    }

    @Test func slotsFirstThenTheNextDisplay() async {
        let world = world(CGRect(x: 0, y: 0, width: 960, height: 1080)), asked = halves()
        #expect(await press(world, "right") == ["A:w"])
        #expect(frame(world) == Self.middle)
        #expect(await press(world, "right") == ["B:w"])
        #expect(frame(world) == CGRect(x: 1920, y: 0, width: 960, height: 982)) // Too high for it
        #expect(asked() == ["right", "right"])
        // Straight back, without a slot in between
        #expect(await press(world, "left") == ["A:w"])
        #expect(frame(world) == Self.middle)
        #expect(asked().count == 2)
        #expect(await press(world, "left", "left") == ["A:w", "A:w"])
        #expect(frame(world) == CGRect(x: 0, y: 0, width: 960, height: 1080))
        DirectionWorld.clear()
    }

    @Test func overTwoDisplaysAndBackWithItsOldSize() async {
        let start = CGRect(x: 200, y: 40, width: 1700, height: 900)
        let world = world(start)
        #expect(await press(world, "right", "right") == ["B:w", "C:w"])
        #expect(frame(world)?.size == CGSize(width: 1080, height: 900))
        #expect(await press(world, "left") == ["B:w"])
        #expect(frame(world)?.size == CGSize(width: 1512, height: 900))
        #expect(await press(world, "left") == ["A:w"])
        #expect(frame(world) == start)
        DirectionWorld.clear()
    }

    /// The small display has made it lower. On the next one it has room again.
    @Test func aSmallDisplayOnTheWayDoesntMakeItSmallForGood() async {
        let world = world(CGRect(x: 100, y: 0, width: 900, height: 1060))
        #expect(await press(world, "right", "right") == ["B:w", "C:w"])
        #expect(frame(world)?.size == CGSize(width: 900, height: 1060))
        DirectionWorld.clear()
    }

    @Test func whereTheUserHasPutItCounts() async {
        let world = world(CGRect(x: 700, y: 480, width: 800, height: 600)), window = world.window("w")
        #expect(await press(world, "right") == ["B:w"])
        window.setAxFrame(Point(x: 2000, y: 100), CGSize(width: 700, height: 500))
        #expect(await press(world, "left") == ["A:w"])
        #expect(frame(world) == CGRect(x: 1220, y: 120, width: 700, height: 500)) // In at the right edge, with the size it has now
        DirectionWorld.clear()
    }

    @Test func theDisplayItCameFromIsGone() async {
        let world = world(CGRect(x: 3500, y: 100, width: 800, height: 600), on: 2)
        #expect(await press(world, "left") == ["B:w"])
        world.replug([("A", Self.a), ("B", Self.b)])
        world.focus("w")
        #expect(await press(world, "right") == ["B:w"])
        #expect(await press(world, "left") == ["A:w"])
        #expect(Self.a.contains(frame(world)!))
        DirectionWorld.clear()
    }

    @Test func aMaximizedWindowFillsTheNextDisplayToo() async {
        let world = world(CGRect(x: 100, y: 100, width: 800, height: 600))
        #expect(await world.run("fullscreen"))
        #expect(frame(world) == Self.a)
        #expect(await press(world, "right") == ["B:w"])
        #expect(frame(world) == Self.b)
        #expect(await world.run("fullscreen"))
        #expect(frame(world).map { Self.b.contains($0) && $0.size == CGSize(width: 800, height: 600) } == true, "\(frame(world) as Any)")
        DirectionWorld.clear()
    }

    @Test func nothingToTheLeft() async {
        let start = CGRect(x: 0, y: 0, width: 960, height: 1080)
        let world = world(start), asked = halves()
        #expect(await press(world, "left", "up", "down") == ["A:w", "A:w", "A:w"])
        #expect(await !world.run("move --boundaries all-monitors-outer-frame --boundaries-action fail left"))
        #expect(frame(world) == start && asked().count == 4)
        DirectionWorld.clear()
    }

    @Test func withoutTheOptionItStays() async {
        let world = world(Self.middle)
        var arranged: [String] = []
        workspaceMenuActionHandler = { command, action, _ in
            arranged.append("\(command) \(action)")
            return (true, "")
        }
        #expect(await world.run("move right"))
        #expect(world.now == "A:w" && arranged == ["arrange move-right"])
        DirectionWorld.clear()
    }

    // MARK: Where a layout is kept

    @Test func aWindowSomebodyFloatedGoesOverAtOnceAndStaysFloating() async throws {
        let start = CGRect(x: 100, y: 300, width: 800, height: 600)
        let world = world(start, [.h("a1", "a2"), "b", .none], keepsLayout: true), asked = halves()
        #expect(await press(world, "right") == ["B:w"])
        try await enforceWorkspaceWindowModes()
        #expect(world.window("w").isFloating && asked().isEmpty)
        #expect(frame(world) == CGRect(x: 1920, y: 239, width: 800, height: 600))
        #expect(await press(world, "left") == ["A:w"])
        #expect(frame(world) == start)
        DirectionWorld.clear()
    }

    /// From a workspace without a kept layout into one with, and back: a tile there, and here at its old place.
    @Test func aTileInBetween() async throws {
        let world = world(Self.middle, [.none, "b", .none])
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: [world.workspace(1).name: .automatic])
        try await enforceWorkspaceWindowModes()
        #expect(await press(world, "right") == ["B:w"])
        try await enforceWorkspaceWindowModes()
        #expect(world.window("w").parent is TilingContainer)
        #expect(await press(world, "left") == ["A:w"])
        try await enforceWorkspaceWindowModes()
        #expect(world.window("w").isFloating)
        #expect(frame(world) == Self.middle)
        DirectionWorld.clear()
    }

    /// The other way round: a tile comes in at the edge, with the size of its tile.
    @Test func aTileWhereWindowsFloat() async throws {
        let world = world(CGRect(x: 2000, y: 0, width: 500, height: 500), on: 1, [.h("a1", "a2"), .none, .none])
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: [world.workspace(0).name: .automatic])
        world.focus("a2")
        #expect(await press(world, "right") == ["B:a2"])
        #expect(world.window("a2").isFloating)
        #expect(frame(world, "a2") == CGRect(x: 1920, y: 0, width: 960, height: 982))
        #expect(await press(world, "left") == ["A:a2"])
        try await enforceWorkspaceWindowModes()
        #expect(world.window("a2").parent is TilingContainer)
        DirectionWorld.clear()
    }

    // MARK: Who else is there

    /// The host moves the focused window, so it isn't asked for another one, and the focus stays.
    @Test func aWindowWithoutTheFocus() async {
        let world = world(CGRect(x: 0, y: 0, width: 960, height: 1080), [.none, "b", .none]), asked = halves()
        world.focus("b")
        #expect(await world.run("move --window-id \(world.window("w").windowId.rawId) --boundaries all-monitors-outer-frame right"))
        #expect(world.now == "B:b" && asked().isEmpty)
        #expect(world.window("w").nodeWorkspace === world.workspace(1))
        DirectionWorld.clear()
    }

    @Test func anotherTabInBetween() async {
        let world = world(Self.middle), old = world.window("w")
        #expect(await press(world, "right") == ["B:w"])
        let new = TestWindow.new(id: 50, parent: world.workspace(1).floatingWindowsContainer)
        SwitchDriver.shared.appears(new.number, at: SwitchDriver.shared.frame(of: old)!)
        old.unbindFromParent()
        FloatingMoves.shared.replace(old.windowId, by: new.windowId)
        _ = new.focusWindow()
        #expect(await world.run("move --boundaries all-monitors-outer-frame left"))
        #expect(SwitchDriver.shared.frame(of: new)?.cgRect == Self.middle)
        DirectionWorld.clear()
    }

    @Test(arguments: ["move-node-to-monitor --focus-follows-window"]) func theCommandForDisplaysDoesTheSame(_ command: String) async {
        let world = world(CGRect(x: 100, y: 480, width: 800, height: 600))
        #expect(await world.run("\(command) right"))
        #expect(world.now == "B:w" && frame(world) == CGRect(x: 1920, y: 382, width: 800, height: 600))
        #expect(await world.run("\(command) left"))
        #expect(frame(world) == CGRect(x: 100, y: 480, width: 800, height: 600))
        DirectionWorld.clear()
    }
}
