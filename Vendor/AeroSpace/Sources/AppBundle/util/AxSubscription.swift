import AppKit
import Common

/// The subscription is active as long as you keep this class in memory
final class AxSubscription {
    let obs: AXObserver
    let ax: AXUIElement
    let axThreadToken: AxAppThreadToken = axTaskLocalAppThreadToken ?? dieT("axTaskLocalAppThreadToken is not initialized")
    var notifKeys: Set<String> = []

    private init(obs: AXObserver, ax: AXUIElement) {
        axThreadToken.checkEquals(axTaskLocalAppThreadToken)
        self.obs = obs
        self.ax = ax
    }

    private func subscribe(_ key: String, _ windowId: UInt32?) -> AXError {
        axThreadToken.checkEquals(axTaskLocalAppThreadToken)
        // WorkspaceMenu: nobody follows this pointer, it is the number itself. See `noticedWindow`
        let error = unsafe AXObserverAddNotification(obs, ax, key as CFString, windowId.flatMap { unsafe UnsafeMutableRawPointer(bitPattern: UInt($0)) })
        if error == .success { notifKeys.insert(key) }
        return error
    }

    /// Empty if it can't be subscribed to
    static func bulkSubscribe(
        _ nsApp: NSRunningApplication,
        _ ax: AXUIElement,
        _ job: RunLoopJob,
        _ handlerToNotifKeyMapping: HandlerToNotifKeyMapping,
        windowId: UInt32? = nil, // WorkspaceMenu
    ) throws -> ResOrTimeout<[AxSubscription]> {
        var result: [AxSubscription] = []
        var visitedNotifKeys: Set<String> = []
        for unsafe (handler, notifKeys) in unsafe handlerToNotifKeyMapping {
            try job.checkCancellation()
            guard let obs = unsafe AXObserver.new(nsApp.processIdentifier, handler) else { return .succ([]) }
            let subscription = AxSubscription(obs: obs, ax: ax)
            for key: String in notifKeys {
                try job.checkCancellation()
                assert(visitedNotifKeys.insert(key).inserted)
                switch subscription.subscribe(key, windowId) {
                    case .success: break
                    case let error: return error.isNoAnswer ? .timeout : .succ([])
                }
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
            result.append(subscription)
        }
        return .succ(result)
    }

    deinit {
        axThreadToken.checkEquals(axTaskLocalAppThreadToken)
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
        for notifKey in notifKeys {
            AXObserverRemoveNotification(obs, ax, notifKey as CFString)
        }
    }
}

/// WorkspaceMenu: the window a notice is about, for observers that listen to one window. Its app isn't asked: a window that slides
/// says so at every step, and with a slow app the commands would wait behind all these questions.
func noticedWindow(_ context: UnsafeMutableRawPointer?) -> UInt32? { unsafe context.map { UInt32(truncatingIfNeeded: UInt(bitPattern: $0)) } }

typealias HandlerToNotifKeyMapping = [(AXObserverCallback, [String])]
