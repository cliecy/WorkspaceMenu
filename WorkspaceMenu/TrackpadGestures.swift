import AppKit

// Listens to the fingers on the trackpad and runs what the user has chosen. It only listens: apps and macOS get every
// gesture as always. The tap exists only while a gesture has an action, or while Settings waits for one.

/// Where the fingers are in a row that scrolls.
enum RowPan { case began, changed, ended, cancelled }

enum RowPanAnswer {
    /// The row is with the fingers.
    case taken
    /// There is a row, but not now, or not any more.
    case busy
    case noRow
}

@MainActor
final class TrackpadGesturesController {
    /// Runs an action for the pointer at this place, in the coordinates of CGEvent.
    var run: @MainActor (MouseButtonAction, CGPoint) -> Void = { _, _ in }
    /// Whether an action is done again while the swipe goes on.
    var repeats: @MainActor (MouseButtonAction) -> Bool = { _ in false }
    /// Moves the scrolling row under the pointer: points since it began, to the right positive, and points per second.
    var pan: @MainActor (RowPan, CGFloat, CGFloat, CGPoint) -> RowPanAnswer = { _, _, _, _ in .noRow }
    /// Why a swipe is not passed on, for the switch log of test builds. Nothing of the fingers.
    var note: @MainActor (String) -> Void = { _ in }
    /// Three fingers are down that may do something with the modifiers held, so this is no waiting for the shortcuts.
    var onFingers: @MainActor () -> Void = {}
    /// Three fingers have come down at this place and may be about to move the row there.
    var onRowNear: @MainActor (CGPoint) -> Void = { _ in }
    /// When the fingers were where the last call of `pan` says, in seconds since the Mac started.
    var eventTime: TimeInterval { lastEvent.time }
    var onStateChange: @MainActor () -> Void = {}
    /// The panel is open, or the screen is locked.
    var isBlocked: @MainActor () -> Bool = { false }
    /// The shortcuts are shown. A gesture with a modifier still counts, because the modifier shows them.
    var isShowingShortcuts: @MainActor () -> Bool = { false }

    /// Replaced in tests, which must not listen to the Mac's trackpad.
    var makeTap: @MainActor (_ heard: @escaping GestureHandler, _ lost: @escaping @MainActor () -> Void) -> (any GestureListening)? = { heard, lost in
        PlayedGestures.file.map { PlayedGestures($0, heard) } ?? GestureTap(heard, lost: lost)
    }
    /// The left button is down: a window or a selection is in the hand, perhaps with these very fingers.
    var isDragging: @MainActor () -> Bool = { CGEventSource.buttonState(.combinedSessionState, button: .left) }
    var flags: @MainActor () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) }
    var pointer: @MainActor () -> CGPoint = { CGEvent(source: nil)?.location ?? .zero }
    var displayWidth: @MainActor (CGPoint) -> CGFloat = { TrackpadGesturesController.width(of: $0) }
    var now: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The gesture Settings has waited for.
    var onRecord: @MainActor (TrackpadGesture) -> Void = { _ in }

    /// Tells of display changes. Tests have their own, because every view of the app listens to the usual one.
    var displays = NotificationCenter.default

    private var bindings = TrackpadBindings.off
    private var canRun = false
    /// Settings waits for a gesture.
    private var isRecording = false
    private var tap: (any GestureListening)?
    /// One for each trackpad with fingers on it.
    private var swipes: [AnyHashable: TrackpadSwipe] = [:]
    /// The trackpad whose swipe is under way. Meanwhile another one does nothing.
    private var owner: AnyHashable?
    /// The row that a swipe moves.
    private enum Row {
        case none
        /// It is there, but still busy, after a switch for example. It is asked again as the fingers move on.
        case awaited(pointer: CGPoint)
        /// `start`: the fingers' way when it was taken.
        case held(width: CGFloat, pointer: CGPoint, start: CGFloat)
        /// Something else has it, such as a shortcut or a window in the hand. The rest of the swipe does nothing.
        case lost
    }
    private var row = Row.none
    /// The fingers' way when they were heard last.
    private var way: CGFloat = 0
    /// What the swipe has done, to do it again.
    private var repeated: MouseButtonAction?
    /// When the trackpad that swipes was heard last, on this clock and on that of its events. Another one says nothing about it.
    private var lastEvent: (heard: TimeInterval, time: TimeInterval) = (0, 0)
    private var watch: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private(set) var isRunning = false
    /// macOS doesn't let WorkspaceMenu listen.
    private(set) var isRefused = false

    func sync(bindings: TrackpadBindings, canRun: Bool, axTrusted: Bool, isRecording: Bool) {
        if self.bindings != bindings || self.canRun != canRun || self.isRecording != isRecording { interrupt() }
        self.bindings = bindings
        self.canRun = canRun
        self.isRecording = isRecording
        let isOn = axTrusted && (isRecording || canRun && bindings.hasActions), before = (isRunning, isRefused)
        if isOn, tap == nil { start() }
        if !isOn, tap != nil { stop() }
        isRefused = isOn && !isRunning
        if before != (isRunning, isRefused) { onStateChange() }
    }

    func stop() {
        // The swipes stay, given up: with a short pause, their fingers may still be down when the next tap starts
        interrupt()
        tap?.stop()
        tap = nil
        isRunning = false
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }

    private func start() {
        tap = makeTap({ [weak self] in self?.touched($0, on: $1, at: $2) }, { [weak self] in self?.lost() })
        isRunning = tap != nil
        guard tap != nil else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let ends: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")),
            (displays, NSApplication.didChangeScreenParametersNotification),
        ]
        observers = ends.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interrupt() }
            })
        }
    }

    /// Ends what the fingers are doing: sleep, a lock, a pause or another setting. They may still be down; what is left of the
    /// gesture does nothing.
    func interrupt() { giveUp(.cancelled) }

    /// Nobody knows what the fingers do now, because macOS switched the tap off or a lift got lost. The row stays where they had it.
    private func lost() { giveUp(.ended) }

    private func giveUp(_ end: RowPan) {
        for key in swipes.keys { swipes[key]?.giveUp() }
        letGo(end)
        finish()
    }

    /// Lets go of the row, at the place where the fingers had it.
    private func letGo(_ end: RowPan, velocity: CGFloat = 0) {
        if case .held(let width, let pointer, let start) = row { _ = pan(end, end == .cancelled ? 0 : (way - start) * width, velocity * width, pointer) }
        row = .lost
    }

    /// No swipe is under way.
    private func finish() {
        owner = nil
        repeated = nil
        watch?.invalidate()
        watch = nil
    }

    private func touched(_ fingers: [TrackpadSwipe.Finger], on trackpad: AnyHashable, at time: TimeInterval) {
        if owner == nil || owner == trackpad { lastEvent = (now(), time) }
        var swipe = swipes[trackpad] ?? TrackpadSwipe()
        take(swipe.update(fingers, at: time), of: &swipe, on: trackpad)
    }

    private func take(_ events: [TrackpadSwipe.Event], of swipe: inout TrackpadSwipe, on trackpad: AnyHashable) {
        if swipe.isSwiping, let owner, owner != trackpad {
            note("not begun: another trackpad's swipe is under way")
            swipe.giveUp()
        }
        swipes[trackpad] = swipe.isEmpty ? nil : swipe
        guard owner == nil || owner == trackpad else { return }
        if swipe.isSwiping, owner == nil {
            owner = trackpad
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            RunLoop.main.add(timer, forMode: .common)
            watch = timer
        }
        for event in events { handle(event) }
        if swipes[trackpad]?.isSwiping != true, owner == trackpad { finish() }
    }

    /// Fingers that lie still say nothing. So time tells when a swipe has lost too many of them, or all: a lift can get lost, and then
    /// the row must not hang between two places. Before the engine gives up by itself (`PanLimit.silence`).
    func check() {
        guard let owner, var swipe = swipes[owner] else { return }
        let silence = now() - lastEvent.heard
        if silence > 8 { return lost() }
        take(swipe.tick(at: lastEvent.time + silence), of: &swipe, on: owner)
    }

    private func handle(_ event: TrackpadSwipe.Event) {
        switch event {
        case .gathered:
            if !isRecording, mayAct() { onFingers() }
            if !isRecording, !isDragging(), mayMoveRow() { onRowNear(pointer()) }
        case .began(let fingers, let direction):
            letGo(.cancelled)
            (row, way, repeated) = (.none, 0, nil)
            guard !isRecording else { return }
            if isDragging() {
                note("not begun: the left button is down")
                return row = .lost
            }
            if direction == .left || direction == .right, let reason = whyNothing(fingers, direction) { note("not begun: \(reason)") }
            guard let (gesture, action) = found(fingers, direction), gesture.isHorizontal, action == .followRow || action == .scrollRow else { return }
            ask(at: pointer())
        case .moved(let distance, let velocity):
            way = distance
            // macOS drags with three fingers too, if the user has switched that on. The button goes down a moment after they set off.
            if isDragging() {
                if case .held = row { note("cancelled: the left button went down") }
                return letGo(.cancelled)
            }
            switch row {
            case .none, .lost: break
            case .awaited(let pointer): ask(at: pointer)
            case .held(let width, let pointer, let start):
                if pan(.changed, (distance - start) * width, velocity * width, pointer) != .taken { row = .lost }
            }
        case .counted(let fingers, let direction):
            guard case .none = row else { return }
            done(fingers, direction)
        case .again:
            guard case .none = row, let repeated, repeats(repeated), !isBlocked() else { return }
            run(repeated, pointer())
        case .ended(let distance, let velocity):
            way = distance
            letGo(.ended, velocity: velocity)
        case .cancelled:
            letGo(.cancelled)
        case .tap(let fingers):
            if !isDragging() { done(fingers, nil) }
        }
    }

    /// Takes the row under the pointer, if there is one.
    private func ask(at pointer: CGPoint) {
        switch pan(.began, 0, 0, pointer) {
        case .taken: row = .held(width: displayWidth(pointer) * 1.5, pointer: pointer, start: way)
        case .busy: row = .awaited(pointer: pointer)
        // Where there was one a moment ago, the swipe was meant for it
        case .noRow: if case .awaited = row { row = .lost }
        }
    }

    /// Whether fingers that have just come down may do something with the modifiers held now.
    private func mayAct() -> Bool {
        let flags = flags(), modifiers = MouseModifiers(flags)
        guard canRun, !flags.contains(.maskCommand), !modifiers.isEmpty, !isBlocked() else { return false }
        let isShowing = isShowingShortcuts()
        return bindings.gestures.contains { gesture in
            let held = TrackpadGesture(fingers: gesture.fingers, direction: gesture.direction, modifiers: modifiers)
            return bindings.action(held) != .passThrough && (bindings.has(held) || !isShowing)
        }
    }

    private func mayMoveRow() -> Bool {
        (3 ... 4).contains { fingers in
            [MouseDirection.left, .right].contains { direction in found(fingers, direction).map { $0.1 == .followRow || $0.1 == .scrollRow } ?? false }
        }
    }

    /// Whether some gesture moves the row, with or without modifiers, and is listened to.
    var movesRow: Bool { isRunning && canRun && bindings.gestures.contains { $0.isHorizontal && [.followRow, .scrollRow].contains(bindings[$0]) } }

    /// The gesture with the modifiers held now, and what it does. Nil if nothing.
    private func found(_ fingers: Int, _ direction: MouseDirection?) -> (TrackpadGesture, MouseButtonAction)? {
        let flags = flags()
        guard canRun, !flags.contains(.maskCommand) else { return nil }
        let gesture = TrackpadGesture(fingers: fingers, direction: direction, modifiers: MouseModifiers(flags))
        let action = bindings.action(gesture)
        guard action != .passThrough, !isBlocked() else { return nil }
        if isShowingShortcuts(), gesture.modifiers.isEmpty || !bindings.has(gesture) { return nil }
        return (gesture, action)
    }

    /// Why `found` finds nothing.
    private func whyNothing(_ fingers: Int, _ direction: MouseDirection) -> String? {
        if found(fingers, direction) != nil { return nil }
        let flags = flags(), modifiers = MouseModifiers(flags)
        if !canRun { return "paused, or no engine" }
        if flags.contains(.maskCommand) { return "Command is held" }
        if bindings.action(TrackpadGesture(fingers: fingers, direction: direction, modifiers: modifiers)) == .passThrough {
            return modifiers.isEmpty ? "it has no action" : "it has no action with the modifiers held"
        }
        return isBlocked() ? "the panel is open, or the screen is locked" : "the shortcuts are shown"
    }

    private func done(_ fingers: Int, _ direction: MouseDirection?) {
        if isRecording {
            let flags = flags()
            if !flags.contains(.maskCommand) {
                onRecord(TrackpadGesture(fingers: fingers, direction: direction, modifiers: MouseModifiers(flags)))
            }
            return
        }
        guard let (gesture, chosen) = found(fingers, direction), chosen != .scrollRow else { return }
        var action = chosen
        if action == .followRow {
            guard gesture.isHorizontal else { return }
            // No row to scroll, so to the workspace beside
            action = gesture.direction == .left ? .nextWorkspace : .previousWorkspace
        }
        if direction != nil { repeated = action }
        run(action, pointer())
    }

    private static func width(of point: CGPoint) -> CGFloat {
        var display = CGDirectDisplayID(), count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else { return CGDisplayBounds(CGMainDisplayID()).width }
        return CGDisplayBounds(display).width
    }
}

/// Fingers, their trackpad, and when.
typealias GestureHandler = @MainActor ([TrackpadSwipe.Finger], AnyHashable, TimeInterval) -> Void

@MainActor
protocol GestureListening: AnyObject {
    func stop()
}

/// Hears the trackpad, whichever app is in front, and holds nothing back.
@MainActor
final class GestureTap: GestureListening {
    private let handler: GestureHandler
    private let lost: @MainActor () -> Void
    private var port: CFMachPort?

    /// Nil if macOS doesn't allow it.
    init?(_ handler: @escaping GestureHandler, lost: @escaping @MainActor () -> Void) {
        self.handler = handler
        self.lost = lost
        // Without this, making the tap would bring up the system's question
        guard CGPreflightListenEventAccess() else { return nil }
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                let tap = Unmanaged<GestureTap>.fromOpaque(info).takeUnretainedValue()
                // The handler can stop this tap, and nobody else keeps it.
                MainActor.assumeIsolated { withExtendedLifetime(tap) { tap.heard(type, event) } }
            }
            return Unmanaged.passUnretained(event)
        }
        for place in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] where port == nil {
            port = CGEvent.tapCreate(tap: place, place: .headInsertEventTap, options: .listenOnly,
                                     eventsOfInterest: CGEventMask(NSEvent.EventTypeMask.gesture.rawValue),
                                     callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let port, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            stop()
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        guard let port else { return }
        self.port = nil
        // Also ends its run loop source.
        CFMachPortInvalidate(port)
    }

    private func heard(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lost()
            // Not at once: if macOS keeps switching it off, this must not go round and round.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { if let port = self?.port { CGEvent.tapEnable(tap: port, enable: true) } }
            }
            return
        }
        guard let event = NSEvent(cgEvent: event), event.type == .gesture else { return }
        for (trackpad, fingers) in Self.fingers(event.allTouches()) { handler(fingers, trackpad, event.timestamp) }
    }

    /// The fingers on each trackpad the event speaks of. Other gesture events carry none and say nothing about them, and one
    /// trackpad's fingers say nothing about another's.
    static func fingers(_ touches: Set<NSTouch>) -> [AnyHashable: [TrackpadSwipe.Finger]] {
        // On a screen, such as Sidecar's, a touch has no place on a trackpad. AppKit throws when it is asked for one, and that would
        // end the app.
        let touches = touches.filter { $0.type == .indirect }
        return Dictionary(grouping: touches) { ($0.device as? NSObject).map(AnyHashable.init) ?? AnyHashable(0) }.mapValues { $0.compactMap(finger) }
    }

    private static func finger(_ touch: NSTouch) -> TrackpadSwipe.Finger? {
        guard touch.phase != .ended, touch.phase != .cancelled, !touch.isResting, let id = touch.identity as? NSObject else { return nil }
        let size = touch.deviceSize
        let ratio = size.width > 0 && size.height > 0 ? size.height / size.width : 0.65
        return TrackpadSwipe.Finger(id: AnyHashable(id), x: touch.normalizedPosition.x, y: touch.normalizedPosition.y * ratio,
                                    isNew: touch.phase == .began)
    }
}
