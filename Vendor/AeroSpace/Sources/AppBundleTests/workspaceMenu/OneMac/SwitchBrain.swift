import Common
import CoreGraphics
@testable import AppBundle

/// Who gets the keys.
enum SwitchTarget: Hashable {
    /// No window: the workspace is empty.
    case desktop
    case window(UInt32)
    /// An app with nothing in front that the engine manages.
    case app(Int32)
}

/// What happened, in words that fit both owners. Each adapter leaves out what its owner doesn't ask to be told.
enum SwitchNews {
    struct Wish {
        let number: Int
        /// A key, or the user went to another window. Otherwise the engine only looked after its windows.
        let isCommand: Bool
        /// Not a command, but the window that had the focus is gone.
        let hasLostFocus: Bool
        let plan: FramePlan
        let focus: SwitchTarget
        let focusApp: Int32
        let slides: Bool
        /// Displays with a native fullscreen Space in front of their windows.
        let outOfSight: Set<UInt32>
        /// What windows have now, for those that the plan gives no size.
        let sizes: [UInt32: CGSize]
    }

    case wish(Wish)
    /// The app has taken the position of this request.
    case placed(Int)
    case ended(Int, WriteEnd, before: CGRect?)
    /// Nil for a window: not on screen, or gone. Windows that say nothing are missing. Nil for all: the list can't be used.
    case looked([UInt32: CGRect?]?, displays: [CGRect], at: Int)
    /// The app and its window that macOS says is in front. The window may be one that the engine doesn't have yet.
    case front(app: Int32?, window: UInt32?, byUser: Bool)
    /// A mouse button went down there. `isLate`: on a window that is on its way out.
    case pressed(window: UInt32?, app: Int32?, isLate: Bool)
    case button(isDown: Bool)
    /// Cmd went down, and none of our shortcuts followed.
    case commandKey
    case timer
    case displays([FakeMac.Display])
    case lock, wake, pause, resume, quit
    case opened(UInt32), closed(UInt32), left(UInt32, isFullscreen: Bool), back(UInt32)
    case tab(old: UInt32, new: UInt32)
    case cover(UInt32, number: Int, isUp: Bool), lifted(UInt32)
}

extension SwitchNews {
    /// For the trace.
    @MainActor var text: String {
        switch self {
            case .wish(let wish):
                let shown = wish.plan.displays.map { display in "\(display.workspace?.name ?? "-"): \((display.windows.map(\.window) + display.stays.map(\.window)).map { String($0.number) }.joined(separator: " "))" }
                return "wish \(wish.number)\(wish.isCommand ? " (command)" : ""): \(shown.joined(separator: ", ")), focus \(wish.focus)"
            case .looked(let windows, _, let at): return "looked at \(at) ms: \(windows.map { $0.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.map(FakeMac.text) ?? "gone")" }.joined(separator: ", ") } ?? "unusable")"
            default: return "\(self)"
        }
    }
}

enum SwitchOrder {
    /// `size` nil: it keeps its own.
    case ask(UInt32, CGPoint, CGSize?, number: Int, isParking: Bool)
    case focus(SwitchTarget)
    case dropFocus
    /// Nil: at everything on screen, and at all windows that the owner knows.
    case look(Set<UInt32>?)
    case refresh(follow: UInt32?)
    case wake(at: Int?)
    case cover(UInt32, number: Int), land(UInt32), cancelCover(UInt32)
}

/// An owner of the switch: a pure function behind a thin adapter. Times are milliseconds.
@MainActor
protocol SwitchBrain: AnyObject {
    var name: String { get }
    func step(_ news: SwitchNews, now: Int) -> [SwitchOrder]
    /// What the owner remembers of a window, for the next plan.
    func known(_ window: UInt32) -> FramePlan.Known?
    /// Where commands have to take it to be: home if it is hidden, the target of an open request, else where it was seen.
    func frame(of window: UInt32) -> CGRect?
    var windows: [UInt32] { get }
    /// Seen where it was last wanted.
    func hasArrived(_ window: UInt32) -> Bool
    /// The host ends a cover by itself. Otherwise the owner says when (`land`).
    var hostEndsCovers: Bool { get }
    /// What it still waits for.
    var waiting: [String] { get }
}

extension FramePlan.Shown {
    /// It has a place of its own in this plan. Otherwise the owner knows best where it was.
    fileprivate var isPlaced: Bool { source != .home && source != .ownPlace }
}

extension Window { var number: UInt32 { UInt32(windowId.rawId) } }

// MARK: - SwitchOwner (claude/3.0-owner)

@MainActor
final class BrainA: SwitchBrain {
    let name = "A"
    let hostEndsCovers = false
    private(set) var state: SwitchOwner.State
    /// Where the plan hides each window. The owner only says that it has to go.
    private var corners: [UInt32: CGPoint] = [:]
    /// The owner's homes only know the usable part of their display.
    private var fullFrames: [(display: SwitchOwner.Display, frame: CGRect)] = []
    private var parkings: Set<Int> = []

    init(_ displays: [FakeMac.Display], now: Int) {
        state = SwitchOwner.State(displays: displays.map { SwitchOwner.Display(id: $0.id, area: $0.area) }, now: now)
        note(displays)
    }

    func step(_ news: SwitchNews, now: Int) -> [SwitchOrder] {
        guard let event = event(news) else { return [] }
        let (state, actions) = SwitchOwner.step(state, event, now: now)
        self.state = state
        return actions.map(order)
    }

    private func note(_ displays: [FakeMac.Display]) {
        for display in displays {
            let known = SwitchOwner.Display(id: display.id, area: display.area)
            fullFrames.removeAll { $0.display == known }
            fullFrames.append((known, display.frame))
        }
    }

    private func event(_ news: SwitchNews) -> SwitchOwner.Event? {
        switch news {
            case .wish(let wish): return .wish(translated(wish))
            case .placed(let number): return .answered(number, .moved)
            case .ended(let number, let end, let before):
                let isParking = parkings.remove(number) != nil
                return switch end {
                    case .taken: .answered(number, isParking ? .parked(from: before) : .done)
                    case .replaced: nil
                    case .failed, .gone, .withdrawn: .answered(number, .failed)
                }
            case .looked(let windows, _, _): return .looked(windows)
            case .front(_, let window, _): return .front(window)
            case .pressed(let window, _, let isLate): return isLate ? nil : .chosen(window)
            case .button: return nil
            case .commandKey: return .chosen(nil)
            case .timer: return .timer
            case .displays(let displays):
                note(displays)
                return .displays(displays.map { SwitchOwner.Display(id: $0.id, area: $0.area) })
            case .lock: return .lock
            case .wake: return .wake
            case .pause: return .pause
            case .resume: return .resume
            case .quit: return .quit
            case .opened, .back: return .opened
            case .closed(let window): return .closed(window)
            case .left(let window, _): return .away(window)
            case .tab(let old, let new): return .tab(from: old, to: new)
            case .cover(let display, let number, let isUp): return .cover(display, number: number, isUp: isUp)
            case .lifted(let display): return .lifted(display)
        }
    }

    private func translated(_ wish: SwitchNews.Wish) -> SwitchOwner.Wish {
        var scenes: [UInt32: SwitchOwner.Scene] = [:]
        for display in wish.plan.displays {
            guard let workspace = display.workspace else { continue }
            let placed = display.windows.map { shown in
                let id = shown.window.number
                guard shown.isPlaced, let size = shown.size ?? wish.sizes[id] else { return SwitchOwner.Shown(window: id, app: shown.window.app.pid, place: .ownPlace) }
                return SwitchOwner.Shown(window: id, app: shown.window.app.pid, place: .frame(CGRect(origin: shown.topLeft.asCGPoint, size: size)))
            }
            let staying = display.stays.map { SwitchOwner.Shown(window: $0.window.number, app: $0.window.app.pid, place: .ownPlace) }
            scenes[display.id] = SwitchOwner.Scene(workspace: workspace.name, windows: placed + staying, isOutOfSight: wish.outOfSight.contains(display.id))
        }
        for hidden in wish.plan.hidden { corners[hidden.window.number] = hidden.topLeft.asCGPoint }
        let focus: SwitchOwner.Focus = if case .window(let id) = wish.focus { .window(id) } else { .desktop }
        return SwitchOwner.Wish(
            number: wish.number, scenes: scenes, hidden: Dictionary(wish.plan.hidden.map { ($0.window.number, $0.window.app.pid) }) { $1 },
            focus: wish.isCommand || wish.hasLostFocus ? focus : nil, slides: wish.slides,
        )
    }

    private func order(_ action: SwitchOwner.Action) -> SwitchOrder {
        switch action {
            case .ask(let window, let frame, let sizing, let number): return .ask(window, frame.origin, sizing ? frame.size : nil, number: number, isParking: false)
            case .park(let window, _, let number):
                parkings.insert(number)
                return .ask(window, corners[window] ?? .zero, nil, number: number, isParking: true)
            case .focus(.window(let window), _): return .focus(.window(window))
            case .focus(.desktop, _): return .focus(.desktop)
            case .dropFocus: return .dropFocus
            case .look: return .look(Set(state.windows.keys))
            case .refresh(let follow): return .refresh(follow: follow)
            case .wake(let time): return .wake(at: time)
            case .cover(let display, let number): return .cover(display, number: number)
            case .land(let display): return .land(display)
            case .cancelCover(let display): return .cancelCover(display)
        }
    }

    func known(_ window: UInt32) -> FramePlan.Known? {
        guard let known = state.windows[window] else { return nil }
        let home = known.home.flatMap { home in fullFrames.last { $0.display == home.display }.map { FramePlan.Home(Rect(home.frame), on: Rect($0.frame)) } }
        return FramePlan.Known(sight: known.isFromHome || known.goal == .hidden ? .returns : .stays, seen: known.seen.map { Rect($0) }, home: home)
    }

    func frame(of window: UInt32) -> CGRect? {
        guard let known = state.windows[window] else { return nil }
        if known.goal == .hidden || known.isFromHome, let home = known.home { return home.frame }
        if known.ask != nil, case .at(let frame) = known.goal { return frame }
        return known.seen
    }

    var windows: [UInt32] { state.windows.keys.sorted() }

    func hasArrived(_ window: UInt32) -> Bool { state.windows[window].map { $0.ask == nil && $0.reachedAt != nil } ?? false }

    var waiting: [String] {
        (state.timer.map { ["owner: a timer at \($0) ms"] } ?? [])
            + state.windows.sorted { $0.key < $1.key }.filter { $0.value.ask != nil }.map { "owner: an answer about window \($0.key)" }
            + (state.awaitsWish ? ["owner: a new wish"] : []) + state.stages.filter { $0.cover != nil }.map { "owner: a cover on display \($0.display.id)" }
    }
}

// MARK: - SwitchOwnerB (claude/3.0-owner-b)

@MainActor
final class BrainB: SwitchBrain {
    let name = "B"
    let hostEndsCovers = true
    private(set) var state = SwitchOwnerB.State()
    private var displays: [FakeMac.Display]
    /// Sizes that were asked for. The owner wants to hear of the size a window took only if it is another one.
    private var sizes: [Int: CGSize] = [:]

    init(_ displays: [FakeMac.Display]) { self.displays = displays }

    func step(_ news: SwitchNews, now: Int) -> [SwitchOrder] {
        guard let event = event(news) else { return [] }
        let (state, actions) = SwitchOwnerB.step(state, event, now: now)
        self.state = state
        return actions.map(order)
    }

    private func event(_ news: SwitchNews) -> SwitchOwnerB.Event? {
        switch news {
            case .wish(let wish): return .wish(translated(wish))
            case .placed(let number): return .answer(request: number, .placed)
            case .ended(let number, .taken(let frame), let before):
                let asked = sizes.removeValue(forKey: number)
                return .answer(request: number, .taken(size: asked.flatMap { asked in frame.flatMap { $0.size == asked ? nil : $0.size } }, before: before))
            case .ended(let number, _, _):
                sizes[number] = nil
                return .answer(request: number, .failed)
            case .looked(let windows, let frames, let at):
                // The list gives frames, and the owner wants to know whose
                var known: [UInt32: CGRect] = [:]
                for (index, frame) in frames.enumerated() { known[displays.first { $0.frame == frame }?.id ?? 1000 + UInt32(index)] = frame }
                return .reading(.init(windows: windows.map { Dictionary(uniqueKeysWithValues: $0.map { (Self.id($0), $1) }) }, displays: known, at: at))
            case .front(let app, let window, let byUser): return .front(.init(app: app ?? 0, window: window.map(Self.id)), byUser: byUser)
            case .pressed(let window?, let app?, _): return .click(.init(app: app, window: Self.id(window)))
            case .pressed: return nil
            case .button(let isDown): return .button(isDown: isDown)
            case .commandKey: return nil
            case .timer: return .timer
            case .displays(let displays):
                self.displays = displays
                return .displays(Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.frame) }))
            case .lock: return .lock
            case .wake: return .wake
            case .pause: return .pause
            case .resume: return .resume
            case .quit: return .quit
            case .opened(let window), .back(let window): return .opened(Self.id(window))
            case .closed(let window): return .closed(Self.id(window))
            case .left(let window, let isFullscreen): return isFullscreen ? .fullscreen(Self.id(window)) : .minimised(Self.id(window))
            case .tab(let old, let new): return .tab(from: Self.id(old), to: Self.id(new))
            case .cover(let display, let number, let isUp): return isUp ? .covered(display, number) : .plain(display, number)
            case .lifted(let display): return .lifted(display)
        }
    }

    private static func id(_ window: UInt32) -> OpaqueWindowId { OpaqueWindowId(UInt64(window)) }

    private func translated(_ wish: SwitchNews.Wish) -> SwitchOwnerB.Wish {
        typealias Spot = SwitchOwnerB.Spot
        var windows: [OpaqueWindowId: Spot] = [:]
        for display in wish.plan.displays {
            for shown in display.windows {
                windows[shown.window.windowId] = Spot(display: display.id, place: shown.isPlaced ? shown.topLeft.asCGPoint : nil, size: shown.isPlaced ? shown.size : nil)
            }
            for staying in display.stays { windows[staying.window.windowId] = Spot(display: display.id) }
        }
        for hidden in wish.plan.hidden {
            windows[hidden.window.windowId] = Spot(display: hidden.display, place: hidden.slot?.topLeftCorner.asCGPoint, size: hidden.size, parking: hidden.topLeft.asCGPoint)
        }
        let window: OpaqueWindowId? = if case .window(let id) = wish.focus { Self.id(id) } else { nil }
        return SwitchOwnerB.Wish(
            number: wish.number, isCommand: wish.isCommand,
            displays: wish.plan.displays.map { .init(id: $0.id, frame: $0.rect.cgRect, area: $0.visibleRect.cgRect, view: $0.workspace?.name ?? "", slides: wish.slides) },
            windows: windows, focus: .init(app: wish.focusApp, window: window),
        )
    }

    private func order(_ action: SwitchOwnerB.Action) -> SwitchOrder {
        switch action {
            case .ask(let ask), .park(let ask):
                sizes[ask.request] = ask.size
                let isParking = if case .park = action { true } else { false }
                return .ask(UInt32(ask.window.rawId), ask.origin, ask.size, number: ask.request, isParking: isParking)
            case .focus(let keys): return .focus(keys.window.map { .window(UInt32($0.rawId)) } ?? (keys.app == 0 ? .desktop : .app(keys.app)))
            case .read(let windows): return .look(windows.map { Set($0.map { UInt32($0.rawId) }) })
            case .refresh(let follow): return .refresh(follow: follow?.window.map { UInt32($0.rawId) })
            case .wake(let time): return .wake(at: time)
            case .beginCover(let display, let number): return .cover(display, number: number)
            case .cancelCover(let display): return .cancelCover(display)
        }
    }

    func known(_ window: UInt32) -> FramePlan.Known? {
        guard let known = state.windows[Self.id(window)] else { return nil }
        let isAway = known.isAway || known.spot?.isShown == false
        return FramePlan.Known(sight: isAway ? .returns : .stays, seen: known.seen?.frame.map { Rect($0) }, home: known.home.map { FramePlan.Home(Rect($0.frame), on: Rect($0.display)) })
    }

    func frame(of window: UInt32) -> CGRect? {
        guard let known = state.windows[Self.id(window)] else { return nil }
        if known.isAway || known.spot?.isShown == false, let home = known.home { return home.frame }
        if let request = known.request, request.arrivedAt == nil, !request.isParking { return request.asked }
        return known.seen?.frame
    }

    var windows: [UInt32] { state.windows.keys.map { UInt32($0.rawId) }.sorted() }

    func hasArrived(_ window: UInt32) -> Bool { state.windows[Self.id(window)].map(state.hasArrived) ?? false }

    var waiting: [String] {
        (state.timer.map { ["owner: a timer at \($0) ms"] } ?? []) + (state.isAtRest ? [] : ["owner: windows are not at rest"])
            + (state.isOutdated ? ["owner: a new wish"] : []) + state.desks.filter { $0.value.cover != nil }.map { "owner: a cover on display \($0.key)" }
    }
}
