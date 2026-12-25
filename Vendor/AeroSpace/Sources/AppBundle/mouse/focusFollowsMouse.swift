import AppKit
import Common

@MainActor private var focusFollowsMouseMonitor: Any? = nil
@MainActor private var focusFollowsTask: Task<(), any Error>? = nil

@MainActor func syncFocusFollowsMouse(_ config: Config) {
    if config.focusFollowsMouse.enabled == (focusFollowsMouseMonitor != nil) {
        return
    }

    if !config.focusFollowsMouse.enabled {
        NSEvent.removeMonitor(focusFollowsMouseMonitor.orDie())
        focusFollowsMouseMonitor = nil
        focusFollowsTask?.cancel()
        focusFollowsTask = nil
        return
    }

    // Interestingly, this callback seems to not fire when the mouse is down which is good,
    // because this is how I want it to work for windows/tabs/files dragging
    focusFollowsMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { @MainActor event in
        mouseMoved(to: event.locationInWindow.asMyPoint.withYAxisFlipped, isOverWindow: PointerLookup.shared.isOverWindow)
    }
    if FocusOwner.shared.requests.appInFront == myPid { watchPointerOnDesktop() }
}

@MainActor func mouseMoved(to location: Point, isOverWindow: @escaping @Sendable (Point) async -> Bool?) {
    focusFollowsTask?.cancel()
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    // WorkspaceMenu: a row passes below the pointer. What is there once it stands was put there
    if RowGlides.shared.isMoving(location.monitorApproximation.displayID) { return }
    if !WindowPermission.shared.mayRun() { return } // WorkspaceMenu: the task asks every app the mouse passes
    let number = FocusOwner.shared.nextRead() // WorkspaceMenu: a key pressed while this looks for the window is newer
    focusFollowsTask = Task.startUnstructured { @MainActor in
        try checkCancellation(.cancellable)
        // Ignores macOS menubar dropdown, but, unfortunately, it doesn't ignore non-native menu-like fake windows.
        // todo: It would be cool to somehow reuse isWindowHeuristic logic here
        if await isOverWindow(location) == false { return }
        try checkCancellation(.cancellable)
        let window = try await windowUnderMouse(location)
        // WorkspaceMenu
        if let point = hover.commandAt { hover.putThere(try await windowUnderMouse(point)?.windowId) }
        guard let window else { return hover.left() }
        guard hover.isNew(window.windowId) else { return }
        try await FocusTurn.$cause.withValue(number) {
            try await runLightSession(.focusFollowsMouse, token) {
                try checkCancellation(.cancellable)
                guard window.nodeWorkspace?.isVisible == true else { return }
                _ = window.focusWindow()
                hover.entered(window.windowId)
            }
        }
    }
}

@MainActor private func windowUnderMouse(_ location: Point) async throws -> Window? {
    let monitor = location.monitorApproximation, workspace = monitor.visibleWorkspace
    // WorkspaceMenu: it covers all others there, and the focus on one of those would end the full screen
    if let window = SwitchDriver.shared.windowInFullscreenSpace(on: monitor) { return window }
    for child in workspace.floatingWindowsContainer.childrenByUse {
        try checkCancellation(.cancellable)
        guard let child = child as? Window else { continue }
        guard let rect = try await child.getAxRect(.cancellable) else { continue }
        if rect.contains(location) { return child }
    }
    try checkCancellation(.cancellable)
    return location.findWindowRecursively(in: workspace.rootTilingContainer, virtual: false, fullscreenCoversAll: true)
}

/// WorkspaceMenu: a window gets the focus when the pointer comes to it. What a command has put under the pointer doesn't
/// get it by the next small movement.
struct Hover {
    /// The window that the pointer is in, once it has the focus, or if a command has put it there.
    private var last: OpaqueWindowId?
    /// Where the pointer was when a command ran. Which window is there now shows only once it is done.
    private(set) var commandAt: Point?

    func isNew(_ window: OpaqueWindowId) -> Bool { window != last }
    /// Only now: as long as the pointer moves on, each movement cancels the one before.
    mutating func entered(_ window: OpaqueWindowId) { last = window }
    mutating func left() { last = nil }
    mutating func commandRan(at point: Point) { commandAt = point }
    mutating func putThere(_ window: OpaqueWindowId?) { last = window; commandAt = nil }
}
@MainActor private var hover = Hover()

/// WorkspaceMenu: a command is newer. Sessions that no key or click has started, and commands that only list something, are not.
@MainActor func cancelFocusFollowsMouse(_ event: RefreshSessionEvent, pointer: Point = mouseLocation) {
    switch event {
        case .hotkeyBinding, .menuBarButton, .globalObserverLeftMouseUp: break
        case .socketServer(is ListWindowsCmdArgs), .socketServer(is ListWorkspacesCmdArgs), .socketServer(is ListMonitorsCmdArgs): return
        case .socketServer: break
        default: return
    }
    pointerIsOverSomethingNew(at: pointer)
}

/// WorkspaceMenu: the pointer has not moved, but the windows have.
@MainActor func pointerIsOverSomethingNew(at pointer: Point = mouseLocation) {
    focusFollowsTask?.cancel()
    hover.commandRan(at: pointer)
}

/// WorkspaceMenu: on an empty workspace our own app has the keyboard, and the monitor for the pointer hears only what goes to
/// other apps. So its place is read there, for as long as that lasts.
@MainActor private var pointerWatch: Task<Void, Never>?
@MainActor func watchPointerOnDesktop() {
    if !config.focusFollowsMouse.enabled { return }
    pointerWatch?.cancel()
    pointerWatch = Task.startUnstructured { @MainActor in
        var last = mouseLocation
        while config.focusFollowsMouse.enabled, FocusOwner.shared.requests.appInFront == myPid {
            await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(50))
            if Task.isCancelled { return }
            let location = mouseLocation
            defer { last = location }
            // Our settings are our app too, and nothing takes the keyboard from them. Nor is this for the end of a drag
            if location == last || isLeftMouseButtonDown || workspaceMenuDesktopHasKeyboard?() != true { continue }
            mouseMoved(to: location, isOverWindow: PointerLookup.shared.isOverWindow)
        }
    }
}

@MainActor func resetHoverForTests() {
    focusFollowsTask?.cancel()
    pointerWatch?.cancel()
    PointerLookup.shared.look = PointerLookup.realLook
    hover = Hover()
}

/// WorkspaceMenu: looks at what is under the pointer, one place after another, and leaves out those that the pointer has passed. An
/// app that hangs blocks the question for as long as the accessibility timeout. On the threads that all tasks share, a few
/// dozen of these would hold up everything that waits for a time.
@MainActor final class PointerLookup {
    typealias Look = @Sendable (Point, @escaping @Sendable (Bool?) -> Void) -> Void
    static let shared = PointerLookup()

    private nonisolated static let queue = DispatchQueue(label: "PointerLookup", qos: .userInteractive)
    static let realLook: Look = { location, tell in queue.async { tell(isAxWindowUnderMouse(location)) } }
    var look = realLook
    private var isLooking = false
    private var next: (location: Point, answer: CheckedContinuation<Bool?, Never>)?

    /// False too if the pointer has moved on before its turn came.
    func isOverWindow(_ location: Point) async -> Bool? {
        await withCheckedContinuation { answer in
            next?.answer.resume(returning: false)
            next = (location, answer)
            goOn()
        }
    }

    private func goOn() {
        guard !isLooking, let (location, answer) = next else { return }
        next = nil
        isLooking = true
        look(location) { result in
            Task.startUnstructured { @MainActor in
                answer.resume(returning: result)
                self.isLooking = false
                self.goOn()
            }
        }
    }
}

private nonisolated func isAxWindowUnderMouse(_ location: Point) -> Bool? {
    let systemwide = AXUIElementCreateSystemWide()
    var element: AXUIElement?
    if unsafe AXUIElementCopyElementAtPosition(systemwide, Float(location.x), Float(location.y), &element) != .success {
        return nil
    }
    guard let element else { return nil }
    return element.getIndividual(Ax.parentWindowRecursive).valueOrNil != nil || element.getIndividual(Ax.roleAttr).valueOrNil == kAXWindowRole
}
