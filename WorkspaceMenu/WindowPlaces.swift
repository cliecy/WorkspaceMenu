import AppKit
import Darwin

// Where windows live, so none is lost off screen (§ window places).
//
// The engine hides the windows of workspaces that are not visible by parking them in a bottom corner of their
// display, with a sliver left on screen. Three things keep them from being lost there:
//  - Quitting normally (Quit, ⌘Q, AppleScript, logout, SIGTERM) moves every parked window back to where it was
//    before it was parked, on its workspace's display, within a time limit.
//  - While running, a record of which workspace each window is on (by window number and process) is kept on
//    disk, written at most every few seconds. A crash leaves the latest one behind.
//  - At launch, once the engine has taken over, windows that are still stuck off screen are pulled back onto
//    their display, and windows from the record go back to the workspaces they were on.
//
// All rects use the engine's coordinates: top-left origin, global, the same as Accessibility.

/// What the engine knows about one window. Mirrors `WorkspaceMenuWindowPlacement`.
struct WindowPlacement: Equatable, Sendable {
    enum State: Equatable, Sendable { case normal, minimized, hiddenApp, fullscreen, popup }

    var id: UInt64
    var pid: Int32
    var bundleId: String?
    var workspace: String?
    var workspaceVisible = false
    var state: State = .normal
    var floating = false
    var keepsGeometry = false
    var hiddenInCorner = false
    /// Where the window was before it was parked, as a fraction of `monitorFrame`'s size.
    var hiddenPosition: CGPoint?
    var floatingSize: CGSize?
    var tileFrame: CGRect?
    var monitorFrame: CGRect?
    var monitorVisibleFrame: CGRect?
}

/// One display: its full frame and the part without the menu bar and Dock.
struct ScreenArea: Equatable, Sendable {
    var frame: CGRect
    var visible: CGRect
}

enum WindowPlaces {
    /// A parked window keeps one point on screen; one that pushes back (iPhone Mirroring) stays within this
    /// distance of the edge, the same allowance the engine uses before parking it again.
    static let sliver: CGFloat = 100
    /// The smallest size kept as is. Anything smaller was not a real frame.
    static let minimumSize: CGFloat = 80

    // MARK: Geometry

    /// True when a window shows no more than a sliver on any display: parked in a corner, or left where a
    /// display used to be. A window that is simply small, or partly off one edge, is not stuck.
    static func isStuck(_ frame: CGRect, screens: [CGRect]) -> Bool {
        guard frame.width > 0, frame.height > 0, !screens.isEmpty else { return false }
        return screens.allSatisfy { screen in
            let part = frame.intersection(screen)
            guard !part.isNull, part.width > 0, part.height > 0 else { return true }
            return part.width < min(frame.width, sliver) || part.height < min(frame.height, sliver)
        }
    }

    /// A size that fits inside `area`. Unknown or tiny sizes become two thirds of it.
    static func reasonableSize(_ size: CGSize?, in area: CGRect) -> CGSize {
        guard let size, size.width >= minimumSize, size.height >= minimumSize else {
            return CGSize(width: (area.width * 2 / 3).rounded(), height: (area.height * 2 / 3).rounded())
        }
        return CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
    }

    /// Moves `rect` the least distance to lie inside `area`, shrinking it first when it is larger.
    static func fit(_ rect: CGRect, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(rect.width, area.width), height: min(rect.height, area.height))
        let x = min(max(rect.minX, area.minX), area.maxX - size.width)
        let y = min(max(rect.minY, area.minY), area.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    static func centered(_ size: CGSize, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
        return CGRect(x: (area.minX + (area.width - size.width) / 2).rounded(),
                      y: (area.minY + (area.height - size.height) / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// Where a parked window was before the engine parked it, on its workspace's display and inside the part of
    /// it windows may use. Without a saved position it is centred there. Its size is the floating size, or the
    /// last tile for a tiled window.
    static func unparkedFrame(_ window: WindowPlacement, fallback: ScreenArea) -> CGRect {
        let monitor = window.monitorFrame ?? fallback.frame
        let area = window.monitorVisibleFrame ?? fallback.visible
        let size = reasonableSize(window.floating ? window.floatingSize ?? window.tileFrame?.size
                                                  : window.tileFrame?.size ?? window.floatingSize, in: area)
        guard let position = window.hiddenPosition, position.x.isFinite, position.y.isFinite else {
            return centered(size, in: area)
        }
        let origin = CGPoint(x: monitor.minX + monitor.width * position.x, y: monitor.minY + monitor.height * position.y)
        let saved = CGRect(origin: origin, size: size)
        // Parked again before the engine saw it anywhere else (for example moved to another workspace right after a
        // relaunch): the saved spot is the corner itself, so centre it rather than leave it against the edge.
        if isStuck(saved, screens: [monitor]) { return centered(size, in: area) }
        return fit(saved, in: area)
    }

    // MARK: Quit

    /// The frame each window gets when WorkspaceMenu quits normally.
    /// - Parked windows go back to where they were before they were parked (`unparkedFrame`).
    /// - Visible windows whose geometry the user chose (Manual, Arrange by layout, pinned) stay where they are.
    /// - Other visible windows are centred on their display at their floating size, or the size of the display,
    ///   as before (the engine's own quit handler did the same).
    /// - Native fullscreen windows, popups, and minimized or hidden windows that are not parked are left alone.
    static func quitFrames(_ windows: [WindowPlacement], fallback: ScreenArea) -> [UInt64: CGRect] {
        var frames: [UInt64: CGRect] = [:]
        for window in windows {
            switch window.state {
            case .fullscreen, .popup: continue
            case .minimized, .hiddenApp: guard window.hiddenInCorner else { continue }
            case .normal: break
            }
            if window.hiddenInCorner {
                frames[window.id] = unparkedFrame(window, fallback: fallback)
            } else if !window.keepsGeometry {
                let area = window.monitorVisibleFrame ?? fallback.visible
                let size = window.floatingSize.map { reasonableSize($0, in: area) } ?? area.size
                frames[window.id] = centered(size, in: area)
            }
        }
        return frames
    }

    // MARK: Launch

    /// Where to put a window found stuck at launch: its frame from before the crash when the record has one that
    /// is on a display now, otherwise the centre of `bounds` (its workspace on its display) at its own size.
    static func rescueFrame(_ frame: CGRect, recorded: CGRect?, bounds: CGRect, screens: [CGRect]) -> CGRect {
        if let recorded, !isStuck(recorded, screens: screens), recorded.intersects(bounds) {
            return fit(recorded, in: bounds)
        }
        return centered(reasonableSize(frame.size, in: bounds), in: bounds)
    }

    /// The windows to move back to the workspaces the record has them on. Only windows the engine shows as
    /// normal windows, with the same number and the same process (and app, when both are known) as recorded:
    /// a number that came back for another window is a new window and stays where the engine put it.
    static func returns(_ record: [UInt64: WindowRecord.Entry], current: [WindowPlacement]) -> [(id: UInt64, workspace: String)] {
        matching(record, current: current).compactMap { window, entry -> (id: UInt64, workspace: String)? in
            guard window.state == .normal, !entry.workspace.isEmpty, entry.workspace != window.workspace else { return nil }
            return (window.id, entry.workspace)
        }
        .sorted { $0.id < $1.id }
    }

    /// Current windows that are the recorded window: the same number, the same process, and the same app when
    /// both are known. Window numbers are reused, so a number alone says nothing.
    static func matching(_ record: [UInt64: WindowRecord.Entry], current: [WindowPlacement])
        -> [(window: WindowPlacement, entry: WindowRecord.Entry)] {
        current.compactMap { window in
            guard let entry = record[window.id], entry.pid == window.pid,
                  entry.bundleId == nil || window.bundleId == nil || entry.bundleId == window.bundleId else { return nil }
            return (window, entry)
        }
    }
}

// MARK: - Record

/// Which workspace each window was on, written while WorkspaceMenu runs.
struct WindowRecord: Codable, Equatable, Sendable {
    static let currentVersion = 1

    struct Entry: Codable, Equatable, Sendable {
        var id: UInt64
        var pid: Int32
        var bundleId: String?
        var workspace: String
        /// For a parked window, where it was before it was parked.
        var frame: CGRect?
    }

    var version = Self.currentVersion
    /// When the Mac started (seconds since 1970). Window numbers start over after a restart.
    var boot: TimeInterval
    var saved: Date
    var windows: [Entry]

    init(boot: TimeInterval, saved: Date, windows: [Entry]) {
        self.boot = boot
        self.saved = saved
        self.windows = windows
    }

    /// Normal windows that are on a workspace, by number.
    init(_ placements: [WindowPlacement], boot: TimeInterval, saved: Date, fallback: ScreenArea) {
        let windows = placements.compactMap { window -> Entry? in
            guard window.state == .normal, let workspace = window.workspace, !workspace.isEmpty else { return nil }
            return Entry(id: window.id, pid: window.pid, bundleId: window.bundleId, workspace: workspace,
                         frame: window.hiddenInCorner ? WindowPlaces.unparkedFrame(window, fallback: fallback) : nil)
        }
        self.init(boot: boot, saved: saved, windows: windows.sorted { $0.id < $1.id })
    }

    /// The entries, or nothing when the record is from another start of the Mac or another format.
    func entries(boot current: TimeInterval) -> [UInt64: Entry] {
        guard version == Self.currentVersion, abs(boot - current) < 2 else { return [:] }
        return Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func decode(_ data: Data) -> WindowRecord? {
        try? JSONDecoder().decode(WindowRecord.self, from: data)
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    /// When this Mac started, from `kern.boottime`.
    static var bootTime: TimeInterval {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &time, &size, nil, 0) == 0 else { return 0 }
        return TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000
    }

    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WorkspaceMenu", isDirectory: true)
            .appendingPathComponent("window-workspaces.json")
    }
}

/// Keeps the record on disk without writing on every refresh: a change is written once `delay` has passed
/// since the first unwritten change, and nothing is written when the windows did not change.
@MainActor
final class WindowRecorder {
    let url: URL
    let boot: TimeInterval
    let delay: TimeInterval
    /// Runs `work` after `delay`. Tests replace it to step time by hand.
    var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    private(set) var writes = 0
    private var pending: WindowRecord?
    private var written: [WindowRecord.Entry]?
    private var scheduled = false

    init(url: URL = WindowRecord.defaultURL, boot: TimeInterval = WindowRecord.bootTime, delay: TimeInterval = 3) {
        self.url = url
        self.boot = boot
        self.delay = delay
    }

    /// The record the last run left, read once at launch before anything overwrites it.
    func load() -> WindowRecord? {
        (try? Data(contentsOf: url)).flatMap(WindowRecord.decode)
    }

    func note(_ placements: [WindowPlacement], fallback: ScreenArea, now: Date = Date()) {
        let record = WindowRecord(placements, boot: boot, saved: now, fallback: fallback)
        guard record.windows != (pending?.windows ?? written) else { return }
        pending = record
        guard !scheduled else { return }
        scheduled = true
        schedule(delay) { [weak self] in
            self?.scheduled = false
            self?.flush()
        }
    }

    /// Writes a pending change now, for example when quitting.
    func flush() {
        guard let record = pending, let data = record.encoded() else { return }
        pending = nil
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            written = record.windows
            writes += 1
        } catch {
            NSLog("WorkspaceMenu: could not save window workspaces: \(error.localizedDescription)")
        }
    }
}

// MARK: - Screens

enum ScreenGeometry {
    /// Every display in the engine's coordinates (top-left origin of the primary display), primary first.
    @MainActor static func areas() -> [ScreenArea] {
        let screens = NSScreen.screens
        guard let primary = screens.first?.frame.height else { return [] }
        func flip(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primary - rect.maxY, width: rect.width, height: rect.height)
        }
        return screens.map { ScreenArea(frame: flip($0.frame), visible: flip($0.visibleFrame)) }
    }

    @MainActor static var primary: ScreenArea {
        areas().first ?? ScreenArea(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                    visible: CGRect(x: 0, y: 25, width: 1440, height: 875))
    }
}

// MARK: - Launch and quit

/// What WindowPlacesController needs from the engine. `EmbeddedWindowEngine` provides it.
@MainActor
protocol WindowPlacesEngine: AnyObject {
    func placements() -> [WindowPlacement]
    func workspace(_ name: String) async -> EngineWorkspace?
    /// Every floating window of a workspace that is not parked or fullscreen, with its live frame, including dialogs
    /// and pinned windows (which `workspace(_:)` leaves out because arranging must not move them).
    func floatingWindows(_ name: String) async -> [LayoutWindow]
    @discardableResult func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int
    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)?
    /// Sets frames on quit and returns within `timeout` seconds.
    @discardableResult func restoreForQuit(_ frames: [UInt64: CGRect], timeout: TimeInterval) -> Int
}

@MainActor
final class WindowPlacesController {
    /// How long quitting may spend moving windows back.
    static let quitTimeout: TimeInterval = 2

    let recorder: WindowRecorder
    weak var engine: WindowPlacesEngine?
    /// Runs `move-node-to-workspace` for one window; true when it worked.
    var move: (_ id: UInt64, _ workspace: String) async -> Bool = { _, _ in false }
    var screens: () -> [ScreenArea] = { ScreenGeometry.areas() }
    /// The previous run's windows, kept from launch until the launch pass has run.
    private var previous: [UInt64: WindowRecord.Entry] = [:]
    /// Recording starts after the launch pass, so neither a crash during launch nor a launch while tiling is
    /// paused can replace the previous record before it was used.
    private(set) var recording = false
    private(set) var launched = false
    /// Tiling was paused when the engine became ready: the launch pass runs once it resumes.
    private(set) var waitingForResume = false
    /// The launch pass started by `note()` after tiling resumed.
    private(set) var resumed: Task<LaunchResult, Never>?
    private var running = false

    init(recorder: WindowRecorder? = nil) {
        self.recorder = recorder ?? WindowRecorder()
    }

    /// Reads the previous run's record. Call once at launch, before the engine starts.
    func loadPrevious() {
        previous = recorder.load()?.entries(boot: recorder.boot) ?? [:]
    }

    private var fallback: ScreenArea { screens().first ?? ScreenGeometry.primary }

    struct LaunchResult: Equatable {
        var rescued = 0
        var returned = 0
    }

    /// Once the engine has taken over: pulls windows that are still stuck off screen onto their workspace's
    /// display (where the record says they were, or centred), then moves recorded windows back to their
    /// workspaces. The engine then hides and lays them out by each workspace's mode as usual. While tiling is
    /// paused nothing can move, so the pass waits, keeping the previous record, until tiling resumes.
    @discardableResult
    func engineReady() async -> LaunchResult {
        guard let engine, !launched, !running else { return LaunchResult() }
        running = true
        defer { running = false }
        guard await engine.session(hotkey: false, { (true, "") }) != nil else {
            waitingForResume = true
            return LaunchResult()
        }
        waitingForResume = false
        defer {
            previous = [:]
            launched = true
            recording = true
            note()
        }
        var result = LaunchResult()
        let screens = screens().map(\.frame)
        let placements = engine.placements()
        let visible = Set(placements.filter(\.workspaceVisible).compactMap(\.workspace))
        // The record's spot is used only for the same window: same number and same process.
        let same = Dictionary(WindowPlaces.matching(previous, current: placements).map { ($0.entry.id, $0.entry) },
                              uniquingKeysWith: { first, _ in first })
        for name in visible.sorted() {
            guard let space = await engine.workspace(name) else { continue }
            // All floating windows, dialogs and pinned ones included: any of them can be stuck after a crash.
            let windows = await engine.floatingWindows(name)
            var frames: [UInt64: CGRect] = [:]
            for window in windows where WindowPlaces.isStuck(window.frame, screens: screens) {
                frames[window.id] = WindowPlaces.rescueFrame(window.frame, recorded: same[window.id]?.frame,
                                                             bounds: space.bounds, screens: screens)
            }
            guard !frames.isEmpty else { continue }
            let moved = await engine.session(hotkey: false) { (engine.setFrames(frames, workspace: name) > 0, "") }
            if moved?.ok == true { result.rescued += frames.count }
        }
        for item in WindowPlaces.returns(previous, current: engine.placements()) {
            if await move(item.id, item.workspace) { result.returned += 1 }
        }
        return result
    }

    /// Notes the current windows; the recorder writes them a few seconds later if they changed.
    func note() {
        if waitingForResume, !running, resumed == nil {
            // Workspaces load again only while tiling runs, so this is the moment it resumed.
            resumed = Task { @MainActor in
                let result = await engineReady()
                resumed = nil
                return result
            }
            return
        }
        guard recording, let engine else { return }
        recorder.note(engine.placements(), fallback: fallback)
    }

    /// Normal quit: saves the record, then moves parked windows back where they were, within `quitTimeout`.
    func quit() {
        guard let engine else { return }
        let placements = engine.placements()
        if recording {
            recorder.note(placements, fallback: fallback)
            recorder.flush()
        }
        recording = false
        let frames = WindowPlaces.quitFrames(placements, fallback: fallback)
        if !frames.isEmpty { engine.restoreForQuit(frames, timeout: Self.quitTimeout) }
    }
}
