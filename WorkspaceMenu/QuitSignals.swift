import AppKit
import Darwin

/// `kill`, `killall`, `launchctl` and shutdown scripts send SIGTERM (or SIGHUP). Ending on the spot would leave
/// hidden windows in their corners, so the first signal asks the main thread to quit the normal way, which moves
/// them back. The signal is watched on a queue of its own, not the main thread: if the main thread hangs and has
/// not quit within `grace` seconds, the process ends anyway, and a second signal ends it at once. Windows left in
/// a corner then are pulled back at the next launch.
///
/// Dispatch delivers the signal to an ordinary queue (through kqueue), not inside a signal handler, so the
/// handler may do any work; the process-level disposition is SIG_IGN, which is async-signal-safe by itself.
final class QuitSignals: @unchecked Sendable {
    static let grace: TimeInterval = 5

    private let queue = DispatchQueue(label: "WorkspaceMenu.quitSignals")
    private var sources: [DispatchSourceSignal] = []
    /// Only touched on `queue`.
    private var received = false
    let grace: TimeInterval
    /// Starts a normal quit. Must not wait for the main thread.
    let quit: @Sendable () -> Void
    /// Ends the process now.
    let force: @Sendable (Int32) -> Void

    init(grace: TimeInterval = QuitSignals.grace,
         quit: @escaping @Sendable () -> Void = { DispatchQueue.main.async { NSApp.terminate(nil) } },
         force: @escaping @Sendable (Int32) -> Void = QuitSignals.endProcess) {
        self.grace = grace
        self.quit = quit
        self.force = force
    }

    func install(_ signals: [Int32] = [SIGTERM, SIGHUP]) {
        for number in signals {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [weak self] in self?.handle(number) }
            source.resume()
            sources.append(source)
        }
    }

    private func handle(_ number: Int32) {
        if received { return force(number) }
        received = true
        quit()
        queue.asyncAfter(deadline: .now() + grace) { [force] in force(number) }
    }

    /// Ends the process as that signal would have, so the exit status still says how it ended.
    static func endProcess(_ number: Int32) {
        signal(number, SIG_DFL)
        kill(getpid(), number)
        _exit(128 + number)
    }
}
