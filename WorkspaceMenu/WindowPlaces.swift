import AppKit
import Darwin
#if INTEGRATED
import Common
#endif

// Where windows live, so a restart changes nothing and none is lost off screen (§ window places).
//
//  - While running, the arrangement (windows, workspaces and displays: SavedArrangement.swift) is kept on disk,
//    written at most every few seconds. A crash leaves the latest one behind.
//  - Before the engine starts it gets what the last run left, and puts everything back by itself (SavedPlaces.swift).
//    Some windows turn up later, after a login as their apps open one by one. For a while their places stay free.
//  - Quitting normally (Quit, ⌘Q, AppleScript, logout, SIGTERM) moves every parked window back to where it belongs,
//    within a time limit.
//
// While the screen is locked the engine sees no windows. Nothing is recorded then, and no time passes for windows that
// are still missing, until the screen is unlocked and the engine has found the windows again.

// MARK: - File

/// The arrangement on disk. The old file stays whole until the new one is: a crash in the middle, also of the Mac,
/// leaves one or the other.
struct ArrangementFile: Sendable {
    var url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WorkspaceMenu", isDirectory: true)
        .appendingPathComponent("window-workspaces.json")

    /// Where the new one is written. A crash may leave it behind; nothing reads it.
    var unfinished: URL { url.appendingPathExtension("new") }

    func read() -> SavedArrangement? { (try? Data(contentsOf: url)).flatMap(SavedArrangement.decode) }

    func write(_ arrangement: SavedArrangement) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(unfinished.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try file.write(contentsOf: arrangement.encoded())
        // The text reaches the disk before the name does
        if fcntl(descriptor, F_BARRIERFSYNC) != 0 { try file.synchronize() }
        try file.close()
        guard rename(unfinished.path, url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}

/// Keeps the arrangement on disk without work on every layout pass: `delay` after the first change since the last look
/// it looks again, and it writes only what a restart would miss.
@MainActor
final class WindowRecorder {
    /// A window that is gone keeps its place in the file for this long (seconds). When the user logs out, the apps quit
    /// one after another, some before WorkspaceMenu, and all of them have to be there when they come back.
    static let goneTime: TimeInterval = 120

    let file: ArrangementFile
    let boot: TimeInterval
    let delay: TimeInterval
    /// Runs `work` after `delay`. Tests replace it to step time by hand.
    var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    var time: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Everything as it is now, or nil while what the engine sees can't be trusted.
    var capture: @MainActor () -> SavedArrangement? = { nil }
    private(set) var writes = 0
    /// What it saw last, with the windows that are gone since not long ago.
    private(set) var last: SavedArrangement?
    private var gone: [UInt64: TimeInterval] = [:]
    /// What is on disk, or about to be.
    private var written: SavedArrangement?
    private var scheduled = false
    private let queue = DispatchQueue(label: "WorkspaceMenu.WindowRecorder", qos: .utility)

    init(file: ArrangementFile = ArrangementFile(), boot: TimeInterval = WindowRecorder.bootTime, delay: TimeInterval = 3) {
        self.file = file
        self.boot = boot
        self.delay = delay
    }

    /// Something may have changed. Cheap: this is called in every layout pass.
    func note() {
        guard !scheduled else { return }
        scheduled = true
        schedule(delay) { [weak self] in
            self?.scheduled = false
            self?.save()
        }
    }

    /// Looks, and writes if something changed that a restart needs. `final` also writes the hints that change all the
    /// time, and waits until it is on disk.
    func save(final: Bool = false) {
        if let now = capture() { save(now, evenIfSame: final) }
        if final { finish() }
    }

    func save(_ now: SavedArrangement, evenIfSame: Bool = false) {
        let there = Set(now.windows.map(\.id)), time = time()
        let missing = last?.windows.filter { !there.contains($0.id) } ?? []
        gone = Dictionary(missing.map { ($0.id, gone[$0.id] ?? time) }, uniquingKeysWith: { first, _ in first })
            .filter { time - $0.value < Self.goneTime }
        let whole = last.map { now.keeping(missing.filter { gone[$0.id] != nil }, from: $0) } ?? now
        last = whole
        let lasting = whole.lasting
        guard evenIfSame || lasting != written else { return }
        written = lasting
        writes += 1
        queue.async { [file, weak self] in
            do {
                try file.write(whole)
            } catch {
                NSLog("WorkspaceMenu: could not save window places: \(error.localizedDescription)")
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.written = nil } } // The next look tries again
            }
        }
    }

    /// Waits for what is being written.
    func finish() { queue.sync {} }

    /// The windows in it that are there now. None after another start of the Mac or another login: numbers of windows
    /// start over then.
    func known(in saved: SavedArrangement, _ owners: [UInt64: Int32]) -> [SavedWindow] {
        guard let boot = saved.boot, abs(boot - self.boot) < 2 else { return [] }
        return saved.windows.filter { owners[$0.id] == $0.pid }
    }

    /// When this Mac started, from `kern.boottime`.
    nonisolated static var bootTime: TimeInterval {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &time, &size, nil, 0) == 0 else { return 0 }
        return TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000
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
    func arrangement() -> SavedArrangement
    /// Before the engine starts.
    func restore(_ saved: SavedArrangement?, sameSession: Bool)
    /// Saved windows that have not come back, or nil when the engine waits for nothing more.
    func missingWindows() -> [SavedWindow]?
    func stopWaiting()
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
    /// The titles the host knows, by window number.
    var titles: () -> [UInt64: String] = { [:] }
    /// Tiling is paused, so windows that come back can't go anywhere.
    var paused: () -> Bool = { false }
    var screens: () -> [ScreenArea] = { ScreenGeometry.areas() }
    /// The windows that exist, with their processes, whether or not the engine has found them.
    var windowOwners: () -> [UInt64: Int32] = { ScreenLock.windowOwners() }
    /// Waits between two looks at the engine. Tests replace it.
    var pause: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    /// The engine has started, and the app is not quitting: the arrangement is recorded.
    private(set) var ready = false
    /// Stays the same, so a title that is saved again has the same hash.
    private var salt = UInt64.random(in: 1 ... .max)

    init(recorder: WindowRecorder? = nil) {
        self.recorder = recorder ?? WindowRecorder()
        self.recorder.capture = { [weak self] in self?.capture() }
    }

    // MARK: Launch

    /// Hands the engine what the last run left. Call once at launch, before the engine starts.
    func begin() {
        let saved = recorder.file.read()
        let sameSession = saved.map { !recorder.known(in: $0, windowOwners()).isEmpty } ?? true
        if let saved, saved.salt != 0 { salt = saved.salt }
        waitingTime = sameSession ? 60 : 180
        engine?.restore(saved, sameSession: sameSession)
        _ = isHeld()
    }

    /// Once the engine has taken over. It has put back what it has found by now.
    func engineReady() {
        guard engine != nil, !ready else { return }
        ready = true
        if isHeld() { return settle() }
        note()
        waitForMissing()
    }

    // MARK: Windows that turn up late

    /// How long windows may take to come back, not counting the time the screen is locked or tiling is paused. After a
    /// restart of WorkspaceMenu they are all there; after one of the Mac, the apps open one by one.
    private(set) var waitingTime: TimeInterval = 60
    private var waited: TimeInterval = 0
    private var nextLook: TimeInterval = 1
    private(set) var waiting: Task<Void, Never>?

    /// The engine brings windows back by itself, as it finds them. This makes it look, and ends the waiting.
    private func waitForMissing() {
        guard waiting == nil, ready, let engine, engine.missingWindows() != nil else { return }
        waiting = Task { @MainActor in
            await waitForMissing(engine)
            waiting = nil
        }
    }

    private func waitForMissing(_ engine: WindowPlacesEngine) async {
        while let missing = engine.missingWindows() {
            guard waited < waitingTime else {
                engine.stopWaiting()
                break
            }
            await pause(1)
            guard ready, !isHeld() else { return } // `settle` goes on after the unlock
            if paused() { continue }
            waited += 1
            guard waited >= nextLook else { continue }
            nextLook *= 2
            // An app that didn't answer at first may not say when it does. Look again, less and less often.
            let owners = windowOwners()
            if missing.contains(where: { owners[$0.id] == $0.pid }) { _ = await engine.session(hotkey: false) { (true, "") } }
        }
        note()
    }

    // MARK: Locked screen

    /// How long the engine may take to find the windows again after an unlock. One that never comes back (its app
    /// hangs, or closed it meanwhile) holds up the others no longer than this.
    static let settleTimeout: TimeInterval = 12
    /// How long the system may still say "locked" after announcing the unlock.
    static let unlockLag: TimeInterval = 2
    private static let step: TimeInterval = 0.25

    /// Whether the screen is locked now. The host connects it to `ScreenLock`.
    var locked: () -> Bool = { false }
    /// The screen was locked and the engine has not found the windows again since. Nothing is recorded.
    private(set) var holding = false
    /// Waits for the windows after an unlock.
    private(set) var settling: Task<Void, Never>?
    private var settleAgain = false

    /// The screen was locked or unlocked, or another user took over or gave back the screen.
    func screenLockChanged(_ nowLocked: Bool) {
        if nowLocked { hold() } else { settle() }
    }

    private func isHeld() -> Bool {
        if locked() { hold() }
        return holding
    }

    /// Nothing the engine sees counts from now on. What it sees at this moment does, unless windows are already
    /// disappearing.
    private func hold() {
        guard !holding else { return }
        holding = true
        guard ready, let last = recorder.last, let now = arrangement() else { return }
        let owners = windowOwners(), there = Set(now.windows.map(\.id))
        if last.windows.allSatisfy({ there.contains($0.id) || owners[$0.id] != $0.pid }) { recorder.save(now) }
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
        // A session makes the engine look for windows. While tiling is paused there is none: the next look of the
        // recorder starts this again once it resumes.
        guard ready, await engine.session(hotkey: false, { (true, "") }) != nil else { return }
        let owners = windowOwners()
        let expected = (recorder.last ?? recorder.file.read())?.windows.filter { owners[$0.id] == $0.pid } ?? []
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
        note()
        waitForMissing()
    }

    // MARK: Recording

    /// Something may have changed. Called in every layout pass; the recorder looks a few seconds later.
    func note() { if ready { recorder.note() } }

    private func capture() -> SavedArrangement? {
        guard ready else { return nil }
        guard !isHeld() else {
            settle() // Nobody told us about the unlock, or tiling was paused then
            return nil
        }
        return arrangement()
    }

    private func arrangement() -> SavedArrangement? {
        guard var now = engine?.arrangement() else { return nil }
        let titles = titles()
        (now.boot, now.salt) = (recorder.boot, salt)
        for index in now.windows.indices {
            guard let title = titles[now.windows[index].id] else { continue }
            now.windows[index].title = SavedArrangement.hash(title: title, salt: salt)
        }
        return now
    }

    // MARK: Quit

    /// Normal quit: saves the arrangement, then moves parked windows back where they were, within `quitTimeout`. While
    /// the screen is locked only what was seen before counts, and windows may not move; the next launch then does it.
    func quit() {
        guard let engine else { return }
        recorder.save(final: true)
        ready = false
        let frames = WindowPlaces.quitFrames(engine.placements(), fallback: screens().first ?? ScreenGeometry.primary)
        if !frames.isEmpty { engine.restoreForQuit(frames, timeout: Self.quitTimeout) }
    }
}

// MARK: - Without the engine

/// `WorkspaceMenu --bring-windows-back`: for after a crash, when windows sit in a corner and the app doesn't start any
/// more. Starts no engine and shows nothing (EngineBridge.swift).
enum StuckWindows {
    static let argument = "--bring-windows-back"
}
