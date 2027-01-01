import AppKit
import Common

@MainActor var currentlyManipulatedWithMouseWindowId: OpaqueWindowId? = nil
/// WorkspaceMenu: tests must not depend on the hand of whoever sits at this Mac
nonisolated(unsafe) var mouseForTests: (isLeftButtonDown: Bool, location: Point)?
var isLeftMouseButtonDown: Bool { unsafe mouseForTests?.isLeftButtonDown ?? (NSEvent.pressedMouseButtons == 1) }

/// WorkspaceMenu: the press of the left button that is on. A slow app speaks of its window when the button may be down again, somewhere
/// else, and that is another drag or none at all.
@MainActor private(set) var mousePress = MousePress()

struct MousePress {
    fileprivate(set) var number = 0
    /// What it began on, if that is known, and which windows there were.
    fileprivate var window: OpaqueWindowId?
    fileprivate var others: Set<OpaqueWindowId> = []
    fileprivate var place = CGPoint.zero
    /// A tile whose size it has changed, or may have: a slow app says that only later.
    fileprivate var resized: [Window] = []

    /// False if it began on another window. The one that was torn off that one since then can be in the hand all the same.
    @MainActor func mayHold(_ window: Window) -> Bool {
        if self.window == nil || self.window == window.windowId || !others.contains(window.windowId) { return true }
        return isAtEdge(of: window)
    }

    /// macOS lets people take an edge from a little outside, where another window may be.
    @MainActor private func isAtEdge(of window: Window) -> Bool {
        guard let frame = SwitchDriver.shared.frame(of: window)?.cgRect else { return false }
        return frame.insetBy(dx: -10, dy: -10).contains(place) && !frame.insetBy(dx: 10, dy: 10).contains(place)
    }

    @MainActor func isOn(_ window: Window) -> Bool { self.window == window.windowId }

    /// The app says that this window has another size now.
    @MainActor fileprivate mutating func resizes(_ window: Window) {
        if window.isTile, window.windowId == currentlyManipulatedWithMouseWindowId || isAtEdge(of: window) { resized = [window] }
    }

    /// The button is up. Whether it has moved an edge isn't known before the app has said so.
    @MainActor fileprivate mutating func ends() {
        let end = mouseLocation.asCGPoint
        if resized.isEmpty, number > 0, currentlyManipulatedWithMouseWindowId == nil, hypot(end.x - place.x, end.y - place.y) > 5 {
            resized = Window.all.filter { $0.isTile && $0.nodeWorkspace?.isVisible == true && isAtEdge(of: $0) }
        }
        (window, others) = (nil, [])
    }
}

/// WorkspaceMenu: nil if it is none of ours, or nobody knows
@MainActor func leftButtonWentDown(on window: Window?) {
    mousePress = MousePress(number: mousePress.number + 1, window: window?.windowId, others: window == nil ? [] : Window.all.map(\.windowId).toSet(), place: mouseLocation.asCGPoint)
}

@MainActor func leftButtonWentUp() { mousePress.ends() }

@MainActor func windowResizes(_ window: Window) { if isLeftMouseButtonDown { mousePress.resizes(window) } }

/// The tiles whose size the last press has changed, or may have. Only once.
@MainActor func takeResized() -> [Window] {
    defer { mousePress.resized = [] }
    return mousePress.resized
}

extension Window {
    @MainActor fileprivate var isTile: Bool { if case .tilingContainer = windowParentCases { true } else { false } }
}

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
    let press = mousePress.number
    return try await getNativeFocusedWindow(.cancellable) == window && press == mousePress.number
}

private let openQuestionsKey = TreeNodeLocal<Set<String>>()

/// Same motivation as in monitorFrameNormalized
var mouseLocation: Point { unsafe mouseForTests?.location ?? NSEvent.mouseLocation.asMyPoint.withYAxisFlipped }
