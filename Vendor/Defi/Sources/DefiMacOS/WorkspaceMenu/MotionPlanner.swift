import CoreGraphics
import DefiModel

/// Turns the engine's plan for one display into the start and end of each picture. Pure: it reads nothing but its input.
struct MotionPlanner {
    /// A motion on this display that is not over yet. The next one bends it.
    struct Run: Equatable {
        /// Where each picture ends.
        var ends: [CGWindowID: CGRect] = [:]
        /// The asked frame of each window that stays.
        var places: [CGWindowID: CGRect] = [:]
        /// Windows on their way out, drawn or not.
        var gone: Set<CGWindowID> = []
        var focused: CGWindowID?
        var isLayout = false
        /// The fingers have it, so it is anywhere, and any plan is a new one.
        var isHeld = false
    }

    struct Slide {
        var windows: [RibbonProxyWindow]
        /// Where the real windows go; the cover waits for them.
        var nativeTargets: [WindowID: Rect]
        /// What was asked of the windows that stay, to learn how each app settles.
        var requested: [WindowID: Rect]
        var managed: Set<WindowID>
        var focused: WindowID?
        var isLayout: Bool
        var run: Run
        /// Front to back, all windows.
        var order: [CGWindowID]
    }

    enum Outcome {
        case slide(Slide)
        /// The running motion already goes there.
        case running
        case plain(String)
    }

    /// Apps whose windows never quite leave the screen: iPhone Mirroring and Zoom. What is left of them in the corner is
    /// not drawn. They slide like others, but without a picture they are left out.
    static let neverGone: Set<String> = ["com.apple.ScreenContinuity", "us.zoom.xos"]

    /// Windows from this level on lie above the overlay, so a picture would show them twice.
    static let overlayLevel = elevatedWindowDimLevel + 1

    /// The display's part below the menu bar, which the overlay covers.
    var area: CGRect
    /// The same for every display, this one included.
    var areas: [CGRect]
    var ownPid: Int32
    var ownBundleId: String
    var hasPicture: (CGWindowID) -> Bool
    /// Where the app really puts a window that is asked for a frame.
    var settled: (CGWindowID, CGRect) -> CGRect

    func plan(_ plan: MotionPlan, in scene: MotionScene, running: Run?) -> Outcome {
        let travel = distance(plan.kind)
        if case .workspace = plan.kind, travel == .zero { return .plain(MotionReason.nothingMoves) }
        let layers = Dictionary(scene.onScreen.map { ($0.id, $0.layer) }, uniquingKeysWith: { first, _ in first })

        var run = Run(focused: plan.focused, isLayout: plan.kind == .layout)
        var windows: [RibbonProxyWindow] = []
        var nativeTargets: [WindowID: Rect] = [:], requested: [WindowID: Rect] = [:]
        var moves = false

        for window in plan.windows {
            let leaves = window.role == .leaves
            if leaves { run.gone.insert(window.id) } else { run.places[window.id] = window.asked }
            if scene.hideAtOnce.contains(window.id) || layers[window.id, default: 0] >= Self.overlayLevel { continue }
            if leaves || window.role == .arrives, Self.neverGone.contains(window.bundleId) {
                let isInCorner = leaves && running?.ends[window.id] == nil && !area.contains(CGPoint(x: window.now.midX, y: window.now.midY))
                if isInCorner || !hasPicture(window.id) { continue }
            }
            if window.role == .still, !hasPicture(window.id) { continue }
            guard let path = path(window, travel: travel, running: running) else { continue }

            // Defi draws the app's icon on a window without a picture, but only if it has an app.
            let picture = RibbonProxyWindow(
                id: window.id.motion, appID: window.bundleId.isEmpty ? "?" : window.bundleId, processID: window.pid,
                from: path.from.motion, to: path.to.motion, appears: path.grows,
                // What stands still is no neighbour for Defi, beside which others come in.
                floats: scene.floating.contains(window.id) || window.role == .still
            )
            windows.append(picture)
            run.ends[window.id] = path.to
            moves = moves || path.grows || !path.from.isClose(to: path.to, within: 1)
            // A window that leaves counts as arrived at its parking place, even where a Dock at the side
            // keeps part of that place on this display.
            nativeTargets[picture.id] = (leaves ? window.asked : path.to).motion
            if !leaves { requested[picture.id] = window.asked.motion }
        }

        if let running {
            // The follow-up of the same switch, or an empty workspace while the old windows still leave.
            if windows.isEmpty, run.places.isEmpty, !running.ends.isEmpty, running.ends.values.allSatisfy({ !shows($0) }) {
                return .running
            }
            if !running.isHeld, goesTo(run, already: running) { return .running }
        }
        // A workspace of which nothing can be shown would slide in as grey cards. What the running motion already
        // draws counts as shown, so that turning back in a burst does not cut it.
        if case .workspace = plan.kind {
            let arriving = plan.windows.filter { $0.role == .arrives && run.ends[$0.id] != nil }.map(\.id)
            if !arriving.isEmpty, !arriving.contains(where: { hasPicture($0) || running?.ends[$0] != nil }) {
                return .plain(MotionReason.noPictures)
            }
        }
        // A window that was just born would be missing from a strip that slides.
        if case .strip = plan.kind, plan.windows.contains(where: {
            $0.role == .opens && run.ends[$0.id] != nil && running?.ends[$0.id] == nil && !hasPicture($0.id)
        }) {
            return .plain(MotionReason.noPictures)
        }
        // Bending back to where the real windows still are moves pictures, though no window.
        guard !windows.isEmpty, moves || running != nil else { return .plain(MotionReason.nothingMoves) }

        let planned = Set(plan.windows.map(\.id))
        windows += ownWindows(scene, besides: planned)
        let managed = scene.managed.union(scene.hideAtOnce).union(planned)
        return .slide(Slide(
            windows: windows, nativeTargets: nativeTargets, requested: requested,
            managed: Set(managed.map(\.motion)), focused: plan.focused?.motion, isLayout: run.isLayout, run: run, order: scene.order
        ))
    }

    /// What the display shows, for the fingers: every picture at its place, and which of them are the row. Nil: a window in view has
    /// no picture, and would be a grey card for as long as the fingers are there.
    func hold(_ plan: MotionPlan, in scene: MotionScene, running: Run?) -> (slide: Slide, row: Set<CGWindowID>)? {
        let layers = Dictionary(scene.onScreen.map { ($0.id, $0.layer) }, uniquingKeysWith: { first, _ in first })
        var run = Run(focused: plan.focused, isHeld: true), row: Set<CGWindowID> = [], windows: [RibbonProxyWindow] = []
        for window in plan.windows where !scene.hideAtOnce.contains(window.id) && layers[window.id, default: 0] < Self.overlayLevel {
            // Under a cover the real windows are anywhere between two places. Where the pictures go counts.
            let end = window.role == .still ? nil : running?.ends[window.id]
            let place = end.flatMap { shows($0) || !shows(window.asked) ? $0 : nil } ?? window.now
            if !hasPicture(window.id), shows(place) {
                if window.role == .still { continue }
                return nil
            }
            run.ends[window.id] = place
            run.places[window.id] = window.asked
            if window.role != .still { row.insert(window.id) }
            windows.append(RibbonProxyWindow(id: window.id.motion, appID: window.bundleId.isEmpty ? "?" : window.bundleId, processID: window.pid,
                from: place.motion, to: place.motion, floats: window.role == .still))
        }
        guard !row.isEmpty else { return nil }
        let planned = Set(plan.windows.map(\.id))
        windows += ownWindows(scene, besides: planned)
        let managed = scene.managed.union(scene.hideAtOnce).union(planned)
        return (Slide(windows: windows, nativeTargets: [:], requested: [:], managed: Set(managed.map(\.motion)), focused: plan.focused?.motion,
            isLayout: false, run: run, order: scene.order), row)
    }

    /// Defi leaves out the windows of its own process, and they would vanish under the cover.
    private func ownWindows(_ scene: MotionScene, besides planned: Set<CGWindowID>) -> [RibbonProxyWindow] {
        scene.onScreen.filter {
            $0.pid == ownPid && $0.layer == 0 && !planned.contains($0.id)
                && !scene.hideAtOnce.contains($0.id) && !scene.managed.contains($0.id) && shows($0.frame)
        }.map {
            RibbonProxyWindow(id: $0.id.motion, appID: ownBundleId, processID: ownPid, from: $0.frame.motion, to: $0.frame.motion, floats: true)
        }
    }

    /// The window list for Defi. It draws a closing window only while the list still has it, so a managed
    /// window that is gone from the fresh list keeps its last row once, unless it was minimized or hidden.
    static func rows(_ scene: MotionScene, before: [MotionScene.Row], managedBefore: Set<CGWindowID>) -> [MotionScene.Row] {
        guard !scene.onScreen.isEmpty else { return [] }
        let fresh = Set(scene.onScreen.map(\.id))
        return scene.onScreen + before.filter {
            $0.layer < overlayLevel && managedBefore.contains($0.id) && !fresh.contains($0.id)
                && !scene.managed.contains($0.id) && !scene.closed.contains($0.id)
        }
    }

    // MARK: - One window

    private func path(_ window: MotionWindow, travel: CGVector, running: Run?) -> (from: CGRect, to: CGRect, grows: Bool)? {
        // During a motion the real window may be anywhere between two places: the picture's place counts.
        let drawn = running?.ends[window.id]
        let home = drawn.flatMap { shows($0) ? $0 : nil } ?? window.now
        let place = settled(window.id, window.asked)

        switch window.role {
        case .leaves:
            // Already on its way out: it keeps its course.
            if let drawn, !shows(drawn) { return (drawn, drawn, false) }
            guard shows(home) else { return nil }
            if travel == .zero {
                // To another display it slides across the edge; otherwise it goes at the first frame.
                return shownAnywhere(window.asked) ? (home, window.asked, false) : nil
            }
            return (home, pushedOut(home.offsetBy(dx: travel.dx, dy: travel.dy), along: travel), false)

        case .arrives:
            if running == nil, shows(window.now), window.now.isClose(to: place, within: 3) { return (window.now, window.now, false) }
            if travel == .zero {
                return shownAnywhere(home) ? (home, place, false) : (place, place, true)
            }
            return (place.offsetBy(dx: -travel.dx, dy: -travel.dy), place, false)

        case .opens:
            // Where macOS put it, if there is a picture of it there; otherwise it grows at its place.
            return shows(window.now) && hasPicture(window.id) ? (window.now, place, false) : (place, place, true)

        case .still:
            return (window.now, window.now, false)

        case .moves:
            // Close enough is in place: no nudge by an app's own rounding.
            return (home, window.now.isClose(to: place, within: 3) ? window.now : place, false)
        }
    }

    /// Both motions end in the same picture. Compared in x and y, which Defi's own check does not do.
    private func goesTo(_ run: Run, already running: Run) -> Bool {
        run.focused == running.focused && run.isLayout == running.isLayout
            && run.gone.isSubset(of: running.gone)
            && run.places.count == running.places.count
            && run.places.allSatisfy { id, place in running.places[id]?.isClose(to: place, within: 1) == true }
    }

    private func distance(_ kind: MotionPlan.Kind) -> CGVector {
        switch kind {
        case .layout: .zero
        case .strip(let travel): travel
        case .workspace(let travel):
            if travel == .zero {
                .zero
            } else if abs(travel.dy) >= abs(travel.dx) {
                CGVector(dx: 0, dy: travel.dy < 0 ? -area.height : area.height)
            } else {
                CGVector(dx: travel.dx < 0 ? -area.width : area.width, dy: 0)
            }
        }
    }

    /// A window that leaves must be out completely, or the cover would wait for it as if it stayed.
    private func pushedOut(_ frame: CGRect, along travel: CGVector) -> CGRect {
        guard shows(frame) else { return frame }
        var out = frame
        if abs(travel.dy) >= abs(travel.dx) {
            out.origin.y = travel.dy < 0 ? area.minY - frame.height : area.maxY
        } else {
            out.origin.x = travel.dx < 0 ? area.minX - frame.width : area.maxX
        }
        return out
    }

    /// More than the sliver of a parked window.
    private func shows(_ frame: CGRect) -> Bool { ribbonProxyShows(frame, in: area) }
    private func shownAnywhere(_ frame: CGRect) -> Bool { areas.contains { ribbonProxyShows(frame, in: $0) } }
}

extension CGWindowID {
    var motion: WindowID { WindowID(rawValue: UInt64(self)) }
}

extension CGRect {
    /// Not Defi's `cgRect`, which turns AppKit's frames upside down.
    var motion: Rect { Rect(x: minX, y: minY, width: width, height: height) }

    func isClose(to other: CGRect, within points: CGFloat) -> Bool {
        abs(minX - other.minX) <= points && abs(minY - other.minY) <= points
            && abs(width - other.width) <= points && abs(height - other.height) <= points
    }
}

extension Rect {
    var motionFrame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}
