import AppKit

// Listens to the fingers on the trackpad and runs what the user has chosen. It only listens: apps and macOS get every
// gesture as always. The tap exists only while a gesture has an action, or while Settings waits for one.

/// Where the fingers are in a row that scrolls.
enum RowPan { case began, changed, ended, cancelled }

@MainActor
final class TrackpadGesturesController {
    /// Runs an action for the pointer at this place, in the coordinates of CGEvent.
    var run: @MainActor (MouseButtonAction, CGPoint) -> Void = { _, _ in }
    /// Moves the scrolling row under the pointer: points since it began, to the right positive, and points per second.
    /// False for `began` if there is none.
    var pan: @MainActor (RowPan, CGFloat, CGFloat, CGPoint) -> Bool = { _, _, _, _ in false }
    /// The panel is open, or the screen is locked.
    var isBlocked: @MainActor () -> Bool = { false }
    /// The shortcuts are shown. A gesture with a modifier still counts, because the modifier shows them.
    var isShowingShortcuts: @MainActor () -> Bool = { false }

    /// Replaced in tests, which must not listen to the Mac's trackpad.
    var makeTap: @MainActor (_ heard: @escaping GestureHandler, _ lost: @escaping @MainActor () -> Void) -> (any GestureListening)? = {
        GestureTap($0, lost: $1)
    }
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
    /// The row that follows the fingers.
    private var row: (width: CGFloat, pointer: CGPoint)?
    /// Something else took the row, such as a shortcut. The rest of the gesture does nothing.
    private var isRowLost = false
    private var lastEvent: TimeInterval = 0
    private var watch: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private(set) var isRunning = false

    func sync(bindings: TrackpadBindings, canRun: Bool, axTrusted: Bool, isRecording: Bool) {
        if self.bindings != bindings || self.canRun != canRun || self.isRecording != isRecording { interrupt() }
        self.bindings = bindings
        self.canRun = canRun
        self.isRecording = isRecording
        let isOn = axTrusted && (isRecording || canRun && bindings.hasActions)
        if isOn, tap == nil { start() }
        if !isOn, tap != nil { stop() }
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
        tap = makeTap({ [weak self] in self?.touched($0, on: $1, at: $2) }, { [weak self] in self?.interrupt() })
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

    /// Ends what the fingers are doing: sleep, a lock, a pause, another setting, or macOS switched the tap off. They may still be
    /// down; what is left of the gesture does nothing.
    func interrupt() {
        for key in swipes.keys { swipes[key]?.giveUp() }
        owner = nil
        dropRow()
    }

    private func dropRow() {
        guard let row else { return }
        letGo()
        isRowLost = true
        _ = pan(.cancelled, 0, 0, row.pointer)
    }

    private func letGo() {
        row = nil
        watch?.invalidate()
        watch = nil
    }

    private func touched(_ fingers: [TrackpadSwipe.Finger], on trackpad: AnyHashable, at time: TimeInterval) {
        lastEvent = now()
        var swipe = swipes[trackpad] ?? TrackpadSwipe()
        let events = swipe.update(fingers, at: time)
        if swipe.isSwiping, let owner, owner != trackpad { swipe.giveUp() }
        swipes[trackpad] = swipe.isEmpty ? nil : swipe
        guard owner == nil || owner == trackpad else { return }
        owner = swipe.isSwiping ? trackpad : nil
        for event in events { handle(event) }
    }

    /// Looks whether the row still has fingers. A lift can get lost, and then it must not hang between two places.
    func check() {
        if row != nil, now() - lastEvent > 10 { interrupt() }
    }

    private func handle(_ event: TrackpadSwipe.Event) {
        switch event {
        case .began(let fingers, let direction):
            dropRow()
            isRowLost = false
            guard !isRecording, let (gesture, action) = found(fingers, direction), gesture.isHorizontal,
                  action == .followRow || action == .scrollRow else { return }
            let pointer = pointer()
            guard pan(.began, 0, 0, pointer) else { return }
            row = (displayWidth(pointer) * 1.5, pointer)
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            RunLoop.main.add(timer, forMode: .common)
            watch = timer
        case .moved(let distance, let velocity):
            guard let row else { return }
            if !pan(.changed, distance * row.width, velocity * row.width, row.pointer) {
                letGo()
                isRowLost = true
            }
        case .counted(let fingers, let direction):
            guard row == nil, !isRowLost else { return }
            done(fingers, direction)
        case .ended(let distance, let velocity):
            guard let row else { return }
            letGo()
            _ = pan(.ended, distance * row.width, velocity * row.width, row.pointer)
        case .cancelled:
            dropRow()
        case .tap(let fingers):
            done(fingers, nil)
        }
    }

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

    private func done(_ fingers: Int, _ direction: MouseDirection?) {
        if isRecording {
            let flags = flags()
            if !flags.contains(.maskCommand) {
                onRecord(TrackpadGesture(fingers: fingers, direction: direction, modifiers: MouseModifiers(flags)))
            }
            return
        }
        guard let (gesture, action) = found(fingers, direction) else { return }
        switch action {
        case .followRow:
            // No row to scroll, so to the workspace beside
            if gesture.isHorizontal { run(gesture.direction == .left ? .nextWorkspace : .previousWorkspace, pointer()) }
        case .scrollRow: break
        default: run(action, pointer())
        }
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
