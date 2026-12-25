import AppKit
import Common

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
    }).subtracting([getpid()])
    return bringStuckWindowsBack(recorded: recorded, screens: screens, apps: pids.map { pid in
        {
            let app = AXUIElementCreateApplication(pid)
            return (app.getIndividual(Ax.windowsAttr).valueOrNil ?? []).map { (UInt64($0.windowId), AxFrameTarget(app: app, window: $0.ax)) }
        }
    })
}

/// `apps` are the windows of each app. Each app is asked on a thread of its own, so one that doesn't answer holds up no
/// other.
func bringStuckWindowsBack<Target: FrameTarget>(recorded: [UInt64: CGRect], screens: [ScreenArea],
                                                apps: [@Sendable () -> [(id: UInt64, window: Target)]]) -> Int {
    let stuck = Counter(), done = DispatchGroup()
    for app in apps {
        Thread.detachNewThread(in: done) {
            let writer = FrameWriter()
            for (id, window) in app() {
                guard let frame = window.readFrame()?.cgRect, let home = WindowPlaces.home(ofStuck: frame, recorded: recorded[id], on: screens) else { continue }
                try? writer.write(to: window, Point(x: home.minX, y: home.minY), home.size, RunLoopJob(.nonCancellable))
                stuck.add()
            }
        }
    }
    done.wait()
    return stuck.value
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
