import AppKit
import Common
import Synchronization

/// WorkspaceMenu: the apps that macOS doesn't let us reach.
///
/// macOS answers a refused request with `kAXErrorAPIDisabled`. It does so once the permission is taken away, for apps opened
/// after the files of a running WorkspaceMenu were replaced, and from macOS 27.3 on for every app that a permission for
/// chosen apps leaves out. `AXIsProcessTrusted()` can say yes all the while.
///
/// A refusal says nothing about the app's windows. `AxResult` counts it as no answer, so they stay where they are in the
/// tree, and here it is noted which app it was.
final class RefusedApps: Sendable {
    static let shared = RefusedApps()

    /// An app we have no thread for yet is tried again after this long, then each time after twice as long, up to
    /// `longestWait`. Every refresh would try it otherwise. A try costs a thread, and the user may have told macOS to ask
    /// them first.
    static let firstWait: Duration = .milliseconds(500)
    static let longestWait: Duration = .seconds(64)

    private struct Refusal {
        var wait = RefusedApps.firstWait
        var nextTry: ContinuousClock.Instant
    }

    private let refusals = Mutex<[pid_t: Refusal]>([:])

    /// Runs after an app was refused for the first time, and after one that was refused answers again.
    @MainActor var onChange: (@MainActor () -> Void)?

    var all: Set<pid_t> { refusals.withLock { Set($0.keys) } }

    /// Called on the app's thread, like `answered`, so that the later one of the two counts.
    func refused(_ pid: pid_t? = axTaskLocalAppThreadToken?.pid, now: ContinuousClock.Instant = .now) {
        guard let pid else { return }
        let isNew = refusals.withLock { refusals in
            guard var refusal = refusals[pid] else {
                refusals[pid] = Refusal(nextTry: now + Self.firstWait)
                return true
            }
            // One try can bring several refusals
            guard now >= refusal.nextTry else { return false }
            refusal.wait = min(refusal.wait * 2, Self.longestWait)
            refusal.nextTry = now + refusal.wait
            refusals[pid] = refusal
            return false
        }
        if isNew { changed() }
    }

    func answered(_ pid: pid_t) {
        if refusals.withLock({ $0.removeValue(forKey: pid) != nil }) { changed() }
    }

    func mayTry(_ pid: pid_t, now: ContinuousClock.Instant = .now) -> Bool {
        refusals.withLock { $0[pid].map { now >= $0.nextTry } ?? true }
    }

    /// The permission has changed: every app may be tried again right away.
    func tryAllAgain(now: ContinuousClock.Instant = .now) {
        refusals.withLock { refusals in
            for pid in refusals.keys { refusals[pid] = Refusal(nextTry: now) }
        }
    }

    /// Forgets the apps that have quit. A new one can get the same process number.
    func forgetQuit(running: @autoclosure () -> [pid_t]) {
        let known = all
        if known.isEmpty { return }
        let quit = known.subtracting(running())
        if quit.isEmpty { return }
        refusals.withLock { refusals in quit.forEach { refusals[$0] = nil } }
        changed()
    }

    private func changed() {
        Task.startUnstructured { @MainActor in self.onChange?() }
    }
}

extension AxResult<Bool> {
    /// Nil if the app didn't answer. An app without the attribute says no.
    var answer: Bool? {
        switch self {
            case .succ(let value): value
            case .fail: false
            case .timeout: nil
        }
    }
}

extension Window {
    /// What the window is by what its app says now. What the app doesn't answer is as it was last time, which shows in the
    /// container the window went into. Without this, a window in native fullscreen or in the Dock is laid out among the
    /// others whenever its app is slow or refused.
    func nativeState(isFullscreen: Bool?, isMinimized: Bool?) -> MacosWindowNativeState {
        if isFullscreen ?? inNativeSpace { return .nativeFullscreen }
        if isMinimized ?? (parent is MacosMinimizedWindowsContainer) { return .nativeMinimized }
        return .normal
    }
}
