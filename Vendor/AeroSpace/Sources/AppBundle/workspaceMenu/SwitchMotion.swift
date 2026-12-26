import AppKit
import DefiMacOS

/// WorkspaceMenu: how a change of the workspace looks, and with pictures also a scrolling one that scrolls. Nil, as long
/// as nobody has chosen, is the same as `soft`: pictures of all windows are taken only for somebody who chose `slide`.
/// With `soft` they are taken of the windows of a row that scrolls, while it is in view and a gesture moves it.
public enum WorkspaceMenuSwitchStyle: String, CaseIterable, Sendable {
    /// Pictures of the windows slide. Needs the Screen Recording permission, which is never asked for here.
    case slide
    /// A short blur over the display while its windows change.
    case soft
    case off
}

@MainActor public func workspaceMenuSetSwitchStyle(_ style: WorkspaceMenuSwitchStyle?) { SwitchMotion.style = style }

/// WorkspaceMenu: everything to be seen between two workspaces: the sliding pictures (`SwitchCover`) or the blur
/// (`SwitchBlur`). `SwitchOwner` doesn't know the blur, which only lies on top of the plain order and holds nothing up.
///
/// For whoever runs the owner:
/// - Set `Wish.slides` to `slides`.
/// - Call `carryOut` once after every `SwitchOwner.step`, before its other actions. It does `cover`, `land` and
///   `cancelCover`.
/// - `tell` brings the answers. It is never called from inside `carryOut`.
/// - Call `dragBegan` when the user takes hold of a window.
/// - Leave out the windows in `overlayWindows` wherever windows are listed.
/// - Tests bring their own `host` and `blur`: the live ones put windows on screen.
@MainActor
final class SwitchMotion {
    static var style: WorkspaceMenuSwitchStyle? { didSet { current?.apply() } }
    private static weak var current: SwitchMotion?

    private let host: any MotionHosting
    private let blurring: any SoftBlurring
    private let cover: SwitchCover
    private let blur: SwitchBlur

    init(host: any MotionHosting = MotionHost.shared, blur: any SoftBlurring = SoftBlur.shared, world: @escaping () -> SwitchCover.World,
         isDragging: @escaping () -> Bool, tell: @escaping (SwitchOwner.Event) -> Void) {
        (self.host, blurring) = (host, blur)
        cover = SwitchCover(host: host, world: world, isDragging: isDragging, tell: tell, sleep: { await EngineTime.current.sleep(EngineTime.current.now() + $0) })
        self.blur = SwitchBlur(blur, isDragging: isDragging)
        cover.only = { [weak self] in Self.style == .slide ? nil : self?.row ?? [] }
        Self.current = self
        apply()
    }

    /// Pictures may cover a display that changes its workspace.
    var slides: Bool { Self.style == .slide && cover.canSlide }
    /// The fingers may move pictures of a row, also with the soft style. Everything else about that one stays as it is.
    var holdsRows: Bool { slides || holdsWithSoft && cover.canSlide }
    private var holdsWithSoft: Bool { swipesPictures && rowGestureIsOn && Self.style != .slide && Self.style != .off && !row.isEmpty && !Self.reducesMotion() }
    static func swipesChanged() { current?.apply() }

    /// The windows of the rows in view that scroll. With the soft style no other window may have a picture.
    private var row: Set<CGWindowID> = []
    private var isClosing = false

    private func follow(_ state: SwitchOwner.State) {
        let isOff = state.isPaused || state.hasQuit
        row = Set(isOff ? [] : state.stages.filter { !$0.isOutOfSight }.flatMap { $0.scene?.strip.map { Array($0.keys) } ?? [] })
        if Self.style == .slide || host.enabled == holdsWithSoft { return }
        if holdsWithSoft {
            host.enabled = true
            return cover.noteWindows()
        }
        // The pictures may still be on their way
        if isClosing { return }
        isClosing = true
        Task {
            repeat { await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(120)) } while host.isMoving
            isClosing = false
            if host.enabled, Self.style != .slide, !holdsWithSoft { host.enabled = false }
        }
    }

    /// The windows of a row that scrolls move there themselves: with the soft style, and with `slide` as long as there are no pictures.
    var glides: Bool { Self.style != .off && !slides && !Self.reducesMotion() }

    /// The user has asked macOS for less motion.
    static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var overlayWindows: Set<CGWindowID> { host.overlayWindows.union(blurring.overlayWindows) }

    func carryOut(_ actions: [SwitchOwner.Action], from before: SwitchOwner.State, to after: SwitchOwner.State) {
        follow(after)
        cover.carryOut(actions, from: before, to: after)
        if Self.style != .off { blur.follow(from: before, to: after) }
    }

    /// How far right of their places the pictures of a row that scrolls are drawn right now.
    func shift(on display: CGDirectDisplayID) async -> CGFloat? { await host.shift(on: display) }

    /// The same when the fingers got it. Nil: they don't have it, or not yet.
    func heldShift(on display: CGDirectDisplayID) -> CGFloat? { cover.shifts[display] }
    func travel(_ points: CGFloat, on display: CGDirectDisplayID, at time: TimeInterval) { cover.travel(points, on: display, at: time) }
    func letGo(_ display: CGDirectDisplayID, velocity: CGFloat) { cover.letGo(display, velocity: velocity) }
    func freshen(_ display: SwitchOwner.Display, _ state: SwitchOwner.State) { cover.freshen(display, state) }

    /// The new window has been asked to take the keys. Until then nothing may hold the main thread that can wait.
    static func focusWent() { current?.blur.focusWent() }

    func dragBegan() {
        cover.dragBegan()
        blur.end()
    }

    private func apply() {
        let isWanted = Self.style == .slide || holdsWithSoft
        if host.enabled != isWanted { host.enabled = isWanted }
        if isWanted { cover.noteWindows() }
        blur.end()
        // `slide` falls back on it without pictures. If only one of them is missing, `press` makes it
        if Self.style == .off || slides { blurring.dismantle() } else { blurring.prepare() }
    }
}

/// WorkspaceMenu: when the blur comes and goes. It only watches the owner.
@MainActor
final class SwitchBlur {
    private typealias DisplayId = SwitchOwner.DisplayId

    private let blur: any SoftBlurring
    private let isDragging: () -> Bool
    private var pressed: [DisplayId: Int] = [:]
    /// Its window comes in when the focus has gone out.
    private var waiting: Set<DisplayId> = []

    init(_ blur: any SoftBlurring, isDragging: @escaping () -> Bool) { (self.blur, self.isDragging) = (blur, isDragging) }

    func follow(from before: SwitchOwner.State, to after: SwitchOwner.State) {
        if after.isLocked || after.isPaused || after.hasQuit { return end() }
        let waits = after.focus.map { !$0.isConfirmed } ?? false
        for stage in after.stages {
            let display = stage.display.id
            if comes(before.stages.first { $0.display.id == display }, stage), !isDone(display, after), !isDragging(), let press = blur.press(display, waits: waits) {
                pressed[display] = press
                if waits { waiting.insert(display) }
            }
        }
        for (display, press) in pressed where hasArrived(display, after) {
            pressed[display] = nil
            blur.lift(display, press)
        }
    }

    func focusWent() {
        for display in waiting { blur.show(display) }
        waiting = []
    }

    func end() {
        waiting = []
        if pressed.isEmpty { return }
        pressed = [:]
        blur.liftAll()
    }

    /// The display changes its workspace, and no pictures cover that.
    private func comes(_ old: SwitchOwner.Stage?, _ new: SwitchOwner.Stage) -> Bool {
        guard new.cover == nil, !new.isOutOfSight, let old, let before = old.scene, let after = new.scene else { return false }
        if before.workspace != after.workspace { return true }
        // Asked for pictures, and there are none. A strip that scrolls just stands at its new place then
        guard let cover = old.cover, !cover.isScroll else { return false }
        return cover.phase == .asked || cover.phase == .changing
    }

    /// Nothing will change there, for example from one empty workspace to another.
    private func isDone(_ display: DisplayId, _ state: SwitchOwner.State) -> Bool {
        state.windows.values.allSatisfy { $0.display != display || isShown($0) && isGone($0, state) }
    }

    /// The new windows are seen at their places. The old ones go right after that, while the blur fades. On an empty
    /// workspace there is only their end to wait for.
    private func hasArrived(_ display: DisplayId, _ state: SwitchOwner.State) -> Bool {
        if state.stages.first(where: { $0.display.id == display })?.scene?.windows.isEmpty ?? true { return isDone(display, state) }
        return state.windows.values.allSatisfy { $0.display != display || isShown($0) }
    }

    /// Without an ask it is there, or the owner has given up on it.
    private func isShown(_ window: SwitchOwner.Window) -> Bool {
        guard case .at = window.goal, !window.isOffScreen, let ask = window.ask else { return true }
        return ask.goal == window.goal && ask.isSeen
    }

    private func isGone(_ window: SwitchOwner.Window, _ state: SwitchOwner.State) -> Bool {
        guard window.goal == .hidden, let seen = window.seen else { return true }
        // Nobody looks after it any more once the new windows are seen, so the app's word has to do
        if let ask = window.ask, ask.goal == .hidden, ask.hasMoved { return true }
        return state.stages.allSatisfy { !SwitchCover.shows(seen, on: $0.display.area) }
    }
}
