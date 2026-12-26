import CoreGraphics
import DefiMacOS
import Foundation

/// WorkspaceMenu: between `SwitchOwner` and the pictures that slide (`MotionHosting`). The only engine file that knows both.
///
/// The owner says when a display gets a cover and when the cover may go. This works out what the pictures do: which windows
/// leave, arrive or stay, and which way they travel. It decides nothing about real windows and moves none.
///
/// Ids are the window server's numbers, in `SwitchOwner.WindowId` as well. How to call it: see `SwitchMotion`.
@MainActor
final class SwitchCover {
    typealias WindowId = SwitchOwner.WindowId
    typealias DisplayId = SwitchOwner.DisplayId

    /// What the owner doesn't know.
    struct World {
        struct Window: Equatable {
            var pid: Int32
            var bundleId: String
            /// Not tiled.
            var isFree = false
            /// Minimised, or its app is hidden.
            var isClosed = false
            /// The corner it waits in (`FramePlan.Hidden.topLeft`). Nil: the bottom right one of its display.
            var parking: CGPoint?
        }

        /// One row of the window list.
        struct Row: Equatable {
            var id: WindowId
            var pid: Int32
            var layer: Int
            var frame: CGRect
        }

        /// All of them in their order, also the empty ones that exist.
        var workspaces: [String] = []
        /// Every tiled and free window on every workspace, and the closed ones. Leave out popups and windows in native
        /// fullscreen: what is on screen and not in here is drawn standing still.
        var windows: [WindowId: Window] = [:]
        /// Every window on screen, front to back, read just now. Empty: the list can't be read.
        var onScreen: [Row] = []
        /// macOS shows a window only on the display that its middle is on, so a piece of it over another one is not to be seen.
        var clipsWindows = false
        /// Has the keys, or gets them with this switch.
        var focused: WindowId?
        /// Comes on top of the others soon, and `onScreen` doesn't show that yet.
        var raised: WindowId?
    }

    private let host: any MotionHosting
    private let world: () -> World
    /// The mouse holds a window.
    private let isDragging: () -> Bool
    private let tell: (SwitchOwner.Event) -> Void
    private let sleep: (Duration) async -> Void

    init(host: any MotionHosting, world: @escaping () -> World, isDragging: @escaping () -> Bool, tell: @escaping (SwitchOwner.Event) -> Void,
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        (self.host, self.world, self.isDragging, self.tell, self.sleep) = (host, world, isDragging, tell, sleep)
        host.onLifted = { [weak self] in self?.lifted($0) }
    }

    /// Whether to ask for covers at all. Without one the plain order starts at once, a turn or two earlier.
    var canSlide: Bool { host.enabled && host.standstill == nil }

    /// What the pictures on a display show, or will show if the host agrees.
    private struct Pictures {
        var workspace: String
        var goesUp: Bool
        /// `Scene.strip` they go to.
        var strip: [WindowId: CGRect]?
        var isScroll = false
        var roles: [WindowId: MotionWindow.Role]
        /// In view here, but neither on the old nor on the new workspace, and without a picture.
        var leftOut: Set<WindowId> = []
    }
    private var pictures: [DisplayId: Pictures] = [:]
    /// The question that is on its way to the host.
    private var asking: [DisplayId: Int] = [:]
    private var outOfSight: Set<DisplayId> = []
    private var noting = false

    // MARK: - What the owner wants

    func carryOut(_ actions: [SwitchOwner.Action], from before: SwitchOwner.State, to after: SwitchOwner.State) {
        let fullscreen = Set(after.stages.filter(\.isOutOfSight).map(\.display.id))
        if fullscreen != outOfSight {
            outOfSight = fullscreen
            host.setFullscreenDisplays(fullscreen)
        }
        var asks: [(display: DisplayId, number: Int)] = []
        for action in actions {
            switch action {
                case .cover(let display, let number): asks.append((display, number))
                case .hold(let display, let number): hold(display, number, after)
                case .land(let display):
                    restack() // The windows are there. From here on only the pictures are still on their way
                    host.land(display)
                case .cancelCover(let display):
                    (pictures[display], shifts[display], asking[display]) = (nil, nil, nil)
                    host.cancel("the engine", on: display, fading: false)
                default: break
            }
        }
        if !asks.isEmpty {
            ask(asks, before, after)
        } else if after.wish != before.wish || after.front != before.front {
            restack() // Another window of the same workspace comes to the front, and nothing else changes
        }
        // A row in the hand wishes at every refresh, and pictures taken then would be old at once. The wish after it isn't one of those
        if after.wish != before.wish, !after.stages.contains(where: \.isPanned) { noteWindows() }
    }

    /// The pictures lie in the order of the windows below them.
    private func restack() {
        guard pictures.keys.contains(where: host.isCovered) else { return }
        let world = world()
        if !world.onScreen.isEmpty { host.restack(scene(world)) }
    }

    /// The user takes hold of a window. No picture may hide what they do with it.
    func dragBegan() {
        pictures = [:]
        host.cancel("dragging", on: nil, fading: false)
    }

    /// All displays of one step in one start: each start has a deadline of its own.
    private func ask(_ asks: [(display: DisplayId, number: Int)], _ before: SwitchOwner.State, _ after: SwitchOwner.State) {
        let world = world(), isDragging = isDragging()
        var plans: [MotionPlan] = []
        for (display, number) in asks {
            (asking[display], shifts[display]) = (number, nil)
            if !isDragging, !world.onScreen.isEmpty, let plan = plan(display, before, after, world) { plans.append(plan) }
        }
        let scene = scene(world)
        Task {
            let answers = plans.isEmpty ? [:] : await host.begin(plans, in: scene)
            for (display, number) in asks {
                let isUp = answers[display] == .covered
                if asking[display] == number {
                    asking[display] = nil
                    if !isUp { pictures[display] = nil }
                }
                // An old picture must not stay over windows that are about to change without a plan.
                if !isUp, !plans.contains(where: { $0.display == display }) { host.cancel("no plan", on: display, fading: true) }
                tell(.cover(display, number: number, isUp: isUp))
            }
        }
    }

    // MARK: In the hand

    /// How far right of its places the row was drawn when the fingers got it. Nil: they don't have it.
    private(set) var shifts: [DisplayId: CGFloat] = [:]

    /// Pictures of the whole row, also of what is out of view, for the fingers to move.
    private func hold(_ display: DisplayId, _ number: Int, _ state: SwitchOwner.State) {
        let world = world(), plan = isDragging() || world.onScreen.isEmpty ? nil : row(display, state, world)
        (asking[display], shifts[display]) = (number, nil)
        Task {
            var shift: CGFloat?
            if let plan { shift = await host.hold(plan.plan, in: scene(world), deadline: .now + .milliseconds(SwitchOwner.Limit.holdAnswer)) }
            guard asking[display] == number else { return tell(.cover(display, number: number, isUp: shift != nil)) }
            asking[display] = nil
            (shifts[display], pictures[display]) = (shift, shift == nil ? nil : plan?.pictures)
            // The windows are about to move themselves, and the picture of the scroll before must not hide that
            if shift == nil { host.cancel("no hold", on: display, fading: true) }
            tell(.cover(display, number: number, isUp: shift != nil))
        }
    }

    private func row(_ display: DisplayId, _ state: SwitchOwner.State, _ world: World) -> (plan: MotionPlan, pictures: Pictures)? {
        guard let stage = state.stages.first(where: { $0.display.id == display }), let scene = stage.scene, let strip = scene.strip else { return nil }
        let isUp = host.isCovered(display), area = stage.display.area
        let rows = Dictionary(world.onScreen.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        var windows: [MotionWindow] = [], roles: [WindowId: MotionWindow.Role] = [:]
        // As far as two swipes in a row can bring in sight
        let near = area.insetBy(dx: -3 * area.width, dy: 0)
        for (id, place) in strip.sorted(by: { $0.key < $1.key }) where place.intersects(near) {
            guard let known = world.windows[id], !known.isClosed else { continue }
            // Where it really is, its app may have rounded that. Under pictures the windows can be anywhere
            let seen = isUp || !Self.shows(place, on: area) ? nil : rows[id].flatMap { shows($0, stage.display, state, world) ? $0 : nil }
            windows.append(MotionWindow(id: id, pid: known.pid, bundleId: known.bundleId, now: seen ?? place, asked: place, role: .moves))
            if Self.shows(place, on: area) { roles[id] = .moves }
        }
        if roles.isEmpty { return nil }
        for (id, known) in world.windows.sorted(by: { $0.key < $1.key }) where strip[id] == nil && !known.isClosed {
            guard let now = rows[id], shows(now, stage.display, state, world), state.windows[id]?.goal != .hidden else { continue }
            windows.append(MotionWindow(id: id, pid: known.pid, bundleId: known.bundleId, now: now, asked: now, role: .still))
            roles[id] = .still
        }
        let focused = world.focused.flatMap { strip[$0] == nil ? nil : $0 }
        return (MotionPlan(display: display, kind: .strip(travel: .zero), windows: windows, focused: focused),
                Pictures(workspace: scene.workspace, goesUp: true, strip: strip, isScroll: true, roles: roles))
    }

    /// The row is this far right of where the fingers got it.
    func travel(_ points: CGFloat, on display: DisplayId, at time: TimeInterval) { if shifts[display] != nil { host.travel(points, on: display, at: time) } }

    /// Right before the wish that says where it goes.
    func letGo(_ display: DisplayId, velocity: CGFloat) { host.letGo(display, velocity: velocity) }

    /// The fingers are about to take what this display shows. Also what the engine leaves alone lies under the pictures then.
    func freshen(_ display: SwitchOwner.Display, _ state: SwitchOwner.State) {
        let world = world()
        tidy()
        host.freshen(world.onScreen.sorted { $0.id < $1.id }.compactMap { row in
            let known = world.windows[row.id]
            guard known.map({ !$0.isClosed }) ?? (row.layer == 0), shows(row.frame, display, state, world) else { return nil }
            return MotionWindow(id: row.id, pid: row.pid, bundleId: known?.bundleId ?? "", now: row.frame, asked: row.frame, role: .still)
        })
    }

    /// What isn't in the row had its picture for this gesture only. It goes once that is over, or if after two seconds none has come of it.
    private func tidy() {
        if only() == nil { return }
        secondsOfRest = 0
        if isTidying { return }
        isTidying = true
        Task {
            while secondsOfRest < 2 {
                await sleep(.seconds(1))
                secondsOfRest = host.isMoving || !shifts.isEmpty || !asking.isEmpty ? 0 : secondsOfRest + 1
            }
            isTidying = false
            noteWindows()
        }
    }
    private var isTidying = false, secondsOfRest = 0

    private func lifted(_ display: DisplayId) {
        // The end of an older cover, and the next one is up already. That one will have its own end.
        if host.isCovered(display) { return }
        if asking[display] == nil { (pictures[display], shifts[display]) = (nil, nil) }
        tell(.lifted(display))
    }

    // MARK: - The plan

    private func plan(_ display: DisplayId, _ before: SwitchOwner.State, _ after: SwitchOwner.State, _ world: World) -> MotionPlan? {
        guard let stage = after.stages.first(where: { $0.display.id == display }), let scene = stage.scene else { return nil }
        let running = host.isCovered(display) ? pictures[display] : nil
        // The pictures may be on their way to a workspace the owner has left again since.
        guard let old = (running?.workspace ?? before.stages.first { $0.display.id == display }?.scene?.workspace) else { return nil }
        // The same workspace again: a window opened or closed on it meanwhile. The rest goes on its way.
        let goesUp = old == scene.workspace ? running?.goesUp ?? true : isEarlier(old, than: scene.workspace, world.workspaces)
        /// The same workspace, further along its strip. Zero: something else changes there while the pictures slide.
        let scroll: CGFloat? = if old == scene.workspace, let strip = running.map(\.strip) ?? before.stages.first(where: { $0.display.id == display })?.scene?.strip {
            scene.scroll(since: strip) ?? (running?.isScroll == true ? 0 : nil)
        } else {
            nil
        }
        let rows = Dictionary(world.onScreen.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })

        var windows: [MotionWindow] = [], leftOut: Set<WindowId> = []
        for (id, window) in after.windows.sorted(by: { $0.key < $1.key }) {
            guard let known = world.windows[id], !known.isClosed else { continue }
            let wasDrawn = running?.roles[id]
            let isInView = rows[id].map { shows($0, stage.display, after, world) } ?? false
            // Under a cover the real windows are anywhere, and only the pictures count.
            let isThere = running == nil ? isInView : wasDrawn != nil
            // Some apps keep a piece of a hidden window in view. That is not where it comes from.
            let wasHidden = before.windows[id]?.wanted == .hidden || running?.leftOut.contains(id) == true

            let role: MotionWindow.Role
            if window.isWanted, window.display == display {
                let isNew = before.windows[id].map { $0.wanted == .nothing } ?? true
                role = switch wasDrawn {
                    case .arrives where old == scene.workspace && scroll == nil: .arrives
                    case .arrives, .moves, .still, .opens: .moves
                    case .leaves: .arrives
                    case nil where wasHidden: .arrives
                    case nil: isInView && (isNew || running != nil) ? .opens : isThere ? .moves : .arrives
                }
            } else if wasDrawn.map({ $0 != .still }) ?? (running == nil && isInView && isLeaving(window, rows[id]!, from: stage.display, before.windows[id])) {
                if window.goal == nil { continue }
                role = .leaves
            } else if isThere, window.goal != .hidden, isAtRest(window, rows[id]) {
                role = .still // It reaches in from another display, or belongs to no workspace
            } else {
                if isInView { leftOut.insert(id) }
                continue
            }

            let parked = parkingPlace(window, known, after)
            guard let now = rows[id] ?? window.seen ?? frame(window.goal) else { continue }
            let asked = frame(window.goal) ?? (role == .leaves ? CGRect(origin: parked, size: now.size) : now)
            windows.append(MotionWindow(id: id, pid: known.pid, bundleId: known.bundleId, now: now, asked: asked, role: role))
        }
        // Nobody has told the owner about these. The host takes them for ours, so they would be missing under the cover
        for (id, known) in world.windows.sorted(by: { $0.key < $1.key }) where after.windows[id] == nil && !known.isClosed {
            guard let now = rows[id], shows(now, stage.display, after, world) else { continue }
            windows.append(MotionWindow(id: id, pid: known.pid, bundleId: known.bundleId, now: now, asked: now, role: .still))
        }
        pictures[display] = Pictures(workspace: scene.workspace, goesUp: goesUp, strip: scene.strip, isScroll: scroll != nil,
                                     roles: Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.role) }), leftOut: leftOut)
        return MotionPlan(display: display, kind: scroll.map { .strip(travel: CGVector(dx: $0, dy: 0)) } ?? .workspace(travel: CGVector(dx: 0, dy: goesUp ? -1 : 1)), windows: windows,
                          focused: world.focused.flatMap { id in windows.contains { $0.id == id && $0.role != .leaves && $0.role != .still } ? id : nil })
    }

    /// It was shown on this display and goes. Not a piece of a window that is hidden already or belongs to another display.
    private func isLeaving(_ window: SwitchOwner.Window, _ seen: CGRect, from display: SwitchOwner.Display, _ before: SwitchOwner.Window?) -> Bool {
        if window.goal == nil || isAtRest(window, seen) { return false }
        return before?.display == display.id || display.area.contains(CGPoint(x: seen.midX, y: seen.midY))
    }

    /// It is where it was asked to be, or at what its app makes of that. A hidden one: anywhere but at its place, because some
    /// apps keep a large piece in view and are asked again and again.
    private func isAtRest(_ window: SwitchOwner.Window, _ seen: CGRect?) -> Bool {
        if window.goal == .hidden, let home = window.home?.frame, let seen { return abs(seen.minX - home.minX) > 50 || abs(seen.minY - home.minY) > 50 }
        return window.goal == nil || window.reachedAt != nil
    }

    private func scene(_ world: World) -> MotionScene {
        MotionScene(
            onScreen: world.onScreen.map { .init(id: $0.id, pid: $0.pid, layer: $0.layer, frame: $0.frame) },
            managed: Set(world.windows.keys), closed: Set(world.windows.filter(\.value.isClosed).keys),
            floating: Set(world.windows.filter(\.value.isFree).keys), raised: world.raised,
        )
    }

    private func isEarlier(_ old: String, than new: String, _ order: [String]) -> Bool {
        if let old = order.firstIndex(of: old), let new = order.firstIndex(of: new) { return old < new }
        return old.localizedStandardCompare(new) == .orderedAscending // An empty one that was left is gone from the list
    }

    private func frame(_ goal: SwitchOwner.Goal?) -> CGRect? { if case .at(let frame) = goal { frame } else { nil } }

    private func parkingPlace(_ window: SwitchOwner.Window, _ known: World.Window, _ state: SwitchOwner.State) -> CGPoint {
        if let parking = known.parking { return parking }
        let area = (state.stages.first { $0.display.id == window.display } ?? state.stages.first)?.display.area ?? .zero
        return CGPoint(x: area.maxX - 1, y: area.maxY - 1)
    }

    private func shows(_ frame: CGRect, _ display: SwitchOwner.Display, _ state: SwitchOwner.State, _ world: World) -> Bool {
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        if world.clipsWindows, state.stages.contains(where: { $0.display.id != display.id && $0.display.area.contains(middle) }) { return false }
        return Self.shows(frame, on: display.area)
    }

    /// More than the sliver of a parked window.
    static func shows(_ frame: CGRect, on area: CGRect) -> Bool {
        let visible = frame.intersection(area)
        return !visible.isNull && visible.width > 2 && visible.height > 2
    }

    // MARK: - Pictures ahead of time

    /// The windows that may have a picture. Nil: all.
    var only: () -> Set<WindowId>? = { nil }

    /// Tells the host which windows there are. Soon and together, because wishes come in bursts, and never during a slide.
    func noteWindows() {
        guard host.enabled, !noting else { return }
        noting = true
        Task {
            repeat { await sleep(.milliseconds(120)) } while host.isMoving
            noting = false
            guard host.enabled else { return }
            let world = world(), only = only()
            host.noteWindows(world.onScreen.compactMap { row in
                only?.contains(row.id) == false ? nil : world.windows[row.id].flatMap { window in
                    window.isClosed ? nil : MotionWindow(id: row.id, pid: window.pid, bundleId: window.bundleId, now: row.frame, asked: row.frame, role: .still)
                }
            }, isAll: only == nil)
        }
    }
}
