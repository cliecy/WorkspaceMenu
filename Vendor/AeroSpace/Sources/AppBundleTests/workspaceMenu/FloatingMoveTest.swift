@testable import AppBundle
import AppKit
import Common
import Testing

/// A window that takes the frames it is given.
private final class FrameWindow: Window {
    var rect: Rect?
    var writes = 0
    /// The app doesn't get smaller than this.
    var minimum = CGSize.zero

    @MainActor init(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, rect: Rect) {
        self.rect = rect
        super.init(id: id, TestApp.shared, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestApp.shared._windows.append(self)
    }

    override func nativeFocus() {}
    override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { rect }
    override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { rect?.size }
    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        writes += 1
        rect = Rect(topLeftX: topLeft?.x ?? rect!.topLeftX, topLeftY: topLeft?.y ?? rect!.topLeftY,
                    width: max(size?.width ?? rect!.width, minimum.width), height: max(size?.height ?? rect!.height, minimum.height))
    }
}

/// A display with a menu bar.
private struct Display: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    var visibleRect: Rect { Rect(topLeftX: rect.minX, topLeftY: rect.minY + 25, width: rect.width, height: rect.height - 25) }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    var isMain: Bool { rect.topLeftCorner == Point(x: 0, y: 0) }
}

private func frame(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Rect {
    Rect(topLeftX: x, topLeftY: y, width: width, height: height)
}

private func same(_ a: Rect?, _ b: Rect) -> Bool { a?.topLeftCorner == b.topLeftCorner && a?.size == b.size }
private func inside(_ a: Rect?, _ b: Rect) -> Bool {
    guard let a else { return false }
    return a.minX >= b.minX && a.minY >= b.minY && a.maxX <= b.maxX && a.maxY <= b.maxY
}

// A 1920 × 1080 main display, a smaller one above it that starts a little to the right, and a portrait one on the
// right that is higher than the main one and also borders the upper one.
private let main = frame(0, 0, 1920, 1080)
private let upper = frame(204, -982, 1512, 982)
private let portrait = frame(1920, -367, 1080, 1920)

@MainActor
@Suite(.serializedGlobally)
struct FloatingMoveTest {
    init() {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = [
            Display(monitorAppKitNsScreenScreensId: 1, name: "Main", rect: main),
            Display(monitorAppKitNsScreenScreensId: 2, name: "Upper", rect: upper),
            Display(monitorAppKitNsScreenScreensId: 3, name: "Portrait", rect: portrait),
        ]
        rearrangeMonitorsForTests()
        config.workspaceToMonitorForceAssignment = [
            "1": [.pattern("Main")!], "4": [.pattern("Upper")!], "7": [.pattern("Portrait")!], "8": [.pattern("Portrait")!],
        ]
        for name in ["4", "7", "1"] { check(Workspace.get(byName: name).focusWorkspace()) }
        Workspace.forceAssignWorkspaces()
    }

    @discardableResult
    private func run(_ command: String) async throws -> Int32 {
        try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue
    }

    private func cross(_ direction: String) async throws {
        try await run("move --boundaries all-monitors-outer-frame \(direction)")
    }

    private func floating(_ id: OpaqueWindowId = 1, on workspace: String = "1", _ rect: Rect = frame(100, 125, 800, 600)) -> FrameWindow {
        let window = FrameWindow(id: id, parent: Workspace.get(byName: workspace).floatingWindowsContainer, rect: rect)
        check(window.focusWindow())
        return window
    }

    // MARK: Which display

    private func display(_ from: Rect, _ direction: CardinalDirection, _ all: [Rect] = [main, upper, portrait]) -> Rect? {
        FloatingMove.display(from: from, direction, among: all).map { all[$0] }
    }

    @Test func displaysOfDifferentSizesAndOffsets() {
        assertTrue(same(display(main, .up), upper))
        assertTrue(same(display(main, .right), portrait))
        assertTrue(display(main, .left) == nil)
        assertTrue(display(main, .down) == nil)
        assertTrue(same(display(upper, .down), main))
        assertTrue(display(upper, .up) == nil)
        // Both border the portrait display; the main one shares more of its edge.
        assertTrue(same(display(portrait, .left), main))
        assertTrue(display(portrait, .up) == nil)
        assertTrue(display(portrait, .down) == nil)
        assertTrue(display(portrait, .right) == nil)
    }

    @Test func aGapBetweenUpperAndPortraitIsStillThatWay() {
        // The upper display ends at 1716 and the portrait one starts at 1920.
        assertTrue(same(display(upper, .right), portrait))
    }

    @Test func theUpperDisplayMayStartLeftOfTheMainOne() {
        let left = frame(-300, -982, 1512, 982)
        assertTrue(same(display(main, .up, [main, left]), left))
        assertTrue(same(display(left, .down, [main, left]), main))
        assertTrue(display(main, .left, [main, left]) == nil)
    }

    @Test func theNearestOfThreeInARow() {
        let row = [frame(0, 0, 1000, 800), frame(1000, 700, 1000, 800), frame(2000, 0, 1000, 800)]
        assertTrue(same(display(row[0], .right, row), row[1])) // Shares little of the edge, but it is next
        assertTrue(same(display(row[2], .left, row), row[1]))
    }

    @Test func aDisplayTouchingOnlyAtTheCornerIsNoDirection() {
        let corner = [main, frame(1920, 1080, 1080, 1920)]
        for direction in CardinalDirection.allCases { assertTrue(display(main, direction, corner) == nil) }
    }

    // MARK: Where on it

    @Test func edgesAndCentreStay() {
        let source = frame(0, 25, 1920, 1055), target = frame(1920, -342, 1080, 1895)
        assertTrue(same(FloatingMove.place(frame(0, 25, 400, 300), from: source, to: target), frame(1920, -342, 400, 300)))
        assertTrue(same(FloatingMove.place(frame(1520, 780, 400, 300), from: source, to: target), frame(2600, 1253, 400, 300)))
        let centred = FloatingMove.place(frame(760, 402.5, 400, 300), from: source, to: target)
        assertEquals(centred.center.x, 2460)
        assertTrue(abs(centred.center.y - target.center.y) <= 1)
    }

    @Test func shrinksOnlyWhereItDoesNotFitAndLandsInside() {
        let source = frame(0, 25, 1920, 1055), target = frame(1920, -342, 1080, 1895)
        let wide = FloatingMove.place(frame(200, 25, 1600, 900), from: source, to: target)
        assertEquals(wide.size, CGSize(width: 1080, height: 900))
        assertTrue(inside(wide, target))
        // Partly off its own display, and larger than it
        for odd in [frame(-300, 900, 700, 500), frame(1700, -40, 600, 400), frame(-50, -50, 3000, 3000)] {
            assertTrue(inside(FloatingMove.place(odd, from: source, to: target), target))
        }
    }

    // MARK: The command

    @Test func goesToTheVisibleWorkspaceThereWithFocus() async throws {
        let window = floating()
        try await cross("right")
        assertEquals(window.nodeWorkspace?.name, "7")
        assertTrue(window.isFloating)
        assertTrue(globalFocus.windowOrNil === window)
        assertTrue(Workspace.get(byName: "1").isVisible)
        assertTrue(inside(window.rect, frame(1920, -342, 1080, 1895)))
        assertEquals(window.rect!.size, CGSize(width: 800, height: 600))
        assertEquals(window.lastFloatingSize, CGSize(width: 800, height: 600))
        // What the host records and uses on quit follows
        let placement = workspaceMenuWindowPlacements().first { $0.id == 1 }
        assertEquals(placement?.workspace, "7")
        assertEquals(placement?.monitorFrame, CGRect(x: 1920, y: -367, width: 1080, height: 1920))
    }

    @Test func everyWayAndBack() async throws {
        let start = frame(100, 125, 1500, 900)
        let window = floating(1, start)
        try await cross("up")
        assertEquals(window.nodeWorkspace?.name, "4")
        assertTrue(inside(window.rect, frame(204, -957, 1512, 957)))
        try await cross("right")
        assertEquals(window.nodeWorkspace?.name, "7")
        assertEquals(window.rect!.width, 1080) // Too wide for the portrait display
        // Back the way it came, although the main display shares more of the portrait one's edge
        try await cross("left")
        assertEquals(window.nodeWorkspace?.name, "4")
        assertEquals(window.rect!.size, CGSize(width: 1500, height: 900))
        try await cross("down")
        assertEquals(window.nodeWorkspace?.name, "1")
        assertTrue(same(window.rect, start)) // Its size and place are back
    }

    @Test func goingOnKeepsTheFirstSize() async throws {
        let window = floating(1, on: "7", frame(1950, 0, 1000, 950))
        try await cross("left")
        try await cross("up")
        assertEquals(window.nodeWorkspace?.name, "4")
        assertEquals(window.rect!.size, CGSize(width: 1000, height: 950))
        try await cross("down")
        try await cross("right")
        assertTrue(same(window.rect, frame(1950, 0, 1000, 950)))
    }

    @Test func anAppThatStaysLargerThanTheDisplayStillGoesStraightBack() async throws {
        let start = frame(100, 125, 1500, 900)
        let window = floating(1, start)
        window.minimum = CGSize(width: 1300, height: 200)
        try await cross("right")
        assertEquals(window.rect!.width, 1300)
        try await cross("left")
        assertEquals(window.nodeWorkspace?.name, "1")
        assertTrue(same(window.rect, start))
    }

    @Test func theWayBackEndsWhenItsDisplayIsGone() async throws {
        let window = floating()
        try await cross("up")
        try await cross("right")
        assertEquals(window.nodeWorkspace?.name, "7")
        unsafe testMonitorInfos = [
            Display(monitorAppKitNsScreenScreensId: 1, name: "Main", rect: main),
            Display(monitorAppKitNsScreenScreensId: 3, name: "Portrait", rect: portrait),
        ]
        rearrangeMonitorsForTests()
        try await cross("left")
        assertTrue(window.nodeWorkspace?.workspaceMonitorInfo.rect.topLeftCorner == main.topLeftCorner)
        assertTrue(inside(window.rect, frame(0, 25, 1920, 1055)))
    }

    // MARK: Keep layout off: between slots first

    /// Stands in for the host with two halves on every display, side by side or stacked on the portrait one.
    private final class Halves {
        var asked: [String] = []

        @MainActor func move(_ direction: String, _ workspace: String) -> Bool {
            asked.append("\(direction) \(workspace)")
            let space = Workspace.get(byName: workspace), area = space.workspaceMonitorInfo.visibleRect
            guard let window = space.floatingWindows.first(where: { $0 == globalFocus.windowOrNil }) as? FrameWindow else { return false }
            let stacked = area.height > area.width
            let half: Rect
            switch direction {
                case "left" where !stacked: half = frame(area.minX, area.minY, area.width / 2, area.height)
                case "right" where !stacked: half = frame(area.minX + area.width / 2, area.minY, area.width / 2, area.height)
                case "up" where stacked: half = frame(area.minX, area.minY, area.width, area.height / 2)
                case "down" where stacked: half = frame(area.minX, area.minY + area.height / 2, area.width, area.height / 2)
                default: return false
            }
            if same(window.rect, half) { return false }
            window.setAxFrame(half.topLeftCorner, half.size)
            return true
        }
    }

    private func keepLayoutOff() -> Halves {
        let halves = Halves()
        workspaceMenuMoveSlotHandler = { halves.move($0, $1) }
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: [:], tiling: [:])
        return halves
    }

    @Test func movesBetweenSlotsAndCrossesAtTheEdge() async throws {
        let halves = keepLayoutOff()
        let left = frame(0, 25, 960, 1055), right = frame(960, 25, 960, 1055)
        let window = floating(1, left)
        try await cross("right")
        assertEquals(window.nodeWorkspace?.name, "1")
        assertTrue(same(window.rect, right))
        try await cross("right") // One press at the edge
        assertEquals(window.nodeWorkspace?.name, "7")
        assertTrue(globalFocus.windowOrNil === window)
        assertEquals(halves.asked, ["right 1", "right 1"])
        // Straight back to the slot it left, without a stop on the portrait display
        try await cross("left")
        assertEquals(window.nodeWorkspace?.name, "1")
        assertTrue(same(window.rect, right))
        assertEquals(halves.asked.count, 2)
        // and from there the slots count again
        try await cross("left")
        assertTrue(same(window.rect, left))
        assertEquals(window.nodeWorkspace?.name, "1")
        // Nothing to the left of the main display
        let writes = window.writes
        assertEquals(try await run("move --boundaries all-monitors-outer-frame left"), 0)
        assertEquals(window.writes, writes)
    }

    @Test func aMoveOnTheOtherDisplayEndsTheWayBack() async throws {
        let halves = keepLayoutOff()
        let window = floating(1, frame(960, 25, 960, 1055))
        try await cross("right")
        try await cross("down") // The lower half of the portrait display
        assertEquals(window.nodeWorkspace?.name, "7")
        assertTrue(same(window.rect, frame(1920, 605.5, 1080, 947.5)))
        try await cross("up")
        assertEquals(window.nodeWorkspace?.name, "7")
        try await cross("left") // No slot to the left there: the normal rule crosses, with the size it has now
        assertEquals(window.nodeWorkspace?.name, "1")
        assertEquals(window.rect!.width, 1080)
        assertEquals(halves.asked, ["right 1", "down 7", "up 7", "left 7"])
    }

    @Test func onTheOwnersThreeDisplays() async throws {
        _ = keepLayoutOff()
        let window = floating(1, frame(960, 25, 960, 1055))
        for (direction, workspace) in [
            ("up", "4"), ("right", "4"), ("right", "7"), // Its right half first, then across
            ("left", "4"), ("left", "4"), // Straight back, then the left half
            ("down", "1"), ("left", "1"), // The landing place, then the left half
            ("right", "1"), ("right", "7"), ("down", "7"), ("down", "7"), // Nothing below
        ] {
            try await cross(direction)
            assertEquals(window.nodeWorkspace?.name, workspace)
        }
    }

    @Test func aWindowWithoutSlotsCrossesDirectly() async throws {
        let halves = keepLayoutOff()
        // Only the workspace of the window counts; this one keeps its layout and the window was floated in it.
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: ["1": .automatic], tiling: [:])
        let window = floating()
        recordExplicitFloating(window.windowId)
        try await cross("right")
        assertEquals(window.nodeWorkspace?.name, "7")
        assertEquals(halves.asked, [])
    }

    @Test func theHostIsNotAskedForAWindowWithoutFocus() async throws {
        let halves = keepLayoutOff()
        let window = floating(1, frame(0, 25, 960, 1055))
        _ = floating(2)
        try await run("move --window-id 1 --boundaries all-monitors-outer-frame right")
        assertEquals(window.nodeWorkspace?.name, "7")
        assertEquals(halves.asked, [])
    }

    @Test func atTheOuterEdgeNothingHappensQuietly() async throws {
        let halves = keepLayoutOff()
        workspaceMenuActionHandler = { _, _, _ in
            Issue.record("Only a move without the option goes here")
            return (true, "")
        }
        let window = floating(1, frame(0, 25, 960, 1055))
        for direction in ["left", "down"] {
            let result = try await parseCommand("move --boundaries all-monitors-outer-frame \(direction)").cmdOrDie.run(.defaultEnv, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 0)
            assertEquals(result.stdout, [])
            assertEquals(result.stderr, [])
        }
        assertEquals(window.writes, 0)
        assertEquals(halves.asked.count, 2)
    }

    @Test func aWindowResizedThereKeepsItsNewSize() async throws {
        let window = floating(1, frame(100, 125, 1500, 900))
        try await cross("right")
        window.rect = frame(2000, 100, 700, 500)
        try await cross("left")
        assertEquals(window.rect!.size, CGSize(width: 700, height: 500))
        assertTrue(inside(window.rect, frame(0, 25, 1920, 1055)))
    }

    @Test func nothingHappensWithoutADisplayThatWay() async throws {
        let window = floating()
        let before = window.rect!
        for direction in ["left", "down"] {
            assertEquals(try await run("move --boundaries all-monitors-outer-frame \(direction)"), 0)
        }
        assertEquals(try await run("move --boundaries all-monitors-outer-frame --boundaries-action fail left"), 2)
        assertEquals(window.nodeWorkspace?.name, "1")
        assertEquals(window.writes, 0)
        assertTrue(same(window.rect, before))
    }

    @Test func withoutTheOptionItIsAsBefore() async throws {
        let window = floating()
        assertEquals(try await run("move right"), 2) // "moving floating windows isn't yet supported"
        assertEquals(window.nodeWorkspace?.name, "1")
        assertEquals(window.writes, 0)

        // Keep layout off: `arrange` moves it between slots, as before; the option uses its own question to the host
        var calls: [String] = []
        workspaceMenuActionHandler = { command, action, _ in
            calls.append("\(command) \(action)")
            return (true, "")
        }
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: [:], tiling: [:])
        assertEquals(try await run("move right"), 0)
        assertEquals(calls, ["arrange move-right"])
        assertEquals(window.nodeWorkspace?.name, "1")
        try await cross("right")
        assertEquals(calls.count, 1)
        assertEquals(window.nodeWorkspace?.name, "7")
    }

    @Test func aWindowFloatedInAWorkspaceThatKeepsItsLayoutStaysFloating() async throws {
        workspaceMenuSetTilingLayouts(default: .shaped(.columns), workspaces: [:])
        let window = floating()
        recordExplicitFloating(window.windowId)
        let tiled = TestWindow.new(id: 2, parent: Workspace.get(byName: "7").rootTilingContainer)
        try await cross("right")
        try await enforceWorkspaceWindowModes()
        assertEquals(window.nodeWorkspace?.name, "7")
        assertTrue(window.isFloating)
        assertTrue(tiled.parent === Workspace.get(byName: "7").rootTilingContainer)
    }

    @Test func aParkedWindowMovedByIdLandsOnScreen() async throws {
        let window = floating(5, on: "8", frame(2000, 100, 600, 400))
        check(Workspace.get(byName: "7").focusWorkspace())
        try await window.hideInCorner(.bottomRightCorner)
        assertTrue(window.isHiddenInCorner)
        let focused = TestWindow.new(id: 6, parent: Workspace.get(byName: "1").rootTilingContainer)
        check(focused.focusWindow())
        try await run("move --window-id 5 --boundaries all-monitors-outer-frame left")
        assertEquals(window.nodeWorkspace?.name, "1")
        assertTrue(!window.isHiddenInCorner)
        assertTrue(inside(window.rect, frame(0, 25, 1920, 1055)))
        assertEquals(window.rect!.size, CGSize(width: 600, height: 400))
        assertTrue(globalFocus.windowOrNil === focused) // Focus follows only the focused window
    }

    @Test func tiledWindowsMoveAsBefore() async throws {
        let window = TestWindow.new(id: 3, parent: Workspace.get(byName: "1").rootTilingContainer)
        check(window.focusWindow())
        try await cross("right")
        assertEquals(window.nodeWorkspace?.name, "7")
        assertTrue(!window.isFloating)
    }
}
