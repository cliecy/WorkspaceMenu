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

    /// The gesture Settings has waited for.
    var onRecord: @MainActor (TrackpadGesture) -> Void = { _ in }

    private var bindings = TrackpadBindings.off
    private var canRun = false
    /// Settings waits for a gesture.
    private var isRecording = false
    private var tap: GestureTap?
    private var swipe = TrackpadSwipe()
    /// The row that follows the fingers.
    private var row: (width: CGFloat, pointer: CGPoint)?
    /// Something else took the row, such as a shortcut. The rest of the gesture does nothing.
    private var isRowLost = false
    private var lastEvent: TimeInterval = 0
    private var watch: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private(set) var isRunning = false

    func sync(bindings: TrackpadBindings, canRun: Bool, axTrusted: Bool, isRecording: Bool) {
        if self.bindings != bindings || !canRun { cancel() }
        self.bindings = bindings
        self.canRun = canRun
        self.isRecording = isRecording
        let isOn = axTrusted && (isRecording || canRun && bindings.hasActions)
        if isOn, tap == nil { start() }
        if !isOn, tap != nil { stop() }
    }

    func stop() {
        cancel()
        tap?.stop()
        tap = nil
        isRunning = false
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }

    private func start() {
        swipe = TrackpadSwipe()
        tap = GestureTap { [weak self] in self?.touched($0, at: $1) }
        isRunning = tap != nil
        guard tap != nil else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let ends: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")),
        ]
        observers = ends.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
        }
    }

    /// Ends what the fingers are doing. They may still be down; what is left of the gesture does nothing.
    private func cancel() {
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

    private func touched(_ fingers: [TrackpadSwipe.Finger], at time: TimeInterval) {
        lastEvent = ProcessInfo.processInfo.systemUptime
        for event in swipe.update(fingers, at: time) { handle(event) }
    }

    private func handle(_ event: TrackpadSwipe.Event) {
        switch event {
        case .began(let fingers, let direction):
            cancel()
            isRowLost = false
            guard !isRecording, let (gesture, action) = now(fingers, direction), gesture.isHorizontal,
                  action == .followRow || action == .scrollRow else { return }
            let pointer = Self.pointer
            guard pan(.began, 0, 0, pointer) else { return }
            row = (Self.displayWidth(pointer) * 1.5, pointer)
            // A lift can get lost. Then the row doesn't hang between two places.
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let row = self.row, ProcessInfo.processInfo.systemUptime - self.lastEvent > 10 else { return }
                    self.letGo()
                    _ = self.pan(.ended, 0, 0, row.pointer)
                }
            }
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
            cancel()
        case .tap(let fingers):
            done(fingers, nil)
        }
    }

    /// The gesture with the modifiers held now, and what it does. Nil if nothing.
    private func now(_ fingers: Int, _ direction: MouseDirection?) -> (TrackpadGesture, MouseButtonAction)? {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        guard canRun, !flags.contains(.maskCommand) else { return nil }
        let gesture = TrackpadGesture(fingers: fingers, direction: direction, modifiers: MouseModifiers(flags))
        let action = bindings.action(gesture)
        guard action != .passThrough, !isBlocked() else { return nil }
        if isShowingShortcuts(), gesture.modifiers.isEmpty || !bindings.has(gesture) { return nil }
        return (gesture, action)
    }

    private func done(_ fingers: Int, _ direction: MouseDirection?) {
        if isRecording {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if !flags.contains(.maskCommand) {
                onRecord(TrackpadGesture(fingers: fingers, direction: direction, modifiers: MouseModifiers(flags)))
            }
            return
        }
        guard let (gesture, action) = now(fingers, direction) else { return }
        switch action {
        case .followRow:
            // No row to scroll, so to the workspace beside
            if gesture.isHorizontal { run(gesture.direction == .left ? .nextWorkspace : .previousWorkspace, Self.pointer) }
        case .scrollRow: break
        default: run(action, Self.pointer)
        }
    }

    private static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private static func displayWidth(_ point: CGPoint) -> CGFloat {
        var display = CGDirectDisplayID(), count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else { return CGDisplayBounds(CGMainDisplayID()).width }
        return CGDisplayBounds(display).width
    }
}

/// Hears the trackpad, whichever app is in front, and holds nothing back.
@MainActor
private final class GestureTap {
    private let handler: @MainActor ([TrackpadSwipe.Finger], TimeInterval) -> Void
    private var port: CFMachPort?

    /// Nil if macOS doesn't allow it.
    init?(_ handler: @escaping @MainActor ([TrackpadSwipe.Finger], TimeInterval) -> Void) {
        self.handler = handler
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
            // Not at once: if macOS keeps switching it off, this must not go round and round.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { if let port = self?.port { CGEvent.tapEnable(tap: port, enable: true) } }
            }
            return
        }
        guard let event = NSEvent(cgEvent: event), event.type == .gesture else { return }
        let touches = event.allTouches()
        // Other gesture events carry no fingers and say nothing about them.
        guard !touches.isEmpty else { return }
        let fingers = touches.compactMap { touch -> TrackpadSwipe.Finger? in
            guard touch.phase != .ended, touch.phase != .cancelled, !touch.isResting, let id = touch.identity as? NSObject else { return nil }
            let size = touch.deviceSize
            let ratio = size.width > 0 && size.height > 0 ? size.height / size.width : 0.65
            return TrackpadSwipe.Finger(id: AnyHashable(id), x: touch.normalizedPosition.x, y: touch.normalizedPosition.y * ratio)
        }
        handler(fingers, event.timestamp)
    }
}
