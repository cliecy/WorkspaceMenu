import AppKit
import Common
import os

// WorkspaceMenu: stop fighting a window that refuses its frame.
//
// Every refresh writes each tiled window's frame, and every move or resize the engine did not cause with the
// mouse schedules a refresh. When macOS will not let a window take its frame (during a display reconfiguration
// the engine can lay a workspace out for a display the window is not on, and macOS pushes the window back onto
// its own display), each write moves the window, macOS moves it back, the notification schedules a refresh, and
// the refresh writes the same frame again: the window shakes many times a second and the main thread never rests.
//
// A window that sends many move/resize notifications in a short time while the engine keeps asking for one and
// the same frame is refusing it. The engine then stops writing that frame. It writes again as soon as the layout
// asks for a different frame (the displays settled, the layout changed) or the user drags the window. The host
// lists refused windows as a health problem, so a window left out of place always explains itself.

/// Engine events worth reading after the fact: `log show --predicate 'subsystem == "local.cliecy.WorkspaceMenu"'`.
let workspaceMenuEngineLog = Logger(subsystem: "local.cliecy.WorkspaceMenu", category: "engine")

/// Called with the app names of the windows the engine stopped moving, whenever that list changes.
@MainActor public var workspaceMenuRefusedWindowsChanged: (@MainActor (_ apps: [String]) -> Void)? = nil

@MainActor
final class FrameRefusals {
    static let shared: FrameRefusals = {
        let refusals = FrameRefusals()
        refusals.onChange = { ids in
            let apps = ids.compactMap { MacWindow.allWindowsMap[$0]?.macApp.name }.sorted()
            workspaceMenuRefusedWindowsChanged?(apps)
        }
        return refusals
    }()

    /// Notifications within `window` seconds that mark a refusal. One frame write sends at most three (size,
    /// position, size), so this is several writes undone in a row.
    let threshold: Int
    let window: TimeInterval
    private let now: () -> Date

    private var requested: [OpaqueWindowId: Request] = [:]
    private var refused: [OpaqueWindowId: Request] = [:] {
        didSet { if Set(refused.keys) != Set(oldValue.keys) { onChange?(Array(refused.keys)) } }
    }
    private var changes: [OpaqueWindowId: [Date]] = [:]
    /// Told the ids of the refused windows whenever that set changes.
    var onChange: ((_ ids: [OpaqueWindowId]) -> Void)?

    struct Request: Equatable {
        let topLeft: Point?
        let size: CGSize?
    }

    init(threshold: Int = 8, window: TimeInterval = 1, now: @escaping () -> Date = Date.init) {
        self.threshold = threshold
        self.window = window
        self.now = now
    }

    /// Whether to write this frame. Records it as the window's latest request.
    func shouldApply(_ id: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) -> Bool {
        let request = Request(topLeft: topLeft, size: size)
        requested[id] = request
        if refused[id] == request { return false }
        if refused[id] != nil { refused[id] = nil }
        return true
    }

    /// A move or resize that did not come from a mouse drag.
    func noteChange(_ id: OpaqueWindowId) {
        let time = now()
        var recent = (changes[id] ?? []).filter { time.timeIntervalSince($0) < window }
        recent.append(time)
        changes[id] = recent
        guard recent.count >= threshold, let request = requested[id], refused[id] != request else { return }
        workspaceMenuEngineLog.notice("Window \(id.rawId, privacy: .public) keeps refusing its frame \(String(describing: request), privacy: .public); the engine stops moving it")
        refused[id] = request
        changes[id] = []
    }

    /// The user moves or resizes the window with the mouse: the next frame is written again.
    func forget(_ id: OpaqueWindowId) {
        requested[id] = nil
        if refused[id] != nil { refused[id] = nil }
        changes[id] = nil
    }

    /// Drops what is kept for windows that no longer exist.
    func prune(keeping alive: Set<OpaqueWindowId>) {
        requested = requested.filter { alive.contains($0.key) }
        changes = changes.filter { alive.contains($0.key) }
        let kept = refused.filter { alive.contains($0.key) }
        if kept.count != refused.count { refused = kept }
    }

    func isRefusing(_ id: OpaqueWindowId) -> Bool { refused[id] != nil }
    var refusedIds: [OpaqueWindowId] { Array(refused.keys) }
    /// For tests: how many windows anything is kept for.
    var trackedCount: Int { Set(requested.keys).union(changes.keys).union(refused.keys).count }
}
