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
        let location = event.locationInWindow.asMyPoint.withYAxisFlipped
        focusFollowsTask?.cancel()
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        if !WindowPermission.shared.mayRun() { return } // WorkspaceMenu: the task asks every app the mouse passes
        let number = FocusOwner.shared.nextRead() // WorkspaceMenu: a key pressed while this looks for the window is newer
        focusFollowsTask = Task.startUnstructured { @MainActor in
            try checkCancellation(.cancellable)
            // Ignores macOS menubar dropdown, but, unfortunately, it doesn't ignore non-native menu-like fake windows.
            // todo: It would be cool to somehow reuse isWindowHeuristic logic here
            if await isAxWindowUnderMouse(location) == false { return }
            try checkCancellation(.cancellable)
            let workspace = location.monitorApproximation.visibleWorkspace
            var window: Window? = nil
            for child in workspace.floatingWindowsContainer._mruChildren {
                try checkCancellation(.cancellable)
                guard let child = child as? Window else { continue }
                guard let rect = try await child.getAxRect(.cancellable) else { continue }
                if rect.contains(location) {
                    window = child
                    break
                }
            }
            if window == nil {
                window = location.findWindowRecursively(in: workspace.rootTilingContainer, virtual: false, fullscreenCoversAll: true)
            }
            if let window, hover.isNew(window.windowId) { // WorkspaceMenu
                try await FocusTurn.$cause.withValue(number) {
                    try await runLightSession(.focusFollowsMouse, token) {
                        try checkCancellation(.cancellable)
                        if window.nodeWorkspace?.isVisible == true { _ = window.focusWindow() }
                    }
                }
            }
        }
    }
}

/// WorkspaceMenu: a window gets the focus when the pointer comes to it. What a command has put under the pointer doesn't
/// get it by the next small movement.
struct Hover {
    private var last: OpaqueWindowId?
    private var isAfterCommand = false

    mutating func isNew(_ window: OpaqueWindowId) -> Bool {
        defer { last = window; isAfterCommand = false }
        return !isAfterCommand && window != last
    }
    mutating func commandRan() { isAfterCommand = true }
}
@MainActor private var hover = Hover()

/// WorkspaceMenu: a command or a click is newer.
@MainActor func cancelFocusFollowsMouse() {
    focusFollowsTask?.cancel()
    hover.commandRan()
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
