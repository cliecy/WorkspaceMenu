import AppKit
import Common

@MainActor var currentlyManipulatedWithMouseWindowId: OpaqueWindowId? = nil
/// WorkspaceMenu: tests must not depend on the hand of whoever sits at this Mac
nonisolated(unsafe) var mouseForTests: (isLeftButtonDown: Bool, location: Point)?
var isLeftMouseButtonDown: Bool { unsafe mouseForTests?.isLeftButtonDown ?? (NSEvent.pressedMouseButtons == 1) }

/// WorkspaceMenu: a window that moves says so at every step, and a slow app can't answer a question at each. So it is asked only
/// until the window is known to be in the hand, and only once at a time: nil while the same question is open.
@MainActor
func isManipulatedWithMouse(_ window: Window, _ notif: String) async throws -> Bool? {
    guard !window.isHiddenInCorner, // Don't allow to resize/move windows of hidden workspaces
          isLeftMouseButtonDown,
          currentlyManipulatedWithMouseWindowId == nil || window.windowId == currentlyManipulatedWithMouseWindowId,
          WindowPermission.shared.mayRun() // WorkspaceMenu: the question below goes to the app in front
    else { return false }
    if window.windowId == currentlyManipulatedWithMouseWindowId, globalFocus.windowOrNil == window { return true }
    let open = window.getUserData(key: openQuestionsKey) ?? []
    if open.contains(notif) { return nil }
    window.putUserData(key: openQuestionsKey, data: open.union([notif]))
    defer { window.putUserData(key: openQuestionsKey, data: (window.getUserData(key: openQuestionsKey) ?? []).subtracting([notif])) }
    return try await getNativeFocusedWindow(.cancellable) == window
}

private let openQuestionsKey = TreeNodeLocal<Set<String>>()

/// Same motivation as in monitorFrameNormalized
var mouseLocation: Point { unsafe mouseForTests?.location ?? NSEvent.mouseLocation.asMyPoint.withYAxisFlipped }
