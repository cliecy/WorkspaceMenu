import Common
import Foundation

/// WorkspaceMenu: the windows on their way out of a hiding corner. A layout pass asks for the frames of the windows
/// to show without waiting for their apps, so the pass waits here before it hides the old ones: otherwise a slow app
/// leaves the bare desktop on screen. All layout passes share this list. A pass that starts in the middle of a switch
/// no longer sees these windows as hidden, and would hide the old ones at once.
@MainActor
final class CornerArrivals {
    static let shared = CornerArrivals()

    /// How long one window can hold back hiding, counted from when it was first asked to leave its corner.
    static let defaultLimit: Duration = .milliseconds(300)
    var limit = defaultLimit
    /// How long the focused window can hold back the focus. Until then keys go to the old window.
    static let defaultFocusLimit: Duration = .milliseconds(100)
    var focusLimit = defaultFocusLimit

    private struct Arrival {
        let window: Window
        let generation: Int
        /// `hiddenProportionalPosition` from before it was asked to leave.
        let position: Point
        let deadline: ContinuousClock.Instant
        let focusDeadline: ContinuousClock.Instant
        /// Windows that are sent no frame (their app is hidden, they are being dragged) are never waited for.
        var isMoving = false
    }

    private var arrivals: [OpaqueWindowId: Arrival] = [:]
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var lastId = 0
    private var focusWaits = 0

    /// A session has decided on a focus that macOS doesn't know yet. What macOS says until then is out of date.
    var isHoldingFocus: Bool { focusWaits > 0 }

    /// The window stops counting as hidden. Its frame follows.
    func leave(_ window: Window, position: Point) {
        lastId += 1
        arrivals[window.windowId] = Arrival(window: window, generation: lastId, position: position,
                                            deadline: .now + limit, focusDeadline: .now + focusLimit)
    }

    /// A frame with a position is about to be sent. Call the result on any thread once the app has taken it. A frame
    /// replaced by another one doesn't call it: the other one does.
    func willMove(_ window: Window) -> (@Sendable () -> Void)? {
        let id = window.windowId
        guard let generation = arrivals[id]?.generation else { return nil }
        arrivals[id]?.isMoving = true
        return {
            Task.startUnstructured { @MainActor in
                // The window may have been hidden and shown again since.
                if self.arrivals[id]?.generation == generation { self.forget(id) }
            }
        }
    }

    /// Where the window was before it was hidden, if its app has not moved it out of the corner yet.
    func positionIfStillParked(_ window: Window) -> Point? {
        arrivals[window.windowId].flatMap { $0.isMoving ? $0.position : nil }
    }

    func forget(_ id: OpaqueWindowId) {
        if arrivals.removeValue(forKey: id) != nil { wakeWaiters() }
    }

    func forgetAll() {
        arrivals = [:]
        wakeWaiters()
    }

    /// The tree changed: windows that closed, were minimized, went to native fullscreen or whose app was hidden don't
    /// come out any more. Waiting passes also look again at which workspaces are visible.
    func forgetGone() {
        for (id, arrival) in arrivals {
            switch arrival.window.windowParentCases {
                case .tilingContainer, .floatingWindowsContainer: break
                default: arrivals[id] = nil
            }
        }
        wakeWaiters()
    }

    /// Returns when the windows of all visible workspaces have left their corners, or when their time is up.
    func wait() async throws {
        while let deadline = latestDeadline {
            try checkCancellation(.cancellable)
            await waitForChange(until: deadline)
        }
        try checkCancellation(.cancellable)
    }

    /// Returns when the window's app has taken its new frame, or when its time is up. Assistive programs react to an app
    /// coming to the front by switching on what makes its windows slide, so the move goes first (`FrameWriter`).
    /// Never throws: a session that has decided on a focus also sends it.
    func waitToFocus(_ window: Window) async {
        guard let arrival = arrivals[window.windowId] else { return }
        focusWaits += 1
        defer { focusWaits -= 1 }
        while !Task.isCancelled, .now < arrival.focusDeadline, window.nodeWorkspace?.isVisible == true,
              let current = arrivals[window.windowId], current.generation == arrival.generation, current.isMoving
        {
            await waitForChange(until: arrival.focusDeadline)
        }
    }

    // periphery:ignore - for tests
    var waiterCount: Int { waiters.count }

    private var latestDeadline: ContinuousClock.Instant? {
        let now = ContinuousClock.now
        return arrivals.values
            .filter { $0.isMoving && $0.deadline > now && $0.window.nodeWorkspace?.isVisible == true }
            .map(\.deadline)
            .max()
    }

    private func waitForChange(until deadline: ContinuousClock.Instant) async {
        lastId += 1
        let id = lastId
        let timer = Task.startUnstructured { @MainActor in
            try? await Task.sleep(until: deadline, clock: .continuous)
            self.waiters.removeValue(forKey: id)?.resume()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiters[id] = $0 }
        } onCancel: {
            Task.startUnstructured { @MainActor in self.waiters.removeValue(forKey: id)?.resume() }
        }
        timer.cancel()
    }

    private func wakeWaiters() {
        let woken = waiters.sorted { $0.key < $1.key } // First come, first served, so that a run of tests can be repeated
        waiters = [:]
        for (_, waiter) in woken { waiter.resume() }
    }
}

/// WorkspaceMenu: a frame sent to an app. Several layout passes run during one workspace switch and ask for the same
/// frames. Sending an unfinished one again would start it over, and a slow app would show its window later each time.
struct FrameJob {
    struct Target: Equatable {
        let nativeWindowId: UInt32
        let topLeft: Point?
        let size: CGSize?
    }

    let job: RunLoopJob
    var target: Target? = nil

    func cancel() { job.cancel() }
    func isUnderWay(to target: Target) -> Bool { self.target == target && !job.isCancelled && !job.isFinished }
}
