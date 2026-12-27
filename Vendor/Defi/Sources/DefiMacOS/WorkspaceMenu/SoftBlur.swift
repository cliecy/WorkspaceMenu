import AppKit
import Synchronization

/// A short blur over a display while its windows change. The window server blurs whatever lies behind a window of ours,
/// so this takes no picture, needs no permission and lights no dot. Nothing waits for it: it only lies on top.
@MainActor public protocol SoftBlurring: AnyObject {
    /// Builds what it needs ahead of time, clear and empty. Does nothing if that stands already.
    func prepare()
    /// Takes everything away.
    func dismantle()
    /// Starts the blur, or keeps the one that is up. Nil: no blur, for example with "Reduce transparency". With `waits` its window
    /// comes in with `show`, or by itself after `SoftDriver.wait`.
    func press(_ display: CGDirectDisplayID, waits: Bool) -> Int?
    /// Bringing in the window holds the main thread for up to 10 ms. So whoever has something more urgent to send does that first.
    func show(_ display: CGDirectDisplayID)
    /// The windows are in place. Counts only for the newest press. Without it the blur goes by itself.
    func lift(_ display: CGDirectDisplayID, _ press: Int)
    func liftAll()
    /// Its own windows, which the engine must ignore.
    var overlayWindows: Set<CGWindowID> { get }
}

/// How thick the blur is at which time. Pure; seconds on any clock.
struct SoftMotion {
    static let rise = 0.06
    static let fall = 0.12
    /// Without a sight of the windows it goes this long after the last press.
    static let patience = 0.35

    private(set) var press = 0
    /// As if it had started to rise then.
    private var start = 0.0
    private var pressed = 0.0
    private var falling: (since: Double, from: Double)?
    private var isIdle = true

    /// It goes then, whether anybody asked or not.
    private var latest: Double { pressed + Self.patience }
    /// Nothing may be left on screen after this.
    var end: Double { latest + Self.fall }

    mutating func press(at now: Double) -> Int {
        step(at: now)
        press += 1
        pressed = now
        // While it is up, a press goes on from where it is: never thinner, never from the start.
        start = isIdle ? now : now - Self.rise * (1 - cbrt(1 - level(at: now)))
        falling = nil
        isIdle = false
        return press
    }

    mutating func lift(_ press: Int, at now: Double) {
        guard press == self.press, falling == nil, !isIdle else { return }
        falling = (now, risen(at: now))
    }

    /// It starts to go at `latest`, also when this is called late.
    mutating func step(at now: Double) {
        if falling == nil, !isIdle, now >= latest { lift(press, at: latest) }
        if isOver(at: now) { isIdle = true; falling = nil }
    }

    func isOver(at now: Double) -> Bool { isIdle || falling.map { now >= $0.since + Self.fall } == true }

    /// 0 to 1.
    func level(at now: Double) -> Double {
        if isIdle { return 0 }
        guard let falling else { return risen(at: now) }
        // Slow at both ends.
        let x = min(max((now - falling.since) / Self.fall, 0), 1)
        return falling.from * (1 - x * x * (3 - 2 * x))
    }

    /// Fast first: most of the thickness is there after a third of the time.
    private func risen(at now: Double) -> Double {
        let x = min(max((now - start) / Self.rise, 0), 1)
        return 1 - pow(1 - x, 3)
    }
}

/// What makes the blur on one display.
protocol SoftSurface: AnyObject, Sendable {
    /// Called on the driver's own queue.
    func set(_ level: Double)
    @MainActor func show()
    @MainActor func hide()
    /// From any thread, without the driver's queue and the main thread, for the case that one of them hangs.
    func hideNow()
    /// The level last put on screen is zero.
    var isClear: Bool { get }
}

/// Runs the blur of one display. Its clock is its own queue: a hanging main thread cannot keep the blur up.
final class SoftDriver: Sendable {
    private let state = Mutex(SoftMotion())
    private let surface: any SoftSurface
    private let now: @Sendable () -> Double
    private let runs: Bool
    static func rate(for maximum: Int) -> Int { min(120, max(30, maximum)) }
    let rate: Int
    private let queue = DispatchQueue(label: "local.cliecy.WorkspaceMenu.blur", qos: .userInteractive)
    private struct Timer: @unchecked Sendable { var source: (any DispatchSourceTimer)? }
    private let timer = Mutex(Timer())

    /// Without `runs`, tests call `step` and `rescue` themselves.
    init(_ surface: any SoftSurface, rate: Int = 120, now: @escaping @Sendable () -> Double = { CACurrentMediaTime() }, runs: Bool = true) {
        self.rate = Self.rate(for: rate)
        self.surface = surface
        self.now = now
        self.runs = runs
    }

    var isUp: Bool { let now = now(); return state.withLock { !$0.isOver(at: now) } || !surface.isClear }

    /// As long as most apps take to move their windows. Later the blur would come after what it lies over.
    static let wait = 0.02

    @MainActor func press(waits: Bool = false) -> Int {
        let now = now()
        let (press, end) = state.withLock { ($0.press(at: now), $0.end) }
        if runs {
            // Bringing in the window takes a moment, and what goes on beneath must not wait for that.
            if waits { DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait) { self.showIfUp(press) } } else { show() }
            run()
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + (end - now) + 0.3) { [weak self] in
                self?.rescue(press)
            }
        } else if !waits {
            showIfUp(press)
        }
        return press
    }

    @MainActor func show() {
        let press = state.withLock { $0.press }
        if runs { DispatchQueue.main.async { self.showIfUp(press) } } else { showIfUp(press) }
    }

    func lift(_ press: Int) { let now = now(); state.withLock { $0.lift(press, at: now) } }
    func lift() { let now = now(); state.withLock { $0.lift($0.press, at: now) } }

    /// Time is over for this press. Should anything still be up, it goes by the other path.
    func rescue(_ press: Int) {
        guard state.withLock({ $0.press == press }), !surface.isClear else { return }
        surface.hideNow()
        DispatchQueue.main.async { self.hideIfOver() }
    }

    /// One picture frame. True when it was the last.
    @discardableResult func step() -> Bool {
        let now = now()
        let (level, isOver) = state.withLock { state in
            state.step(at: now)
            return (state.level(at: now), state.isOver(at: now))
        }
        surface.set(level)
        if isOver { DispatchQueue.main.async { self.hideIfOver() } }
        return isOver
    }

    // A delayed show belongs to the switch that requested it. A later switch
    // may still be sending focus and must get its own waiting period.
    @MainActor func showIfUp(_ press: Int) {
        let now = now()
        if state.withLock({ $0.press == press && !$0.isOver(at: now) }) { surface.show() }
    }

    @MainActor private func hideIfOver() {
        let now = now()
        if state.withLock({ $0.isOver(at: now) }) { surface.hide() }
    }

    /// The panel has gone away. No delayed show may order it front again.
    @MainActor func dismantle() {
        state.withLock { $0 = SoftMotion() }
        timer.withLock { timer in
            timer.source?.cancel()
            timer.source = nil
        }
        surface.hide()
        // A tick already setting the radius finishes before this last clear.
        queue.async { [surface] in surface.set(0) }
    }

    private func run() {
        timer.withLock { timer in
            guard timer.source == nil else { return }
            let source = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            source.schedule(deadline: .now(), repeating: 1.0 / Double(rate), leeway: .nanoseconds(0))
            source.setEventHandler { [weak self] in self?.tick() }
            timer.source = source
            source.activate()
        }
    }

    private func tick() {
        guard step() else { return }
        timer.withLock { timer in
            // A press may have come since the step: then the clock goes on.
            let now = now()
            guard state.withLock({ $0.isOver(at: now) }) else { return }
            timer.source?.cancel()
            timer.source = nil
        }
    }
}

@MainActor public final class SoftBlur: SoftBlurring {
    public static let shared = SoftBlur()

    private struct Cover { let frame: CGRect, panel: NSPanel, driver: SoftDriver }
    private var covers: [CGDirectDisplayID: Cover] = [:]

    /// More see-through is not what somebody wants who asked for less of it.
    private var isPossible: Bool {
        SoftWindow.isPossible && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    public func prepare() {
        guard isPossible else { return dismantle() }
        var seen: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            else { continue }
            seen.insert(id)
            // The menu bar stays sharp.
            let frame = CGRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width,
                height: screen.visibleFrame.maxY - screen.frame.minY)
            // One that is up stays as it is.
            let rate = SoftDriver.rate(for: screen.maximumFramesPerSecond)
            if let cover = covers[id], (cover.frame == frame && cover.driver.rate == rate) || cover.driver.isUp { continue }
            remove(id)
            covers[id] = Self.cover(frame, rate: rate)
        }
        for id in covers.keys where !seen.contains(id) { remove(id) }
    }

    private static func cover(_ frame: CGRect, rate: Int) -> Cover {
        let panel = makeOverlayPanel(frame: frame, level: NSWindow.Level(rawValue: elevatedWindowDimLevel + 1),
            collectionBehavior: [.canJoinAllSpaces, .stationary, .ignoresCycle])
        panel.title = "WorkspaceMenu Blur"
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size)), root = CALayer()
        view.layer = root
        view.wantsLayer = true
        // As good as nothing, but not nothing: a window without any content may get no blur.
        root.backgroundColor = CGColor(gray: 0.5, alpha: 0.01)
        root.isHidden = true
        panel.contentView = view
        panel.orderFrontRegardless()
        ribbonProxyClearEventShape?(panel.windowNumber)
        let window = SoftWindow(root, panel)
        window.hide() // AppKit shows a new window's layer once by itself.
        return Cover(frame: frame, panel: panel, driver: SoftDriver(window, rate: rate))
    }

    public func dismantle() { for id in Array(covers.keys) { remove(id) } }

    private func remove(_ display: CGDirectDisplayID) { covers.removeValue(forKey: display)?.driver.dismantle() }

    public func press(_ display: CGDirectDisplayID, waits: Bool) -> Int? {
        prepare()
        return covers[display]?.driver.press(waits: waits)
    }

    public func show(_ display: CGDirectDisplayID) { covers[display]?.driver.show() }

    public func lift(_ display: CGDirectDisplayID, _ press: Int) { covers[display]?.driver.lift(press) }
    public func liftAll() { for cover in covers.values { cover.driver.lift() } }
    public var overlayWindows: Set<CGWindowID> { Set(covers.values.map { CGWindowID(max($0.panel.windowNumber, 0)) }) }
}

/// The real blur: a clear window over the display with the window server's blur behind it, which keeps the colours. It is
/// on screen only while there is a blur: one that stays gets in the way of screenshots, shared windows and full-screen video.
final class SoftWindow: SoftSurface {
    /// In points, at its thickest.
    static let radius = 40.0

    private struct Root: @unchecked Sendable { let layer: CALayer }
    private let root: Root
    @MainActor private let panel: NSPanel
    private let id: UInt32
    private let shown = Mutex(0.0)

    /// It only sends and waits for no answer.
    private static let setRadius: (@Sendable (UInt32, Int32) -> Void)? = {
        typealias Call = @convention(c) (Int32, UInt32, Int32) -> Int32
        guard let connection = SkyLight.mainConnectionID,
            let call: Call = SkyLight.symbol("SLSSetWindowBackgroundBlurRadius", "CGSSetWindowBackgroundBlurRadius")
        else { return nil }
        return { _ = call(connection(), $0, $1) }
    }()
    static var isPossible: Bool { setRadius != nil }

    @MainActor init(_ root: CALayer, _ panel: NSPanel) {
        self.root = Root(layer: root)
        self.panel = panel
        id = UInt32(max(panel.windowNumber, 0))
    }

    var isClear: Bool { shown.withLock { $0 == 0 } }

    func set(_ level: Double) {
        let radius = (level * Self.radius).rounded()
        shown.withLock { shown in
            guard shown != radius else { return }
            Self.setRadius?(id, Int32(radius))
            shown = radius
        }
    }

    @MainActor func show() {
        if !panel.isVisible {
            panel.orderFrontRegardless()
            // As the overlay does whenever it comes back: clicks go through it.
            ribbonProxyClearEventShape?(panel.windowNumber)
        }
        setHidden(false)
    }
    @MainActor func hide() {
        setHidden(true)
        panel.orderOut(nil)
    }

    func hideNow() {
        set(0)
        setHidden(true)
    }

    private func setHidden(_ hidden: Bool) {
        guard root.layer.isHidden != hidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.layer.isHidden = hidden
        CATransaction.commit()
        CATransaction.flush()
    }
}
