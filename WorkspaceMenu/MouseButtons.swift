import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Built-in mouse buttons using a native macOS CGEventTap. Works with any mouse out of the box — no Karabiner-Elements,
// VID/PID rules, or helper scripts. What the buttons do is in MouseBindings.swift.
//
// - Hold ⌘ while clicking -> Passes straight through to apps
// - While tiling is paused or offline -> Passes straight through untouched
//
// A press is either held back whole, with its movement and its release, or not at all, so no app ever sees half a click.
// One tap hears buttons go down and up while any has an action. A second one hears movement, and only while a button is held.

/// Pure decision logic for mouse button interception, testable without hardware events.
enum MouseSideButtons {
    static let middleButton = MouseButton.middle.number
    static let backButton = MouseButton.back.number
    static let forwardButton = MouseButton.forward.number

    /// Which of the user's rows answers a press, or nil to pass the click through.
    static func trigger(buttonNumber: Int64, bindings: MouseButtonBindings, modifiers: CGEventFlags, enabled: Bool) -> MouseTrigger? {
        guard enabled, !modifiers.contains(.maskCommand), let button = MouseButton(number: buttonNumber) else { return nil }
        return bindings.trigger(button, MouseModifiers(modifiers))
    }

    /// The action of a click, or nil to pass it through.
    static func action(
        buttonNumber: Int64,
        bindings: MouseButtonBindings,
        modifiers: CGEventFlags,
        enabled: Bool
    ) -> MouseButtonAction? {
        let action = trigger(buttonNumber: buttonNumber, bindings: bindings, modifiers: modifiers, enabled: enabled).map { bindings[MouseSlot($0)] }
        return action == .passThrough ? nil : action
    }

    static func action(
        buttonNumber: Int64,
        mode: MouseSideButtonsMode,
        modifiers: CGEventFlags,
        enabled: Bool
    ) -> MouseSideButtonAction? {
        guard let bindings = MouseButtonBindings.preset(mode) else { return nil }
        switch action(buttonNumber: buttonNumber, bindings: bindings, modifiers: modifiers, enabled: enabled) {
        case .previousWorkspace: return .previous
        case .nextWorkspace: return .next
        default: return nil
        }
    }
}

/// Whether there is a workspace to go back to. The built-in engine starts with WorkspaceMenu, so its history is what
/// the snapshots showed: once the focus moved to a second workspace there always is one.
struct WorkspaceHistory {
    private var focused: String?
    private(set) var canGoBack = false

    mutating func note(_ spaces: [Workspace]) {
        guard let name = spaces.first(where: \.focus)?.name else { return }
        if let focused, focused != name { canGoBack = true }
        focused = name
    }
}

// MARK: - The system

/// What a tap hears.
enum MouseTapEvents {
    /// Buttons going down and up, except left and right.
    case buttons
    /// Movement with one of them held.
    case drags
    /// The same, and left and right, which end a direction.
    case gesture

    var types: [CGEventType] {
        switch self {
        case .buttons: return [.otherMouseDown, .otherMouseUp]
        case .drags: return [.otherMouseDragged]
        case .gesture: return [.otherMouseDragged, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged]
        }
    }
}

/// Gets the clicks of all apps before they do, and can hold them back.
@MainActor
protocol MouseTap: AnyObject {
    var isEnabled: Bool { get }
    func enable()
    func stop()
    /// Lets an event that was held back go on, ahead of the one being handled. This tap doesn't hear it again.
    func post(_ event: CGEvent)
}

typealias MouseTapHandler = @MainActor (CGEventType, CGEvent) -> Unmanaged<CGEvent>?

private final class SessionMouseTap: MouseTap {
    private let handler: MouseTapHandler
    private var port: CFMachPort?
    /// Of the event being handled.
    private var proxy: CGEventTapProxy?

    /// Nil if macOS doesn't allow it.
    init?(_ events: MouseTapEvents, _ handler: @escaping MouseTapHandler) {
        self.handler = handler
        let mask: CGEventMask = events.types.reduce(0) { $0 | 1 << $1.rawValue }
        let callback: CGEventTapCallBack = { proxy, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<SessionMouseTap>.fromOpaque(info).takeUnretainedValue()
            return MainActor.assumeIsolated {
                // The handler can stop this tap, and nobody else keeps it.
                withExtendedLifetime(tap) {
                    tap.proxy = proxy
                    defer { tap.proxy = nil }
                    return tap.handler(type, event)
                }
            }
        }
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                 callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            stop()
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        enable()
    }

    var isEnabled: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    func enable() { if let port { CGEvent.tapEnable(tap: port, enable: true) } }
    func post(_ event: CGEvent) { if let proxy { event.tapPostEvent(proxy) } }

    func stop() {
        guard let port else { return }
        self.port = nil
        // Also ends its run loop source.
        CFMachPortInvalidate(port)
    }
}

/// Keeps the pointer where it is while the mouse moves.
@MainActor
protocol PointerHolding: AnyObject {
    func hold(at point: CGPoint)
    /// After each movement.
    func putBack()
    func release()
}

/// Holding back movement doesn't stop the pointer, so it is put back after every event. Nothing has to be undone for that:
/// if WorkspaceMenu ends in the middle, the pointer simply moves again.
@MainActor
final class PointerHolder: PointerHolding {
    private var point: CGPoint?
    private var isWaiting = false
    private let source = CGEventSource(stateID: .combinedSessionState)
    private var usual: CFTimeInterval?
    var warp: @MainActor (CGPoint) -> Void = { if !RealMac.isLeftAlone { _ = CGWarpMouseCursorPosition($0) } }
    var isOnDisplay: @MainActor (CGPoint) -> Bool = { point in
        var count: UInt32 = 0
        return CGGetDisplaysWithPoint(point, 0, nil, &count) == .success && count > 0
    }
    var pause: CFTimeInterval? { source?.localEventsSuppressionInterval }

    /// macOS ignores the mouse for this long after the pointer was put somewhere. With 0 it would run off between two events,
    /// and with the usual quarter of a second it would stick after the release.
    private static let pause: CFTimeInterval = 0.07

    func hold(at point: CGPoint) {
        if usual == nil { usual = source?.localEventsSuppressionInterval }
        source?.localEventsSuppressionInterval = Self.pause
        self.point = point
    }

    func putBack() {
        // It can take a moment, and the tap must not wait for it
        guard !isWaiting else { return }
        isWaiting = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isWaiting = false
                if let point = self.point { self.warp(point) }
            }
        }
    }

    func release() {
        guard let point else { return }
        self.point = nil
        source?.localEventsSuppressionInterval = 0
        // With its display gone, the pointer is where macOS has put it
        if isOnDisplay(point) { warp(point) }
        if let usual { source?.localEventsSuppressionInterval = usual }
        usual = nil
    }
}

/// Escape, and no other key, for as long as this exists. A global shortcut like those of the config: nobody listens to the
/// keyboard, and the app in front doesn't get this Escape.
@MainActor
final class EscapeKey {
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    fileprivate let pressed: @MainActor () -> Void
    fileprivate nonisolated static let signature: OSType = "WMms".utf16.reduce(0) { ($0 << 8) + OSType($1) }
    fileprivate static weak var current: EscapeKey?

    /// They may be held from the start or later. With ⌘ it is somebody else's.
    static let modifiers = (0..<8).map(MouseModifiers.init(rawValue:))

    init(_ pressed: @escaping @MainActor () -> Void) {
        self.pressed = pressed
        Self.current = self
        if RealMac.isLeftAlone { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), escapePressed, 1, &spec, nil, &handler)
        for (id, flags) in Self.modifiers.enumerated() {
            var ref: EventHotKeyRef?
            let carbon = Shortcut(keyCode: UInt32(kVK_Escape), modifiers: flags.flags).carbonModifiers
            RegisterEventHotKey(UInt32(kVK_Escape), carbon, EventHotKeyID(signature: Self.signature, id: UInt32(id + 1)),
                                GetEventDispatcherTarget(), 0, &ref)
            if let ref { refs.append(ref) }
        }
    }

    func stop() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        // Not from inside the handler
        if let handler { DispatchQueue.main.async { RemoveEventHandler(handler) } }
        handler = nil
    }
}

private func escapePressed(_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var key = EventHotKeyID()
    guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == EscapeKey.signature
    else { return OSStatus(eventNotHandledErr) }
    MainActor.assumeIsolated { EscapeKey.current?.pressed() }
    return noErr
}

/// A real key press for the app in front, or for macOS, with its modifiers going down before and up after it: the app switcher waits
/// for ⌘ to be let go, and remote desktops look only at the keys. All go out together, so nothing can stay down.
enum KeySender {
    /// Key code, flag, and the flag that says it is the left one.
    private static let modifiers: [(key: Int, flag: CGEventFlags, left: UInt64)] = [
        (kVK_Control, .maskControl, 0x1), (kVK_Option, .maskAlternate, 0x20), (kVK_Shift, .maskShift, 0x2), (kVK_Command, .maskCommand, 0x8),
    ]

    /// `held`: the modifiers that are really down. They stay down, so they are neither pressed nor let go.
    static func events(_ shortcut: Shortcut, held: CGEventFlags) -> [CGEvent] {
        // Its own source: modifiers held on the mouse's side don't mix in.
        let source = CGEventSource(stateID: .privateState)
        source?.localEventsSuppressionInterval = 0
        func event(_ key: Int, _ down: Bool, _ flags: CGEventFlags) -> CGEvent? {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = flags
            return event
        }
        let needed = modifiers.filter { flags(shortcut).contains($0.flag) && !held.contains($0.flag) }
        // Those held besides, as the modifier events of a keyboard would tell them
        let others = held.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand])
        func down(_ count: Int) -> CGEventFlags {
            needed.prefix(count).reduce(others) { $0.union($1.flag).union(CGEventFlags(rawValue: $1.left)) }
        }
        return (needed.indices.map { event(needed[$0].key, true, down($0 + 1)) }
            + [true, false].map { event(Int(shortcut.keyCode), $0, flags(shortcut)) }
            + needed.indices.reversed().map { event(needed[$0].key, false, down($0)) }).compactMap { $0 }
    }

    static func post(_ shortcut: Shortcut) {
        if RealMac.isLeftAlone { return }
        events(shortcut, held: CGEventSource.flagsState(.hidSystemState)).forEach { $0.post(tap: .cghidEventTap) }
    }

    /// On a real keyboard arrows, F-keys and their neighbours come with fn, and macOS looks for it in its own shortcuts, ⌃↑ for one.
    static func flags(_ shortcut: Shortcut) -> CGEventFlags {
        var flags = CGEventFlags(rawValue: UInt64(shortcut.flags.rawValue))
        let arrows = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
        let code = Int(shortcut.keyCode)
        if arrows.contains(code) { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        if Shortcut.functionKeys.contains(code) || [kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Help].contains(code) {
            flags.insert(.maskSecondaryFn)
        }
        return flags
    }
}

// MARK: - The controller

/// Listens globally for mouse buttons via a lightweight main-runloop CGEventTap.
/// Stops completely (zero overhead, zero hook) when no button has an action or Accessibility is missing.
@MainActor
final class MouseButtonsController {
    var resolveTarget: @MainActor (MouseSideButtonAction, CGPoint) -> SwitchTarget? = { _, _ in nil }
    var onSelect: @MainActor (SwitchTarget) -> Void = { _ in }
    /// Whether there is a last used workspace, and going back to it.
    var canGoBack: @MainActor () -> Bool = { false }
    var onGoBack: @MainActor () -> Void = {}
    /// Runs a shortcut action key, the same keys the keyboard shortcuts use.
    var onShortcut: @MainActor (String) -> Void = { _ in }
    /// Whether the config in use has these keys, and doing what they do.
    var canRun: @MainActor (ConfigChord) -> Bool = { _ in false }
    var onConfig: @MainActor (ConfigChord) -> Void = { _ in }
    var onCommand: @MainActor (DirectCommand) -> Void = { _ in }
    /// Presses keys for the app in front.
    var onPress: @MainActor (Shortcut) -> Void = { _ in }
    /// A button set to show the shortcuts went down, or up (nil).
    var onHold: @MainActor (MouseButton?) -> Void = { _ in }
    var onStateChange: @MainActor () -> Void = {}
    /// Whether an app has just let WorkspaceMenu in.
    var confirmAccess: @MainActor () async -> Bool = { await Permission.isConfirmed() }
    /// macOS stopped the tap, and no app lets WorkspaceMenu in.
    var onAccessLost: @MainActor () -> Void = {}
    /// The time until the apps are asked again.
    var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(2)) }
    /// Replaced in tests, which must not listen to the Mac's mouse, move its pointer or take its keys.
    var makeTap: @MainActor (MouseTapEvents, @escaping MouseTapHandler) -> (any MouseTap)? = { SessionMouseTap($0, $1) }
    var makePointer: @MainActor () -> any PointerHolding = { PointerHolder() }
    /// Calls back on Escape until what it returns is called.
    var watchEscape: @MainActor (@escaping @MainActor () -> Void) -> @MainActor () -> Void = { pressed in
        let key = EscapeKey(pressed)
        return { key.stop() }
    }
    /// Escape is free again. A key mode that began meanwhile couldn't take it.
    var onEscapeFree: @MainActor () -> Void = {}
    /// Whether an action is done again while the hand goes on.
    var repeats: @MainActor (MouseButtonAction) -> Bool = { _ in false }
    /// Whether the hardware says that this button is down. Software buttons may never be.
    var isDown: @MainActor (Int64) -> Bool = { number in
        CGMouseButton(rawValue: UInt32(number)).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
    }
    var now: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// Tells of display changes. Tests have their own, because every view of the app listens to the usual one.
    var displays = NotificationCenter.default

    private(set) var bindings: MouseButtonBindings = .workspaces
    private(set) var canIntercept = false
    private(set) var isRunning = false

    private var tap: (any MouseTap)?
    /// Hears movement while a button is held.
    private var holdTap: (tap: any MouseTap, events: MouseTapEvents)?
    /// macOS stopped the tap. Without the permission, a click that comes to it holds up all input until macOS does that, and
    /// macOS can go on saying that all is well. So no tap runs before an app has answered.
    private var isInDoubt = false
    private var question: Task<Void, Never>?

    /// A button whose press was held back. Its release is too.
    private struct Held {
        var since: TimeInterval
        var wasSeenDown = false
        var missed = 0
    }
    private var held: [Int64: Held] = [:]
    /// A button nobody waits for any more. Should its release come after all, it is held back too, because no app has seen the press.
    /// But not for ever: the release may be lost, and then the next one belongs to a press the app has seen.
    private struct Late {
        /// The hardware knows it. Once it is up, the release counts only until the next check.
        var isHardware: Bool
        var wasUp = false
        /// For a button only another program knows, if its next press may go unheard.
        var until: TimeInterval?
    }
    private var released: [Int64: Late] = [:]
    /// The button that shows the shortcuts.
    private var showing: MouseButton?

    /// A button with directions is down, and nothing has ended it.
    private struct Gesture {
        let button: MouseButton
        let trigger: MouseTrigger
        /// The press, for the app if it was only a normal click.
        let press: CGEvent
        var stroke: MouseStroke
        var movement: PointerMovement
        let pointer: any PointerHolding
        let stopEscape: @MainActor () -> Void
    }
    private var gesture: Gesture?
    private var checks: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    /// Keeps the tap aligned with the user's buttons, Accessibility permission, and live engine state.
    func sync(bindings: MouseButtonBindings, canIntercept: Bool, axTrusted: Bool = Permission.trusted) {
        if self.bindings != bindings || !canIntercept { interrupt() }
        self.bindings = bindings
        self.canIntercept = canIntercept
        if bindings.allPassThrough || !axTrusted {
            stop()
            return
        }
        turnOn()
    }

    func stop() {
        question?.cancel()
        question = nil
        turnOff()
    }

    private func turnOff() {
        tap?.stop()
        tap = nil
        interrupt()
        held.removeAll()
        limitReleased()
        listen()
        setRunning(false)
    }

    private func turnOn() {
        // macOS has stopped it, and the message about that is still on its way
        if tap?.isEnabled == false { isInDoubt = true }
        isInDoubt ? askApps() : run()
    }

    private func run() {
        if let tap {
            tap.enable()
        } else {
            tap = makeTap(.buttons, handler)
        }
        setRunning(tap != nil)
    }

    private var handler: MouseTapHandler {
        { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            return handle(type: type, event: event)
        }
    }

    /// Until one answers, or until `stop`, which follows if the permission is gone.
    private func askApps() {
        guard question == nil else { return }
        question = Task { @MainActor [weak self, confirmAccess, pause] in
            while !Task.isCancelled {
                let isAllowed = await confirmAccess()
                guard let self, !Task.isCancelled else { return }
                if isAllowed {
                    question = nil
                    isInDoubt = false
                    return run()
                }
                turnOff()
                onAccessLost()
                await pause()
            }
        }
    }

    private func setRunning(_ value: Bool) {
        if isRunning == value { return }
        isRunning = value
        onStateChange()
    }

    // MARK: While a button is held

    /// Ends what a held button is doing, without doing anything: a lock, sleep, a pause, Escape, another button. The release is
    /// still held back, because no app has seen the press.
    func interrupt() {
        endGesture()
        hideShortcuts()
    }

    private func endGesture() {
        guard let gesture else { return }
        self.gesture = nil
        gesture.stopEscape()
        gesture.pointer.release()
        later { $0.onEscapeFree() }
    }

    private func hideShortcuts() {
        guard showing != nil else { return }
        showing = nil
        later { $0.onHold(nil) }
    }

    /// The tap must return at once and never stall input.
    private func later(_ body: @escaping @MainActor (MouseButtonsController) -> Void) {
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if let self { body(self) } } }
    }

    /// Starts and stops what runs only while a button is held.
    private func listen() {
        let isWaiting = !held.isEmpty || released.values.contains { $0.isHardware || $0.until != nil }
        if !isWaiting {
            checks?.invalidate()
            checks = nil
        } else if checks == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            RunLoop.main.add(timer, forMode: .common)
            checks = timer
        }
        // Left and right that ended a direction are held back until they are up
        let events: MouseTapEvents? = tap == nil || held.isEmpty ? nil
            : gesture != nil || held.keys.contains { $0 < 2 } ? .gesture : .drags
        guard holdTap?.events != events else { return }
        holdTap?.tap.stop()
        holdTap = events.flatMap { events in makeTap(events, handler).map { ($0, events) } }
        if events == nil {
            for (center, observer) in observers { center.removeObserver(observer) }
            observers = []
        } else if observers.isEmpty {
            let workspace = NSWorkspace.shared.notificationCenter
            let ends: [(NotificationCenter, Notification.Name)] = [
                (workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
                (workspace, NSWorkspace.sessionDidResignActiveNotification),
                (DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")),
                // The place the pointer is held at may be gone
                (displays, NSApplication.didChangeScreenParametersNotification),
            ]
            observers = ends.map { center, name in
                (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.interrupt() }
                })
            }
        }
    }

    /// A release can get lost: behind the lock screen, or in another app's tap. Then nothing stays held here either.
    func check() {
        forget()
        for number in held.keys {
            guard var item = held[number] else { continue }
            if isDown(number) {
                item.wasSeenDown = true
                item.missed = 0
            } else {
                item.missed += 1
            }
            held[number] = item
            if item.wasSeenDown {
                // Twice, because the release may be on its way to the tap
                guard item.missed > 1 else { continue }
                if gesture?.button.number == number || showing?.number == number { interrupt() }
            } else {
                // Another program holds it, which nobody can check. Only the pointer mustn't be kept for ever.
                guard now() - item.since > 10 else { continue }
                if gesture?.button.number == number { endGesture() }
                if showing?.number == number { continue }
            }
            held[number] = nil
            giveUp(number, isHardware: item.wasSeenDown, wasUp: item.wasSeenDown)
        }
        listen()
    }

    private func giveUp(_ number: Int64, isHardware: Bool, wasUp: Bool) {
        // Presses of left and right are heard only during a direction
        released[number] = Late(isHardware: isHardware, wasUp: wasUp, until: number < 2 ? now() + 2 : nil)
    }

    /// Late releases that can't come any more.
    private func forget() {
        for (number, late) in released {
            if late.isHardware {
                // Down again after it was up is a press nobody has heard
                if late.wasUp { released[number] = nil } else if !isDown(number) { released[number]?.wasUp = true }
            } else if let until = late.until, now() > until {
                released[number] = nil
            }
        }
    }

    /// The tap hears nothing for a while, so any button can be pressed again unheard.
    private func limitReleased() {
        for number in released.keys where released[number]?.until == nil { released[number]?.until = now() + 2 }
    }

    private func hold(_ number: Int64) {
        held[number] = Held(since: now(), wasSeenDown: isDown(number))
        listen()
    }

    /// Whether the button of the gesture is really still down, as far as anybody can tell.
    private var isGestureAlive: Bool {
        guard let gesture, let item = held[gesture.button.number] else { return false }
        return !item.wasSeenDown || isDown(gesture.button.number)
    }

    /// `move-mouse` in the config moved the pointer. It stays there.
    func pointerMoved(to point: CGPoint) {
        gesture?.movement.rest = point
        gesture?.pointer.hold(at: point)
    }

    // MARK: Actions

    /// What to run, or nil if the action can do nothing now.
    private func resolve(_ action: MouseButtonAction, at location: CGPoint) -> (@MainActor (MouseButtonsController) -> Void)? {
        switch action {
        case .previousWorkspace, .nextWorkspace:
            // With fewer than two occupied workspaces on this display, the click goes to the app.
            guard let target = resolveTarget(action == .previousWorkspace ? .previous : .next, location) else { return nil }
            return { $0.onSelect(target) }
        case .lastWorkspace:
            // With no workspace to go back to, the click goes to the app.
            guard canGoBack() else { return nil }
            return { $0.onGoBack() }
        case .shortcut(let key):
            return { $0.onShortcut(key) }
        case .config(let chord):
            guard canRun(chord) else { return nil }
            return { $0.onConfig(chord) }
        case .command(let id):
            guard let command = DirectCommand[id] else { return nil }
            return { $0.onCommand(command) }
        case .press(let shortcut):
            return { $0.onPress(shortcut) }
        case .passThrough, .holdShortcuts, .followRow, .scrollRow:
            return nil
        }
    }

    /// Runs an action for a trackpad gesture, as a button would.
    func run(_ action: MouseButtonAction, at location: CGPoint) {
        if let body = resolve(action, at: location) { later(body) }
    }

    private func show(_ button: MouseButton) {
        showing = button
        later { $0.onHold(button) }
    }

    // MARK: Events

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            interrupt()
            for (number, item) in held { giveUp(number, isHardware: item.wasSeenDown || isDown(number), wasUp: false) }
            // Or it was only the one for movement
            if tap?.isEnabled != true { limitReleased() }
            held.removeAll()
            listen()
            isInDoubt = true
            askApps()
            return pass
        case .otherMouseDown, .leftMouseDown, .rightMouseDown:
            return pressed(event) ? nil : pass
        case .otherMouseUp, .leftMouseUp, .rightMouseUp:
            return released(event) ? nil : pass
        case .otherMouseDragged, .leftMouseDragged, .rightMouseDragged:
            let number = event.getIntegerValueField(.mouseEventButtonNumber)
            if gesture?.button.number == number { moved(event) }
            return held[number] == nil ? pass : nil
        default:
            return pass
        }
    }

    /// Whether the press is held back.
    private func pressed(_ event: CGEvent) -> Bool {
        let number = event.getIntegerValueField(.mouseEventButtonNumber)
        forget()
        // An earlier release got lost. If this press goes to the app, its release must too.
        held[number] = nil
        released[number] = nil
        if let current = gesture {
            let isSecond = current.button.number != number && isGestureAlive
            interrupt()
            if isSecond {
                hold(number)
                return true
            }
        }
        defer { listen() }
        guard let button = MouseButton(number: number),
              let trigger = MouseSideButtons.trigger(buttonNumber: number, bindings: bindings, modifiers: event.flags, enabled: canIntercept)
        else { return false }
        let click = bindings[MouseSlot(trigger)]
        if hasDirections(trigger), let press = event.copy() {
            let pointer = makePointer()
            pointer.hold(at: event.location)
            gesture = Gesture(button: button, trigger: trigger, press: press, stroke: MouseStroke(at: now()), movement: PointerMovement(rest: event.location), pointer: pointer,
                              stopEscape: watchEscape { [weak self] in self?.interrupt() })
            if click == .holdShortcuts { show(button) }
        } else if click == .holdShortcuts {
            show(button)
        } else {
            guard let run = resolve(click, at: event.location) else { return false }
            later(run)
        }
        hold(number)
        return true
    }

    /// Whether any direction does something now. If none does, the button is as if it had no directions.
    private func hasDirections(_ trigger: MouseTrigger) -> Bool {
        MouseDirection.allCases.contains { direction in
            switch bindings[MouseSlot(trigger, direction)] {
            case .passThrough, .holdShortcuts, .followRow, .scrollRow: return false
            case .config(let chord): return canRun(chord)
            default: return true
            }
        }
    }

    private func moved(_ event: CGEvent) {
        guard var current = gesture else { return }
        let delta = CGVector(dx: Double(event.getIntegerValueField(.mouseEventDeltaX)), dy: Double(event.getIntegerValueField(.mouseEventDeltaY)))
        let move = current.movement.move(delta, at: event.location)
        let isFirst = current.stroke.direction == nil, direction = current.stroke.move(move.dx, move.dy, at: now())
        gesture = current
        current.pointer.putBack()
        guard let direction else { return }
        hideShortcuts()
        let action = bindings[MouseSlot(current.trigger, direction)]
        guard isFirst || repeats(action) else { return }
        if let run = resolve(action, at: current.movement.rest) { later(run) }
    }

    /// Whether the release is held back.
    private func released(_ event: CGEvent) -> Bool {
        let number = event.getIntegerValueField(.mouseEventButtonNumber)
        defer { listen() }
        let isLate = released.removeValue(forKey: number) != nil, wasHeld = held.removeValue(forKey: number) != nil || isLate
        // After its own, which comes just as the hardware says that it is up
        forget()
        if showing?.number == number, gesture == nil { hideShortcuts() }
        guard let current = gesture, current.button.number == number else { return wasHeld }
        interrupt()
        let click = bindings[MouseSlot(current.trigger)]
        guard current.stroke.isClick(at: now()), click != .holdShortcuts else { return true }
        if let run = resolve(click, at: current.press.location) {
            later(run)
            return true
        }
        // A normal click after all: the app gets the press now, and the release right after it.
        guard let tap else { return true }
        event.location = current.press.location
        tap.post(current.press)
        return false
    }
}
