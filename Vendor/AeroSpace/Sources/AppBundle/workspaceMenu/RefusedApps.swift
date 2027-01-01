import Common
import Foundation
import Synchronization

/// WorkspaceMenu: the apps that macOS doesn't let us reach.
///
/// macOS answers a refused request with `kAXErrorAPIDisabled`. It does so once the permission is taken away, for apps opened
/// after the files of a running WorkspaceMenu were replaced, and from macOS 27.3 on for every app that a permission for
/// chosen apps leaves out. `AXIsProcessTrusted()` can say yes all the while.
///
/// A refusal says nothing about the app's windows. `AxResult` counts it as no answer, so they stay where they are in the
/// tree, and here it is noted which app it was. Only what an app is asked to tell us counts, not what we register for, nor a
/// window it is asked to move: an app that answered the one and refused the other would come and go for ever.
final class RefusedApps: Sendable {
    static let shared: RefusedApps = .init()

    private struct Notes {
        var refused: Set<pid_t> = []
        /// They let the last question run out. That says nothing about the permission.
        var silent: Set<pid_t> = []
        /// They were refused, or may have been. macOS may have dropped what we registered for with them.
        var lapsed: Set<pid_t> = []
    }

    private let notes = Mutex(Notes())

    /// Runs after an app was refused for the first time, and after one that was refused answers again or quits.
    @MainActor var onChange: @MainActor () -> Void = { WindowPermission.shared.appsChanged() }

    var all: Set<pid_t> { notes.withLock(\.refused) }

    /// Every one of these apps refuses us, apart from those that say nothing at all. Without any, one refusal is enough: then
    /// we could not register with a single app.
    func isRefused(byAll registered: @autoclosure () -> Set<pid_t>) -> Bool {
        let (refused, silent) = notes.withLock { ($0.refused, $0.silent) }
        if refused.isEmpty { return false }
        let registered = registered(), telling = registered.subtracting(silent)
        return telling.isSubset(of: refused) && (!telling.isEmpty || registered.isEmpty)
    }

    // These are called on the app's thread, so that the last one counts.

    func refused(_ pid: pid_t? = axTaskLocalAppThreadToken?.pid) {
        guard let pid else { return }
        note { notes in
            notes.silent.remove(pid)
            return notes.refused.insert(pid).inserted
        }
    }

    /// An app that is known to refuse us has not changed its mind.
    func silent(_ pid: pid_t? = axTaskLocalAppThreadToken?.pid) {
        guard let pid else { return }
        note { notes in !notes.refused.contains(pid) && notes.silent.insert(pid).inserted && !notes.refused.isEmpty }
    }

    func answered(_ pid: pid_t) {
        note { notes in
            let wasSilent = notes.silent.remove(pid) != nil
            if notes.refused.remove(pid) == nil { return wasSilent && !notes.refused.isEmpty }
            notes.lapsed.insert(pid)
            return true
        }
    }

    /// True once after a refusal: what we registered for with the app has to be registered for anew.
    func takeLapsed(_ pid: pid_t) -> Bool { notes.withLock { $0.lapsed.remove(pid) != nil } }

    /// The permission has been away. Whoever refuses us still has to say so again, and macOS may have dropped everything we
    /// registered for with these apps.
    func startOver(registered: Set<pid_t>) {
        notes.withLock { notes in
            notes.lapsed.formUnion(registered)
            notes.lapsed.formUnion(notes.refused)
            notes.refused = []
        }
    }

    /// The app has quit. A new one can get the same process number.
    func forget(_ pid: pid_t) {
        note { notes in
            notes.lapsed.remove(pid)
            let wasSilent = notes.silent.remove(pid) != nil
            return notes.refused.remove(pid) != nil || wasSilent && !notes.refused.isEmpty
        }
    }

    /// For tests.
    func reset() { notes.withLock { $0 = Notes() } }

    private func note(_ change: (inout Notes) -> Bool) {
        if notes.withLock({ change(&$0) }) { Task.detached(priority: .userInitiated) { @MainActor in self.onChange() } }
    }
}

/// WorkspaceMenu: what we had registered for with one app, and have to register for anew because macOS may have dropped it.
/// One at a time, so that whatever else the app is asked never waits for all of them.
struct LapsedRegistrations {
    enum Item: Equatable {
        /// New windows, and the one with the focus.
        case app
        /// Another tab in front. An app can refuse that, and is managed all the same.
        case tabs
        case window(UInt32)
    }

    private var items: [Item] = []
    var isEmpty: Bool { items.isEmpty }

    mutating func addTabs() { if !items.contains(.tabs) { items.append(.tabs) } }
    mutating func add(windows: some Sequence<UInt32>) { items = [.app] + windows.sorted().map(Item.window) }

    /// Registers for the next one, and says whether to go on with another. `register` answers with a time-out if the app says
    /// nothing or refuses. Then the rest waits for the app's next answer, and that one comes last.
    mutating func renewNext(_ register: (Item) -> ResOrTimeout<Void>) -> Bool {
        if items.isEmpty { return false }
        let item = items.removeFirst()
        guard case .succ = register(item) else {
            items.append(item)
            return false
        }
        return !items.isEmpty
    }
}

extension MacosWindowNativeState {
    /// Nil if the app has not said enough: it is slow, we were refused, or the screen is locked. Then nothing is known, and the
    /// window has to stay where it is. One in native fullscreen or in the Dock would be laid out among the others.
    init?(isFullscreen: AxResult<Bool>, isMinimized: AxResult<Bool>) {
        switch (isFullscreen, isMinimized) {
            case (.succ(true), _): self = .nativeFullscreen
            case (_, .succ(true)): self = .nativeMinimized
            // A window without one of the two attributes is never in that state
            case (.succ, .succ), (.succ, .fail), (.fail, .succ): self = .normal
            default: return nil
        }
    }
}
