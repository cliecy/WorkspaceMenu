import AppKit

// Windows hidden in screen corners must never be lost: quitting brings them back, and the arrangement is kept in a file
// that survives a crash, a locked screen and a logout. What the engine does with it is tested with the engine:
// Vendor/AeroSpace/Sources/AppBundleTests/workspaceMenu/RestartTest.swift and SavedArrangementTest.swift.

private func checkPlaces(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/WindowPlacesTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

// A landscape display with a Dock, and a portrait display to its right whose top is higher (top-left origin).
private let landscape = ScreenArea(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                   visible: CGRect(x: 0, y: 25, width: 1920, height: 1000))
private let portrait = ScreenArea(frame: CGRect(x: 1920, y: -367, width: 1080, height: 1920),
                                  visible: CGRect(x: 1920, y: -342, width: 1080, height: 1895))
private let bothScreens = [landscape.frame, portrait.frame]

/// Where the engine parks a window: one point left on screen at the bottom-left or bottom-right corner of the
/// display's visible frame (`hideInCorner`), or exactly at the corner for Zoom.
private func parkedBottomLeft(_ size: CGSize, on area: ScreenArea) -> CGRect {
    CGRect(x: area.visible.minX + 1 - size.width, y: area.visible.maxY - 1, width: size.width, height: size.height)
}

private func parkedBottomRight(_ size: CGSize, on area: ScreenArea, offset: CGFloat = 1) -> CGRect {
    CGRect(x: area.visible.maxX - offset, y: area.visible.maxY - offset, width: size.width, height: size.height)
}

private func inside(_ rect: CGRect, _ area: CGRect) -> Bool {
    rect.minX >= area.minX - 0.5 && rect.minY >= area.minY - 0.5 && rect.maxX <= area.maxX + 0.5 && rect.maxY <= area.maxY + 0.5
}

private func placement(_ id: UInt64, pid: Int32 = 100, bundleId: String? = "com.example.app", workspace: String? = "1",
                       visible: Bool = true, state: WindowPlacement.State = .normal, floating: Bool = false, hidden: Bool = false, position: CGPoint? = nil, size: CGSize? = nil,
                       tile: CGRect? = nil, on area: ScreenArea? = landscape) -> WindowPlacement {
    WindowPlacement(id: id, pid: pid, bundleId: bundleId, workspace: workspace, workspaceVisible: visible, state: state,
                    floating: floating, hiddenInCorner: hidden, hiddenPosition: position,
                    floatingSize: size, tileFrame: tile, monitorFrame: area?.frame, monitorVisibleFrame: area?.visible)
}

@MainActor
func testWindowPlaces() async {
    testStuckWindows()
    testUnparkedFrames()
    testQuitFrames()
    testHomes()
    testFile()
    await testRecorder()
    await testLaunchAndQuit()
    testLogout()
    await testLockedScreen()
    await testLateWindows()
    testQuitSignals()
    print("PASS: window places (stuck windows, quit frames, the arrangement's file, launch and quit)")
}

private func testStuckWindows() {
    let size = CGSize(width: 800, height: 600)
    checkPlaces(WindowPlaces.isStuck(parkedBottomLeft(size, on: landscape), screens: bothScreens), "Parked bottom-left on landscape")
    checkPlaces(WindowPlaces.isStuck(parkedBottomRight(size, on: portrait), screens: bothScreens), "Parked bottom-right on portrait")
    checkPlaces(WindowPlaces.isStuck(parkedBottomRight(size, on: portrait, offset: 0), screens: bothScreens), "Zoom parks with no point left")
    // iPhone Mirroring moves itself back to show a strip up to 100 pt wide
    checkPlaces(WindowPlaces.isStuck(CGRect(x: 2940, y: 1400, width: 400, height: 800), screens: bothScreens), "A 60 pt strip is stuck")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 2880, y: 1400, width: 400, height: 800), screens: bothScreens), "A 120 pt strip is reachable")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 100, y: 100, width: 800, height: 600), screens: bothScreens), "Fully visible")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 1700, y: 600, width: 600, height: 400), screens: bothScreens), "Across two displays")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 10, y: 40, width: 40, height: 30), screens: bothScreens), "Small but fully visible")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 1700, y: 40, width: 300, height: 300), screens: [landscape.frame]),
                "Partly off an edge with most of it visible")
    // The portrait display was unplugged: its windows are nowhere
    checkPlaces(WindowPlaces.isStuck(CGRect(x: 2100, y: 200, width: 800, height: 600), screens: [landscape.frame]), "Left on a missing display")
    checkPlaces(WindowPlaces.isStuck(CGRect(x: 100, y: 1075, width: 800, height: 600), screens: [landscape.frame]),
                "Only its title bar edge shows below the display")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 0, y: 0, width: 0, height: 0), screens: bothScreens), "No frame")
    checkPlaces(!WindowPlaces.isStuck(CGRect(x: 5000, y: 0, width: 800, height: 600), screens: []), "No displays known")

    // Without the engine
    let areas = [landscape, portrait]
    checkPlaces(WindowPlaces.home(ofStuck: CGRect(x: 100, y: 100, width: 800, height: 600), recorded: nil, on: areas) == nil, "One in view stays")
    for (area, frame) in [(landscape, parkedBottomLeft(size, on: landscape)), (portrait, parkedBottomRight(size, on: portrait))] {
        checkPlaces(WindowPlaces.home(ofStuck: frame, recorded: nil, on: areas) == WindowPlaces.home(size, recorded: nil, on: area), "Its corner says which display")
    }
    let recorded = CGRect(x: 60, y: 80, width: 700, height: 500)
    checkPlaces(WindowPlaces.home(ofStuck: parkedBottomRight(size, on: portrait), recorded: recorded, on: areas).map { landscape.visible.contains($0) && $0.origin == recorded.origin } == true,
                "Where it was recorded, also on another display")
    let gone = CGRect(x: 9000, y: 200, width: 800, height: 600)
    checkPlaces(WindowPlaces.home(ofStuck: gone, recorded: gone, on: [landscape]) == WindowPlaces.home(gone.size, recorded: nil, on: landscape), "Its display is gone")
}

private func testUnparkedFrames() {
    // A Manual window on the portrait display, parked at the corner: back to where it was, same size
    let manual = placement(1, workspace: "6", visible: false, floating: true, hidden: true,
                           position: CGPoint(x: 0.1, y: 0.1), size: CGSize(width: 540, height: 800), on: portrait)
    let back = WindowPlaces.unparkedFrame(manual, fallback: landscape)
    checkPlaces(back == CGRect(x: 2028, y: -175, width: 540, height: 800), "Manual window returns to its spot: \(back)")
    // An Auto-tile window returns to its last tile
    let tiled = placement(2, workspace: "2", visible: false, hidden: true, position: CGPoint(x: 0.5, y: 25.0 / 1080),
                          tile: CGRect(x: 960, y: 25, width: 960, height: 1000))
    checkPlaces(WindowPlaces.unparkedFrame(tiled, fallback: landscape) == CGRect(x: 960, y: 25, width: 960, height: 1000), "Tile restored")
    // A position near the bottom-right edge keeps the whole window visible
    let edge = placement(3, floating: true, hidden: true, position: CGPoint(x: 0.95, y: 0.95), size: CGSize(width: 600, height: 400))
    let edgeFrame = WindowPlaces.unparkedFrame(edge, fallback: landscape)
    checkPlaces(inside(edgeFrame, landscape.visible) && edgeFrame.size == CGSize(width: 600, height: 400), "Edge position kept on screen")
    // No saved position: centred, at its own size
    let unknown = placement(4, floating: true, hidden: true, size: CGSize(width: 600, height: 400))
    checkPlaces(WindowPlaces.unparkedFrame(unknown, fallback: landscape) == CGRect(x: 660, y: 325, width: 600, height: 400), "Centred")
    // Too large for the portrait display: shrunk to fit
    let huge = placement(5, floating: true, hidden: true, position: CGPoint(x: 0, y: 0), size: CGSize(width: 2560, height: 1440), on: portrait)
    let hugeFrame = WindowPlaces.unparkedFrame(huge, fallback: landscape)
    checkPlaces(hugeFrame == portrait.visible.intersection(hugeFrame) && hugeFrame.width == 1080, "Shrunk to the display: \(hugeFrame)")
    // A tiled window without a tile or a floating window without a size gets two thirds of the display
    let sizeless = placement(6, hidden: true, position: CGPoint(x: 0.2, y: 0.2))
    let sizelessFrame = WindowPlaces.unparkedFrame(sizeless, fallback: landscape)
    checkPlaces(sizelessFrame.size == CGSize(width: 1280, height: 667) && inside(sizelessFrame, landscape.visible), "Reasonable size")
    let tiny = placement(7, floating: true, hidden: true, size: CGSize(width: 10, height: 10))
    checkPlaces(WindowPlaces.unparkedFrame(tiny, fallback: landscape).width == 1280, "A tiny size is not kept")
    let broken = placement(8, floating: true, hidden: true, position: CGPoint(x: CGFloat.nan, y: 0), size: CGSize(width: 600, height: 400))
    checkPlaces(WindowPlaces.unparkedFrame(broken, fallback: landscape) == CGRect(x: 660, y: 325, width: 600, height: 400), "NaN position centres")
    // Its saved spot is the corner it was parked in: centred instead of pressed against the edge
    let parkedSpot = placement(10, floating: true, hidden: true, position: CGPoint(x: -799.0 / 1920, y: 1024.0 / 1080),
                               size: CGSize(width: 960, height: 1000))
    checkPlaces(WindowPlaces.unparkedFrame(parkedSpot, fallback: landscape) == CGRect(x: 480, y: 25, width: 960, height: 1000),
                "A corner spot is not a place to return to")
    // The tile counts for a tiled window, whatever it was parked from; not one on another display
    let tile = CGRect(x: 0, y: 25, width: 960, height: 1000)
    let moved = placement(11, hidden: true, position: CGPoint(x: 0.5, y: 0.5), tile: tile)
    checkPlaces(WindowPlaces.unparkedFrame(moved, fallback: landscape) == tile, "Its tile")
    let elsewhere = placement(12, hidden: true, tile: tile, on: portrait)
    checkPlaces(WindowPlaces.unparkedFrame(elsewhere, fallback: landscape) == CGRect(x: 1980, y: 106, width: 960, height: 1000),
                "Centred on its own display: \(WindowPlaces.unparkedFrame(elsewhere, fallback: landscape))")
    // A window outside every workspace (minimized) uses the fallback display
    let nowhere = placement(9, workspace: nil, state: .minimized, floating: true, hidden: true,
                            size: CGSize(width: 600, height: 400), on: nil)
    checkPlaces(inside(WindowPlaces.unparkedFrame(nowhere, fallback: portrait), portrait.visible), "Fallback display")
}

private func testQuitFrames() {
    let windows = [
        // Manual workspace on the portrait display, hidden
        placement(1, workspace: "6", visible: false, floating: true, hidden: true,
                  position: CGPoint(x: 0.1, y: 0.1), size: CGSize(width: 540, height: 800), on: portrait),
        // Auto-tile, hidden
        placement(2, workspace: "2", visible: false, hidden: true, position: CGPoint(x: 0, y: 25.0 / 1080),
                  tile: CGRect(x: 0, y: 25, width: 960, height: 1000)),
        // Arrange by layout or Manual, visible: the user's geometry stays
        placement(3, workspace: "1", floating: true, size: CGSize(width: 700, height: 500)),
        // Auto-tile, visible: its tile, also on another display, or centred if it has none yet
        placement(4, workspace: "1"),
        placement(12, workspace: "1", tile: CGRect(x: 960, y: 25, width: 960, height: 1000)),
        placement(13, workspace: "7", tile: CGRect(x: 1920, y: 605, width: 1080, height: 948), on: portrait),
        placement(5, state: .fullscreen, hidden: false),
        placement(6, workspace: nil, state: .minimized, floating: true, size: CGSize(width: 300, height: 300), on: nil),
        placement(7, workspace: nil, state: .minimized, floating: true, hidden: true, size: CGSize(width: 300, height: 300), on: nil),
        placement(8, state: .popup),
        // Floated by hand in an Auto-tile workspace on the portrait display, visible: it stays too
        placement(9, workspace: "7", floating: true, size: CGSize(width: 700, height: 500), on: portrait),
        // Arrange by layout, hidden on the landscape display
        placement(10, workspace: "3", visible: false, floating: true, hidden: true,
                  position: CGPoint(x: 0.25, y: 0.25), size: CGSize(width: 900, height: 600)),
        placement(11, workspace: "4", visible: false, state: .hiddenApp, floating: true, hidden: false),
    ]
    let frames = WindowPlaces.quitFrames(windows, fallback: landscape)
    checkPlaces(Set(frames.keys) == [1, 2, 4, 7, 10, 12, 13], "Windows moved on quit: \(frames.keys.sorted())")
    checkPlaces(frames[1] == CGRect(x: 2028, y: -175, width: 540, height: 800), "Portrait Manual window back on the portrait display")
    checkPlaces(frames[2] == CGRect(x: 0, y: 25, width: 960, height: 1000), "Tiled window back in its tile")
    checkPlaces(frames[4] == landscape.visible, "Visible tiled window fills its display")
    checkPlaces(inside(frames[7]!, landscape.visible), "Parked minimized window goes to the fallback display")
    checkPlaces(frames[12] == windows.first { $0.id == 12 }?.tileFrame && frames[13] == windows.first { $0.id == 13 }?.tileFrame,
                "Visible tiled windows keep their tiles")
    checkPlaces(frames[10] == CGRect(x: 480, y: 270, width: 900, height: 600), "Arrange-by-layout window back")
    for (id, frame) in frames {
        checkPlaces(!WindowPlaces.isStuck(frame, screens: bothScreens), "Window \(id) is reachable after quitting")
    }
    checkPlaces(WindowPlaces.quitFrames([], fallback: landscape).isEmpty, "Nothing to do")
}

private func testHomes() {
    let size = CGSize(width: 800, height: 600), spot = CGRect(x: 200, y: 100, width: 800, height: 600)
    checkPlaces(WindowPlaces.home(size, recorded: spot, on: landscape) == spot, "Back where it was")
    checkPlaces(WindowPlaces.home(size, recorded: nil, on: landscape) == CGRect(x: 560, y: 225, width: 800, height: 600), "Centred when nobody knows")
    checkPlaces(WindowPlaces.home(size, recorded: CGRect(x: 2028, y: -175, width: 540, height: 800), on: landscape)
                    == CGRect(x: 560, y: 225, width: 800, height: 600), "A frame on a missing display is not used")
    checkPlaces(WindowPlaces.home(size, recorded: parkedBottomLeft(size, on: landscape), on: landscape)
                    == CGRect(x: 560, y: 225, width: 800, height: 600), "Nor is a corner")
    checkPlaces(inside(WindowPlaces.home(size, recorded: CGRect(x: 1500, y: 700, width: 800, height: 600), on: landscape), landscape.visible), "Fitted")
    checkPlaces(WindowPlaces.home(CGSize(width: 3000, height: 2000), recorded: nil, on: landscape) == landscape.visible, "Shrunk to fit")
}

/// A folder of its own for the files of one test.
private func testFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenuTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// `places` by window number.
private func savedArrangement(_ places: [UInt64: String], boot: TimeInterval = PlacesRun.boot, pid: Int32 = 100) -> SavedArrangement {
    let windows = places.sorted { $0.key < $1.key }.map {
        SavedWindow(id: $0.key, pid: pid, bundleId: "com.example.app", workspace: $0.value, frame: CGRect(x: 200, y: 100, width: 800, height: 600))
    }
    let workspaces = Dictionary(grouping: windows, by: \.workspace).sorted { $0.key < $1.key }.map { name, windows in
        SavedWorkspace(name: name, tree: .tiles(vertical: false, equal: windows.map { .slot(Int($0.id)) }), recent: windows.map(\.id))
    }
    let display = SavedDisplay(name: "Wide", frame: landscape.frame, shows: "1", workspaces: workspaces.map(\.name))
    return SavedArrangement(boot: boot, saved: Date(timeIntervalSince1970: 1_800_000_000), salt: 7, focus: SavedFocus(workspace: "1"),
                            displays: [display], workspaces: workspaces, windows: windows)
}

private func testFile() {
    let folder = testFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = ArrangementFile(url: folder.appendingPathComponent("deeper", isDirectory: true).appendingPathComponent("places.json"))
    checkPlaces(file.read() == nil, "No file yet")
    let first = savedArrangement([1: "1", 2: "3"]), second = savedArrangement([1: "4", 2: "5", 3: "6"])
    try! file.write(first)
    checkPlaces(file.read() == first, "Written and read back, in a folder that wasn't there")
    checkPlaces((try? FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int) == 0o600, "Nobody else reads it")
    checkPlaces(!FileManager.default.fileExists(atPath: file.unfinished.path), "Nothing is left over")

    // A crash in the middle: the new one is half there, under another name
    try! second.encoded().prefix(100).write(to: file.unfinished)
    checkPlaces(file.read() == first, "The old one is whole")
    let old = try! FileHandle(forReadingFrom: file.url)
    try! file.write(second)
    checkPlaces(file.read() == second, "What a crash left over is in nobody's way")
    checkPlaces((try? old.readToEnd()) == first.encoded(), "The old one was never written to, only replaced")

    // It can't be written: the old one stays
    try! FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: file.url.deletingLastPathComponent().path)
    var failed = false
    do { try file.write(first) } catch { failed = true }
    try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.url.deletingLastPathComponent().path)
    checkPlaces(failed && file.read() == second, "A failed write says so and changes nothing")
}

@MainActor
private func testRecorder() async {
    let folder = testFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let recorder = WindowRecorder(file: ArrangementFile(url: folder.appendingPathComponent("places.json")), boot: PlacesRun.boot, delay: 3)
    var timers: [@MainActor () -> Void] = [], looks = 0
    var now: SavedArrangement? = savedArrangement([1: "1"])
    recorder.schedule = { delay, work in
        checkPlaces(delay == 3, "Waits before looking")
        timers.append(work)
    }
    recorder.capture = { looks += 1; return now }
    func fire() { let due = timers; timers = []; due.forEach { $0() }; recorder.finish() }
    var saved: [UInt64: String] { (recorder.file.read()?.windows ?? []).reduce(into: [:]) { $0[$1.id] = $1.workspace } }

    for _ in 0..<100 { recorder.note() }
    checkPlaces(timers.count == 1 && looks == 0, "A burst of layout passes costs nothing")
    now = savedArrangement([1: "3"])
    fire()
    checkPlaces(looks == 1 && recorder.writes == 1 && saved == [1: "3"], "One look and one write, of what is there by then")
    recorder.note()
    fire()
    checkPlaces(looks == 2 && recorder.writes == 1, "Nothing new, nothing written")
    // Titles, the order of use and where floating windows are change all the time: only with the next change
    now?.windows[0].title = 5
    now?.windows[0].frame?.origin.x += 40
    now?.saved = Date()
    recorder.note()
    fire()
    checkPlaces(recorder.writes == 1, "Hints alone are not worth a write")
    recorder.save(final: true)
    checkPlaces(recorder.writes == 2 && recorder.file.read()?.windows.first?.title == 5, "Quitting writes them too, at once")
    now = nil
    recorder.note()
    fire()
    recorder.save(final: true)
    checkPlaces(recorder.writes == 2, "Nothing is written while the engine sees nothing")

    // What has closed is gone, with its place
    for left in [[1: "1", 2: "3", 3: "3"], [1: "1", 3: "5"], [3: "5", 4: "2"]] as [[UInt64: String]] {
        now = savedArrangement(left)
        recorder.note()
        fire()
        checkPlaces(recorder.file.read()?.windows == now?.windows && recorder.file.read()?.workspaces == now?.workspaces, "As it is now: \(saved)")
    }

    // A failed write is made up for at the next look
    try! FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    now = savedArrangement([3: "6", 4: "2"])
    recorder.save(final: true)
    try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    checkPlaces(saved[3] == "5", "Not written")
    try? await Task.sleep(nanoseconds: 50_000_000) // The main queue hears of it
    recorder.note()
    fire()
    checkPlaces(saved[3] == "6", "The next look tries again")
}

/// Stands in for the embedded engine: windows are where the test says, and those that are missing are waited for.
@MainActor
private final class FakePlacesEngine: WindowPlacesEngine {
    var current: [WindowPlacement] = []
    var restored: (saved: SavedArrangement?, sameSession: Bool)?
    var quitFrames: [UInt64: CGRect]?
    var quitTimeout: TimeInterval?
    var paused = false
    var sessions = 0
    private var saved: SavedArrangement?

    func placements() -> [WindowPlacement] { current }
    func restore(_ saved: SavedArrangement?, sameSession: Bool) {
        restored = (saved, sameSession)
        self.saved = saved
    }

    /// As the engine: with the windows that are missing where they will come back to.
    func arrangement() -> SavedArrangement {
        let places = current.reduce(into: [UInt64: String]()) { if let workspace = $1.workspace { $0[$1.id] = workspace } }
        let now = savedArrangement(places), missing = missing
        return saved.map { now.keeping(missing, from: $0) } ?? now
    }

    private var missing: [SavedWindow] {
        let missing = (saved?.windows ?? []).filter { window in !current.contains { $0.id == window.id } }
        if missing.isEmpty { saved = nil } // From now on they are the engine's own
        return missing
    }

    var isWaiting: Bool { !missing.isEmpty }

    func stopWaiting() { saved = nil }

    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)? {
        guard !paused else { return nil }
        sessions += 1
        return await body()
    }

    func restoreForQuit(_ frames: [UInt64: CGRect], timeout: TimeInterval) -> Int {
        quitFrames = frames
        quitTimeout = timeout
        return frames.count
    }
}

/// One run of the app on a stand-in engine, with a file left by the last run. Waiting takes no time.
@MainActor
private final class PlacesRun {
    nonisolated static let boot: TimeInterval = 1_790_000_000
    let folder: URL
    let engine = FakePlacesEngine()
    let places: WindowPlacesController
    var locked = false
    var owners: [UInt64: Int32] = [:]
    var timers: [@MainActor () -> Void] = []
    /// Seconds waited for an unlock's windows since the last reset, and what happens at each look.
    var waited: TimeInterval = 0
    var onWait: (TimeInterval) -> Void = { _ in }
    /// The same for windows that turn up late.
    var lateWaited: TimeInterval = 0
    var onLate: (TimeInterval) -> Void = { _ in }

    /// `boot`: files without a session, from earlier versions, are of the same one if the Mac hasn't been started again.
    init(_ saved: SavedArrangement? = nil, folder: URL? = nil, boot: TimeInterval = PlacesRun.boot, session: String = "a login") {
        self.folder = folder ?? testFolder()
        let file = ArrangementFile(url: self.folder.appendingPathComponent("places.json"))
        if let saved { try! file.write(saved) }
        owners = (saved?.windows ?? []).reduce(into: [:]) { $0[$1.id] = $1.pid }
        places = WindowPlacesController(recorder: WindowRecorder(file: file, boot: boot, session: session, delay: 3))
        places.recorder.schedule = { [weak self] _, work in self?.timers.append(work) }
        places.engine = engine
        places.screens = { [landscape] }
        places.locked = { [weak self] in self?.locked ?? false }
        places.paused = { [weak self] in self?.engine.paused ?? false }
        places.windowOwners = { [weak self] in self?.owners ?? [:] }
        places.pause = { [weak self] seconds in
            if let self {
                if places.settling != nil {
                    waited += seconds
                    onWait(waited)
                } else {
                    lateWaited += seconds
                    onLate(lateWaited)
                }
            }
            await Task.yield()
        }
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// The engine finds windows, or finds them somewhere else.
    func show(_ places: [UInt64: String]) {
        engine.current = places.sorted { $0.key < $1.key }.map { placement($0.key, workspace: $0.value) }
    }

    var file: SavedArrangement? { places.recorder.file.read() }
    var saved: [UInt64: String] {
        places.recorder.finish()
        return (file?.windows ?? []).reduce(into: [:]) { $0[$1.id] = $1.workspace }
    }

    /// A layout pass, and what is due after it.
    func pass() {
        places.note()
        fire()
    }

    func fire() {
        let due = timers
        timers = []
        due.forEach { $0() }
    }

    func unlock() async {
        waited = 0
        locked = false
        places.screenLockChanged(false)
        await settled()
    }

    func settled() async {
        while let task = places.settling { await task.value }
    }

    func finished() async {
        while let task = places.waiting { await task.value }
    }
}

private let homes: [UInt64: String] = [1: "1", 2: "3", 3: "4", 4: "7", 5: "9", 6: "S"]

@MainActor
private func testLaunchAndQuit() async {
    checkPlaces(WindowRecorder.bootTime > 1_000_000_000, "Boot time is read")
    checkPlaces(WindowRecorder.loginSession.count > 37 && !WindowRecorder.loginSession.hasSuffix("/0"), "And which login it is: \(WindowRecorder.loginSession)")
    // The same start of the Mac: numbers of windows still mean the same
    let run = PlacesRun(savedArrangement(homes))
    run.places.titles = { [1: "A title", 2: "", 9: "Another"] }
    run.pass()
    run.places.begin()
    checkPlaces(run.engine.restored?.saved == savedArrangement(homes) && run.engine.restored?.sameSession == true, "The engine gets what was saved before it starts")
    run.pass()
    checkPlaces(run.timers.isEmpty && run.places.recorder.writes == 0, "Nothing is recorded before it has put it back")
    run.show(homes)
    run.places.engineReady()
    checkPlaces(run.timers.count == 1 && run.places.waiting == nil, "Everything is back: nothing to wait for")
    run.fire()
    checkPlaces(run.saved == homes && run.file?.boot == PlacesRun.boot && run.file?.session == "a login", "Recorded")
    checkPlaces(run.file?.windows.map(\.title) == [SavedArrangement.hash(title: "A title", salt: 7), nil, nil, nil, nil, nil], "With the titles as hashes")
    checkPlaces(!String(decoding: run.file!.encoded(), as: UTF8.self).contains("A title"), "Never the titles")

    // Quit
    run.show(homes.merging([2: "5"]) { $1 })
    run.engine.current[1].hiddenInCorner = true
    run.engine.current[1].tileFrame = CGRect(x: 960, y: 25, width: 960, height: 1000)
    run.places.quit()
    checkPlaces(run.saved == homes.merging([2: "5"]) { $1 }, "Quitting saves at once")
    checkPlaces(run.engine.quitFrames?[2] == CGRect(x: 960, y: 25, width: 960, height: 1000), "Parked windows come back")
    checkPlaces(run.engine.quitTimeout == WindowPlacesController.quitTimeout, "Within a time limit")
    run.show([:])
    run.pass()
    checkPlaces(run.saved.count == 6, "Nothing is recorded after quitting")

    // The Mac was started again: numbers start over, and the apps open one by one
    let rebooted = PlacesRun(savedArrangement(homes), boot: PlacesRun.boot + 86_400)
    rebooted.places.begin()
    checkPlaces(rebooted.engine.restored?.sameSession == false, "Another start of the Mac")
    // The user logged out and in: the Mac didn't start again, the numbers did
    var noted = savedArrangement(homes)
    noted.session = "a login"
    let login = PlacesRun(noted, session: "another login")
    login.places.begin()
    checkPlaces(login.engine.restored?.sameSession == false && login.places.recorder.known(in: noted, login.owners).isEmpty, "Another login")
    // The clock was set, and with it the time of the start
    let clock = PlacesRun(noted, boot: PlacesRun.boot + 3600)
    clock.places.begin()
    checkPlaces(clock.engine.restored?.sameSession == true && clock.places.recorder.known(in: noted, clock.owners).count == 6, "The same login")
    // Written a moment apart, the time of the start differs a little
    let rounding = PlacesRun(savedArrangement(homes), boot: PlacesRun.boot + 0.75)
    rounding.places.begin()
    checkPlaces(rounding.engine.restored?.sameSession == true, "The same start of the Mac")

    let fresh = PlacesRun()
    fresh.places.begin()
    checkPlaces(fresh.engine.restored?.saved == nil && fresh.engine.restored != nil, "No file")
    fresh.show([1: "1"])
    fresh.places.engineReady()
    fresh.fire()
    checkPlaces(fresh.saved == [1: "1"], "The first one")
    // Quitting without an engine is harmless
    WindowPlacesController(recorder: WindowRecorder(file: ArrangementFile(url: fresh.folder.appendingPathComponent("none.json")))).quit()
    checkPlaces(!FileManager.default.fileExists(atPath: fresh.folder.appendingPathComponent("none.json").path), "And writes nothing")
    for run in [run, rebooted, login, clock, rounding, fresh] { run.remove() }
}

/// The apps quit one after another, some before WorkspaceMenu, and all of them have to be there when they come back.
@MainActor
private func testLogout() {
    for goes in ["through", "back", "nobody says where"] {
        let run = PlacesRun(savedArrangement(homes))
        var clock: TimeInterval = 1000
        run.places.time = { clock }
        run.places.begin()
        run.show(homes)
        run.places.engineReady()
        run.fire()
        let then = homes.merging([2: "5"]) { $1 }
        run.places.titles = { [2: "A new title"] }
        run.show(then)
        run.places.note()
        run.places.logout(true)
        checkPlaces(run.saved == then && run.file?.windows[1].title != nil, "What is there when it begins")
        for left in [[1: "1", 2: "5"], [1: "1"], [:]] as [[UInt64: String]] {
            clock += 40
            run.show(left)
            run.pass()
            checkPlaces(run.saved == then, "Everything that has gone since will come back: \(run.saved)")
        }
        switch goes {
        case "through":
            run.places.quit()
            checkPlaces(run.saved == then, "WorkspaceMenu quits as the last one")
        case "back":
            run.show([1: "1"])
            run.places.logout(false)
            run.fire()
            checkPlaces(run.saved == [1: "1"], "It was cancelled, and the others are closed")
        default:
            clock += WindowPlacesController.logoutTime
            run.show([1: "1"])
            run.pass()
            checkPlaces(run.saved == [1: "1"], "It can't take that long")
        }
        run.remove()
    }
}

/// The screen was locked: the engine sees no windows until the unlock, and an arrangement taken then is worthless.
@MainActor
private func testLockedScreen() async {
    checkPlaces(!ScreenLock.isLocked(nil), "Without a session nothing is known")
    checkPlaces(!ScreenLock.isLocked([kCGSessionOnConsoleKey as String: true]), "Unlocked: the lock key is missing")
    checkPlaces(ScreenLock.isLocked([kCGSessionOnConsoleKey as String: true, "CGSSessionScreenIsLocked": 1]), "Locked")
    checkPlaces(!ScreenLock.isLocked([kCGSessionOnConsoleKey as String: true, "CGSSessionScreenIsLocked": 0]), "Not locked")
    checkPlaces(ScreenLock.isLocked([kCGSessionOnConsoleKey as String: false]), "Another user is on the screen")

    // Launched behind the lock screen, then unlocked: the engine finds the windows bit by bit
    let launch = PlacesRun(savedArrangement(homes))
    launch.locked = true
    launch.places.begin()
    launch.places.engineReady()
    launch.pass()
    checkPlaces(launch.places.holding && launch.saved == homes && launch.places.waiting == nil, "Locked: the file stays")
    launch.onWait = { waited in
        if waited == 1 { launch.show([1: "1", 2: "3", 3: "4"]) }
        if waited == 1.5 {
            launch.pass()
            checkPlaces(launch.places.holding && launch.places.recorder.writes == 0, "Half the windows are not enough")
        }
        if waited == 3 { launch.show(homes) }
    }
    await launch.unlock()
    checkPlaces(launch.waited == 3 && !launch.places.holding, "As soon as the last one is back: \(launch.waited)")
    launch.fire()
    checkPlaces(launch.places.recorder.writes == 1 && launch.saved == homes, "Then it records")

    // Unlocked before the engine was ready: it still waits for the windows
    let early = PlacesRun(savedArrangement(homes))
    early.locked = true
    early.places.begin()
    await early.unlock()
    checkPlaces(early.places.holding, "Nothing to do before the engine is ready")
    early.onWait = { if $0 == 2 { early.show(homes) } }
    early.places.engineReady()
    await early.settled()
    checkPlaces(early.waited == 2 && !early.places.holding, "It goes on once the windows are there")

    // One window never comes back: the others don't wait for it longer than the limit
    let missing = PlacesRun(savedArrangement(homes))
    missing.locked = true
    missing.places.begin()
    missing.places.engineReady()
    missing.show(homes.filter { $0.key != 6 })
    await missing.unlock()
    checkPlaces(missing.waited == WindowPlacesController.settleTimeout, "The wait has a limit: \(missing.waited)")
    checkPlaces(missing.engine.sessions < 10, "The engine is asked to look only now and then: \(missing.engine.sessions)")
    missing.places.quit()
    checkPlaces(missing.saved == homes, "It keeps its place all the same")
    // One that was closed meanwhile isn't waited for at all
    let closed = PlacesRun(savedArrangement(homes))
    closed.locked = true
    closed.places.begin()
    closed.places.engineReady()
    closed.owners[6] = nil
    closed.owners[5] = 999 // its number now belongs to another app's window
    closed.show(homes.filter { $0.key < 5 })
    await closed.unlock()
    checkPlaces(closed.waited == 0 && !closed.places.holding, "Closed windows are not waited for: \(closed.waited)")

    // The system still says "locked" for a moment after the unlock; if it stays so, nothing happens
    let lagging = PlacesRun(savedArrangement(homes))
    lagging.locked = true
    lagging.places.begin()
    lagging.places.engineReady()
    lagging.show(homes)
    lagging.places.screenLockChanged(false)
    await lagging.settled()
    checkPlaces(lagging.places.holding, "Still locked: still waiting")
    lagging.waited = 0
    lagging.onWait = { if $0 == 1 { lagging.locked = false } }
    lagging.places.screenLockChanged(false)
    await lagging.settled()
    checkPlaces(!lagging.places.holding, "Unlocked a second later")

    // Locked while running: whatever the engine reports until the windows are back is not recorded
    let running = PlacesRun(savedArrangement(homes))
    running.places.begin()
    running.show(homes)
    running.places.engineReady()
    running.fire()
    let expected = homes.merging([1: "2"]) { $1 }
    running.show(expected)
    running.places.note()
    running.locked = true
    running.places.screenLockChanged(true)
    checkPlaces(running.saved == expected, "A change right before the lock is written at once")
    for current in [[:], [1: "8", 2: "8"]] as [[UInt64: String]] {
        running.show(current)
        running.pass()
    }
    checkPlaces(running.saved == expected, "Nothing seen while locked is")
    let after = expected.merging([2: "5"]) { $1 }
    running.onWait = { waited in
        if waited == 0.5 {
            running.pass()
            checkPlaces(running.saved == expected, "Nor while the windows are coming back")
        }
        if waited == 1 { running.show(after) }
    }
    await running.unlock()
    running.fire()
    checkPlaces(running.saved == after, "Then it records again: \(running.saved)")
    // The system says "locked" before the notice comes, and windows are already disappearing
    running.show([1: "8"])
    running.places.note()
    running.locked = true
    running.fire()
    checkPlaces(running.saved == after && running.places.holding, "What has lost windows is dropped: \(running.saved) \(running.places.holding)")

    // Quit while locked: the file from before the lock stays
    running.engine.current[0].hiddenInCorner = true
    running.places.quit()
    checkPlaces(running.saved == after, "Quitting while locked keeps the file")
    checkPlaces(running.engine.quitFrames?.count == 1, "It still tries to bring hidden windows back")
    await running.unlock()
    checkPlaces(running.places.settling == nil && running.saved == after, "Nothing starts after quitting")

    // Locked and paused: it waits for both
    let paused = PlacesRun(savedArrangement(homes))
    paused.locked = true
    paused.engine.paused = true
    paused.places.begin()
    paused.places.engineReady()
    await paused.unlock()
    checkPlaces(paused.places.holding, "Unlocked but still paused")
    paused.engine.paused = false
    paused.show(homes)
    paused.pass()
    await paused.settled()
    checkPlaces(!paused.places.holding && paused.saved == homes, "Resumed")

    // Without a file there is nothing to compare with: windows that stay the same for a second are enough
    let none = PlacesRun()
    none.locked = true
    none.places.begin()
    none.places.engineReady()
    none.onWait = { if $0 == 1 { none.show(homes) } }
    await none.unlock()
    checkPlaces(!none.places.holding && none.waited == 2, "No file: \(none.waited)")
    for run in [launch, early, missing, closed, lagging, running, paused, none] { run.remove() }
}

/// After another start of the Mac the apps open one by one: the engine brings their windows back by itself, as long as it is told to wait.
@MainActor
private func testLateWindows() async {
    let later = PlacesRun.boot + 86_400
    // In several steps, and the file is right all the time
    let steps = PlacesRun(savedArrangement(homes), boot: later)
    steps.places.begin()
    steps.show([1: "1", 2: "3"])
    steps.places.engineReady()
    steps.fire()
    checkPlaces(steps.saved == homes, "The missing ones keep their places: \(steps.saved)")
    steps.onLate = { waited in
        if waited == 3 { steps.show([1: "1", 2: "3", 3: "4"]); steps.pass() }
        checkPlaces(steps.saved == homes, "All the time")
        if waited == 8 { steps.show(homes) }
    }
    await steps.finished()
    checkPlaces(steps.lateWaited == 8 && !steps.engine.isWaiting, "Nothing to wait for any more: \(steps.lateWaited)")

    // One never turns up: the wait has an end
    let never = PlacesRun(savedArrangement(homes), boot: later)
    never.places.begin()
    never.show(homes.filter { $0.key != 5 })
    never.places.engineReady()
    never.onLate = { waited in
        never.pass()
        checkPlaces(never.saved == homes, "Kept until the end: \(waited)")
    }
    await never.finished()
    checkPlaces(never.lateWaited == 180 && !never.engine.isWaiting, "The wait has a limit: \(never.lateWaited)")
    never.fire()
    checkPlaces(never.saved == homes.filter { $0.key != 5 }, "Then it is forgotten: \(never.saved)")
    // In the same session the engine waits only for windows that still exist, as long as they do
    let same = PlacesRun(savedArrangement(homes))
    same.places.begin()
    same.show(homes.filter { $0.key != 5 })
    same.places.engineReady()
    same.fire()
    checkPlaces(same.places.waiting == nil && same.engine.isWaiting && same.saved == homes, "No limit")

    // Quit during the wait, twice in a row: nothing is lost
    let quit = PlacesRun(savedArrangement(homes), boot: later)
    quit.places.begin()
    quit.show([1: "2", 2: "3"])
    quit.places.engineReady()
    quit.onLate = { if $0 == 2 { quit.places.quit() } }
    await quit.finished()
    let after = homes.merging([1: "2"]) { $1 }
    checkPlaces(quit.saved == after, "Quitting keeps what is missing, and what the user changed: \(quit.saved)")
    let second = PlacesRun(folder: quit.folder, boot: later)
    second.owners = quit.owners
    second.places.begin()
    second.places.engineReady()
    second.places.quit()
    await second.finished()
    checkPlaces(second.saved == after, "A second quick restart that finds no window at all: \(second.saved)")

    // Locked during the wait: it goes on after the unlock, and the time in between doesn't count
    let locked = PlacesRun(savedArrangement(homes), boot: later)
    locked.places.begin()
    locked.show([1: "1", 2: "3"])
    locked.places.engineReady()
    locked.onLate = { if $0 == 2 { locked.locked = true; locked.show([:]) } }
    await locked.finished()
    locked.pass()
    checkPlaces(locked.saved == homes && locked.places.holding && locked.places.waiting == nil, "Locked: nothing is lost, nothing runs")
    locked.onWait = { if $0 == 1 { locked.show([1: "1", 2: "3"]) } }
    locked.onLate = { if $0 == 40 { locked.show(homes) } }
    await locked.unlock()
    await locked.finished()
    checkPlaces(locked.lateWaited == 40 && !locked.engine.isWaiting, "The wait goes on: \(locked.lateWaited)")

    // Paused for ten minutes: the wait stands still
    let paused = PlacesRun(savedArrangement(homes), boot: later)
    paused.places.begin()
    paused.show([1: "1"])
    paused.places.engineReady()
    paused.onLate = { waited in
        if waited == 10 { paused.engine.paused = true }
        if waited == 610 { paused.engine.paused = false }
        if waited == 650 { paused.show(homes) }
    }
    await paused.finished()
    checkPlaces(paused.lateWaited == 650, "Paused time doesn't count: \(paused.lateWaited)")
    for run in [steps, never, same, quit, second, locked, paused] { run.remove() }
}

private final class SignalLog: @unchecked Sendable {
    private let lock = NSLock()
    private var quits = 0
    private var forced: [Int32] = []
    func quit() { lock.withLock { quits += 1 } }
    func force(_ number: Int32) { lock.withLock { forced.append(number) } }
    var state: (quits: Int, forced: [Int32]) { lock.withLock { (quits, forced) } }
}

/// The real signal path, on SIGUSR1 and SIGUSR2 so the test process itself is never asked to quit.
@MainActor
private func testQuitSignals() {
    // The main thread hangs: the quit it was asked for never happens, and the process still ends in time
    // The waits poll with generous deadlines and the grace is long compared with them, so a busy CI machine
    // that delivers the signal late can't make the checks misjudge. Thread.sleep blocks the main thread, like a hang.
    func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    }
    let hung = SignalLog()
    let signals = QuitSignals(grace: 3, quit: { hung.quit() }, force: { hung.force($0) })
    signals.install([SIGUSR1])
    let sent = Date()
    kill(getpid(), SIGUSR1)
    wait(2) { hung.state.quits == 1 }
    checkPlaces(hung.state.quits == 1 && (hung.state.forced.isEmpty || Date().timeIntervalSince(sent) >= 3),
                "First a normal quit is asked for: \(hung.state)")
    wait(15) { !hung.state.forced.isEmpty }
    checkPlaces(hung.state.forced == [SIGUSR1], "Ended anyway while the main thread was stuck: \(hung.state)")

    // A second signal ends it at once
    let twice = SignalLog()
    let impatient = QuitSignals(grace: 600, quit: { twice.quit() }, force: { twice.force($0) })
    impatient.install([SIGUSR2])
    kill(getpid(), SIGUSR2)
    wait(10) { twice.state.quits == 1 }
    kill(getpid(), SIGUSR2)
    wait(10) { !twice.state.forced.isEmpty }
    checkPlaces(twice.state.quits == 1 && twice.state.forced == [SIGUSR2], "Second signal ends it: \(twice.state)")
    signal(SIGUSR1, SIG_DFL)
    signal(SIGUSR2, SIG_DFL)
    _ = signals
    _ = impatient
}
