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
//    their display, and windows from the record go back to the workspaces they were on. Some apps show their
//    windows only seconds later, so for a while every recorded window that turns up still goes back.
//
// While the screen is locked the engine sees no windows, so nothing is recorded and the launch pass waits until the
// screen is unlocked and the engine has found the windows again.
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
        /// Floated on purpose, or floating because its workspace doesn't keep a layout. Not set for dialogs, which
        /// the engine floats by itself. Records written before 2.0 don't have it.
        var floating: Bool?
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

    /// Normal windows that are on a workspace, by number. Those in `missing` have yet to go back to where they were,
    /// so their old entries stay, whether or not the engine shows them somewhere now.
    init(_ placements: [WindowPlacement], missing: [UInt64: Entry] = [:], boot: TimeInterval, saved: Date, fallback: ScreenArea) {
        let windows = placements.compactMap { window -> Entry? in
            guard window.state == .normal, let workspace = window.workspace, !workspace.isEmpty else { return nil }
            return Entry(id: window.id, pid: window.pid, bundleId: window.bundleId, workspace: workspace,
                         frame: window.hiddenInCorner ? WindowPlaces.unparkedFrame(window, fallback: fallback) : nil,
                         floating: window.floating && window.keepsGeometry ? true : nil)
        }
        self.init(boot: boot, saved: saved,
                  windows: (windows.filter { missing[$0.id] == nil } + missing.values).sorted { $0.id < $1.id })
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
    /// True while what the engine sees can't be trusted (a locked screen).
    var isHeld: @MainActor () -> Bool = { false }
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

    func note(_ placements: [WindowPlacement], missing: [UInt64: WindowRecord.Entry] = [:], fallback: ScreenArea, now: Date = Date()) {
        let record = WindowRecord(placements, missing: missing, boot: boot, saved: now, fallback: fallback)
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
        // Noted just before the screen locked: fine, unless windows were already disappearing.
        if isHeld(), let kept = load()?.entries(boot: boot) {
            let noted = record.entries(boot: boot)
            guard kept.values.allSatisfy({ noted[$0.id]?.pid == $0.pid }) else { return }
        }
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
    /// Runs `layout floating` for one window; true when it worked.
    var float: (_ id: UInt64) async -> Bool = { _ in false }
    /// Whether a workspace keeps its layout, so a window that should float there has to be floated.
    var keepsLayout: (_ workspace: String) -> Bool = { _ in false }
    var screens: () -> [ScreenArea] = { ScreenGeometry.areas() }
    /// The previous run's windows, kept from launch until the launch pass has run.
    private var previous: [UInt64: WindowRecord.Entry] = [:]
    /// Recording starts after the launch pass, so neither a crash during launch nor a launch while tiling is
    /// paused can replace the previous record before it was used.
    private(set) var recording = false
    private(set) var launched = false
    /// Tiling was paused when the engine became ready: the launch pass runs once it resumes.
    private(set) var waitingForResume = false
    /// The pass started by `note()` after tiling resumed, or after macOS let the engine move windows again.
    private(set) var resumed: Task<LaunchResult, Never>?
    private var running = false
    /// Set by `permissionReturned()` until a pass has looked for stuck windows.
    private var mayBeStuck = false

    // MARK: Windows that turn up late

    /// How long after the launch pass a recorded window still goes back to its workspace. Time spent locked or
    /// paused doesn't count.
    static let lateTimeout: TimeInterval = 60
    /// Recorded windows that exist but have not gone back yet: the engine doesn't show them, or they couldn't move.
    private(set) var missing: [UInt64: WindowRecord.Entry] = [:]
    /// Where the engine put each missing window it has found since. Anywhere else is where the user moved it.
    private var foundOn: [UInt64: String] = [:]
    /// Found, but the move failed. Tried again at the next look.
    private var failed: Set<UInt64> = []
    /// Watches for the missing windows.
    private(set) var late: Task<Void, Never>?
    private var lateTime: TimeInterval = 0
    private var nextLook: TimeInterval = 1

    // MARK: Locked screen

    /// How long the engine may take to find the windows again after an unlock. One that never comes back (its app
    /// hangs, or closed it meanwhile) holds up the others no longer than this.
    static let settleTimeout: TimeInterval = 12
    /// How long the system may still say "locked" after announcing the unlock.
    static let unlockLag: TimeInterval = 2
    private static let step: TimeInterval = 0.25

    /// Whether the screen is locked now. The host connects it to `ScreenLock`.
    var locked: () -> Bool = { false }
    /// The windows that exist, with their processes, whether or not the engine has found them.
    var windowOwners: () -> [UInt64: Int32] = { ScreenLock.windowOwners() }
    /// Waits between two looks at the engine. Tests replace it.
    var pause: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    /// The screen was locked and the engine has not found the windows again since. Nothing is recorded.
    private(set) var holding = false
    /// Waits for the windows after an unlock, then runs the launch pass or records again.
    private(set) var settling: Task<Void, Never>?
    private var settleAgain = false
    /// The engine has started, and the app is not quitting.
    private var ready = false

    init(recorder: WindowRecorder? = nil) {
        self.recorder = recorder ?? WindowRecorder()
        self.recorder.isHeld = { [weak self] in self?.isHeld() ?? false }
    }

    private func isHeld() -> Bool {
        if locked() { holding = true }
        return holding
    }

    /// The screen was locked or unlocked, or another user took over or gave back the screen.
    func screenLockChanged(_ nowLocked: Bool) {
        if nowLocked { holding = true } else { settle() }
    }

    /// After an unlock: waits until the engine shows every window on record that still exists, then goes on.
    private func settle() {
        guard holding, ready, let engine else { return }
        guard settling == nil else {
            settleAgain = true
            return
        }
        settling = Task { @MainActor in
            await waitForWindows(engine)
            settling = nil
            if settleAgain {
                settleAgain = false
                settle()
            }
        }
    }

    private func waitForWindows(_ engine: WindowPlacesEngine) async {
        var lag: TimeInterval = 0
        while locked() {
            guard lag < Self.unlockLag else { return }
            await pause(Self.step)
            lag += Self.step
        }
        // A pass the lock interrupted ends first, still held, so it doesn't count as done.
        while running { await pause(Self.step) }
        // A session makes the engine look for windows. While tiling is paused there is none: `note()` starts this
        // again once it resumes.
        guard ready, await engine.session(hotkey: false, { (true, "") }) != nil else { return }
        let record = launched ? recorder.load()?.entries(boot: recorder.boot) ?? [:] : previous
        let owners = windowOwners()
        let expected = record.values.filter { owners[$0.id] == $0.pid }
        var waited: TimeInterval = 0
        var seen: Set<UInt64> = []
        var unchanged: TimeInterval = 0
        while waited < Self.settleTimeout {
            let current = Dictionary(engine.placements().map { ($0.id, $0.pid) }, uniquingKeysWith: { first, _ in first })
            if !expected.isEmpty {
                if expected.allSatisfy({ current[$0.id] == $0.pid }) { break }
            } else {
                // Nothing to compare with: some windows, and the same ones for a second.
                unchanged = Set(current.keys) == seen ? unchanged + Self.step : 0
                seen = Set(current.keys)
                if !seen.isEmpty, unchanged >= 1 { break }
            }
            await pause(Self.step)
            waited += Self.step
            guard ready, !locked() else { return }
            // Not more often: a new look cancels the one that is running.
            if waited.truncatingRemainder(dividingBy: 4) == 0 { _ = await engine.session(hotkey: false) { (true, "") } }
        }
        guard ready, !locked() else { return }
        holding = false
        guard !launched else {
            foundOn = [:] // The engine found every window anew
            note()
            return watchForLate()
        }
        let result = await engineReady()
        if result != LaunchResult() {
            NSLog("WorkspaceMenu: after the unlock, brought back \(result.rescued) stuck windows, returned \(result.returned) to their workspaces")
        }
    }

    // MARK: Launch

    /// Reads the previous run's record. Call once at launch, before the engine starts.
    func loadPrevious() {
        previous = recorder.load()?.entries(boot: recorder.boot) ?? [:]
        _ = isHeld()
    }

    private var fallback: ScreenArea { screens().first ?? ScreenGeometry.primary }

    struct LaunchResult: Equatable {
        var rescued = 0
        var returned = 0
    }

    /// Once the engine has taken over: pulls windows that are still stuck off screen onto their workspace's
    /// display (where the record says they were, or centred), then moves recorded windows back to their
    /// workspaces. The engine then hides and lays them out by each workspace's mode as usual. While tiling is
    /// paused nothing can move, so the pass waits, keeping the previous record, until tiling resumes. The same
    /// goes for a locked screen, where the engine sees no windows: the pass runs after the unlock. Recorded windows
    /// the engine hasn't found by then go back when it does (`bringBackLate`).
    @discardableResult
    func engineReady() async -> LaunchResult {
        guard let engine, !launched, !running else { return LaunchResult() }
        ready = true
        guard !isHeld() else {
            if !locked() { settle() }
            return LaunchResult()
        }
        running = true
        defer { running = false }
        guard await engine.session(hotkey: false, { (true, "") }) != nil else {
            waitingForResume = true
            return LaunchResult()
        }
        waitingForResume = false
        defer {
            // Locked meanwhile: the windows it didn't get to are still to do after the unlock.
            if !isHeld() {
                noteMissing(engine)
                previous = [:]
                launched = true
                recording = true
                note()
                watchForLate()
            }
        }
        failed = []
        let placements = engine.placements()
        let same = WindowPlaces.matching(previous, current: placements)
        var result = LaunchResult()
        result.rescued = await rescue(engine, placements, same)
        for item in same where item.window.state == .normal {
            switch await bringBack(item.window, item.entry, engine) {
            case .moved: result.returned += 1
            case .stays: break
            case .failed: failed.insert(item.entry.id)
            }
        }
        return result
    }

    /// Pulls windows that are stuck off screen onto their workspace's display: all of them, or only those in `ids`.
    /// The record's spot is used only for the same window: same number and same process.
    private func rescue(_ engine: WindowPlacesEngine, _ placements: [WindowPlacement],
                        _ same: [(window: WindowPlacement, entry: WindowRecord.Entry)], only ids: Set<UInt64>? = nil) async -> Int {
        let screens = screens().map(\.frame)
        let shown = placements.filter { $0.workspaceVisible && ids?.contains($0.id) != false }
        let recorded = Dictionary(same.map { ($0.entry.id, $0.entry.frame) }, uniquingKeysWith: { first, _ in first })
        var rescued = 0
        for name in Set(shown.compactMap(\.workspace)).sorted() {
            guard let space = await engine.workspace(name) else { continue }
            // All floating windows, dialogs and pinned ones included: any of them can be stuck after a crash.
            let windows = await engine.floatingWindows(name)
            var frames: [UInt64: CGRect] = [:]
            for window in windows where ids?.contains(window.id) != false && WindowPlaces.isStuck(window.frame, screens: screens) {
                frames[window.id] = WindowPlaces.rescueFrame(window.frame, recorded: recorded[window.id] ?? nil,
                                                             bounds: space.bounds, screens: screens)
            }
            guard !frames.isEmpty else { continue }
            let moved = await engine.session(hotkey: false) { (engine.setFrames(frames, workspace: name) > 0, "") }
            if moved?.ok == true { rescued += frames.count }
        }
        return rescued
    }

    private enum Return { case moved, stays, failed }

    /// Moves one window back to its recorded workspace, floating if it was. Focus and the shown workspaces stay.
    /// `window` is where the engine showed it; if it is somewhere else by now, the user moved it and it stays there.
    private func bringBack(_ window: WindowPlacement, _ entry: WindowRecord.Entry, _ engine: WindowPlacesEngine) async -> Return {
        func untouched() -> Bool {
            engine.placements().contains { $0.id == window.id && $0.pid == window.pid && $0.workspace == window.workspace && $0.state == .normal }
        }
        guard let from = window.workspace, !entry.workspace.isEmpty, untouched() else { return .stays }
        // Where the workspace doesn't keep a layout, every window floats anyway. An app rule may have floated it already.
        if entry.floating == true, keepsLayout(entry.workspace), !(window.floating && window.keepsGeometry && keepsLayout(from)) {
            guard await float(window.id) else { return .failed }
            // Tiling moved it; put it back before it is hidden with its workspace.
            if let frame = entry.frame, window.workspaceVisible, untouched() {
                _ = await engine.session(hotkey: false) { (engine.setFrames([window.id: frame], workspace: from) > 0, "") }
            }
            guard untouched() else { return .stays }
        }
        guard entry.workspace != from else { return .stays }
        return await move(window.id, entry.workspace) ? .moved : .failed
    }

    /// After the launch pass: what is left of the previous record, without windows that are gone.
    private func noteMissing(_ engine: WindowPlacesEngine) {
        let owners = windowOwners()
        let found = WindowPlaces.matching(previous, current: engine.placements()).filter { $0.window.state == .normal }
        let done = Set(found.map(\.entry.id)).subtracting(failed)
        missing = previous.filter { owners[$0.key] == $0.value.pid && !$0.value.workspace.isEmpty && !done.contains($0.key) }
        foundOn = Dictionary(found.filter { failed.contains($0.entry.id) }.compactMap { item in item.window.workspace.map { (item.entry.id, $0) } },
                             uniquingKeysWith: { first, _ in first })
    }

    private func watchForLate() {
        guard late == nil, launched, ready, !missing.isEmpty, let engine else { return }
        late = Task { @MainActor in
            await bringBackLate(engine)
            late = nil
        }
    }

    /// Brings missing windows back as the engine finds them, for `lateTimeout` at most. Stops while the screen is
    /// locked; `waitForWindows` starts it again.
    private func bringBackLate(_ engine: WindowPlacesEngine) async {
        while !missing.isEmpty, lateTime < Self.lateTimeout {
            await pause(Self.step)
            guard ready, !isHeld() else { return }
            lateTime += Self.step
            if lateTime >= nextLook {
                // An app that didn't answer at first may not say when it does, so make the engine look again, less
                // and less often. While tiling is paused there is no session, and nothing can move.
                nextLook *= 2
                while await engine.session(hotkey: false, { (true, "") }) == nil {
                    await pause(4)
                    guard ready, !isHeld() else { return }
                }
                guard ready, !isHeld() else { return }
                let owners = windowOwners()
                missing = missing.filter { owners[$0.key] == $0.value.pid }
                failed = []
            }
            await bringBackFound(engine)
            guard ready, !isHeld() else { return }
        }
        missing = [:]
        foundOn = [:]
        note()
    }

    private func bringBackFound(_ engine: WindowPlacesEngine) async {
        forgetMoved(engine)
        let placements = engine.placements()
        let found = WindowPlaces.matching(missing, current: placements).filter { $0.window.state == .normal && !failed.contains($0.entry.id) }
        guard !found.isEmpty else { return }
        for item in found { foundOn[item.entry.id] = item.window.workspace }
        var result = LaunchResult()
        result.rescued = await rescue(engine, placements, found, only: Set(found.map(\.entry.id)))
        for item in found {
            guard ready, !isHeld() else { return }
            switch await bringBack(item.window, item.entry, engine) {
            case .moved: result.returned += 1
            case .stays: break
            case .failed:
                failed.insert(item.entry.id)
                continue
            }
            missing[item.entry.id] = nil
        }
        note()
        if result != LaunchResult() {
            NSLog("WorkspaceMenu: windows found late: brought back \(result.rescued) stuck ones, returned \(result.returned) to their workspaces")
        }
    }

    /// A missing window that is no longer where the engine put it was moved by the user, who has the last word.
    private func forgetMoved(_ engine: WindowPlacesEngine) {
        for item in WindowPlaces.matching(missing, current: engine.placements()) {
            if let place = foundOn[item.entry.id], item.window.state == .normal, item.window.workspace != place { missing[item.entry.id] = nil }
        }
    }

    // MARK: Permission

    /// macOS lets the engine move windows again. If the permission went in the middle of a switch, a floating window on
    /// its way out of its corner never left it, and the engine takes it for shown. So the next `note()` first pulls the
    /// windows stuck on the workspaces on screen back, as at launch, and only then records where the windows are.
    func permissionReturned() { if launched { mayBeStuck = true } }

    private func pullBackStuck() async -> LaunchResult {
        running = true
        defer { running = false }
        guard let engine, await engine.session(hotkey: false, { (true, "") }) != nil else { return LaunchResult() }
        let placements = engine.placements()
        let record = recorder.load()?.entries(boot: recorder.boot) ?? [:]
        let rescued = await rescue(engine, placements, WindowPlaces.matching(record, current: placements))
        // Locked meanwhile: the windows it didn't get to are still to do after the unlock.
        mayBeStuck = isHeld()
        return LaunchResult(rescued: rescued)
    }

    /// Notes the current windows; the recorder writes them a few seconds later if they changed.
    func note() {
        guard !isHeld() else {
            if !locked() { settle() }
            return
        }
        if waitingForResume, !running, resumed == nil {
            // Workspaces load again only while tiling runs, so this is the moment it resumed.
            resumed = Task { @MainActor in
                let result = await engineReady()
                resumed = nil
                return result
            }
            return
        }
        if mayBeStuck {
            guard !running, resumed == nil else { return }
            resumed = Task { @MainActor in
                let result = await pullBackStuck()
                resumed = nil
                if !mayBeStuck { note() }
                return result
            }
            return
        }
        guard recording, let engine else { return }
        recorder.note(engine.placements(), missing: missing, fallback: fallback)
    }

    /// Normal quit: saves the record, then moves parked windows back where they were, within `quitTimeout`. While the
    /// screen is locked windows may not move; the next launch then pulls them back.
    func quit() {
        guard let engine else { return }
        ready = false
        let placements = engine.placements()
        if recording {
            // While locked, only what was noted before counts.
            if !isHeld() {
                forgetMoved(engine)
                recorder.note(placements, missing: missing, fallback: fallback)
            }
            recorder.flush()
        }
        recording = false
        let frames = WindowPlaces.quitFrames(placements, fallback: fallback)
        if !frames.isEmpty { engine.restoreForQuit(frames, timeout: Self.quitTimeout) }
    }
}
