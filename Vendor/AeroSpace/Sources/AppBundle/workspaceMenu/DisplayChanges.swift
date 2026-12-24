import AppKit
import Common

/// WorkspaceMenu: lays the windows out again after displays were connected, removed or rearranged, and after wake.
/// Nothing else does: AeroSpace waits for the next event, and the menu bar's list reads, which used to run a layout
/// pass each, no longer do.
@MainActor
final class DisplayChanges {
    static let shared = DisplayChanges()

    /// macOS reports one change in several steps. This is counted from the last one, and ends before the menu bar reads
    /// its lists again (0.45 s after the same notifications, `MenuController.spaceChanged`).
    var untilSettled: @MainActor () async throws -> Void = { try await Task.sleep(for: .milliseconds(300)) }
    var refresh: @MainActor (_ event: RefreshSessionEvent) -> Void = { scheduleCancellableCompleteRefreshSession($0) }
    private var settled: Task<Void, Never>?

    func observe(app: NotificationCenter = .default, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        for (center, name) in [(app, NSApplication.didChangeScreenParametersNotification), (workspace, NSWorkspace.didWakeNotification)] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { self.changed(name.rawValue) }
            }
        }
    }

    private func changed(_ name: String) {
        settled?.cancel()
        settled = Task { @MainActor in
            do { try await untilSettled() } catch { return }
            guard !Task.isCancelled, TrayMenuModel.shared.isEnabled else { return }
            // A refresh looks for changed displays only after it has assigned workspaces and settled their direction
            gcMonitors()
            refresh(.globalObserver(name))
        }
    }
}
