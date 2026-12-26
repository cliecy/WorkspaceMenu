@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: shaped tiling workspaces keep their layout's shape (workspaceMenu/LayoutConform.swift).
@MainActor
@Suite(.serializedGlobally)
struct LayoutConformTest {
    init() async throws {
        setUpWorkspacesForTests()
    }

    private func keep(_ recipe: LayoutRecipe, _ ws: Workspace) {
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [ws.name: .shaped(recipe)])
    }

    private func ids(_ ws: Workspace) -> [UInt64] { workspaceMenuSlotOrder(ws.name) }

    @Test func mainAndStackAsWindowsJoin() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let root = ws.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        TestWindow.new(id: 2, parent: root)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        TestWindow.new(id: 3, parent: root)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
        // A new window bound next to the focused one, as AeroSpace does, still joins the end of the stack.
        TestWindow.new(id: 4, parent: root, adaptiveWeight: WEIGHT_AUTO)
        let four = root.children.last!
        four.unbindFromParent()
        four.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: 0)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription,
                     .h_tiles([.window(1), .v_tiles([.window(2), .window(3), .window(4)])]))
        assertEquals(ids(ws), [1, 2, 3, 4])
    }

    @Test func closingWindowsKeepsTheShape() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let root = ws.rootTilingContainer
        let windows = (1 ... 4).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: root) }
        ws.conformToLayout()
        windows[2].unbindFromParent() // Close a stack window
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(4)])]))
        windows[0].unbindFromParent() // Close the main window: the next one takes its place
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(4)]))
        assertEquals(ids(ws), [2, 4])
        windows[1].unbindFromParent()
        windows[3].unbindFromParent()
        ws.conformToLayout()
        assertTrue(ws.rootTilingContainer.allLeafWindowsRecursive.isEmpty)
    }

    @Test func everyRecipeHoldsItsShapeAndASecondPassChangesNothing() {
        let recipes: [LayoutRecipe] = [
            .columns, .rows, .grid(stacked: false), .grid(stacked: true), .main, .mainTop,
            .centered(stacked: false), .centered(stacked: true), .maximize, .followScreen, .evenSplit, .customColumns([1, 2, 1]),
            .customSlots([CGRect(x: 0, y: 0, width: 0.62, height: 1), CGRect(x: 0.62, y: 0, width: 0.38, height: 0.5),
                          CGRect(x: 0.62, y: 0.5, width: 0.38, height: 0.5)]),
        ]
        for recipe in recipes {
            for n in 1 ... 7 {
                setUpWorkspacesForTests()
                let ws = Workspace.get(byName: name)
                keep(recipe, ws)
                for id in 1 ... n { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer) }
                ws.conformToLayout()
                let windows = ws.rootTilingContainer.allLeafWindowsRecursive
                let ordered = ids(ws).map { id in windows.first { $0.windowId.rawId == id }! }
                guard let shape = recipe.shape(n) else {
                    // Custom slots need every slot filled to be a tree.
                    #expect(recipe != .columns, "\(recipe) has no shape for \(n)")
                    continue
                }
                #expect(ws.rootTilingContainer.matches(shape, ordered), "\(recipe), \(n) windows")
                let before = ws.rootTilingContainer.nodesInOrder
                ws.conformToLayout()
                #expect(ws.rootTilingContainer.nodesInOrder.elementsEqual(before, by: ===), "\(recipe), \(n): second pass rebuilt")
            }
        }
    }

    @Test func resizedWeightsSurviveAndMainWidthSurvivesNewWindows() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let root = ws.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root)
        ws.conformToLayout()
        let main = ws.rootTilingContainer.children[0]
        let stack = ws.rootTilingContainer.children[1]
        main.setWeight(.h, 1400)
        stack.setWeight(.h, 520)
        ws.conformToLayout()
        assertEquals(main.getWeight(.h), 1400) // Same shape: nothing rebuilt
        TestWindow.new(id: 4, parent: ws.rootTilingContainer)
        ws.conformToLayout()
        let after = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        assertEquals(after.count, 2)
        #expect(abs(after[0] / (after[0] + after[1]) - 1400.0 / 1920) < 0.001, "main keeps its width: \(after)")
    }

    @Test func mainWidthSurvivesAWindowOpeningInsideTheStack() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        for id in 1 ... 3 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        let root = ws.rootTilingContainer
        root.children[0].setWeight(.h, 1400)
        root.children[1].setWeight(.h, 520)
        ws.conformToLayout()
        // AeroSpace binds a new window next to the focused stack window: inside the stack container.
        let stack = root.children[1] as! TilingContainer
        TestWindow.new(id: 4, parent: stack, adaptiveWeight: WEIGHT_AUTO)
        ws.conformToLayout()
        let weights = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        #expect(abs(weights[0] / (weights[0] + weights[1]) - 1400.0 / 1920) < 0.001, "\(weights)")
        assertEquals(workspaceMenuSlotOrder(ws.name), [1, 2, 3, 4])
    }

    @Test func aWindowTiledAgainDoesNotBringAGuessedWidth() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let main = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        ws.conformToLayout()
        // Float the main window and tile it again: AeroSpace binds it with an automatic weight.
        main.bindAsFloatingWindow(to: ws)
        ws.conformToLayout()
        main.bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: 0)
        ws.conformToLayout()
        let weights = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        #expect(abs(weights[0] / (weights[0] + weights[1]) - 0.6) < 0.001, "\(weights)")
    }

    /// J3, seed 20669. Centered main has two parts with two windows and three with more.
    @Test(arguments: [nil, 1400] as [CGFloat?], [1, 2, 3, 4]) func aWindowThatComesAndGoesLeavesTheSharesAsTheyWere(_ resized: CGFloat?, _ more: Int) {
        for recipe in [LayoutRecipe.centered(stacked: false), .main, .columns] {
            setUpWorkspacesForTests()
            let ws = Workspace.get(byName: name)
            keep(recipe, ws)
            func shares() -> [CGFloat] {
                let weights = ws.rootTilingContainer.inhabitedChildren.map { $0.getWeight(.h) }
                return weights.map { $0 / weights.reduce(0, +) }
            }
            for id in 1 ... 2 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer) }
            ws.conformToLayout()
            if let resized {
                ws.rootTilingContainer.children[0].setWeight(.h, resized)
                ws.rootTilingContainer.children[1].setWeight(.h, 1920 - resized)
                ws.conformToLayout()
            }
            let before = shares()
            for _ in 1 ... 2 {
                let others = (0 ..< more).map { TestWindow.new(id: OpaqueWindowId(UInt64(10 + $0)), parent: ws.rootTilingContainer) }
                ws.conformToLayout()
                let withAll = shares()
                // What is left has shared the space of the one that is gone
                for other in others {
                    let isPart = other.parent === ws.rootTilingContainer
                    other.unbindFromParent()
                    if isPart { for child in ws.rootTilingContainer.children { child.setWeight(.h, child.getWeight(.h) + 100) } }
                    ws.conformToLayout()
                }
                #expect(zip(before, shares()).allSatisfy { abs($0 - $1) < 0.001 }, "\(recipe) \(before) \(withAll) \(shares())")
            }
        }
    }

    /// Somebody made the main window wide while there were three, and there never were two. It stays wide.
    @Test func aWidthThatSomebodyChoseIsKeptWithFewerParts() {
        let ws = Workspace.get(byName: name)
        keep(.columns, ws)
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        for (window, weight) in zip(windows, [1000, 460, 460]) { window.setWeight(.h, CGFloat(weight)) }
        ws.conformToLayout()
        windows[2].unbindFromParent()
        ws.conformToLayout()
        let weights = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        #expect(weights.count == 2 && weights[0] / weights[1] > 1.4, "\(weights)")
    }

    @Test func aRecreatedWorkspaceStartsAfresh() {
        let ws = Workspace.get(byName: "recreated")
        keep(.columns, ws)
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        conformWorkspaceLayouts()
        #expect(!workspaceMenuSlotOrder("recreated").isEmpty)
        for window in ws.allLeafWindowsRecursive { window.unbindFromParent() }
        Workspace.garbageCollectUnusedWorkspaces()
        conformWorkspaceLayouts()
        #expect(workspaceMenuSlotOrder("recreated").isEmpty)
    }

    @Test func aNewLayoutBringsItsOwnProportions() {
        let ws = Workspace.get(byName: name)
        keep(.columns, ws)
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        ws.conformToLayout()
        let halves = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        #expect(abs(halves[0] - halves[1]) < 1, "\(halves)")
        keep(.main, ws) // Same structure (two windows side by side), other proportions
        ws.conformToLayout()
        let weights = ws.rootTilingContainer.children.map { $0.getWeight(.h) }
        #expect(abs(weights[0] / (weights[0] + weights[1]) - 0.6) < 0.001, "\(weights)")
    }

    @Test func newWindowsAppearInTheirSlot() async throws {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let first = FrameWindow(id: 1, parent: ws.rootTilingContainer)
        assertTrue(first.focusWindow())
        _ = FrameWindow(id: 2, parent: ws.rootTilingContainer)
        ws.conformToLayout()
        try await layOut(ws)
        let third = FrameWindow(id: 3, parent: ws.rootTilingContainer)
        ws.conformToLayout()
        try await layOut(ws)
        // The first frame the new window gets is its slot: the bottom half of the stack on the right 40 %.
        let frame = third.frames.first!
        let monitor = ws.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        #expect(abs(frame.0!.x - (monitor.topLeftX + monitor.width * 0.6)) <= 10, "\(frame)")
        #expect(abs(frame.0!.y - (monitor.topLeftY + (monitor.height - 1) / 2)) <= 10, "\(frame)")
        #expect(third.frames.count == 1)
        #expect(abs(first.lastAppliedLayoutPhysicalRect!.width - monitor.width * 0.6) <= 10)
    }

    @Test func windowsThatLeaveComeBackToTheirSlot() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let root = ws.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root)
        ws.conformToLayout()
        // Floated: it leaves the layout but stays in the workspace.
        second.bind(to: ws.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(3)]))
        // Tiled again (AeroSpace binds it anywhere): back on top of the stack.
        second.bind(to: ws.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
        // Gone from the workspace: forgotten.
        second.bind(to: Workspace.get(byName: name + "-other").rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        ws.conformToLayout()
        assertEquals(ids(ws), [1, 3])
    }

    @Test func windowsThatAreNotAliveTakeNoSlotAndKeepTheirPlace() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let root = ws.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root)
        ws.conformToLayout()
        second.lifeStatus = .invisible // For example, on another macOS Space
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.inhabitedChildren.count, 2)
        #expect(second.parent === ws.rootTilingContainer, "kept in the tree")
        assertTrue(ws.rootTilingContainer.inhabitedChildren.map(\.layoutDescription) == [.window(1), .window(3)])
        second.lifeStatus = .alive
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    @Test func focusHistoryIsKept() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        let root = ws.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root)
        assertTrue(second.focusWindow())
        ws.conformToLayout()
        assertEquals(ws.mostRecentWindowRecursive?.windowId, 2)
        TestWindow.new(id: 4, parent: ws.rootTilingContainer)
        second.markAsMostRecentChild() // The new window took MRU; the user's focus is still on 2
        ws.conformToLayout()
        assertEquals(ws.mostRecentWindowRecursive?.windowId, 2)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func firstOrderFollowsWhereWindowsWere() {
        let ws = Workspace.get(byName: name)
        let left = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        let right = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        left.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 1200, topLeftY: 0, width: 700, height: 1000)
        right.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 1100, height: 1000)
        keep(.main, ws)
        ws.conformToLayout()
        assertEquals(ids(ws), [2, 1]) // The left window becomes the main one
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1)]))
    }

    @Test func freeTreesAndFloatingWorkspacesAreLeftAlone() {
        let ws = Workspace.get(byName: name)
        ws.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
            TestWindow.new(id: 4, parent: $0)
        }
        let tree = ws.rootTilingContainer.layoutDescription
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, tree)
        assertTrue(ids(ws).isEmpty)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [ws.name: .onDemand], tiling: [:])
        keep(.columns, ws)
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, tree)
        assertTrue(ids(ws).isEmpty)
    }

    @Test func goingBackToAFreeTreeForgetsTheOrder() {
        let ws = Workspace.get(byName: name)
        keep(.main, ws)
        TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        ws.conformToLayout()
        assertEquals(ids(ws), [1, 2])
        workspaceMenuSetTilingLayouts(default: .free, workspaces: [:])
        assertTrue(ids(ws).isEmpty)
    }

    @Test func followScreenTurnsWithTheDisplay() {
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: "Portrait", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1080, height: 1920))]
        rearrangeMonitorsForTests()
        let ws = Workspace.get(byName: name)
        assertTrue(ws.focusWorkspace())
        keep(.followScreen, ws)
        for id in 1 ... 3 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        assertEquals(ws.rootTilingContainer.layoutDescription, .v_tiles([.window(1), .h_tiles([.window(2), .window(3)])]))
        keep(.grid(stacked: nil), ws)
        ws.conformToLayout()
        // Stacked grid on portrait: columns of rows.
        assertEquals(ws.rootTilingContainer.layoutDescription, .h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)]))
    }

    @Test func holdsWithAeroSpaceNormalizationsOn() {
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        let ws = Workspace.get(byName: name)
        keep(.centered(stacked: false), ws)
        let windows = (1 ... 6).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: ws.rootTilingContainer) }
        ws.conformToLayout()
        for closing in [4, 1, 5] {
            windows[closing].unbindFromParent()
            ws.normalizeContainers()
            ws.conformToLayout()
            let tree = ws.rootTilingContainer.layoutDescription
            ws.normalizeContainers()
            ws.conformToLayout()
            #expect(ws.rootTilingContainer.layoutDescription == tree, "normalization and the layout agree")
            let live = ws.rootTilingContainer.allLeafWindowsRecursive
            let ordered = ids(ws).map { id in live.first { $0.windowId.rawId == id }! }
            assertTrue(ws.rootTilingContainer.matches(LayoutRecipe.centered(stacked: false).shape(ordered.count)!, ordered))
        }
    }
}

extension TreeNode {
    /// Every node below this one, depth first, to detect a rebuild by identity.
    @MainActor var nodesInOrder: [TreeNode] { children.flatMap { [$0] + $0.nodesInOrder } }
}

/// A test window that records the frames the layout applies.
private final class FrameWindow: Window {
    var frames: [(Point?, CGSize?)] = []

    @MainActor
    init(id: OpaqueWindowId, parent: NonLeafTreeNodeObject) {
        super.init(id: id, TestApp.shared, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestApp.shared._windows.append(self)
    }

    @MainActor override func nativeFocus() {
        appForTests = TestApp.shared
        TestApp.shared.focusedWindow = self
    }

    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { frames.append((topLeft, size)) }
    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { nil }
}
