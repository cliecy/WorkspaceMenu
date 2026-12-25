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
        mouseMoved(to: event.locationInWindow.asMyPoint.withYAxisFlipped, isOverWindow: isAxWindowUnderMouse)
    }
}

@MainActor func mouseMoved(to location: Point, isOverWindow: @escaping @Sendable (Point) async -> Bool?) {
    focusFollowsTask?.cancel()
    guard let token: RunSessionGuard = .isServerEnabled else { return }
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
    let workspace = location.monitorApproximation.visibleWorkspace
    for child in workspace.floatingWindowsContainer._mruChildren {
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
    focusFollowsTask?.cancel()
    hover.commandRan(at: pointer)
}

@MainActor func resetHoverForTests() {
    focusFollowsTask?.cancel()
    hover = Hover()
}

@concurrent
private nonisolated func isAxWindowUnderMouse(_ location: Point) async -> Bool? {
    let systemwide = AXUIElementCreateSystemWide()
    var element: AXUIElement?
    if unsafe AXUIElementCopyElementAtPosition(systemwide, Float(location.x), Float(location.y), &element) != .success {
        return nil
    }
    guard let element else { return nil }
    return element.getIndividual(Ax.parentWindowRecursive).valueOrNil != nil || element.getIndividual(Ax.roleAttr).valueOrNil == kAXWindowRole
}
