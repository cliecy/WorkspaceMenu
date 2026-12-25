import AppKit
import Foundation

// `move --boundaries all-monitors-outer-frame` with Keep layout off: the host says whether the window moved between the
// slots of its layout. When it says no, the engine takes the window to the next display, so a wrong "yes" would leave
// a key press without any effect and a wrong "no" would send a window away too early.

private func checkMove(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/MoveBetweenSlotsTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

/// Windows that take the frames they are given, except below their app's minimum size.
@MainActor
private final class SlotEngine: WindowEngine {
    var bounds: CGRect
    var windows: [LayoutWindow]
    var minimum: [UInt64: CGSize] = [:]
    /// The window can't leave the display to the right or below.
    var clamped = false
    /// What the apps make of it is to be seen only when the windows are at rest. Until then they count as being where they go.
    private var asked: [LayoutWindow]?

    init(_ bounds: CGRect, _ windows: [LayoutWindow]) {
        self.bounds = bounds
        self.windows = windows
    }

    var focused: CGRect { windows.first(where: \.focused)!.frame }

    func install(default mode: WindowMode, workspaces: [String: WindowMode], tiling: [String: String]) {}
    func installKeptLayouts(default layout: KeptLayout, workspaces: [String: KeptLayout]) {}
    func promoteFocusedWindow() -> Bool { false }
    func focusedWorkspace() -> String { "2" }
    func workspace(_ name: String) async -> EngineWorkspace? {
        EngineWorkspace(name: name, bounds: bounds, gapX: 8, gapY: 8, windows: asked ?? windows, rootLayout: "h_tiles")
    }
    func atRest() async { asked = nil }
    func scrolls(_ workspace: String) -> Bool { false }
    func runStripAction(_ action: StripAction, workspace: String) -> Bool { false }
    func framesHidden(_ ids: Set<UInt64>, workspace: String) -> Bool { false }
    func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int {
        asked = windows.map { LayoutWindow(id: $0.id, frame: frames[$0.id] ?? $0.frame, focused: $0.focused) }
        windows = windows.map { window in
            guard var frame = frames[window.id] else { return window }
            if let least = minimum[window.id] {
                frame.size = CGSize(width: max(frame.width, least.width), height: max(frame.height, least.height))
            }
            if clamped {
                frame.origin.x = max(min(frame.minX, bounds.maxX - frame.width), bounds.minX)
                frame.origin.y = max(min(frame.minY, bounds.maxY - frame.height), bounds.minY)
            }
            return LayoutWindow(id: window.id, frame: frame, focused: window.focused)
        }
        return windows.filter { frames[$0.id] != nil }.count
    }
    func setTiling(_ layout: String, workspace: String) -> Bool { true }
    func toggleFloating() async -> FloatingToggle { .excluded }
    func focusedWindowState() async -> FocusedWindowInfo { .none }
    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)? {
        await body()
    }
}

@MainActor
func testMoveBetweenSlots() async {
    let suite = "WorkspaceMenuMoveBetweenSlots.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: FileManager.default.temporaryDirectory
        .appendingPathComponent("\(suite).json"))
    modes.setDefault(.onDemand)
    var said: [String] = []
    modes.announce = { said.append($0.message) }

    // The owner's displays: main, the smaller one above it, and the portrait one.
    let displays = ["main": CGRect(x: 0, y: 25, width: 1920, height: 1055), "upper": CGRect(x: 204, y: -957, width: 1512, height: 957),
                    "portrait": CGRect(x: 1920, y: -342, width: 1080, height: 1895)]
    let layouts = ["columns", "rows", "grid", "main-left", "main-top", "centered", "maximize", "cascade"]

    func rest() async { for _ in 0..<5 { await Task.yield() } }

    /// Presses until the window would cross. Every press before that has to move something one can see. Only a window that doesn't
    /// take its slot may stand still once, because nobody knows it before.
    func presses(_ direction: String, _ engine: SlotEngine, _ what: String, stubborn: Bool = false) async -> Int {
        var stoodStill = 0
        for count in 0..<8 {
            let before = engine.windows, steps = said.count, undoable = modes.undoSteps
            let moved = await modes.moveBetweenSlots(direction, workspace: "2")
            await rest()
            let visible = zip(before, engine.windows).contains { !SnapMath.approximatelySame($0.frame, $1.frame) }
            if moved, !visible { stoodStill += 1 }
            checkMove(!visible || moved, "\(what) \(direction): moved, but says it hasn't")
            checkMove(stoodStill <= (stubborn ? 1 : 0), "\(what) \(direction): a press without effect")
            checkMove(said.count == steps + (moved ? 1 : 0), "\(what) \(direction): only a move is announced")
            checkMove(modes.undoSteps == undoable + (moved ? 1 : 0), "\(what) \(direction): only a move can be undone")
            if !moved { return count }
        }
        checkMove(false, "\(what) \(direction): never reaches the edge")
        return 0
    }

    for (name, bounds) in displays.sorted(by: { $0.key < $1.key }) {
        for layout in layouts {
            modes.setDefaultLayout(layout)
            let spec = LayoutSpec.builtIn.first { $0.id == layout }!
            for count in 1...5 {
                let slots = SnapMath.layoutSlots(spec, windowCount: count, bounds: bounds, gapX: 8, gapY: 8)
                // In a slot, filling the display, and somewhere in between
                let starts = slots + [bounds, bounds.insetBy(dx: bounds.width * 0.3, dy: bounds.height * 0.3)]
                for (index, start) in starts.enumerated() {
                    for direction in ["left", "right", "up", "down"] {
                        let others = (1..<count).map { LayoutWindow(id: UInt64($0 + 1), frame: slots.isEmpty ? bounds : slots[($0 + index) % slots.count], focused: false) }
                        let what = "\(name) \(layout) \(count) windows, start \(index)"
                        let engine = SlotEngine(bounds, [LayoutWindow(id: 1, frame: start, focused: true)] + others)
                        modes.engine = engine
                        let plain = await presses(direction, engine, what)
                        checkMove(plain <= 4, "\(what) \(direction): \(plain) presses")
                        checkMove(await modes.moveBetweenSlots(direction, workspace: "2") == false, "\(what) \(direction): stays at the edge")
                    }
                }
            }
        }
    }

    // A window in the last slot that way crosses with the first press, and the one before it needs one more.
    modes.setDefaultLayout("columns")
    let main = displays["main"]!, columns = LayoutSpec.builtIn.first { $0.id == "columns" }!
    let halves = SnapMath.layoutSlots(columns, windowCount: 2, bounds: main, gapX: 8, gapY: 8)
    func two(_ frame: CGRect, _ other: CGRect) -> SlotEngine {
        let engine = SlotEngine(main, [LayoutWindow(id: 1, frame: frame, focused: true), LayoutWindow(id: 2, frame: other, focused: false)])
        modes.engine = engine
        return engine
    }
    checkMove(await presses("right", two(halves[1], halves[0]), "last column") == 0, "Crosses at once")
    checkMove(await presses("up", two(halves[1], halves[0]), "columns") == 0, "Nothing above in columns")
    let swap = two(halves[0], halves[1])
    checkMove(await presses("right", swap, "first column") == 1 && swap.focused == halves[1] && swap.windows[1].frame == halves[0],
              "The other window takes the slot, as with arrange move-right")

    // Apps that don't fit the slot or can't hang over the edge
    for layout in ["columns", "maximize"] {
        modes.setDefaultLayout(layout)
        for direction in ["left", "right", "up", "down"] {
            let engine = SlotEngine(main, [LayoutWindow(id: 1, frame: main, focused: true)])
            engine.minimum = [1: CGSize(width: 1500, height: 900)]
            engine.clamped = true
            modes.engine = engine
            _ = await presses(direction, engine, "\(layout), large app", stubborn: true)
            engine.minimum = [1: main.size]
            engine.windows = [LayoutWindow(id: 1, frame: main, focused: true)]
            checkMove(await presses(direction, engine, "\(layout), fixed size", stubborn: true) <= 1, "A window that can't change crosses with the second press")
            checkMove(await presses(direction, engine, "\(layout), fixed size") == 0, "and from then on with the first")
        }
    }

    // Once it is somewhere else, the slot counts again
    modes.setDefaultLayout("columns")
    let wide = two(CGRect(x: 100, y: 100, width: 1200, height: 900), halves[0])
    wide.minimum = [1: CGSize(width: 1200, height: 900)]
    checkMove(await presses("right", wide, "wide app", stubborn: true) >= 1, "Goes to the last slot")
    checkMove(await modes.moveBetweenSlots("right", workspace: "2") == false, "It lies at the edge")
    wide.windows = [LayoutWindow(id: 1, frame: CGRect(x: 100, y: 100, width: 1200, height: 900), focused: true), wide.windows[1]]
    checkMove(await modes.moveBetweenSlots("right", workspace: "2"), "The user has put it elsewhere, so it moves to the slot first")
    await rest()

    // Two presses at once: the second one doesn't wait for the app
    let quick = two(halves[0], halves[1])
    checkMove(await modes.moveBetweenSlots("right", workspace: "2"), "The first one moves it")
    checkMove(await modes.moveBetweenSlots("right", workspace: "2") == false && quick.focused == halves[1], "The second one takes it over the edge")
    await rest()

    // Without a focused window among them (a dialog, a pinned one) or without any window there are no slots.
    let dialog = two(halves[0], halves[1])
    dialog.windows = dialog.windows.map { LayoutWindow(id: $0.id, frame: $0.frame, focused: false) }
    checkMove(await modes.moveBetweenSlots("right", workspace: "2") == false, "A window outside the layout crosses")
    dialog.windows = []
    said = []
    checkMove(await modes.moveBetweenSlots("right", workspace: "2") == false && said.isEmpty, "No windows, no message")

    // `move` without the option and `arrange` answer as before.
    _ = two(halves[1], halves[0])
    let edge = await modes.handle(command: "arrange", action: "move-right", workspace: "2")
    checkMove(edge.ok && edge.message.isEmpty && said.isEmpty, "At the edge arrange succeeds quietly")
    print("PASS: move keys go through the slots of the layout, and at the edge to the next display")
}
