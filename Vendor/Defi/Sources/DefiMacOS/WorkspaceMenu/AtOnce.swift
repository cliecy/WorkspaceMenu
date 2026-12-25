import Foundation

/// Hears a notice from another process at once. The usual form with a block waits until our app is the active one, which
/// it hardly ever is. It listens as long as it is kept.
final class AtOnce: NSObject, Sendable {
    private let body: @MainActor @Sendable () -> Void

    @MainActor init(_ name: Notification.Name, _ body: @escaping @MainActor @Sendable () -> Void) {
        self.body = body
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(come), name: name, object: nil, suspensionBehavior: .deliverImmediately
        )
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    /// On the thread that registered it.
    @objc private func come() { MainActor.assumeIsolated { body() } }
}
