import AppKit
import Common
import Synchronization

// WorkspaceMenu: after a crash, windows stay in the corners where the engine had parked them until the app runs again.
// This brings them back without the engine, also when it no longer starts: `WorkspaceMenu --bring-windows-back`.

/// Moves windows that are stuck off screen to where they were recorded, or to the middle of their display. All others stay
/// where they are. Call it only while nothing else parks windows, and with the Accessibility permission. Returns how many
/// windows were stuck.
public func workspaceMenuBringWindowsBack(recorded: [UInt64: CGRect], screens: [ScreenArea]) -> Int {
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1) // As in `initAppBundle`
    let frames = screens.map(\.frame)
    let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let pids = Set(list.compactMap { info -> pid_t? in
        guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0, let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), WindowPlaces.isStuck(frame, screens: frames) else { return nil }
        return (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    }).union(OwedFlags.shared.pids).subtracting([getpid()])
    return bringStuckWindowsBack(recorded: recorded, screens: screens, apps: pids.map { pid in
        {
            let app = AXUIElementCreateApplication(pid)
            let windows = Dictionary((app.getIndividual(Ax.windowsAttr).valueOrNil ?? []).map { (UInt32($0.windowId), $0.ax) }) { first, _ in first }
            let elements = LeftElements(app: app, windows: windows)
            return LeftApp(app: AxWriterApp(app: { elements.app }, window: { elements.windows[$0] }), windows: windows.keys.sorted(), debt: OwedFlags.shared.debt(of: pid))
        }
    })
}

/// They live on the one queue of their app.
private struct LeftElements: @unchecked Sendable {
    let app: AXUIElement
    let windows: [UInt32: AXUIElement]
}

/// An app as a crash left it.
struct LeftApp: Sendable {
    let app: any WriterApp
    let windows: [UInt32]
    /// Its flag may still be off, also when none of its windows is stuck.
    var debt = OwedFlags.Debt()
}

/// Each app is asked on a thread of its own, so one that doesn't answer holds up no other.
func bringStuckWindowsBack(recorded: [UInt64: CGRect], screens: [ScreenArea], apps: [@Sendable () -> LeftApp]) -> Int {
    let stuck = Mutex(0), done = DispatchGroup()
    for find in apps {
        Thread.detachNewThread(in: done) {
            let left = find()
            let writer = AppWriter(app: left.app, thread: QueueWriterThread(), debt: left.debt, news: { _ in })
            for id in left.windows {
                guard case .answer(let frame) = left.app.readFrame(id, limit: AppWriter.answerLimit),
                      let home = WindowPlaces.home(ofStuck: frame, recorded: recorded[UInt64(id)], on: screens) else { continue }
                writer.ask(id, WantedFrame(topLeft: Point(x: home.minX, y: home.minY), size: home.size))
                stuck.withLock { $0 += 1 }
            }
            _ = AppWriter.finish([writer], within: .seconds(3))
        }
    }
    done.wait()
    return stuck.withLock { $0 }
}

/// There is no engine whose thread for the app could do it.
private struct QueueWriterThread: WriterThread {
    private let queue = DispatchQueue(label: "WorkspaceMenu.StuckWindows")
    func run(_ body: @escaping @Sendable () -> Void) { queue.async(execute: body) }
    func run(after delay: Duration, _ body: @escaping @Sendable () -> Void) { queue.asyncAfter(deadline: .now() + delay / .seconds(1), execute: body) }
    var now: ContinuousClock.Instant { .now }
}

extension Thread {
    fileprivate static func detachNewThread(in group: DispatchGroup, _ body: @escaping @Sendable () -> Void) {
        group.enter()
        detachNewThread {
            body()
            group.leave()
        }
    }
}
