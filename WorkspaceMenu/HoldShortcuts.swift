import AppKit
import Carbon.HIToolbox
import Combine

// Hold a modifier (⌥ by default) and a panel shows what the shortcuts with it do; let go and it is gone.
// It only looks: passive event monitors, nothing swallowed or changed, no focus taken. `HoldHint` decides,
// `HoldShortcutsController` feeds it events and shows the panel, `ShortcutSheet` says what is on it.
//
// Another app may drop the keys of its own shortcut before any monitor sees them, the modifier's release included.
// So a listen-only tap (`HoldKeyTap`) runs while the modifier is down, ahead of the taps that are already there.

/// The modifiers to hold. Stored in AeroSpace's notation ("alt", "ctrl-alt"); anything unknown means Option.
struct HoldModifier: Hashable, Sendable {
    let rawValue: String

    static let option = HoldModifier(rawValue: "alt")!
    static let control = HoldModifier(rawValue: "ctrl")!
    static let command = HoldModifier(rawValue: "cmd")!

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "-").map(String.init)
        // Shift alone types capitals, so it only counts together with another modifier.
        guard parts.contains(where: { $0 != "shift" }), parts.allSatisfy({ Shortcut.aerospaceModifiers[$0] != nil }) else { return nil }
        self.rawValue = rawValue
    }

    init?(_ flags: NSEvent.ModifierFlags) {
        let parts = [("ctrl", NSEvent.ModifierFlags.control), ("alt", .option), ("shift", .shift), ("cmd", .command)]
        self.init(rawValue: parts.filter { flags.contains($0.1) }.map(\.0).joined(separator: "-"))
    }

    var flags: NSEvent.ModifierFlags {
        rawValue.split(separator: "-").reduce(into: []) { $0.formUnion(Shortcut.aerospaceModifiers[String($1)] ?? []) }
    }

    var symbols: String { Shortcut.symbols(flags) }

    var title: String {
        switch self {
        case .option: return "⌥ Option"
        case .control: return "⌃ Control"
        case .command: return "⌘ Command"
        default: return symbols
        }
    }

    /// The modifiers most shortcuts use, leaving out Shift, which usually marks a variant. Option wins a tie.
    static func mostUsed(_ shortcuts: [NSEvent.ModifierFlags]) -> HoldModifier? {
        var counts: [HoldModifier: Int] = [:]
        for flags in shortcuts {
            if let modifier = HoldModifier(flags.subtracting(.shift)) { counts[modifier, default: 0] += 1 }
        }
        return counts.max { a, b in
            (a.value, a.key == .option ? 1 : 0, b.key.rawValue) < (b.value, b.key == .option ? 1 : 0, a.key.rawValue)
        }?.key
    }
}

/// How long to hold before the panel shows.
enum HoldDelay: String, CaseIterable, Sendable {
    case short, normal, long

    var seconds: TimeInterval {
        switch self {
        case .short: return 0.3
        case .normal: return 0.5
        case .long: return 0.9
        }
    }

    var title: String {
        switch self {
        case .short: return tr("Short", "短")
        case .normal: return tr("Normal", "普通")
        case .long: return tr("Long", "长")
        }
    }
}

/// When the panel shows and hides. Pure: events in, one effect out.
struct HoldHint {
    enum Phase: Equatable {
        case idle
        /// Held, and nothing else has happened yet.
        case waiting
        case showing
        /// Something was pressed during this hold; nothing shows until the modifier is let go.
        case blocked
    }

    enum Effect: Equatable {
        case none
        /// (Re)start the delay.
        case wait
        /// Show the panel, or change what it shows. Nil lists every shortcut.
        case show(NSEvent.ModifierFlags?)
        /// Stop waiting, hide the panel.
        case end
    }

    static let modifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// The modifiers to hold, or nil while the setting is off.
    private(set) var trigger: NSEvent.ModifierFlags?
    private(set) var phase = Phase.idle
    private(set) var held: NSEvent.ModifierFlags = []
    /// A mouse button set to show the shortcuts is down.
    private(set) var mouse = false

    private var triggerHeld: Bool { trigger.map { held.isSuperset(of: $0) } ?? false }

    mutating func setTrigger(_ flags: NSEvent.ModifierFlags?) -> Effect {
        guard flags != trigger else { return .none }
        trigger = flags
        return mouse ? .none : reset()
    }

    /// `buttonDown`: a mouse button is held, as while dragging a window, so ⌥ belongs to that.
    mutating func flagsChanged(_ flags: NSEvent.ModifierFlags, buttonDown: Bool) -> Effect {
        let before = held
        held = flags.intersection(Self.modifiers)
        guard !mouse, trigger != nil else { return .none }
        guard triggerHeld else { return finish(.idle) }
        switch phase {
        case .idle:
            phase = buttonDown ? .blocked : .waiting
            return buttonDown ? .none : .wait
        case .waiting: return held == before ? .none : .wait
        case .showing: return held == before ? .none : .show(held)
        case .blocked: return .none
        }
    }

    /// A key, a mouse press, a drag or a scroll.
    mutating func input() -> Effect {
        phase == .idle ? .none : interrupt()
    }

    /// The delay passed. `flags` are the modifiers down right now, `interrupted` says that something was pressed
    /// since the hold began, `available` that there is something to show.
    mutating func delayPassed(flags: NSEvent.ModifierFlags, interrupted: Bool, available: Bool) -> Effect {
        guard phase == .waiting else { return .none }
        held = flags.intersection(Self.modifiers)
        guard triggerHeld else { return finish(.idle) }
        guard !interrupted, available else { return finish(.blocked) }
        phase = .showing
        return .show(held)
    }

    /// A regular look while the panel shows, for a release or a key press that never arrived: another app's global
    /// shortcut, secure input, the lock screen.
    mutating func check(flags: NSEvent.ModifierFlags, interrupted: Bool, mouseReleased: Bool = false) -> Effect {
        guard phase == .showing else { return .none }
        if mouse { return mouseReleased ? mouseUp() : interrupted ? interrupt() : .none }
        let before = held
        held = flags.intersection(Self.modifiers)
        guard triggerHeld else { return finish(.idle) }
        if interrupted { return finish(.blocked) }
        return held == before ? .none : .show(held)
    }

    mutating func mouseDown() -> Effect {
        mouse = true
        phase = .showing
        return .show(nil)
    }

    mutating func mouseUp() -> Effect {
        guard mouse else { return .none }
        mouse = false
        return finish(triggerHeld ? .blocked : .idle)
    }

    /// Something was pressed. A button's hold is over then, so nothing waits for its release, which may never arrive.
    private mutating func interrupt() -> Effect {
        guard mouse else { return finish(.blocked) }
        return mouseUp()
    }

    /// Sleep, screen lock, another user's session, or the setting changed.
    mutating func reset() -> Effect {
        mouse = false
        held = []
        return finish(.idle)
    }

    private mutating func finish(_ next: Phase) -> Effect {
        let active = phase == .waiting || phase == .showing
        phase = next
        return active ? .end : .none
    }
}

@MainActor
final class HoldShortcutsController {
    /// What the controller reads from the system, replaced in tests.
    struct System {
        var flags: () -> NSEvent.ModifierFlags = {
            NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        }
        /// The modifiers the hardware reports. Not those another program holds down, as remote control does.
        var hardwareFlags: () -> NSEvent.ModifierFlags = {
            NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.hidSystemState).rawValue))
        }
        /// Whether any key that isn't a modifier is down. `lastPress` misses a key another app dropped.
        var keyDown: () -> Bool = {
            // Key codes 54 to 63 are the modifiers, Caps Lock and fn.
            (CGKeyCode(0)..<128).contains { key in
                !(54...63).contains(key) && (CGEventSource.keyState(.hidSystemState, key: key)
                    || CGEventSource.keyState(.combinedSessionState, key: key))
            }
        }
        /// The clock of `NSEvent.timestamp`.
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        /// Listens to the keyboard ahead of other apps. Nil if macOS doesn't allow it.
        var tap: @MainActor (@escaping @MainActor (HoldKeyTap.Event) -> Void) -> HoldKeyTapping? = { HoldKeyTap($0) }
        var buttonsDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
        /// Whether the hardware reports this button down.
        var buttonDown: (MouseButton) -> Bool = { button in
            CGMouseButton(rawValue: UInt32(button.number)).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
        }
        /// When the last key or mouse button went down, on the clock of `NSEvent.timestamp`. It also knows of keys no
        /// monitor sees: global shortcuts and secure input.
        var lastPress: (_ mouse: Bool) -> TimeInterval = { mouse in
            var types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown]
            // The button that shows the panel is one of these.
            if !mouse { types.append(.otherMouseDown) }
            let ages = types.flatMap { type in
                [CGEventSourceStateID.combinedSessionState, .hidSystemState].map {
                    CGEventSource.secondsSinceLastEventType($0, eventType: type)
                }
            }
            return ProcessInfo.processInfo.systemUptime - (ages.min() ?? .infinity)
        }
        /// Watches events going to other apps and to this one. Neither kind can change or stop an event for others,
        /// and the local one hands every event on.
        var monitor: (NSEvent.EventTypeMask, @escaping @MainActor (NSEvent) -> Void) -> [Any] = { mask, handler in
            let everywhere = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in
                MainActor.assumeIsolated { handler(event) }
            }
            let here = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
                MainActor.assumeIsolated { handler(event) }
                return event
            }
            return [everywhere, here].compactMap { $0 }
        }
        var remove: (Any) -> Void = { NSEvent.removeMonitor($0) }
    }

    static let checkInterval: TimeInterval = 0.1
    /// A modifier we hear of later than this may have been released, or used, before the tap could listen.
    static let lateStart: TimeInterval = 0.1

    private let model: AppModel
    private let system: System
    private let panel: ShortcutSheetShowing
    private(set) var hint = HoldHint()
    /// The one monitor that runs while the setting is on: modifier changes.
    private(set) var monitors: [Any] = []
    /// Everything that runs only during a hold.
    private(set) var holdMonitors: [Any] = []
    private var delay: DispatchWorkItem?
    private var checks: Timer?
    private var hotkeys: EventHandlerRef?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var tap: HoldKeyTapping?
    private var began: TimeInterval = 0
    /// When the last modifier change we know of happened.
    private var changed: TimeInterval = 0
    /// The hardware reported the modifier down during this hold; software modifiers may never be reported.
    private var hardwareHeld = false
    /// A key was down when the hold began, so its release, or its being down, says nothing about this hold.
    private var keyWasDown = false
    /// The hold may have been over, or used for a shortcut, before the tap listened.
    private var startedLate = false
    /// The held mouse button, and whether the hardware reported it down; software buttons may never do.
    private var button: (MouseButton, seen: Bool)?
    private var settings: AnyCancellable?
    private var canRun = false

    init(model: AppModel, system: System = System(), panel: ShortcutSheetShowing? = nil) {
        self.model = model
        self.system = system
        self.panel = panel ?? ShortcutSheetPanel()
        settings = model.$holdShortcuts.combineLatest(model.$holdModifier).dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.apply() } }
        }
    }

    /// `canRun`: the window manager is running and Accessibility is allowed, so shortcuts and monitors work.
    func sync(canRun: Bool) {
        self.canRun = canRun
        apply()
    }

    private func apply() {
        let on = canRun && model.holdShortcuts
        if on, monitors.isEmpty {
            monitors = system.monitor(.flagsChanged) { [weak self] in self?.flagsChanged($0.modifierFlags, at: $0.timestamp) }
        } else if !on, !monitors.isEmpty {
            monitors.forEach(system.remove)
            monitors = []
        }
        perform(hint.setTrigger(on ? model.holdModifier.flags : nil))
        if !canRun { perform(hint.reset()) }
    }

    /// The shortcuts are on the screen.
    var isShowing: Bool { hint.phase == .showing }

    func stop() {
        sync(canRun: false)
    }

    /// The tap and the monitors both report a change, the tap first.
    func flagsChanged(_ flags: NSEvent.ModifierFlags, at time: TimeInterval) {
        let now = system.now()
        let time = time > 0 ? min(time, now) : now // Some posted events carry no time.
        guard time >= changed else { return } // The tap already told something newer.
        changed = time
        let starts = hint.phase == .idle
        if starts { began = time }
        let effect = hint.flagsChanged(flags, buttonDown: system.buttonsDown())
        if starts, hint.phase != .idle {
            listen()
            startedLate = tap != nil && now - time > Self.lateStart
        }
        perform(effect)
    }

    /// Watches the keyboard until the hold is over, also after a key hid the panel: the release may be dropped too.
    private func listen() {
        keyWasDown = system.keyDown()
        hardwareHeld = false
        startedLate = false
        _ = released // Notes whether the hardware reports the modifier.
        guard tap == nil else { return }
        tap = system.tap { [weak self] in self?.heard($0) }
    }

    func heard(_ event: HoldKeyTap.Event) {
        switch event {
        case .modifiers(let flags, let time): flagsChanged(flags, at: time)
        case .key(let down, let flags, let time):
            // A key without the modifier: its release got lost.
            if let flags, !hint.mouse, let trigger = hint.trigger, !flags.isSuperset(of: trigger) {
                return flagsChanged(flags, at: time)
            }
            if down || !keyWasDown { input() }
        case .lost: input()
        }
    }

    /// A mouse button set to "Show shortcuts while held" went down (its button) or up (nil).
    func mouse(_ pressed: MouseButton?) {
        guard let pressed else {
            button = nil
            return perform(hint.mouseUp())
        }
        guard canRun else { return }
        began = system.now()
        button = (pressed, system.buttonDown(pressed))
        listen()
        perform(hint.mouseDown())
    }

    func input() { perform(hint.input()) }

    private var interrupted: Bool {
        system.lastPress(hint.mouse) > began || !keyWasDown && system.keyDown() || startedLate || tap?.isListening == false
    }

    /// Whether the system or the hardware says that the modifier is up. Either may miss a release another app dropped.
    private var released: Bool {
        guard let trigger = hint.trigger else { return true }
        if system.hardwareFlags().isSuperset(of: trigger) {
            hardwareHeld = true
        } else if hardwareHeld {
            return true
        }
        return !system.flags().isSuperset(of: trigger)
    }

    /// The modifiers down right now. The tap knows best which; without it, the system's word has to do.
    private var flags: NSEvent.ModifierFlags {
        if released { return [] }
        return tap == nil ? system.flags() : hint.held
    }

    func delayPassed() {
        let flags = flags
        // Recording a shortcut needs the modifiers for itself.
        // Not over Settings while it waits for a gesture or a button with this modifier
        let available = !model.hotkeys.isSuspended && !model.recordingGesture && !model.recordingMouse && model.shortcutSheet(held: flags).hasShortcuts
        perform(hint.delayPassed(flags: flags, interrupted: interrupted, available: available))
    }

    func check() {
        let released = button.map { $0.seen && !system.buttonDown($0.0) } ?? false
        perform(hint.check(flags: flags, interrupted: interrupted, mouseReleased: released))
    }

    private func perform(_ effect: HoldHint.Effect) {
        switch effect {
        case .none: break
        case .wait:
            watch()
            delay?.cancel()
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.delayPassed() } }
            delay = work
            DispatchQueue.main.asyncAfter(deadline: .now() + model.holdDelay.seconds, execute: work)
        case .show(let held):
            watch()
            delay?.cancel()
            panel.show(model.shortcutSheet(held: held))
            guard checks == nil else { return }
            let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            timer.tolerance = Self.checkInterval / 4
            RunLoop.main.add(timer, forMode: .common)
            checks = timer
        case .end:
            delay?.cancel()
            delay = nil
            checks?.invalidate()
            checks = nil
            panel.hide()
            unwatch()
        }
        if hint.phase == .idle, let tap {
            self.tap = nil
            tap.stop()
        }
    }

    /// Watches keys, mouse and scrolling for the length of one hold.
    private func watch() {
        guard holdMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged,
                                           .rightMouseDragged, .scrollWheel, .systemDefined]
        holdMonitors = system.monitor(mask) { [weak self] event in
            if Self.counts(event) { self?.input() }
        }
        Self.hotkeyPressed = { [weak self] in self?.input() }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), holdHotkeyEvent, 1, &spec, nil, &hotkeys)
        let workspace = NSWorkspace.shared.notificationCenter
        let ends: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")),
        ]
        observers = ends.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.perform(self.hint.reset())
                }
            })
        }
    }

    private func unwatch() {
        holdMonitors.forEach(system.remove)
        holdMonitors = []
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        Self.hotkeyPressed = nil
        // Not from inside the handler: a shortcut that ends the hold is still on its way to the others.
        if let hotkeys { DispatchQueue.main.async { RemoveEventHandler(hotkeys) } }
        hotkeys = nil
    }

    /// Scrolling that only coasts after the fingers left, and system events that aren't media keys, aren't input.
    static func counts(_ event: NSEvent) -> Bool {
        switch event.type {
        case .scrollWheel: return event.momentumPhase.isEmpty
        case .systemDefined: return event.subtype.rawValue == 8
        default: return true
        }
    }

    /// This app's and the engine's shortcuts never reach an event monitor, so their events are watched here.
    fileprivate static var hotkeyPressed: (() -> Void)?
}

/// Sees a global shortcut of this process before its own handler, and always passes it on.
private func holdHotkeyEvent(_: EventHandlerCallRef?, _: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    MainActor.assumeIsolated { HoldShortcutsController.hotkeyPressed?() }
    return OSStatus(eventNotHandledErr)
}

@MainActor
protocol HoldKeyTapping: AnyObject {
    /// False once macOS turned it off, so events may be missing.
    var isListening: Bool { get }
    func stop()
}

/// Hears of the keyboard before other apps' taps can drop an event. Listen-only: it cannot change or stop one, and
/// it never looks at which key it was. Up to macOS 27.2 the permission to move windows covers it. From 27.3 on macOS is
/// reported to want Input Monitoring for it as well; without that there is no tap, and the monitors do the work.
@MainActor
final class HoldKeyTap: HoldKeyTapping {
    enum Event {
        case modifiers(NSEvent.ModifierFlags, at: TimeInterval)
        /// A key went down or up. `flags` are the modifiers with it, nil if a program posted it.
        case key(down: Bool, flags: NSEvent.ModifierFlags?, at: TimeInterval)
        /// macOS turned the tap off for a moment, so something may be missing.
        case lost
    }

    private let handler: @MainActor (Event) -> Void
    private var port: CFMachPort?

    init?(_ handler: @escaping @MainActor (Event) -> Void) {
        self.handler = handler
        // Creating one without this access could make macOS ask for it.
        guard CGPreflightListenEventAccess() else { return nil }
        let mask: CGEventMask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(0) { $0 | 1 << $1.rawValue }
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                let tap = Unmanaged<HoldKeyTap>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { tap.hear(type, event) }
            }
            return Unmanaged.passUnretained(event)
        }
        // At the head of the first place events pass; the header reserves it for root, so the session is the fallback.
        for place in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] where port == nil {
            port = CGEvent.tapCreate(tap: place, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                     callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let port, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    var isListening: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func stop() {
        guard let port else { return }
        self.port = nil
        // Also ends its run loop source.
        CFMachPortInvalidate(port)
    }

    private func hear(_ type: CGEventType, _ event: CGEvent) {
        guard let port else { return }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        // NSEvent's clock, which the monitors use as well.
        let time = NSEvent(cgEvent: event)?.timestamp ?? 0
        switch type {
        case .flagsChanged: handler(.modifiers(flags, at: time))
        case .keyDown, .keyUp:
            let hardware = event.getIntegerValueField(.eventSourceUnixProcessID) == 0
            handler(.key(down: type == .keyDown, flags: hardware ? flags : nil, at: time))
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            CGEvent.tapEnable(tap: port, enable: true)
            handler(.lost)
        default: break
        }
    }
}
