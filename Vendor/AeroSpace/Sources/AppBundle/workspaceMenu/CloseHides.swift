import AppKit
import Common

/// WorkspaceMenu: some apps (Discord, for one) answer their window's close button by hiding the
/// whole app instead of closing the window. With `automatically-unhide-macos-hidden-apps` on, the
/// engine used to unhide such an app at once, so the `close` command could never close it.
///
/// `close` notes the app whose window it closed. If that app hides itself shortly after, it stays
/// hidden, and its windows leave the layout like windows of any hidden app. It comes back the usual
/// way, when the user brings the app forward and macOS unhides it.
@MainActor
final class CloseHides {
    static let shared = CloseHides()

    /// How long after `close` a hide still counts as the app's answer to it.
    static let answerWindow: TimeInterval = 2

    private var closedAt: [pid_t: Date] = [:]
    private var keptHidden: Set<pid_t> = []

    func noteClose(pid: pid_t, now: Date = .now) {
        closedAt[pid] = now
    }

    /// Call when an app was hidden. Returns true when the hide answers a recent `close`: the app is
    /// then kept hidden until macOS unhides it.
    func hidAfterClose(pid: pid_t, now: Date = .now) -> Bool {
        guard let at = closedAt.removeValue(forKey: pid) else { return false }
        guard now.timeIntervalSince(at) <= Self.answerWindow else { return false }
        keptHidden.insert(pid)
        return true
    }

    /// Whether the app is a hidden app that `close` hid. An app that is no longer hidden is forgotten.
    func keepsHidden(pid: pid_t, isHidden: Bool) -> Bool {
        guard isHidden else {
            keptHidden.remove(pid)
            return false
        }
        return keptHidden.contains(pid)
    }

    func reset() {
        closedAt = [:]
        keptHidden = []
    }
}
