import AppKit
import Common

@MainActor var currentlyManipulatedWithMouseWindowId: OpaqueWindowId? = nil
/// WorkspaceMenu: tests must not depend on the hand of whoever sits at this Mac
nonisolated(unsafe) var mouseForTests: (isLeftButtonDown: Bool, location: Point)?
var isLeftMouseButtonDown: Bool { unsafe mouseForTests?.isLeftButtonDown ?? (NSEvent.pressedMouseButtons == 1) }

@MainActor
func isManipulatedWithMouse(_ window: Window) async throws -> Bool {
    try await (!window.isHiddenInCorner && // Don't allow to resize/move windows of hidden workspaces
        isLeftMouseButtonDown &&
        (currentlyManipulatedWithMouseWindowId == nil || window.windowId == currentlyManipulatedWithMouseWindowId) &&
        WindowPermission.shared.mayRun()) // WorkspaceMenu: the next line asks the app in front
        .andAsync { @Sendable @MainActor in try await getNativeFocusedWindow(.cancellable) == window }
}

/// Same motivation as in monitorFrameNormalized
var mouseLocation: Point { unsafe mouseForTests?.location ?? NSEvent.mouseLocation.asMyPoint.withYAxisFlipped }
