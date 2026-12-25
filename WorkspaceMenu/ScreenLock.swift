import AppKit

// While the screen is locked, or another user is at the Mac, Accessibility shows no windows. Whatever the engine
// reports then says nothing about where the windows are.

enum ScreenLock {
    /// True while the screen is locked or this session is not the one on the screen.
    static var isLocked: Bool { isLocked(CGSessionCopyCurrentDictionary() as? [String: Any]) }

    /// `CGSSessionScreenIsLocked` is there only while locked. Without a session dictionary nothing is known, so the
    /// screen counts as unlocked.
    static func isLocked(_ session: [String: Any]?) -> Bool {
        guard let session else { return false }
        if (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true { return true }
        return (session[kCGSessionOnConsoleKey as String] as? NSNumber)?.boolValue == false
    }

    /// The process that owns each window of the login session, on screen or not. Needs no permission.
    static func windowOwners() -> [UInt64: Int32] {
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return Dictionary(list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? NSNumber,
                  let pid = info[kCGWindowOwnerPID as String] as? NSNumber else { return nil }
            return (id.uint64Value, pid.int32Value)
        }, uniquingKeysWith: { first, _ in first })
    }
}

/// Reports locking and unlocking, and switching to another user and back.
@MainActor
final class ScreenLockWatcher: NSObject {
    private let changed: (_ locked: Bool) -> Void

    init(changed: @escaping (_ locked: Bool) -> Void) {
        self.changed = changed
        super.init()
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil,
                                suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil,
                                suspensionBehavior: .deliverImmediately)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(locked), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(unlocked), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    }

    @objc private func locked() { changed(true) }
    @objc private func unlocked() { changed(false) }
}

/// Reports that the user logs out, restarts the Mac or shuts it down, before any app quits, and that it was cancelled.
@MainActor
final class LogoutWatcher: NSObject {
    private let changed: (_ goesOn: Bool) -> Void

    init(changed: @escaping (_ goesOn: Bool) -> Void) {
        self.changed = changed
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(began), name: NSWorkspace.willPowerOffNotification, object: nil)
        // Not documented
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(cancelled), name: .init("com.apple.logoutCancelled"),
                                                            object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func began() { changed(true) }
    @objc private func cancelled() { changed(false) }
}
