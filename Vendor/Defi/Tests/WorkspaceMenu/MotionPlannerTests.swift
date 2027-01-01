import CoreGraphics
import DefiModel
import Testing

@testable import DefiMacOS

/// Below the menu bar of a 1600 × 1000 display, and a portrait one to its right.
let landscape = CGRect(x: 0, y: 40, width: 1600, height: 960)
let portrait = CGRect(x: 1600, y: 0, width: 900, height: 1600)
/// The corner away from the other display.
let parked = CGPoint(x: -799, y: 999)
let up = CGVector(dx: 0, dy: -1)

func planner(_ area: CGRect = landscape, pictures: Set<CGWindowID>? = nil,
    settled: @escaping (CGWindowID, CGRect) -> CGRect = { $1 }) -> MotionPlanner {
    MotionPlanner(area: area, areas: [landscape, portrait], ownPid: 99, ownBundleId: "own",
        hasPicture: { pictures?.contains($0) ?? true }, settled: settled)
}

let leftHalf = CGRect(x: 0, y: 40, width: 800, height: 960)
let rightHalf = CGRect(x: 800, y: 40, width: 800, height: 960)

func leaving(_ id: CGWindowID, _ now: CGRect = leftHalf, app: String = "app") -> MotionWindow {
    MotionWindow(id: id, pid: 1, bundleId: app, now: now, asked: CGRect(origin: parked, size: now.size), role: .leaves)
}
func arriving(_ id: CGWindowID, _ asked: CGRect = leftHalf, app: String = "app") -> MotionWindow {
    MotionWindow(id: id, pid: 1, bundleId: app, now: CGRect(origin: parked, size: asked.size), asked: asked, role: .arrives)
}
func moving(_ id: CGWindowID, _ now: CGRect, _ asked: CGRect, role: MotionWindow.Role = .moves) -> MotionWindow {
    MotionWindow(id: id, pid: 1, bundleId: "app", now: now, asked: asked, role: role)
}
func switching(_ windows: [MotionWindow], _ travel: CGVector = up, on display: CGDirectDisplayID = 1) -> MotionPlan {
    MotionPlan(display: display, kind: .workspace(travel: travel), windows: windows, focused: nil)
}
func scene(_ rows: [MotionScene.Row] = [], managed: Set<CGWindowID> = [], hide: Set<CGWindowID> = []) -> MotionScene {
    MotionScene(onScreen: rows, managed: managed, hideAtOnce: hide)
}

extension MotionPlanner.Outcome {
    var slide: MotionPlanner.Slide? { if case .slide(let slide) = self { slide } else { nil } }
    var plain: String? { if case .plain(let reason) = self { reason } else { nil } }
    var isRunning: Bool { if case .running = self { true } else { false } }
}
extension MotionPlanner.Slide {
    func path(_ id: CGWindowID) -> [CGRect]? {
        windows.first { $0.id == id.motion }.map { [$0.from.motionFrame, $0.to.motionFrame] }
    }
    var ids: [UInt64] { windows.map(\.id.rawValue).sorted() }
}

struct MotionPlannerTests {
    @Test(arguments: [
        (CGVector(dx: 0, dy: -1), CGVector(dx: 0, dy: -960)), (CGVector(dx: 0, dy: 300), CGVector(dx: 0, dy: 960)),
        (CGVector(dx: -5, dy: 1), CGVector(dx: -1600, dy: 0)), (CGVector(dx: 5, dy: 0), CGVector(dx: 1600, dy: 0)),
    ])
    func workspacesTravelOneDisplay(_ travel: CGVector, _ distance: CGVector) throws {
        let slide = try #require(planner().plan(switching([leaving(1), arriving(2)], travel), in: scene(), running: nil).slide)
        #expect(slide.path(1) == [leftHalf, leftHalf.offsetBy(dx: distance.dx, dy: distance.dy)])
        #expect(slide.path(2) == [leftHalf.offsetBy(dx: -distance.dx, dy: -distance.dy), leftHalf])
    }

    @Test func aWorkspaceWithoutDirectionIsPlain() {
        #expect(planner().plan(switching([leaving(1)], .zero), in: scene(), running: nil).plain == MotionReason.nothingMoves)
    }

    @Test func aPortraitDisplayTravelsItsOwnHeight() throws {
        let top = CGRect(x: 1600, y: 0, width: 900, height: 800)
        let slide = try #require(planner(portrait).plan(switching([arriving(2, top)]), in: scene(), running: nil).slide)
        #expect(slide.path(2) == [top.offsetBy(dx: 0, dy: 1600), top])
    }

    @Test func aWindowTallerThanTheDisplayStillLeavesCompletely() throws {
        let tall = CGRect(x: 0, y: 40, width: 800, height: 1200)
        let slide = try #require(planner().plan(switching([leaving(1, tall)]), in: scene(), running: nil).slide)
        let end = try #require(slide.path(1)?.last)
        #expect(end.maxY == landscape.minY)
        #expect(ribbonProxyLeaves(from: tall.motion, to: end.motion, area: landscape.motion))
    }

    @Test func emptyWorkspacesAreTheirOwnCase() throws {
        // To an empty one without any picture, and from an empty one: still a slide.
        let none = planner(pictures: [])
        #expect(none.plan(switching([leaving(1)]), in: scene(), running: nil).slide?.ids == [1])
        #expect(planner().plan(switching([arriving(2)]), in: scene(), running: nil).slide?.ids == [2])
        // From empty to empty nothing moves.
        #expect(none.plan(switching([]), in: scene(), running: nil).plain == MotionReason.nothingMoves)
    }

    @Test func aDisplayWithNothingToMoveIsPlain() {
        let plan = MotionPlan(display: 1, kind: .layout, windows: [moving(1, leftHalf, leftHalf, role: .still)], focused: 1)
        #expect(planner().plan(plan, in: scene(), running: nil).plain == MotionReason.nothingMoves)
        // The follow-up of a switch that is over: "arriving" windows are in place already.
        let done = moving(2, leftHalf, leftHalf, role: .arrives)
        #expect(planner().plan(switching([done]), in: scene(), running: nil).plain == MotionReason.nothingMoves)
    }

    @Test func aMissingPictureGetsTheAppsIcon() throws {
        let slide = try #require(planner(pictures: [3]).plan(
            switching([arriving(2, app: ""), arriving(3, rightHalf)]), in: scene(), running: nil).slide)
        // Defi puts the icon on a window without a picture only if it has an app id.
        #expect(slide.windows.first?.appID == "?")
        #expect(slide.windows.first?.unmanaged == false)
    }

    @Test func aWorkspaceWithoutAnyPictureIsPlain() {
        let plan = switching([leaving(1), arriving(2), arriving(3, rightHalf)])
        // The picture of the leaving window does not help.
        #expect(planner(pictures: [1]).plan(plan, in: scene(), running: nil).plain == MotionReason.noPictures)
        #expect(planner(pictures: [3]).plan(plan, in: scene(), running: nil).slide != nil)
        // An empty workspace has nothing to show, and a layout or a strip shows windows that are there already.
        #expect(planner(pictures: []).plan(switching([leaving(1)]), in: scene(), running: nil).slide != nil)
        var layout = plan
        layout.kind = .layout
        #expect(planner(pictures: []).plan(layout, in: scene(), running: nil).slide != nil)
    }

    @Test func onlyAPictureThatWouldSlideInCounts() {
        // 3 does not slide in, so its picture is no help.
        #expect(planner(pictures: [3]).plan(switching([arriving(2), arriving(3, rightHalf)]), in: scene(hide: [3]),
            running: nil).plain == MotionReason.noPictures)
    }

    @Test func turningBackInABurstNeedsNoPicture() throws {
        let none = planner(pictures: [])
        let first = try #require(planner(pictures: [2]).plan(switching([leaving(1), arriving(2)]), in: scene(), running: nil).slide)
        // 1-2-1: window 1 is on its way out, drawn by the running motion.
        let back = switching([leaving(2), arriving(1)], CGVector(dx: 0, dy: 1))
        #expect(none.plan(back, in: scene(), running: first.run).slide != nil)
        // 1-2-3: nothing of 3 was drawn yet.
        #expect(none.plan(switching([leaving(2), arriving(3)]), in: scene(), running: first.run).plain == MotionReason.noPictures)
        // The same target again is not a new motion.
        #expect(none.plan(switching([leaving(1), arriving(2)]), in: scene(), running: first.run).isRunning)
    }

    @Test func countsTheAgesOfThePictures() {
        let ages = PictureAges([nil, 0, 990, 400], now: 1000)
        #expect([ages.count, ages.missing, ages.expired, ages.oldest] == [4, 1, 1, 600])
        #expect(PictureAges([0, nil], now: 1000).oldest == 0)
    }

    @Test func ourOwnWindowsStandStill() throws {
        let settings = CGRect(x: 100, y: 100, width: 600, height: 400)
        let rows: [MotionScene.Row] = [
            .init(id: 50, pid: 99, layer: 0, frame: settings),
            // Our overlay, a window on the other display, and another app's window: Defi or nobody draws those.
            .init(id: 51, pid: 99, layer: 2, frame: landscape),
            .init(id: 52, pid: 99, layer: 0, frame: portrait),
            .init(id: 53, pid: 7, layer: 0, frame: settings),
        ]
        let slide = try #require(planner().plan(switching([leaving(1)]), in: scene(rows, managed: [1]), running: nil).slide)
        #expect(slide.ids == [1, 50])
        #expect(slide.path(50) == [settings, settings])
        #expect(slide.nativeTargets[CGWindowID(50).motion] == nil)
        #expect(!slide.managed.contains(CGWindowID(53).motion))
        // They are no reason to cover a display on which nothing moves.
        #expect(planner().plan(switching([]), in: scene(rows), running: nil).plain == MotionReason.nothingMoves)
    }

    @Test(arguments: ["com.apple.ScreenContinuity", "us.zoom.xos"])
    func appsThatNeverQuiteLeaveSlideButNotFromTheirCorner(_ app: String) throws {
        let corner = rightHalf.offsetBy(dx: 780, dy: 900)
        let plan = switching([leaving(1), leaving(2, rightHalf, app: app), arriving(3), arriving(4, rightHalf, app: app), leaving(5, corner, app: app)])
        let slide = try #require(planner().plan(plan, in: scene(), running: nil).slide)
        #expect(slide.ids == [1, 2, 3, 4])
        // Declared managed, so not a still either.
        #expect(slide.managed.contains(CGWindowID(5).motion))
        // Without a picture they are left out.
        #expect(planner(pictures: [1, 3]).plan(plan, in: scene(), running: nil).slide?.ids == [1, 3])
        // On its way out already, it keeps its course.
        let again = switching([leaving(2, corner, app: app), leaving(3), arriving(6)])
        #expect(planner().plan(again, in: scene(), running: slide.run).slide?.ids == [2, 3, 6])
        // Within a layout they move like any other window.
        var window = moving(2, leftHalf, rightHalf)
        window.bundleId = app
        let layout = MotionPlan(display: 1, kind: .layout, windows: [window], focused: nil)
        #expect(planner().plan(layout, in: scene(), running: nil).slide?.ids == [2])
    }

    /// A window that is raised comes on top of its own layer, and never above a higher one.
    @Test func theOrderIsTheListsWithTheRaisedWindowOnTop() throws {
        func scene(_ raised: CGWindowID?) -> MotionScene {
            let rows = [(9, 1), (4, 0), (5, 0), (6, 0), (7, -1), (8, -1)].map { MotionScene.Row(id: $0.0, pid: 1, layer: $0.1, frame: leftHalf) }
            return MotionScene(onScreen: rows, managed: [], floating: [5], raised: raised)
        }
        #expect(scene(nil).order == [9, 4, 5, 6, 7, 8])
        #expect(scene(6).order == [9, 6, 4, 5, 7, 8])
        #expect(scene(8).order == [9, 4, 5, 6, 8, 7])
        #expect(scene(9).order == [9, 4, 5, 6, 7, 8])
        #expect(scene(3).order == [9, 3, 4, 5, 6, 7, 8], "The list doesn't have it yet")
        #expect(try #require(planner().plan(switching([arriving(4)]), in: scene(6), running: nil).slide).order == scene(6).order)
    }

    /// Defi lifted floating windows and the selected column above all others.
    @Test func thePicturesLieInTheOrderTheyAreGiven() {
        let places = ribbonProxyStackPositions([3, 1, 2].map { CGWindowID($0).motion }, riders: [CGWindowID(8).motion: CGWindowID(1).motion])
        #expect(places.sorted { $0.value > $1.value }.map(\.key.rawValue) == [3, 8, 1, 2])
        #expect(places.values.allSatisfy { $0 > 0 }, "Above the wallpaper and what closes")
    }

    /// Whatever its app was asked for, and also when a second plan bends the motion.
    @Test func aWindowThatIsStillStaysWhereItIsSeen() throws {
        let wide = CGRect(x: 800, y: 40, width: 950, height: 960)
        let plan = switching([leaving(2), arriving(3), moving(1, wide, rightHalf, role: .still)])
        let first = try #require(planner().plan(plan, in: scene(), running: nil).slide)
        #expect(first.path(1) == [wide, wide] && first.windows.first { $0.id == CGWindowID(1).motion }?.floats == true)
        let second = switching([leaving(3), arriving(4), moving(1, wide, wide, role: .still)])
        #expect(planner().plan(second, in: scene(), running: first.run).slide?.path(1) == [wide, wide])
        // A grey card with an icon would be worse than nothing.
        #expect(planner(pictures: [2, 3]).plan(plan, in: scene(), running: nil).slide?.ids == [2, 3])
    }

    @Test func windowsToHideAtOnceAreManagedButNotDrawn() throws {
        let slide = try #require(planner().plan(
            switching([leaving(1), leaving(2)]), in: scene(managed: [1, 2, 3], hide: [2, 8]), running: nil).slide)
        #expect(slide.ids == [1])
        #expect(slide.managed.map(\.rawValue).sorted() == [1, 2, 3, 8])
    }

    @Test func alwaysOnTopWindowsAreLeftOut() throws {
        let rows = [MotionScene.Row(id: 2, pid: 1, layer: 3, frame: rightHalf)]
        let slide = try #require(planner().plan(
            switching([leaving(1), leaving(2, rightHalf)]), in: scene(rows), running: nil).slide)
        #expect(slide.ids == [1])
        #expect(slide.managed.contains(CGWindowID(2).motion))
    }

    @Test func aSheetIsLeftToDefiAndRidesItsWindow() throws {
        let sheet = CGRect(x: 200, y: 40, width: 400, height: 300)
        let slide = try #require(planner().plan(switching([leaving(1)]),
            in: scene([.init(id: 9, pid: 1, layer: 0, frame: sheet)], managed: [1]), running: nil).slide)
        #expect(slide.ids == [1])
        #expect(!slide.managed.contains(CGWindowID(9).motion))
        let owner = try #require(slide.windows.first)
        let path = ribbonProxyAttachedPath(sheet.motion, ownerNative: leftHalf.motion, ownerFrom: owner.from, ownerTo: owner.to)
        #expect(path.from.motionFrame == sheet)
        #expect(path.to.motionFrame == sheet.offsetBy(dx: 0, dy: -960))
    }

    @Test func aWindowMayBeInThePlansOfBothDisplays() throws {
        let there = CGRect(x: 1600, y: 0, width: 900, height: 800)
        func layout(_ display: CGDirectDisplayID, _ role: MotionWindow.Role) -> MotionPlan {
            MotionPlan(display: display, kind: .layout, windows: [moving(1, leftHalf, there, role: role)], focused: 1)
        }
        let left = try #require(planner().plan(layout(1, .leaves), in: scene(), running: nil).slide)
        let right = try #require(planner(portrait).plan(layout(2, .arrives), in: scene(), running: nil).slide)
        // One straight path across the edge, cut by each display.
        #expect(left.path(1) == [leftHalf, there])
        #expect(right.path(1) == [leftHalf, there])
        // Only the display it goes to waits for it to arrive; the other waits for it to be gone.
        #expect(ribbonProxyLandingTargets(left.nativeTargets, area: landscape.motion).isEmpty)
        #expect(ribbonProxyLandingTargets(right.nativeTargets, area: portrait.motion).count == 1)
        #expect(ribbonProxyLeaves(from: leftHalf.motion, to: there.motion, area: landscape.motion))
    }

    @Test func aWindowParkedBesideASideDockIsWaitedForAtItsPlace() throws {
        // The Dock takes 70 points on the right, so 70 points of the parked window stay on this display.
        let parking = CGRect(x: 1530, y: 999, width: 800, height: 960)
        let window = MotionWindow(id: 1, pid: 1, bundleId: "app", now: leftHalf, asked: parking, role: .leaves)
        let slide = try #require(planner().plan(switching([window]), in: scene(), running: nil).slide)
        let targets = ribbonProxyLandingTargets(slide.nativeTargets, area: landscape.motion)
        #expect(targets[CGWindowID(1).motion] == parking.motion)
        // Nothing is learned from it: macOS moves a parked window by its own rules.
        #expect(slide.requested.isEmpty)
    }

    @Test func thePictureEndsWhereTheAppReallyPutsItsWindow() throws {
        let slide = try #require(planner(settled: { $1.offsetBy(dx: 0, dy: 4) }).plan(
            switching([arriving(2)]), in: scene(), running: nil).slide)
        #expect(slide.path(2)?.last == leftHalf.offsetBy(dx: 0, dy: 4))
        #expect(slide.requested[CGWindowID(2).motion] == leftHalf.motion)
    }

    // MARK: Strip and layout

    @Test func aStripScrollsByExactlyItsTravel() throws {
        let next = CGRect(x: 1200, y: 40, width: 800, height: 960)
        let plan = MotionPlan(display: 1, kind: .strip(travel: CGVector(dx: -800, dy: 0)),
            windows: [leaving(1), arriving(3, rightHalf), moving(2, rightHalf, leftHalf)], focused: 3)
        let slide = try #require(planner().plan(plan, in: scene(), running: nil).slide)
        #expect(slide.path(1) == [leftHalf, leftHalf.offsetBy(dx: -800, dy: 0)])
        #expect(slide.path(2) == [rightHalf, leftHalf])
        #expect(slide.path(3) == [rightHalf.offsetBy(dx: 800, dy: 0), rightHalf])
        #expect(!slide.isLayout)
        // A column that scrolls too little to be gone is pushed out all the way.
        let short = MotionPlan(display: 1, kind: .strip(travel: CGVector(dx: 300, dy: 0)), windows: [leaving(1, next)], focused: nil)
        #expect(planner().plan(short, in: scene(), running: nil).slide?.path(1)?.last?.minX == landscape.maxX)
    }

    @Test func aLayoutTradesPlaces() throws {
        let plan = MotionPlan(display: 1, kind: .layout, windows: [
            moving(1, leftHalf, rightHalf), moving(2, rightHalf, leftHalf),
            arriving(3), moving(4, CGRect(origin: parked, size: leftHalf.size), leftHalf, role: .opens), leaving(5),
        ], focused: 1)
        let slide = try #require(planner().plan(plan, in: scene(), running: nil).slide)
        #expect(slide.isLayout)
        #expect(slide.path(1) == [leftHalf, rightHalf])
        // From nowhere they grow in place; without a way to go the leaving one is gone at once.
        #expect(slide.windows.filter(\.appears).map(\.id.rawValue) == [3, 4])
        #expect(!slide.ids.contains(5))
        #expect(slide.managed.contains(CGWindowID(5).motion))
    }

    @Test func aNewWindowMovesFromWhereMacOSPutItOnceItHasAPicture() throws {
        let spawned = CGRect(x: 300, y: 200, width: 500, height: 400)
        let plan = MotionPlan(display: 1, kind: .layout, windows: [moving(1, spawned, leftHalf, role: .opens)], focused: 1)
        #expect(planner(pictures: [1]).plan(plan, in: scene(), running: nil).slide?.path(1) == [spawned, leftHalf])
        #expect(planner(pictures: []).plan(plan, in: scene(), running: nil).slide?.windows.first?.appears == true)
    }

    @Test func aStripSlidesOnlyOnceTheNewWindowHasAPicture() throws {
        let spawned = CGRect(x: 160, y: 390, width: 420, height: 392)
        let plan = MotionPlan(display: 1, kind: .strip(travel: CGVector(dx: -800, dy: 0)),
            windows: [leaving(1), moving(2, rightHalf, leftHalf), moving(3, spawned, rightHalf, role: .opens)], focused: 3)
        #expect(planner(pictures: [1, 2]).plan(plan, in: scene(), running: nil).slide == nil)
        #expect(planner(pictures: [1, 2, 3]).plan(plan, in: scene(), running: nil).slide?.path(3) == [spawned, rightHalf])
    }

    // MARK: Interrupted

    @Test func oneTwoThreeSendsTheHalfArrivedWindowsOnFromTheirPlace() throws {
        let first = try #require(planner().plan(switching([leaving(1), arriving(2)]), in: scene(), running: nil).slide)
        // The real window 2 is still parked, or anywhere: its picture was on its way to the left half.
        let window = MotionWindow(id: 2, pid: 1, bundleId: "app", now: CGRect(origin: parked, size: leftHalf.size),
            asked: CGRect(origin: parked, size: leftHalf.size), role: .leaves)
        let second = try #require(planner().plan(
            switching([window, arriving(3)]), in: scene(), running: first.run).slide)
        #expect(second.path(2) == [leftHalf, leftHalf.offsetBy(dx: 0, dy: -960)])
        // Window 1, if the engine still lists it, keeps its course.
        let third = try #require(planner().plan(
            switching([leaving(1), window, arriving(3)]), in: scene(), running: first.run).slide)
        #expect(third.path(1)?.last == first.path(1)?.last)
    }

    @Test func oneTwoOneBringsTheFirstWindowsBack() throws {
        let first = try #require(planner().plan(switching([leaving(1), arriving(2)]), in: scene(), running: nil).slide)
        // Nothing was written yet: window 1 really still is where it is asked to go.
        let back = MotionWindow(id: 1, pid: 1, bundleId: "app", now: leftHalf, asked: leftHalf, role: .arrives)
        let down = CGVector(dx: 0, dy: 1)
        let second = try #require(planner().plan(switching([leaving(2), back], down), in: scene(), running: first.run).slide)
        #expect(second.path(1) == [leftHalf.offsetBy(dx: 0, dy: -960), leftHalf])
        #expect(second.path(2)?.last == leftHalf.offsetBy(dx: 0, dy: 960))
    }

    @Test func onwardFromAnEmptyWorkspaceKeepsTheMotion() throws {
        let first = try #require(planner().plan(switching([leaving(1)]), in: scene(), running: nil).slide)
        #expect(planner().plan(switching([]), in: scene(), running: first.run).isRunning)
        // Not while a picture is still arriving: that one would land on nothing.
        let other = try #require(planner().plan(switching([arriving(2)]), in: scene(), running: nil).slide)
        #expect(!planner().plan(switching([]), in: scene(), running: other.run).isRunning)
    }

    @Test(arguments: [(0.0, 0.0, true), (0, 60, false), (60, 0, false)])
    func aFollowUpRestartsOnlyIfATargetChanged(_ dx: Double, _ dy: Double, _ keeps: Bool) throws {
        let first = try #require(planner().plan(switching([leaving(1), arriving(2)]), in: scene(), running: nil).slide)
        let again = moving(2, CGRect(x: 30, y: 300, width: 800, height: 960), leftHalf.offsetBy(dx: dx, dy: dy))
        let outcome = planner().plan(switching([again]), in: scene(), running: first.run)
        #expect(outcome.isRunning == keeps)
        if !keeps { #expect(outcome.slide?.path(2) == [leftHalf, leftHalf.offsetBy(dx: dx, dy: dy)]) }
    }

    @Test func aClosedWindowKeepsItsRowOnceUnlessItWasMinimized() {
        let before = (1...4).map { MotionScene.Row(id: $0, pid: 1, layer: 0, frame: leftHalf) }
        var now = scene([before[0]], managed: [1])
        now.closed = [3]
        // 2 closed, 3 was minimized, 4 was never ours.
        #expect(MotionPlanner.rows(now, before: before, managedBefore: [1, 2, 3]).map(\.id) == [1, 2])
        now.onScreen = []
        #expect(MotionPlanner.rows(now, before: before, managedBefore: [1, 2, 3]).isEmpty)
    }

    // MARK: Layers

    @Test func onlyTheDesktopIsWallpaper() {
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        for layer in [Int(CGWindowLevelForKey(.desktopWindow)), icons, icons + 5] { #expect(ribbonProxyIsDesktop(layer: layer)) }
        for layer in [-20, -1, 0, 3] { #expect(!ribbonProxyIsDesktop(layer: layer)) }
    }

    @Test(arguments: [-20, -1, 0, 1])
    func aClosedWindowBelowThePicturesKeepsItsRow(_ layer: Int) {
        let before = [MotionScene.Row(id: 5, pid: 1, layer: layer, frame: leftHalf)]
        let now = scene([.init(id: 6, pid: 1, layer: 0, frame: rightHalf)], managed: [6])
        #expect(MotionPlanner.rows(now, before: before, managedBefore: [5, 6]).map(\.id) == [6, 5])
    }
}
