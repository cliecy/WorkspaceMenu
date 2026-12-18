import AppKit
import Carbon.HIToolbox
import Foundation

// Tests for macOS 27 menu-bar click hit-testing, default layout shortcuts, Moom-style SnapMath,
// drag-snap Undo integration, and per-workspace auto-snap persistence.

private func checkSnap(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/SnapTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
private final class SnapFakeEngine: WindowEngine {
    var bounds = CGRect(x: 0, y: 32, width: 1512, height: 950)
    var gapX: CGFloat = 10
    var gapY: CGFloat = 10
    var windows: [LayoutWindow] = []
    var frames: [UInt64: CGRect] = [:]
    var appliedCalls: [[UInt64: CGRect]] = []

    func install(default mode: WindowMode, workspaces: [String: WindowMode], tiling: [String: String]) {}
    func focusedWorkspace() -> String { "2" }
    func workspace(_ name: String) async -> EngineWorkspace? {
        let list = windows.map { w in LayoutWindow(id: w.id, frame: frames[w.id] ?? w.frame, focused: w.focused) }
        return EngineWorkspace(name: name, bounds: bounds, gapX: gapX, gapY: gapY, windows: list, rootLayout: "h_tiles")
    }
    func setFrames(_ newFrames: [UInt64: CGRect], workspace: String) -> Int {
        appliedCalls.append(newFrames)
        for (id, rect) in newFrames { frames[id] = rect }
        return newFrames.count
    }
    func setTiling(_ layout: String, workspace: String) -> Bool { true }
    func toggleFloating() async -> FloatingToggle { .excluded }
    func focusedWindowState() async -> FocusedWindowInfo { .none }
    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)? {
        await body()
    }
}

@MainActor
func testSnapAndFixes() async {
    testMenuBarClickPoint()
    testDefaultLayoutShortcuts()
    testSnapMathCoordinates()
    testSnapMathEdgeAndSlotResolution()
    await testSnapWindowAndSettings()
}

// MARK: - macOS 27 MenuBarAgent click fix

@MainActor
private func testMenuBarClickPoint() {
    // Simulate macOS 27 MenuBarAgent: button sits at screen x=952..1317, synthetic eventLocation sits at
    // horizontal center (182.5), while the real mouse cursor clicked the paper plane at screen x=963.
    let screenRect = NSRect(x: 952, y: 950, width: 365, height: 22)
    let resolved = MenuBarStripHost.clickPoint(
        eventLocation: NSPoint(x: 182.5, y: 11),
        mouseLocation: NSPoint(x: 963, y: 961),
        buttonScreenRect: screenRect,
        convertEvent: { $0 },
        convertScreen: { NSPoint(x: $0.x - screenRect.minX, y: $0.y - screenRect.minY) }
    )
    checkSnap(abs(resolved.x - 11) < 0.01, "Prefers real mouseLocation over synthetic midpoint, got \(resolved)")

    // When clicking a replicant on another monitor (mouseLocation outside primary buttonScreenRect),
    // fall back to eventLocation cleanly.
    let replicant = MenuBarStripHost.clickPoint(
        eventLocation: NSPoint(x: 14, y: 11),
        mouseLocation: NSPoint(x: 2400, y: 1050),
        buttonScreenRect: screenRect,
        convertEvent: { $0 },
        convertScreen: { NSPoint(x: $0.x - screenRect.minX, y: $0.y - screenRect.minY) }
    )
    checkSnap(abs(replicant.x - 14) < 0.01, "Falls back to eventLocation outside screenRect, got \(replicant)")

    // When buttonScreenRect is nil (headless / unit test), fall back to eventLocation.
    let noWindow = MenuBarStripHost.clickPoint(
        eventLocation: NSPoint(x: 42, y: 11),
        mouseLocation: NSPoint(x: 963, y: 961),
        buttonScreenRect: nil,
        convertEvent: { $0 },
        convertScreen: { $0 }
    )
    checkSnap(abs(noWindow.x - 42) < 0.01, "Falls back to eventLocation when screenRect is nil")
}

// MARK: - Default layout shortcuts

@MainActor
private func testDefaultLayoutShortcuts() {
    let suite = "WorkspaceMenuSnapHotkeyTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    let center = HotkeyCenter(defaults: defaults)
    // Reserve ⌃⌥Z (undo) as if bound in aerospace.toml: seeding must skip it.
    let reservedUndo = HotkeyCenter.defaultShortcuts[ModeAction.undoLayout.key]!
    center.reserved = { [reservedUndo] }

    let seeded = center.seedDefaultsIfNeeded()
    checkSnap(seeded == HotkeyCenter.defaultShortcuts.count - 1,
              "Seeds all non-reserved default layout shortcuts, got \(seeded)")
    checkSnap(center.shortcuts[ModeAction.nextLayout.key] == HotkeyCenter.defaultShortcuts[ModeAction.nextLayout.key],
              "Next layout default is seeded")
    checkSnap(center.shortcuts[ModeAction.previousLayout.key] == HotkeyCenter.defaultShortcuts[ModeAction.previousLayout.key],
              "Previous layout default is seeded")
    checkSnap(center.shortcuts[ModeAction.undoLayout.key] == nil, "Config-reserved default is skipped")

    // Clearing a shortcut and calling seedDefaultsIfNeeded again must respect the user's deletion.
    center.set(ModeAction.nextLayout.key, nil)
    checkSnap(center.seedDefaultsIfNeeded() == 0, "Seeding runs only once")
    checkSnap(center.shortcuts[ModeAction.nextLayout.key] == nil, "Cleared default stays cleared")

    // Explicit Restore defaults fills it back in (still skipping reserved keys).
    let restored = center.applyDefaults(overwriteExisting: true)
    checkSnap(restored == 1 && center.shortcuts[ModeAction.nextLayout.key] != nil, "Restore defaults restores cleared key")
    checkSnap(center.shortcuts[ModeAction.undoLayout.key] == nil, "Restore defaults still skips config-reserved keys")
}

// MARK: - SnapMath

private func testSnapMathCoordinates() {
    // Primary monitor 1512x982; AX top-left <-> AppKit bottom-left round-trip.
    let primaryH: CGFloat = 982
    let p = SnapMath.axPoint(fromAppKit: CGPoint(x: 100, y: 950), primaryHeight: primaryH)
    checkSnap(p == CGPoint(x: 100, y: 32), "AX point conversion: \(p)")

    // Monitor above primary: AX y = -1080..0 -> AppKit y = 982..2062.
    let above = SnapMath.appKitRect(fromAX: CGRect(x: 0, y: -1080, width: 1920, height: 1080), primaryHeight: primaryH)
    checkSnap(above == CGRect(x: 0, y: 982, width: 1920, height: 1080), "Secondary monitor above primary: \(above)")
}

private func testSnapMathEdgeAndSlotResolution() {
    let bounds = CGRect(x: 10, y: 42, width: 1492, height: 930)
    let threeCols = LayoutSpec(id: "three", name: "Three 1:2:1", kind: .custom, columns: [1, 2, 1], slots: nil)
    let mainLeft = LayoutSpec.builtIn.first { $0.id == "main-left" }!
    let rows = LayoutSpec.builtIn.first { $0.id == "rows" }!
    let maximize = LayoutSpec.builtIn.first { $0.id == "maximize" }!

    // Custom 1:2:1 always yields 3 slots even with 1 window.
    let slots3 = SnapMath.layoutSlots(threeCols, windowCount: 1, bounds: bounds, gapX: 10, gapY: 10)
    checkSnap(slots3.count == 3, "1:2:1 produces 3 snap slots, got \(slots3.count)")
    checkSnap(slots3[1].width > slots3[0].width * 1.9, "Middle column is ~2x wide")

    // Dragging to the middle of the screen without ⌥ shows no snap preview.
    let center = SnapMath.resolve(cursor: CGPoint(x: bounds.midX, y: bounds.midY), bounds: bounds,
                                  spec: threeCols, windowCount: 2, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(center == nil, "Center of screen without Option does not snap")

    // Dragging to left edge in 1:2:1 snaps to Slot 1 (25% left column, NOT 50% half!).
    let leftSnap = SnapMath.resolve(cursor: CGPoint(x: bounds.minX + 5, y: bounds.midY), bounds: bounds,
                                    spec: threeCols, windowCount: 1, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(leftSnap?.active?.slotIndex == 0 && leftSnap?.active?.rect == slots3[0],
              "Left edge in 1:2:1 snaps to column 1: \(String(describing: leftSnap?.active))")

    // Dragging to right edge in 1:2:1 snaps to Slot 3 (25% right column).
    let rightSnap = SnapMath.resolve(cursor: CGPoint(x: bounds.maxX - 5, y: bounds.midY), bounds: bounds,
                                     spec: threeCols, windowCount: 1, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(rightSnap?.active?.slotIndex == 2 && rightSnap?.active?.rect == slots3[2],
              "Right edge in 1:2:1 snaps to column 3")

    // Dragging into the menu bar at top-center maximizes for non-rows layouts.
    let topSnap = SnapMath.resolve(cursor: CGPoint(x: bounds.midX, y: bounds.minY - 20), bounds: bounds,
                                   spec: threeCols, windowCount: 2, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(topSnap?.active?.rect == bounds, "Top-center edge maximizes in columns layout")

    // Dragging to top-center in Rows snaps to Row 1.
    let topRow = SnapMath.resolve(cursor: CGPoint(x: bounds.midX, y: bounds.minY + 4), bounds: bounds,
                                  spec: rows, windowCount: 2, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(topRow?.active?.slotIndex == 0 && (topRow?.active?.rect.height ?? 0) < bounds.height * 0.6,
              "Top edge in Rows snaps to top row")

    // Holding ⌥ in the center of the screen highlights the middle 50% column (Slot 2) of 1:2:1!
    let optionMiddle = SnapMath.resolve(cursor: CGPoint(x: bounds.midX, y: bounds.midY), bounds: bounds,
                                        spec: threeCols, windowCount: 1, gapX: 10, gapY: 10, showAllSlots: true)
    checkSnap(optionMiddle?.allSlotsMode == true && optionMiddle?.slots.count == 3
              && optionMiddle?.active?.slotIndex == 1 && optionMiddle?.active?.rect == slots3[1],
              "Holding Option in center selects Slot 2 of 1:2:1")

    // Main-and-stack with 3 windows: top-right corner picks Slot 2 (top-right stack), bottom-right picks Slot 3.
    let mainSlots = SnapMath.layoutSlots(mainLeft, windowCount: 3, bounds: bounds, gapX: 10, gapY: 10)
    checkSnap(mainSlots.count == 3, "Main and stack with 3 windows has 3 slots")
    let trSnap = SnapMath.resolve(cursor: CGPoint(x: bounds.maxX - 4, y: bounds.minY + 4), bounds: bounds,
                                  spec: mainLeft, windowCount: 3, gapX: 10, gapY: 10, showAllSlots: false)
    let brSnap = SnapMath.resolve(cursor: CGPoint(x: bounds.maxX - 4, y: bounds.maxY - 4), bounds: bounds,
                                  spec: mainLeft, windowCount: 3, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(trSnap?.active?.slotIndex == 1 && brSnap?.active?.slotIndex == 2,
              "Corners pick stacked slots in Main and stack")

    // Maximize layout falls back to classic halves / quarters on edge/corner drags.
    let classicLeft = SnapMath.resolve(cursor: CGPoint(x: bounds.minX + 4, y: bounds.midY), bounds: bounds,
                                       spec: maximize, windowCount: 2, gapX: 10, gapY: 10, showAllSlots: false)
    checkSnap(classicLeft?.slots.isEmpty == true && abs((classicLeft?.active?.rect.width ?? 0) - (bounds.width - 10) / 2) < 1,
              "Maximize layout falls back to classic left half")
}

// MARK: - WindowModeController snapWindow & autoSnap settings

@MainActor
private func testSnapWindowAndSettings() async {
    let suite = "WorkspaceMenuSnapModeTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    // Legacy saved JSON without dragSnap / autoSnap decodes with both defaulting to true.
    let legacy = Data("{\"defaultMode\":\"on-demand\",\"defaultLayout\":\"columns\",\"workspaces\":{\"2\":{\"mode\":\"on-demand\"}}}".utf8)
    defaults.set(legacy, forKey: WindowModeSettings.key)
    let controller = WindowModeController(defaults: defaults, layoutsFile: FileManager.default.temporaryDirectory
        .appendingPathComponent("snap-layouts-\(UUID().uuidString).json"))
    checkSnap(controller.settings.dragSnap == true && controller.settings.autoSnap == true,
              "Legacy settings default dragSnap and autoSnap to true")
    checkSnap(controller.settings.autoSnap(for: "2") == true, "Workspace follows default autoSnap")

    // Per-workspace autoSnap override persists independently of the global default.
    controller.setAutoSnap(false, for: "2")
    checkSnap(controller.settings.autoSnap(for: "2") == false && controller.settings.autoSnap(for: "3") == true,
              "Per-workspace autoSnap override works")
    controller.setDragSnap(false)
    controller.setDefaultAutoSnap(false)
    let reloaded = WindowModeSettings.load(defaults)
    checkSnap(reloaded.dragSnap == false && reloaded.autoSnap == false && reloaded.workspaces["2"]?.autoSnap == false,
              "dragSnap and autoSnap persist across reloads")

    // snapWindow applies frame and pushes previousFrame onto Undo stack.
    let engine = SnapFakeEngine()
    let prev = CGRect(x: 200, y: 200, width: 600, height: 400)
    let target = CGRect(x: 10, y: 42, width: 740, height: 930)
    engine.windows = [LayoutWindow(id: 10, frame: prev, focused: true)]
    engine.frames = [10: prev]
    controller.engine = engine

    let snapped = await controller.snapWindow(id: 10, to: target, label: "Columns · Slot 1", workspace: "2", previousFrame: prev)
    checkSnap(snapped.ok && snapped.recordedUndo && engine.frames[10] == target, "snapWindow moves window and records undo")
    checkSnap(controller.canUndo("2"), "Undo is available after snapWindow")

    let undone = await controller.trigger(.undoLayout, workspace: "2")
    checkSnap(undone.ok && engine.frames[10] == prev, "Undo restores pre-drag frame after snapWindow")
}
