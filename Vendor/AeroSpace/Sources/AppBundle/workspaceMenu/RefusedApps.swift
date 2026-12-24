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

    private struct Notes {
        var refusals: [pid_t: Refusal] = [:]
        /// They may answer now, but macOS may have dropped what we registered for with them.
        var lapsed: Set<pid_t> = []
    }

    private let notes = Mutex(Notes())

    /// Runs after an app was refused for the first time, and after one that was refused answers again.
    @MainActor var onChange: @MainActor () -> Void = { workspaceMenuAccessChanged?() }

    var all: Set<pid_t> { notes.withLock { Set($0.refusals.keys) } }

    /// Called on the app's thread, like `answered`, so that the later one of the two counts.
    func refused(_ pid: pid_t? = axTaskLocalAppThreadToken?.pid, now: ContinuousClock.Instant = .now) {
        guard let pid else { return }
        let isNew = notes.withLock { notes in
            guard var refusal = notes.refusals[pid] else {
                notes.refusals[pid] = Refusal(nextTry: now + Self.firstWait)
                return true
            }
            // One try can bring several refusals
            guard now >= refusal.nextTry else { return false }
            refusal.wait = min(refusal.wait * 2, Self.longestWait)
            refusal.nextTry = now + refusal.wait
            notes.refusals[pid] = refusal
            return false
        }
        if isNew { changed() }
    }

    /// The app has answered, and we have just registered with it.
    func answered(_ pid: pid_t) { answered(pid) { true } }

    /// The app has answered. After a refusal nothing may tell us about its windows any more, so `register` registers for
    /// them anew. Until that has worked, each answer tries again. False if it hasn't worked.
    @discardableResult
    func answered(_ pid: pid_t, register: () throws -> Bool) rethrows -> Bool {
        let (wasRefused, hadLapsed) = notes.withLock { notes in
            (notes.refusals.removeValue(forKey: pid) != nil, notes.lapsed.remove(pid) != nil)
        }
        if wasRefused { changed() }
        if !wasRefused && !hadLapsed { return true }
        var isRegistered = false
        defer { if !isRegistered { notes.withLock { _ = $0.lapsed.insert(pid) } } }
        isRegistered = try register()
        return isRegistered
    }

    func mayTry(_ pid: pid_t, now: ContinuousClock.Instant = .now) -> Bool {
        notes.withLock { $0.refusals[pid].map { now >= $0.nextTry } ?? true }
    }

    /// The permission has been away, or may have been. Every app may be tried right away, and those we had registered with
    /// are registered with anew.
    func startOver(registered: Set<pid_t>) {
        let hadRefusals = notes.withLock { notes in
            defer { notes.refusals = [:] }
            notes.lapsed.formUnion(registered)
            notes.lapsed.formUnion(notes.refusals.keys)
            return !notes.refusals.isEmpty
        }
        if hadRefusals { changed() }
    }

    /// Forgets the apps that have quit. A new one can get the same process number.
    func forgetQuit(running: @autoclosure () -> [pid_t]) {
        let known = notes.withLock { $0.lapsed.union($0.refusals.keys) }
        if known.isEmpty { return }
        let quit = known.subtracting(running())
        if quit.isEmpty { return }
        let hadRefusals = notes.withLock { notes in
            notes.lapsed.subtract(quit)
            let before = notes.refusals.count
            quit.forEach { notes.refusals[$0] = nil }
            return notes.refusals.count != before
        }
        if hadRefusals { changed() }
    }

    private func changed() {
        Task.startUnstructured { @MainActor in self.onChange() }
    }
}

extension AXError {
    /// Whether the app has dealt with the request at all: it wasn't too slow, and macOS didn't refuse.
    var isAnswer: Bool { self != .cannotComplete && self != .apiDisabled }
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
