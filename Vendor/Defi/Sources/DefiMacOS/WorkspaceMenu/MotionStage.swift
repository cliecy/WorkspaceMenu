import AppKit
import DefiModel
import Synchronization

/// Everything the host needs from Defi and from the system. Tests put a fake in its place.
protocol MotionStage: AnyObject, Sendable {
    // From any thread.
    var isMoving: Bool { get }
    /// The overlay itself is up, asked of its layer.
    func isCovering(_ display: CGDirectDisplayID) -> Bool
    /// Takes the overlay away without asking Defi, the main thread or anything else that may hang.
    func hide(_ display: CGDirectDisplayID)
    func planner(for display: CGDirectDisplayID) -> MotionPlanner?

    // On Defi's queue.
    /// Nil when the cover is up, otherwise why not.
    @NavigationActor func begin(_ slide: MotionPlanner.Slide, rows: [MotionScene.Row], floating: Set<CGWindowID>,
        closed: Set<CGWindowID>, on display: CGDirectDisplayID) -> String?
    @NavigationActor func cancel(_ reason: String, on display: CGDirectDisplayID, fading: Bool)
    @NavigationActor var lastRows: [MotionScene.Row] { get }

    // On the main thread.
    /// What keeps motion off as a whole, apart from the user's own choice.
    @MainActor func obstacle() -> String?
    /// Runs Defi's overlays and captures. Off drops every picture.
    @MainActor func setRunning(_ running: Bool)
    /// Reads the displays again and prepares an overlay and a wallpaper for each.
    @MainActor func refreshDisplays()
    /// Finds the overlays' layers for `isCovering` and `hide`. False if this display has none yet.
    @MainActor func findOverlay(_ display: CGDirectDisplayID) -> Bool
    @MainActor func noteWindows(_ windows: [MotionWindow])
    @MainActor func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>)
    @MainActor func observe(_ host: MotionHost)
    @MainActor var overlayWindows: Set<CGWindowID> { get }
    @MainActor var pictureBytes: Int { get }
    func noteInput()
    var missingCalls: [String] { get }
}

/// The real one.
final class DefiStage: MotionStage {
    private struct Root: @unchecked Sendable { let layer: CALayer }
    private let roots = Mutex<[CGDirectDisplayID: Root]>([:])
    @MainActor private var running = false
    @MainActor private var pressure: (any DispatchSourceMemoryPressure)?
    @NavigationActor private var submissions: UInt64 = 0

    var isMoving: Bool { RibbonProxyStore.shared.isMoving }

    func isCovering(_ display: CGDirectDisplayID) -> Bool {
        roots.withLock { $0[display] }.map { Self.isUp($0.layer) } ?? false
    }

    /// Shown, and with pictures on it. AppKit shows a new overlay's layer once by itself, when it holds nothing but
    /// the wallpaper; Defi adds the pictures for a motion and removes them all at its end.
    static func isUp(_ root: CALayer) -> Bool { !root.isHidden && (root.sublayers?.count ?? 0) > 1 }

    func hide(_ display: CGDirectDisplayID) {
        guard let root = roots.withLock({ $0[display] }) else { return }
        Self.hide(root.layer)
    }

    /// The transaction belongs to the calling thread, so it reaches the screen without the main thread.
    static func hide(_ root: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.isHidden = true
        CATransaction.commit()
        CATransaction.flush()
    }

    func planner(for display: CGDirectDisplayID) -> MotionPlanner? {
        let store = RibbonProxyStore.shared, screens = store.allScreens
        guard let screen = screens.first(where: { $0.displayID == display }) else { return nil }
        let settles = store.settled
        return MotionPlanner(
            area: screen.overlayArea.motionFrame, areas: screens.map(\.overlayArea.motionFrame),
            ownPid: getpid(), ownBundleId: Bundle.main.bundleIdentifier ?? "",
            hasPicture: { WindowCaptureStore.shared.picture($0.motion) != nil },
            settled: { id, asked in
                guard let settle = settles[id.motion], settle.matches(asked.motion) else { return asked }
                return settle.apply(to: asked.motion).motionFrame
            }
        )
    }

    @NavigationActor func begin(_ slide: MotionPlanner.Slide, rows: [MotionScene.Row], floating: Set<CGWindowID>,
        closed: Set<CGWindowID>, on display: CGDirectDisplayID) -> String? {
        guard let area = RibbonProxyStore.shared.allScreens.first(where: { $0.displayID == display })?.overlayArea
        else { return MotionReason.display }
        RibbonProxyStore.shared.onScreen = rows.map { ($0.id.motion, $0.pid, $0.layer, $0.frame.motion) }
        RibbonProxyPresenter.floatingWindowIDs = Set(floating.map(\.motion))
        submissions += 1
        let presenter = RibbonProxyPresenter.on(display)
        let covered = presenter.begin(
            windows: slide.windows, viewport: area, generation: submissions,
            nativeTargets: slide.nativeTargets, requestedTargets: slide.requested,
            duration: ribbonProxySpringDuration, selectedWindowID: slide.focused,
            managedWindowIDs: slide.managed, hiddenWindowIDs: Set(closed.map(\.motion)),
            isLayoutTransform: slide.isLayout
        )
        return covered ? nil : presenter.lastFallback
    }

    @NavigationActor func cancel(_ reason: String, on display: CGDirectDisplayID, fading: Bool) {
        let presenter = RibbonProxyPresenter.on(display)
        if fading { presenter.cancelFading() } else { presenter.cancel(reason) }
    }

    @NavigationActor var lastRows: [MotionScene.Row] {
        RibbonProxyStore.shared.onScreen.compactMap { row in
            CGWindowID(exactly: row.id.rawValue).map {
                MotionScene.Row(id: $0, pid: row.processID, layer: row.layer, frame: row.frame.motionFrame)
            }
        }
    }

    @MainActor func obstacle() -> String? {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return MotionReason.reduceMotion }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return MotionReason.lowPower }
        if !windowCaptureService.canCaptureDirect { return MotionReason.captureCall }
        // While granted, this is a cached answer; while denied, it asks the system every time (10 to 30 ms).
        if !ScreenCaptureAccess.shared.isGranted() { return MotionReason.permission }
        return nil
    }

    @MainActor func setRunning(_ running: Bool) {
        self.running = running
        // Turns the renderer on or off with it, on the main thread.
        NavigationActor.enqueue { [self] in
            RibbonProxyPresenter.enabled = running
            // They also hold the wallpaper. Not earlier: until here the watchdog may need them.
            if !running { roots.withLock { $0 = [:] } }
        }
        if !running { dropPictures() }
    }

    /// Now, and again once a capture that was under way has put its picture back.
    @MainActor private func dropPictures() {
        WindowCaptureStore.shared.clear()
        Task { [weak self] in
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !self.running else { return }
                WindowCaptureStore.shared.clear()
                if !WindowCaptureCache.shared.isCapturing { return }
            }
        }
    }

    @MainActor func refreshDisplays() { RibbonProxyRenderer.shared.refreshEnvironment() }

    @MainActor func findOverlay(_ display: CGDirectDisplayID) -> Bool {
        guard let screen = RibbonProxyStore.shared.allScreens.first(where: { $0.displayID == display }) else { return false }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let panel = RibbonProxyRenderer.shared.surfaceWindowIDs
            .compactMap { NSApplication.shared.window(withWindowNumber: Int($0)) }
            .first { Self.covers($0.frame, screen.overlayArea, primaryHeight: primaryHeight) }
        let root = panel?.contentView?.layer.map(Root.init)
        roots.withLock { $0[display] = root }
        return root != nil
    }

    /// Whether an overlay with this AppKit frame lies on this area, which counts from the top.
    static func covers(_ frame: CGRect, _ area: Rect, primaryHeight: CGFloat) -> Bool {
        CGRect(x: area.x, y: primaryHeight - area.y - area.height, width: area.width, height: area.height)
            .isClose(to: frame, within: 1)
    }

    @MainActor func noteWindows(_ windows: [MotionWindow]) {
        let screens = RibbonProxyStore.shared.allScreens, own = getpid()
        let noted = Set(windows.map(\.id.motion))
        // Our own Settings window stands still on the cover, so it needs a picture as well.
        let ownWindows = RibbonProxyStore.shared.onScreen.filter {
            $0.processID == own && $0.layer == 0 && !noted.contains($0.id)
        }
        func distance(_ frame: Rect) -> Double {
            screens.map { ribbonProxyDistance(frame, $0.overlayArea) }.min() ?? 0
        }
        WindowCaptureCache.shared.noteWindows(windows.map {
            RibbonProxyRefresh(id: $0.id.motion, appID: $0.bundleId.isEmpty ? "?" : $0.bundleId, processID: $0.pid,
                frame: $0.now.motion, distance: distance($0.now.motion))
        } + ownWindows.map {
            RibbonProxyRefresh(id: $0.id, appID: Bundle.main.bundleIdentifier ?? "?", processID: own,
                frame: $0.frame, distance: distance($0.frame))
        }, afterLanding: false)
    }

    @MainActor func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) {
        WindowCaptureCache.shared.setFullscreenDisplays(displays)
    }

    @MainActor var overlayWindows: Set<CGWindowID> { RibbonProxyRenderer.shared.surfaceWindowIDs }

    @MainActor var pictureBytes: Int {
        WindowCaptureStore.shared.byteCount + WindowCaptureStore.shared.backgroundByteCount
    }

    func noteInput() { wakeKeepWarmOnInput() }

    var missingCalls: [String] {
        typealias Call = @convention(c) () -> Void
        func has(_ names: String...) -> Bool { names.contains { SkyLight.symbol($0, as: Call.self) != nil } }
        var missing: [String] = []
        if SkyLight.mainConnectionID == nil { missing.append("SLSMainConnectionID") }
        if !has("CGSHWCaptureWindowList", "SLSHWCaptureWindowList") { missing.append("CGSHWCaptureWindowList") }
        if windowCaptureComposite == nil { missing.append("CGWindowListCreateImage") }
        if !has("SLSWindowQueryWindows") || !has("SLSWindowIteratorGetParentID") { missing.append("SLSWindowQueryWindows") }
        if ribbonProxyClearEventShape == nil { missing.append("CGSSetWindowEventShape") }
        return missing
    }

    // MARK: - System events

    @MainActor func observe(_ host: MotionHost) {
        func on(_ center: NotificationCenter, _ names: [Notification.Name], _ event: MotionHost.SystemEvent) {
            for name in names {
                center.addObserver(forName: name, object: nil, queue: .main) { [weak host] _ in
                    MainActor.assumeIsolated { host?.system(event) }
                }
            }
        }
        let app = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        on(app, [NSApplication.didChangeScreenParametersNotification], .displays)
        on(app, [NSApplication.willTerminateNotification], .quit)
        on(app, [.NSProcessInfoPowerStateDidChange], .settings)
        on(workspace, [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification], .settings)
        on(workspace, [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification], .sleep)
        on(workspace, [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification], .wake)
        on(workspace, [NSWorkspace.sessionDidResignActiveNotification], .sessionLeft)
        on(workspace, [NSWorkspace.sessionDidBecomeActiveNotification], .sessionBack)
        on(distributed, [Notification.Name("com.apple.screenIsLocked")], .lock)
        on(distributed, [Notification.Name("com.apple.screenIsUnlocked")], .unlock)
        NavigationActor.enqueue { [weak host] in
            RibbonProxyPresenter.onMotionStopped = { [weak host] in host?.motionStopped() }
        }

        // Defi listens for this only in its Overview, which we did not take.
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        pressure.setEventHandler { [weak pressure] in
            guard let events = pressure?.data else { return }
            WindowCaptureStore.shared.applyMemoryPressure(events)
            guard events.contains(.normal) else { return }
            // A critical moment dropped the wallpapers, and no motion starts without one.
            MainActor.assumeIsolated {
                guard RibbonProxyRenderer.shared.enabled else { return }
                for screen in RibbonProxyStore.shared.allScreens
                where WindowCaptureStore.shared.background(screen.displayID) == nil {
                    WindowCaptureCache.shared.requestBackground(screen)
                }
            }
        }
        pressure.activate()
        self.pressure = pressure
    }
}
