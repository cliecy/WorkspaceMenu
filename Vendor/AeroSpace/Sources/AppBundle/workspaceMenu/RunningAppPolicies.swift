import AppKit
import Common

// WorkspaceMenu: remembers which running processes are not regular apps, so a refresh doesn't ask LaunchServices
// about every background process again. `activationPolicy` is a synchronous round trip; with a hundred or more
// agents and helpers running, upstream's loop over all of them took most of each refresh.
//
// Only "not regular" is remembered, for `retryAfter` seconds: a helper that turns into a regular app (an
// Electron app showing its Dock icon) is picked up within that time. Regular apps get registered at once and
// are never asked again while they run.
@MainActor
final class RunningAppPolicies {
    static let shared = RunningAppPolicies()

    let retryAfter: TimeInterval
    private let now: () -> Date
    private let policy: (NSRunningApplication) -> NSApplication.ActivationPolicy
    private var notRegularUntil: [pid_t: Date] = [:]

    init(retryAfter: TimeInterval = 3, now: @escaping () -> Date = Date.init,
         policy: @escaping (NSRunningApplication) -> NSApplication.ActivationPolicy = { $0.activationPolicy })
    {
        self.retryAfter = retryAfter
        self.now = now
        self.policy = policy
    }

    func isRegular(_ app: NSRunningApplication) -> Bool { isRegular(pid: app.processIdentifier) { policy(app) } }

    func isRegular(pid: pid_t, _ ask: () -> NSApplication.ActivationPolicy) -> Bool {
        let time = now()
        if let until = notRegularUntil[pid], time < until { return false }
        if ask() == .regular {
            notRegularUntil[pid] = nil
            return true
        }
        notRegularUntil[pid] = time.addingTimeInterval(retryAfter)
        return false
    }

    /// Forgets processes that exited, so a reused pid is asked again.
    func prune(running: [NSRunningApplication]) { prune(pids: Set(running.map(\.processIdentifier))) }

    func prune(pids: Set<pid_t>) {
        notRegularUntil = notRegularUntil.filter { pids.contains($0.key) }
    }

    var rememberedCount: Int { notRegularUntil.count }
}
