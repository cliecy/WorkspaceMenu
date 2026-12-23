import AppKit

// Windows hidden in screen corners must never be lost: quitting brings them back, a record keeps which workspace
// each window is on, and a relaunch pulls stuck windows back and returns recorded ones to their workspaces.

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
                       visible: Bool = true, state: WindowPlacement.State = .normal, floating: Bool = false,
                       keeps: Bool = false, hidden: Bool = false, position: CGPoint? = nil, size: CGSize? = nil,
                       tile: CGRect? = nil, on area: ScreenArea? = landscape) -> WindowPlacement {
    WindowPlacement(id: id, pid: pid, bundleId: bundleId, workspace: workspace, workspaceVisible: visible, state: state,
                    floating: floating, keepsGeometry: keeps, hiddenInCorner: hidden, hiddenPosition: position,
                    floatingSize: size, tileFrame: tile, monitorFrame: area?.frame, monitorVisibleFrame: area?.visible)
}

@MainActor
func testWindowPlaces() async {
    testStuckWindows()
    testUnparkedFrames()
    testQuitFrames()
    testRecord()
    testReturns()
    testRescueFrames()
    testRecorder()
    await testLaunchAndQuit()
    await testLockedScreen()
    testQuitSignals()
    print("PASS: window places (stuck windows, quit restore, the window record and relaunch)")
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
    let parkedSpot = placement(10, hidden: true, position: CGPoint(x: -799.0 / 1920, y: 1024.0 / 1080),
                               tile: CGRect(x: 0, y: 25, width: 960, height: 1000))
    checkPlaces(WindowPlaces.unparkedFrame(parkedSpot, fallback: landscape) == CGRect(x: 480, y: 25, width: 960, height: 1000),
                "A corner spot is not a place to return to")
    // A window outside every workspace (minimized) uses the fallback display
    let nowhere = placement(9, workspace: nil, state: .minimized, floating: true, hidden: true,
                            size: CGSize(width: 600, height: 400), on: nil)
    checkPlaces(inside(WindowPlaces.unparkedFrame(nowhere, fallback: portrait), portrait.visible), "Fallback display")
}

private func testQuitFrames() {
    let windows = [
        // Manual workspace on the portrait display, hidden
        placement(1, workspace: "6", visible: false, floating: true, keeps: true, hidden: true,
                  position: CGPoint(x: 0.1, y: 0.1), size: CGSize(width: 540, height: 800), on: portrait),
        // Auto-tile, hidden
        placement(2, workspace: "2", visible: false, hidden: true, position: CGPoint(x: 0, y: 25.0 / 1080),
                  tile: CGRect(x: 0, y: 25, width: 960, height: 1000)),
        // Arrange by layout or Manual, visible: the user's geometry stays
        placement(3, workspace: "1", floating: true, keeps: true, size: CGSize(width: 700, height: 500)),
        // Auto-tile, visible: centred at the display's size, as the engine's quit handler did
        placement(4, workspace: "1"),
        placement(5, state: .fullscreen, hidden: false),
        placement(6, workspace: nil, state: .minimized, floating: true, size: CGSize(width: 300, height: 300), on: nil),
        placement(7, workspace: nil, state: .minimized, floating: true, hidden: true, size: CGSize(width: 300, height: 300), on: nil),
        placement(8, state: .popup),
        // Floated by hand in an Auto-tile workspace on the portrait display, visible
        placement(9, workspace: "7", floating: true, size: CGSize(width: 700, height: 500), on: portrait),
        // Arrange by layout, hidden on the landscape display
        placement(10, workspace: "3", visible: false, floating: true, keeps: true, hidden: true,
                  position: CGPoint(x: 0.25, y: 0.25), size: CGSize(width: 900, height: 600)),
        placement(11, workspace: "4", visible: false, state: .hiddenApp, floating: true, hidden: false),
    ]
    let frames = WindowPlaces.quitFrames(windows, fallback: landscape)
    checkPlaces(Set(frames.keys) == [1, 2, 4, 7, 9, 10], "Windows moved on quit: \(frames.keys.sorted())")
    checkPlaces(frames[1] == CGRect(x: 2028, y: -175, width: 540, height: 800), "Portrait Manual window back on the portrait display")
    checkPlaces(frames[2] == CGRect(x: 0, y: 25, width: 960, height: 1000), "Tiled window back in its tile")
    checkPlaces(frames[4] == landscape.visible, "Visible tiled window fills its display")
    checkPlaces(inside(frames[7]!, landscape.visible), "Parked minimized window goes to the fallback display")
    checkPlaces(frames[9].map { inside($0, portrait.visible) } == true && frames[9]?.size == CGSize(width: 700, height: 500),
                "Hand-floated window stays on its own display")
    checkPlaces(frames[10] == CGRect(x: 480, y: 270, width: 900, height: 600), "Arrange-by-layout window back")
    for (id, frame) in frames {
        checkPlaces(!WindowPlaces.isStuck(frame, screens: bothScreens), "Window \(id) is reachable after quitting")
    }
    checkPlaces(WindowPlaces.quitFrames([], fallback: landscape).isEmpty, "Nothing to do")
}

private func testRecord() {
    let windows = [
        placement(1, workspace: "6", visible: false, floating: true, hidden: true,
                  position: CGPoint(x: 0.1, y: 0.1), size: CGSize(width: 540, height: 800), on: portrait),
        placement(3, workspace: "1"),
        placement(2, workspace: "2", visible: false, hidden: true, tile: CGRect(x: 0, y: 25, width: 960, height: 1000)),
        placement(4, workspace: nil, state: .minimized),
        placement(5, state: .fullscreen),
        placement(6, workspace: ""),
    ]
    let saved = Date(timeIntervalSince1970: 1_800_000_000)
    let record = WindowRecord(windows, boot: 1_790_000_000.25, saved: saved, fallback: landscape)
    checkPlaces(record.windows.map(\.id) == [1, 2, 3], "Only normal windows on a workspace, by number")
    checkPlaces(record.windows[0].frame == CGRect(x: 2028, y: -175, width: 540, height: 800), "Parked window keeps its frame")
    checkPlaces(record.windows[2].frame == nil && record.windows[2].workspace == "1", "Visible window needs no frame")
    guard let data = record.encoded(), let decoded = WindowRecord.decode(data) else { return checkPlaces(false, "Round trip") }
    checkPlaces(decoded == record, "Saved and read back unchanged")
    checkPlaces(decoded.entries(boot: 1_790_000_000.25).count == 3, "Same start of the Mac")
    checkPlaces(decoded.entries(boot: 1_790_000_001).count == 3, "Boot time rounding is tolerated")
    checkPlaces(decoded.entries(boot: 1_790_050_000).isEmpty, "Restarted since: window numbers mean nothing")
    var future = decoded
    future.version = WindowRecord.currentVersion + 1
    checkPlaces(future.entries(boot: 1_790_000_000.25).isEmpty, "Unknown format is ignored")
    checkPlaces(WindowRecord.decode(Data("{\"broken\":".utf8)) == nil, "Damaged file is ignored")
    checkPlaces(WindowRecord.decode(Data()) == nil, "Empty file is ignored")
    checkPlaces(WindowRecord.bootTime > 1_000_000_000, "Boot time is read")
}

private func testReturns() {
    let record: [UInt64: WindowRecord.Entry] = [
        1: .init(id: 1, pid: 100, bundleId: "com.example.app", workspace: "3"),
        2: .init(id: 2, pid: 100, bundleId: "com.example.app", workspace: "1"),
        3: .init(id: 3, pid: 100, bundleId: "com.example.app", workspace: "4"),
        4: .init(id: 4, pid: 101, bundleId: "com.example.other", workspace: "5"),
        5: .init(id: 5, pid: 102, bundleId: nil, workspace: "6"),
        6: .init(id: 6, pid: 103, bundleId: "com.example.app", workspace: "7"),
        7: .init(id: 7, pid: 104, bundleId: "com.example.app", workspace: "8"),
        9: .init(id: 9, pid: 100, bundleId: "com.example.app", workspace: "9"),
    ]
    let current = [
        placement(7, pid: 104, workspace: "1", state: .minimized), // minimized: macOS owns it now
        placement(1, workspace: "1"),                           // back to 3
        placement(2, workspace: "1"),                           // already there
        placement(3, pid: 200, workspace: "1"),                 // the app restarted: a new window that reuses the number
        placement(4, pid: 101, bundleId: "com.example.app", workspace: "1"), // another app
        placement(5, pid: 102, bundleId: "com.example.x", workspace: "2"),   // app unknown in the record: pid decides
        placement(6, pid: 103, workspace: "1", state: .fullscreen), // native fullscreen stays in its space
        placement(8, workspace: "1"),                           // new since the record
        // 9 closed before the crash: nothing to do
    ]
    let moves = WindowPlaces.returns(record, current: current)
    checkPlaces(moves.map(\.id) == [1, 5] && moves.map(\.workspace) == ["3", "6"], "Windows returned: \(moves)")
    checkPlaces(WindowPlaces.returns([:], current: current).isEmpty, "No record, no moves")
}

private func testRescueFrames() {
    let bounds = CGRect(x: 8, y: 33, width: 1904, height: 984)
    let stuck = parkedBottomLeft(CGSize(width: 800, height: 600), on: landscape)
    let recorded = CGRect(x: 200, y: 100, width: 800, height: 600)
    checkPlaces(WindowPlaces.rescueFrame(stuck, recorded: recorded, bounds: bounds, screens: bothScreens) == recorded,
                "Back where the record had it")
    checkPlaces(WindowPlaces.rescueFrame(stuck, recorded: nil, bounds: bounds, screens: bothScreens)
                    == CGRect(x: 560, y: 225, width: 800, height: 600), "Centred without a record")
    // The record points at the unplugged portrait display
    let gone = CGRect(x: 2028, y: -175, width: 540, height: 800)
    let rescued = WindowPlaces.rescueFrame(stuck, recorded: gone, bounds: bounds, screens: [landscape.frame])
    checkPlaces(inside(rescued, bounds), "A frame on a missing display is not used: \(rescued)")
    // Recorded partly outside its workspace: moved in
    let partly = CGRect(x: 1500, y: 700, width: 800, height: 600)
    checkPlaces(inside(WindowPlaces.rescueFrame(stuck, recorded: partly, bounds: bounds, screens: bothScreens), bounds), "Fitted")
    let large = CGRect(x: 0, y: 0, width: 3000, height: 2000)
    checkPlaces(WindowPlaces.rescueFrame(large, recorded: nil, bounds: bounds, screens: bothScreens) == bounds, "Shrunk to fit")
}

@MainActor
private func testRecorder() {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("WorkspaceMenuTests-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("window-workspaces.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let recorder = WindowRecorder(url: url, boot: 1_790_000_000, delay: 3)
    var timers: [@MainActor () -> Void] = []
    recorder.schedule = { delay, work in
        checkPlaces(delay == 3, "Waits before writing")
        timers.append(work)
    }
    checkPlaces(recorder.load() == nil, "No record yet")
    recorder.note([placement(1, workspace: "1")], fallback: landscape)
    recorder.note([placement(1, workspace: "2")], fallback: landscape)
    recorder.note([placement(1, workspace: "3")], fallback: landscape)
    checkPlaces(timers.count == 1 && recorder.writes == 0, "A burst of refreshes waits for one write")
    timers.removeFirst()()
    checkPlaces(recorder.writes == 1, "Written once")
    checkPlaces(recorder.load()?.windows.map(\.workspace) == ["3"], "The latest state is on disk")
    recorder.note([placement(1, workspace: "3")], fallback: landscape)
    checkPlaces(timers.isEmpty, "Unchanged windows are not written again")
    recorder.flush()
    checkPlaces(recorder.writes == 1, "Nothing pending, nothing written")
    recorder.note([placement(1, workspace: "4")], fallback: landscape)
    recorder.flush()
    checkPlaces(recorder.writes == 2 && recorder.load()?.windows.first?.workspace == "4", "Quitting writes at once")
    timers.removeFirst()()
    checkPlaces(recorder.writes == 2, "The timer finds nothing left to write")
    checkPlaces(recorder.load()?.entries(boot: 1_790_000_000)[1]?.workspace == "4", "Readable at the next launch")
}

/// Stands in for the embedded engine.
@MainActor
private final class FakePlacesEngine: WindowPlacesEngine {
    var current: [WindowPlacement] = []
    var spaces: [String: EngineWorkspace] = [:]
    var setFrameCalls: [(workspace: String, frames: [UInt64: CGRect])] = []
    var restored: [UInt64: CGRect]?
    var restoreTimeout: TimeInterval?
    var paused = false
    var sessions = 0

    func placements() -> [WindowPlacement] { current }
    func workspace(_ name: String) async -> EngineWorkspace? { spaces[name] }
    /// Dialogs and pinned windows: floating, but left out of `workspace(_:)` like the real engine does.
    var dialogsAndPinned: [String: [LayoutWindow]] = [:]
    func floatingWindows(_ name: String) async -> [LayoutWindow] {
        (spaces[name]?.windows ?? []) + (dialogsAndPinned[name] ?? [])
    }
    func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int {
        setFrameCalls.append((workspace, frames))
        return frames.count
    }
    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)? {
        guard !paused else { return nil }
        sessions += 1
        return await body()
    }
    func restoreForQuit(_ frames: [UInt64: CGRect], timeout: TimeInterval) -> Int {
        restored = frames
        restoreTimeout = timeout
        return frames.count
    }
}

@MainActor
private func testLaunchAndQuit() async {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenuTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("window-workspaces.json")
    let boot: TimeInterval = 1_790_000_000
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    // The crashed run: 1 was hidden on workspace 3 (Manual), 2 visible on 1, 3 hidden on 4 by an app that has
    // since restarted, 5 on the unplugged portrait display's workspace 6
    let before = WindowRecord(boot: boot, saved: Date(), windows: [
        .init(id: 1, pid: 100, bundleId: "com.example.app", workspace: "3", frame: CGRect(x: 200, y: 100, width: 800, height: 600)),
        .init(id: 2, pid: 100, bundleId: "com.example.app", workspace: "1"),
        .init(id: 3, pid: 100, bundleId: "com.example.app", workspace: "4", frame: CGRect(x: 300, y: 200, width: 500, height: 400)),
        .init(id: 5, pid: 101, bundleId: "com.example.other", workspace: "6", frame: CGRect(x: 2028, y: -175, width: 540, height: 800)),
    ])
    try? before.encoded()?.write(to: url)

    // After relaunch the engine put everything on the visible workspace 1 (Manual) of the only display
    let bounds = CGRect(x: 0, y: 25, width: 1920, height: 1000)
    let engine = FakePlacesEngine()
    engine.current = [
        placement(1, floating: true), placement(2, floating: true), placement(3, pid: 300, floating: true),
        placement(4, pid: 400, floating: true), placement(5, pid: 101, bundleId: "com.example.other", floating: true),
        placement(6, workspace: "1", state: .fullscreen),
    ]
    engine.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0, windows: [
        LayoutWindow(id: 1, frame: parkedBottomLeft(CGSize(width: 800, height: 600), on: landscape), focused: false),
        LayoutWindow(id: 2, frame: CGRect(x: 100, y: 100, width: 800, height: 600), focused: true),
        LayoutWindow(id: 3, frame: parkedBottomRight(CGSize(width: 500, height: 400), on: landscape), focused: false),
        LayoutWindow(id: 4, frame: parkedBottomRight(CGSize(width: 640, height: 480), on: landscape, offset: 0), focused: false),
        LayoutWindow(id: 5, frame: CGRect(x: 2028, y: -175, width: 540, height: 800), focused: false),
    ], rootLayout: "h_tiles")

    let recorder = WindowRecorder(url: url, boot: boot, delay: 3)
    var timers: [@MainActor () -> Void] = []
    recorder.schedule = { _, work in timers.append(work) }
    let places = WindowPlacesController(recorder: recorder)
    places.screens = { [landscape] }
    var moves: [(UInt64, String)] = []
    places.move = { id, workspace in
        moves.append((id, workspace))
        return true
    }
    places.loadPrevious()
    places.engine = engine
    places.note()
    checkPlaces(timers.isEmpty, "Nothing is recorded before the launch pass, so the crashed run's record survives")

    let result = await places.engineReady()
    checkPlaces(engine.setFrameCalls.count == 1 && engine.setFrameCalls[0].workspace == "1", "One rescue on the visible workspace")
    let rescued = engine.setFrameCalls.first?.frames ?? [:]
    checkPlaces(Set(rescued.keys) == [1, 3, 4, 5], "Every stuck window is pulled back: \(rescued.keys.sorted())")
    checkPlaces(rescued[1] == CGRect(x: 200, y: 100, width: 800, height: 600), "Recorded spot for the same window")
    checkPlaces(rescued[3] == CGRect(x: 710, y: 325, width: 500, height: 400), "A reused number is centred, not put at the old spot")
    checkPlaces(rescued[4] == CGRect(x: 640, y: 285, width: 640, height: 480), "Unrecorded stuck window is centred")
    checkPlaces(rescued[5].map { inside($0, bounds) } == true, "Window from the unplugged display comes onto this one")
    checkPlaces(rescued[2] == nil, "A visible window is left alone")
    checkPlaces(moves.map(\.0) == [1, 5] && moves.map(\.1) == ["3", "6"], "Recorded windows return: \(moves)")
    checkPlaces(result == .init(rescued: 4, returned: 2), "Counted: \(result)")
    checkPlaces(places.recording && timers.count == 1, "Recording starts after the launch pass")

    // Once per launch
    let again = await places.engineReady()
    checkPlaces(again == .init() && engine.setFrameCalls.count == 1 && moves.count == 2, "The launch pass runs once")

    // Quit: windows 1 and 5 now hidden in their workspaces; one is visible and was chosen by the user
    engine.current = [
        placement(1, workspace: "3", visible: false, floating: true, keeps: true, hidden: true,
                  position: CGPoint(x: 200.0 / 1920, y: 100.0 / 1080), size: CGSize(width: 800, height: 600)),
        placement(2, workspace: "1", floating: true, keeps: true, size: CGSize(width: 800, height: 600)),
        placement(5, pid: 101, bundleId: "com.example.other", workspace: "6", visible: false, floating: true, hidden: true,
                  position: CGPoint(x: 0.4, y: 0.1), size: CGSize(width: 540, height: 800)),
    ]
    places.quit()
    checkPlaces(engine.restoreTimeout == WindowPlacesController.quitTimeout, "Quitting has a time limit")
    checkPlaces(engine.restored?[1] == CGRect(x: 200, y: 100, width: 800, height: 600), "Hidden window back on quit")
    checkPlaces(engine.restored?[5].map { inside($0, landscape.visible) } == true, "Every hidden window comes back")
    checkPlaces(engine.restored?[2] == nil, "Visible Manual window stays")
    checkPlaces(!places.recording, "No recording after quit")
    let saved = recorder.load()?.entries(boot: boot)
    checkPlaces(saved?[1]?.workspace == "3" && saved?[5]?.workspace == "6" && saved?[2]?.workspace == "1", "Quit writes the record")
    checkPlaces(saved?[1]?.frame == CGRect(x: 200, y: 100, width: 800, height: 600), "With where hidden windows were")

    // After a restart the record is ignored, but stuck windows still come back
    let restarted = WindowPlacesController(recorder: WindowRecorder(url: url, boot: boot + 86_400, delay: 3))
    restarted.recorder.schedule = { _, _ in }
    restarted.screens = { [landscape] }
    var restartedMoves = 0
    restarted.move = { _, _ in restartedMoves += 1; return true }
    restarted.loadPrevious()
    let fresh = FakePlacesEngine()
    fresh.current = [placement(1, floating: true)]
    fresh.spaces["1"] = EngineWorkspace(name: "1", bounds: bounds, gapX: 0, gapY: 0, windows: [
        LayoutWindow(id: 1, frame: parkedBottomLeft(CGSize(width: 800, height: 600), on: landscape), focused: false),
    ], rootLayout: "h_tiles")
    restarted.engine = fresh
    let afterRestart = await restarted.engineReady()
    checkPlaces(afterRestart == .init(rescued: 1, returned: 0) && restartedMoves == 0, "Restarted Mac: rescue only")
    checkPlaces(fresh.setFrameCalls.first?.frames[1] == CGRect(x: 560, y: 225, width: 800, height: 600), "Centred, not the old spot")

    // Paused tiling at launch: nothing can move, so the pass waits and the crashed run's record is kept
    let pausedURL = folder.appendingPathComponent("paused.json")
    try? WindowRecord(boot: boot, saved: Date(), windows: [
        .init(id: 1, pid: 100, bundleId: "com.example.app", workspace: "3", frame: CGRect(x: 200, y: 100, width: 800, height: 600)),
    ]).encoded()?.write(to: pausedURL)
    let pausedRecorder = WindowRecorder(url: pausedURL, boot: boot, delay: 3)
    var pausedTimers: [@MainActor () -> Void] = []
    pausedRecorder.schedule = { _, work in pausedTimers.append(work) }
    let paused = WindowPlacesController(recorder: pausedRecorder)
    paused.screens = { [landscape] }
    var pausedMoves: [(UInt64, String)] = []
    paused.move = { id, workspace in pausedMoves.append((id, workspace)); return true }
    paused.loadPrevious()
    let pausedEngine = FakePlacesEngine()
    pausedEngine.paused = true
    pausedEngine.current = fresh.current
    pausedEngine.spaces = fresh.spaces
    paused.engine = pausedEngine
    checkPlaces(await paused.engineReady() == .init(), "Paused: nothing rescued")
    checkPlaces(paused.waitingForResume && !paused.recording && !paused.launched, "Waits for tiling to resume")
    paused.note()
    _ = await paused.resumed?.value
    checkPlaces(paused.waitingForResume && pausedTimers.isEmpty, "Still paused: still waiting, nothing recorded")
    checkPlaces(pausedEngine.setFrameCalls.isEmpty && pausedMoves.isEmpty, "Nothing moved while paused")
    checkPlaces(pausedRecorder.load()?.windows.first?.workspace == "3", "The crashed run's record is kept while paused")
    // Tiling resumes: workspaces load again, and the pass runs then
    pausedEngine.paused = false
    paused.note()
    let resumedResult = await paused.resumed?.value
    checkPlaces(resumedResult == .init(rescued: 1, returned: 1), "The pass runs after resuming: \(String(describing: resumedResult))")
    checkPlaces(pausedMoves.map(\.0) == [1] && pausedMoves.map(\.1) == ["3"], "Returned to its workspace after resuming")
    checkPlaces(pausedEngine.setFrameCalls.first?.frames[1] == CGRect(x: 200, y: 100, width: 800, height: 600), "Recorded spot used")
    checkPlaces(paused.recording && !paused.waitingForResume && pausedTimers.count == 1, "Recording starts after the pass")
    paused.note()
    checkPlaces(paused.resumed == nil, "The pass does not run again")

    // Quit while still waiting for tiling to resume: the old record stays for the next launch
    let waitingURL = folder.appendingPathComponent("waiting.json")
    try? FileManager.default.copyItem(at: url, to: waitingURL)
    let waitingRecorder = WindowRecorder(url: waitingURL, boot: boot, delay: 3)
    waitingRecorder.schedule = { _, _ in }
    let waiting = WindowPlacesController(recorder: waitingRecorder)
    waiting.screens = { [landscape] }
    waiting.loadPrevious()
    let waitingEngine = FakePlacesEngine()
    waitingEngine.paused = true
    waitingEngine.current = [placement(1, workspace: "1")]
    waiting.engine = waitingEngine
    await waiting.engineReady()
    let kept = try? Data(contentsOf: waitingURL)
    waiting.quit()
    checkPlaces(waitingRecorder.writes == 0 && (try? Data(contentsOf: waitingURL)) == kept, "Quitting while paused keeps the old record")

    // Dialogs and pinned windows stuck on a visible workspace come back too
    let dialogs = WindowPlacesController(recorder: WindowRecorder(url: folder.appendingPathComponent("dialogs.json"), boot: boot, delay: 3))
    dialogs.recorder.schedule = { _, _ in }
    dialogs.screens = { [landscape] }
    let dialogEngine = FakePlacesEngine()
    dialogEngine.current = [placement(20, workspace: "2", floating: true), placement(21, workspace: "2", floating: true),
                            placement(22, workspace: "2", floating: true)]
    dialogEngine.spaces["2"] = EngineWorkspace(name: "2", bounds: bounds, gapX: 0, gapY: 0, windows: [
        LayoutWindow(id: 20, frame: CGRect(x: 100, y: 100, width: 600, height: 400), focused: true),
    ], rootLayout: "h_tiles")
    dialogEngine.dialogsAndPinned["2"] = [
        LayoutWindow(id: 21, frame: parkedBottomLeft(CGSize(width: 500, height: 300), on: landscape), focused: false), // a dialog
        LayoutWindow(id: 22, frame: parkedBottomRight(CGSize(width: 700, height: 500), on: landscape), focused: false), // pinned
    ]
    dialogs.engine = dialogEngine
    let dialogResult = await dialogs.engineReady()
    checkPlaces(dialogResult.rescued == 2, "Dialog and pinned window rescued: \(dialogResult)")
    checkPlaces(dialogEngine.setFrameCalls.first?.frames[21] == CGRect(x: 710, y: 375, width: 500, height: 300), "Dialog centred")
    checkPlaces(dialogEngine.setFrameCalls.first?.frames[22] == CGRect(x: 610, y: 275, width: 700, height: 500), "Pinned window centred")
    checkPlaces(dialogEngine.setFrameCalls.first?.frames[20] == nil, "The visible window stays")
    // Quitting without an engine is harmless
    WindowPlacesController(recorder: WindowRecorder(url: folder.appendingPathComponent("none.json"), boot: boot)).quit()
}

/// The screen was locked: the engine sees no windows until the unlock, and a record taken then is worthless.
@MainActor
private func testLockedScreen() async {
    checkPlaces(!ScreenLock.isLocked(nil), "Without a session nothing is known")
    checkPlaces(!ScreenLock.isLocked([kCGSessionOnConsoleKey as String: true]), "Unlocked: the lock key is missing")
    checkPlaces(ScreenLock.isLocked([kCGSessionOnConsoleKey as String: true, "CGSSessionScreenIsLocked": 1]), "Locked")
    checkPlaces(!ScreenLock.isLocked([kCGSessionOnConsoleKey as String: true, "CGSSessionScreenIsLocked": 0]), "Not locked")
    checkPlaces(ScreenLock.isLocked([kCGSessionOnConsoleKey as String: false]), "Another user is on the screen")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenuTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let boot: TimeInterval = 1_790_000_000
    let size = CGSize(width: 800, height: 600)
    let bounds = CGRect(x: 0, y: 25, width: 1920, height: 1000)
    let homes: [UInt64: String] = [1: "1", 2: "3", 3: "4", 4: "7", 5: "9", 6: "S"]

    /// One run of the app on a record that has every window in `homes`.
    @MainActor
    final class Run {
        let engine = FakePlacesEngine()
        let places: WindowPlacesController
        var locked = false
        var owners: [UInt64: Int32] = [:]
        var moves: [UInt64: String] = [:]
        var timers: [@MainActor () -> Void] = []
        /// Seconds waited since the last reset, and what happens at each look.
        var waited: TimeInterval = 0
        var onWait: (TimeInterval) -> Void = { _ in }

        init(_ url: URL, boot: TimeInterval, screens: [ScreenArea]) {
            places = WindowPlacesController(recorder: WindowRecorder(url: url, boot: boot, delay: 3))
            places.recorder.schedule = { [unowned self] _, work in timers.append(work) }
            places.engine = engine
            places.screens = { screens }
            places.locked = { [unowned self] in locked }
            places.windowOwners = { [unowned self] in owners }
            places.move = { [unowned self] id, workspace in
                moves[id] = workspace
                if let index = engine.current.firstIndex(where: { $0.id == id }) { engine.current[index].workspace = workspace }
                return true
            }
            places.pause = { [unowned self] seconds in
                waited += seconds
                onWait(waited)
                await Task.yield()
            }
        }

        var saved: [UInt64: String] {
            (places.recorder.load()?.windows ?? []).reduce(into: [:]) { $0[$1.id] = $1.workspace }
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
    }

    func start(_ name: String) -> Run {
        let url = folder.appendingPathComponent(name + ".json")
        try? WindowRecord(boot: boot, saved: Date(), windows: homes.sorted { $0.key < $1.key }.map {
            .init(id: $0.key, pid: 100, bundleId: "com.example.app", workspace: $0.value,
                  frame: $0.key == 1 ? nil : CGRect(x: 200, y: 100, width: 800, height: 600))
        }).encoded()?.write(to: url)
        let run = Run(url, boot: boot, screens: [landscape])
        run.owners = homes.mapValues { _ in 100 }
        return run
    }
    // What the engine does with windows it first sees after the unlock: all on the focused workspace.
    func scattered(_ ids: [UInt64]) -> [WindowPlacement] { ids.map { placement($0, workspace: "8") } }
    func home() -> [WindowPlacement] { homes.sorted { $0.key < $1.key }.map { placement($0.key, workspace: $0.value) } }
    let all = homes.keys.sorted()

    // Launched behind the lock screen, then unlocked: the engine finds the windows bit by bit
    let launch = start("launch")
    launch.locked = true
    launch.places.loadPrevious()
    checkPlaces(await launch.places.engineReady() == .init() && !launch.places.launched, "Locked: the launch pass waits")
    launch.places.note()
    launch.fire()
    checkPlaces(!launch.places.recording && launch.saved == homes, "Locked: the record stays")
    launch.engine.spaces["8"] = EngineWorkspace(name: "8", bounds: bounds, gapX: 0, gapY: 0, windows: [
        LayoutWindow(id: 2, frame: parkedBottomLeft(size, on: landscape), focused: false),
    ], rootLayout: "h_tiles")
    launch.onWait = { waited in
        if waited == 1 { launch.engine.current = scattered([1, 2, 3]) }
        if waited == 1.5 {
            launch.places.note()
            checkPlaces(!launch.places.launched && launch.moves.isEmpty && launch.timers.isEmpty, "Half the windows are not enough")
        }
        if waited == 3 { launch.engine.current = scattered(all) }
    }
    await launch.unlock()
    checkPlaces(launch.moves == homes, "After the unlock every window goes home: \(launch.moves)")
    checkPlaces(launch.waited == 3, "As soon as the last one is back: \(launch.waited)")
    checkPlaces(launch.engine.setFrameCalls.first?.frames[2] == CGRect(x: 200, y: 100, width: 800, height: 600),
                "A window left in the corner by quitting while locked is pulled back")
    checkPlaces(launch.places.launched && launch.places.recording && !launch.places.holding, "Then it records as usual")
    launch.fire()
    checkPlaces(launch.saved == homes, "And the record is still right")

    // Unlocked before the engine was ready: the pass still waits for the windows
    let early = start("early")
    early.locked = true
    early.places.loadPrevious()
    await early.unlock()
    checkPlaces(!early.places.launched, "Nothing to do before the engine is ready")
    early.onWait = { if $0 == 2 { early.engine.current = scattered(all) } }
    await early.places.engineReady()
    await early.settled()
    checkPlaces(early.moves == homes && early.places.launched, "The pass runs once the windows are there")

    // One window never comes back: the others don't wait for it longer than the limit
    let missing = start("missing")
    missing.locked = true
    missing.places.loadPrevious()
    await missing.places.engineReady()
    missing.engine.current = scattered([1, 2, 3, 4, 5])
    await missing.unlock()
    checkPlaces(missing.waited == WindowPlacesController.settleTimeout, "The wait has a limit: \(missing.waited)")
    checkPlaces(missing.engine.sessions < 10, "The engine is asked to look only now and then: \(missing.engine.sessions)")
    checkPlaces(missing.places.launched && missing.moves.count == 5 && missing.moves[6] == nil, "The others go home")
    // One that was closed meanwhile isn't waited for at all
    let closed = start("closed")
    closed.locked = true
    closed.places.loadPrevious()
    await closed.places.engineReady()
    closed.owners[6] = nil
    closed.owners[5] = 999 // its number now belongs to another app's window
    closed.engine.current = scattered([1, 2, 3, 4])
    await closed.unlock()
    checkPlaces(closed.waited == 0 && closed.moves.count == 4, "Closed windows are not waited for: \(closed.waited)")

    // The system still says "locked" for a moment after the unlock; if it stays so, nothing happens
    let lagging = start("lagging")
    lagging.locked = true
    lagging.places.loadPrevious()
    await lagging.places.engineReady()
    lagging.engine.current = scattered(all)
    lagging.places.screenLockChanged(false)
    await lagging.settled()
    checkPlaces(!lagging.places.launched && lagging.places.holding && lagging.saved == homes, "Still locked: still waiting")
    lagging.waited = 0
    lagging.onWait = { if $0 == 1 { lagging.locked = false } }
    lagging.places.screenLockChanged(false)
    await lagging.settled()
    checkPlaces(lagging.places.launched && lagging.moves == homes, "Unlocked a second later")

    // Locked again in the middle of the pass: it is not over
    let again = start("again")
    again.places.loadPrevious()
    again.engine.current = scattered(all)
    let move = again.places.move
    again.places.move = { id, workspace in
        if id == 3 { again.locked = true }
        return again.locked ? false : await move(id, workspace)
    }
    await again.places.engineReady()
    again.fire()
    checkPlaces(!again.places.launched && again.saved == homes, "Locked during the pass: not done, nothing recorded")
    await again.unlock()
    again.places.move = move
    await again.unlock()
    checkPlaces(again.places.launched, "Finished after the unlock")

    // Locked and unlocked while the pass is moving windows: the moves that failed are made again
    let blink = start("blink")
    blink.places.loadPrevious()
    blink.engine.current = scattered(all)
    let blinkMove = blink.places.move
    blink.places.move = { id, workspace in
        if id == 3 { blink.places.screenLockChanged(true) }
        if id == 5 {
            blink.places.screenLockChanged(false)
            for _ in 0..<20 { await Task.yield() }
        }
        return (3...5).contains(id) && blink.moves[6] == nil ? false : await blinkMove(id, workspace)
    }
    await blink.places.engineReady()
    checkPlaces(!blink.places.launched && blink.moves.count == 3, "The interrupted pass is not done: \(blink.moves)")
    await blink.settled()
    checkPlaces(blink.places.launched && blink.moves == homes, "The rest follows: \(blink.moves)")

    // Locked while running: whatever the engine reports until the windows are back is not recorded
    let running = start("running")
    running.places.loadPrevious()
    running.engine.current = home()
    await running.places.engineReady()
    checkPlaces(running.places.launched && running.moves.isEmpty, "Everything is where it was")
    running.engine.current[0].workspace = "2"
    running.places.note()
    let expected = homes.merging([1: "2"]) { $1 }
    running.locked = true
    running.places.screenLockChanged(true)
    running.fire()
    checkPlaces(running.saved == expected, "A change noted before the lock is written")
    for current in [[], scattered([1, 2])] {
        running.engine.current = current
        running.places.note()
        running.fire()
    }
    checkPlaces(running.saved == expected, "Nothing seen while locked is")
    let returned = running.engine
    running.onWait = { waited in
        if waited == 0.5 {
            running.places.note()
            running.fire()
            checkPlaces(running.saved == expected, "Nor while the windows are coming back")
        }
        if waited == 1 {
            returned.current = home()
            returned.current[0].workspace = "2"
            returned.current[1].workspace = "5"
        }
    }
    await running.unlock()
    running.fire()
    checkPlaces(running.saved == expected.merging([2: "5"]) { $1 }, "Then it records again")
    // Windows already disappearing when the last note was taken
    returned.current = scattered([1])
    running.places.note()
    running.locked = true
    running.fire()
    checkPlaces(running.saved == expected.merging([2: "5"]) { $1 }, "A note that lost windows is dropped")

    // Quit while locked: the record from before the lock stays, and the next launch puts everything back
    returned.current = scattered([1])
    returned.current[0].hiddenInCorner = true
    running.places.quit()
    checkPlaces(running.saved == expected.merging([2: "5"]) { $1 }, "Quitting while locked keeps the record")
    checkPlaces(returned.restored?.count == 1, "It still tries to bring hidden windows back")
    await running.unlock()
    checkPlaces(running.places.settling == nil && running.saved.count == homes.count, "Nothing starts after quitting")
    let next = Run(folder.appendingPathComponent("running.json"), boot: boot, screens: [landscape])
    next.owners = running.owners
    next.engine.current = scattered(all)
    next.engine.spaces["8"] = launch.engine.spaces["8"]
    next.places.loadPrevious()
    let result = await next.places.engineReady()
    checkPlaces(result == .init(rescued: 1, returned: 6) && next.moves == running.saved, "The next launch rescues them: \(result)")
    checkPlaces(next.waited == 0, "Unlocked launches don't wait")

    // Locked and paused: the pass waits for both
    let paused = start("paused")
    paused.locked = true
    paused.engine.paused = true
    paused.places.loadPrevious()
    await paused.places.engineReady()
    await paused.unlock()
    checkPlaces(!paused.places.launched && paused.saved == homes, "Unlocked but still paused")
    paused.engine.paused = false
    paused.engine.current = scattered(all)
    paused.places.note()
    await paused.settled()
    checkPlaces(paused.places.launched && paused.moves == homes, "Resumed: the pass runs")

    // Without a record there is nothing to compare with: windows that stay the same for a second are enough
    let none = Run(folder.appendingPathComponent("none.json"), boot: boot, screens: [landscape])
    none.locked = true
    none.places.loadPrevious()
    await none.places.engineReady()
    none.onWait = { if $0 == 1 { none.engine.current = scattered(all) } }
    await none.unlock()
    checkPlaces(none.places.launched && none.moves.isEmpty && none.waited == 2, "No record: \(none.waited)")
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
