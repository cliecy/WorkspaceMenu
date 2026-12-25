import Foundation

/// Commands are carried out in the order they were given, whether a program asks the engine for them or the app does so itself. Without
/// this a switch in the app would overtake a window move whose program is still starting, and the wrong window would move.
@MainActor
final class CommandQueue {
    private let queue = DispatchQueue(label: "WorkspaceMenu.commands", qos: .userInitiated)
    private var waiting = 0

    /// Off the main thread, one after another. Nothing in the app has to wait for one that only reads.
    func outside<Answer: Sendable>(onlyReads: Bool = false, _ work: @escaping @Sendable () -> Answer, then: @escaping @MainActor @Sendable (Answer) -> Void) {
        if !onlyReads { waiting += 1 }
        queue.async { [weak self] in
            let answer = work()
            DispatchQueue.main.async {
                if !onlyReads { self?.waiting -= 1 }
                then(answer)
            }
        }
    }

    /// In the app: now, or once everything before it is done.
    func inside(_ body: @escaping @MainActor @Sendable () -> Void) {
        if waiting == 0 { return body() }
        outside({}, then: body)
    }
}
