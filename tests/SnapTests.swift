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
    func installKeptLayouts(default layout: KeptLayout, workspaces: [String: KeptLayout]) {}
    func promoteFocusedWindow() -> Bool { false }
    func scrolls(_ workspace: String) -> Bool { false }
    func runStripAction(_ action: StripAction, workspace: String) -> Bool { false }
    func focusedWorkspace() -> String { "2" }
    func workspace(_ name: String) async -> EngineWorkspace? {
        let list = windows.map { w in LayoutWindow(id: w.id, frame: frames[w.id] ?? w.frame, focused: w.focused) }
        return EngineWorkspace(name: name, bounds: bounds, gapX: gapX, gapY: gapY, windows: list, rootLayout: "h_tiles")
    }
    func framesHidden(_ ids: Set<UInt64>, workspace: String) -> Bool {
        false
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
    let display = CGRect(x: 0, y: 0, width: 1200, height: 800)
    func release(_ x: CGFloat, option: Bool = false) -> SnapMath.Target? {
        SnapMath.dragPreview(point: CGPoint(x: x, y: 400), source: display, primaryHeight: 800,
                             bounds: display, spec: LayoutSpec.builtIn[0], windowCount: 2,
                             gapX: 8, gapY: 8, optionHeld: option)?.active
    }
    checkSnap(SnapMath.containsPointer(CGPoint(x: 100, y: 800), in: display) &&
              !SnapMath.containsPointer(CGPoint(x: 100, y: 0), in: display), "Stacked displays share only one top edge")
    checkSnap(release(1199) != nil && release(340) == nil, "Fast drag away from an edge cancels the drop")
    checkSnap(release(340, option: true) != nil, "Option is sampled again at release")
    checkSnap(release(1200) == nil && release(-1, option: true) == nil, "Even edge overshoot cannot cross displays")
    checkSnap(release(1) != nil, "Returning to the verified display restores previews")
    testMenuBarClickPoint()
    testDefaultLayoutShortcuts()
    testDefaultShortcutAddedOnUpgrade()
    testSnapMathCoordinates()
    testSnapMathEdgeAndSlotResolution()
    await testSnapWindowAndSettings()
    await testMoveSlotAndControllerUndo()
}

// MARK: - macOS 27 MenuBarAgent click fix

@MainActor
private func testMenuBarClickPoint() {
    // Simulate macOS 27 MenuBarAgent: button sits at screen x=952..1317, synthetic eventLocation sits at
    // horizontal center (182.5), while the real mouse cursor clicked the strip's left end at screen x=963.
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

/// An upgrade from a version that seeded the first defaults adds only the newer ones (⌃⌥⇧M for all workspaces),
/// never over a key the user already uses, and keeps a shortcut already stored for that action.
@MainActor
private func testDefaultShortcutAddedOnUpgrade() {
    let allKey = ModeAction.allKeepLayout(nil).key
    let allDefault = HotkeyCenter.defaultShortcuts[allKey]!
    func center(_ setUp: (HotkeyCenter) -> Void, _ check: (HotkeyCenter, Int) -> Void) {
        let suite = "WorkspaceMenuSnapUpgradeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = HotkeyCenter(defaults: defaults)
        center.reserved = { [] }
        setUp(center)
        defaults.set(true, forKey: HotkeyCenter.defaultsSeededKey)
        check(center, center.seedDefaultsIfNeeded())
    }
    checkSnap(allKey == "all.cycle", "⌃⌥⇧M is stored under the key an earlier build used")
    center({ _ in }) { center, seeded in
        checkSnap(seeded == 1 && center.shortcuts[allKey] == allDefault, "Only the newer default is added on upgrade")
        checkSnap(center.shortcuts[ModeAction.nextLayout.key] == nil, "Defaults seeded before (and maybe cleared) stay as they are")
    }
    center({ $0.set(ModeAction.nextLayout.key, allDefault) }) { center, seeded in
        checkSnap(seeded == 0 && center.shortcuts[allKey] == nil && center.shortcuts[ModeAction.nextLayout.key] == allDefault,
                  "A key the user already uses is not taken")
    }
    let own = Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: [.control, .option, .shift])
    center({ $0.set(allKey, own) }) { center, seeded in
        checkSnap(seeded == 0 && center.shortcuts[allKey] == own
                  && center.shortcuts.values.filter { $0 == allDefault }.isEmpty,
                  "A shortcut already stored for the action is kept, not duplicated")
    }
    center({ _ in }) { center, _ in
        center.set(allKey, nil)
        checkSnap(center.seedDefaultsIfNeeded() == 0 && center.shortcuts[allKey] == nil, "A cleared ⌃⌥⇧M stays cleared")
    }
}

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
    checkSnap(HotkeyCenter.defaultShortcuts[ModeAction.previousLayout.key] == nil
              && center.shortcuts[ModeAction.previousLayout.key] == nil, "Previous layout has no default shortcut")
    checkSnap(center.shortcuts[ModeAction.undoLayout.key] == nil, "Config-reserved default is skipped")

    // Clearing a shortcut and calling seedDefaultsIfNeeded again must respect the user's deletion.
    center.set(ModeAction.nextLayout.key, nil)
    checkSnap(center.seedDefaultsIfNeeded() == 0, "Seeding runs only once")
    checkSnap(center.shortcuts[ModeAction.nextLayout.key] == nil, "Cleared default stays cleared")

    // Explicit Restore defaults fills it back in (still skipping reserved keys).
    let restored = center.applyDefaults(overwriteExisting: true)
    checkSnap(restored == 1 && center.shortcuts[ModeAction.nextLayout.key] != nil, "Restore defaults restores cleared key")
    checkSnap(center.shortcuts[ModeAction.undoLayout.key] == nil, "Restore defaults still skips config-reserved keys")

    // Single source of truth: when aerospace.toml already binds layout keys (⌥/, ⌥\, ⌥T),
    // seeding and Restore defaults must NOT add duplicate ⌃⌥[/⌃⌥], and deduplication removes stale defaults
    // while keeping any custom user-recorded shortcut intact.
    let configBindings: [String: [String]] = [
        "alt-slash": ["layout tiles accordion"],
        "alt-backslash": ["layout horizontal vertical"],
        "alt-shift-slash": ["arrange prev"],
        "alt-t": ["layout floating tiling"],
        "alt-x": ["layout floating"],
        "alt-r": ["layout --root tiles accordion"],
    ]
    let covered = ConfigActionMap.coveredActionKeys(in: configBindings)
    checkSnap(covered.contains(ModeAction.nextLayout.key), "layout tiles accordion covers nextLayout")
    checkSnap(covered.contains(ModeAction.flipOrientation.key), "layout horizontal vertical covers flipOrientation")
    checkSnap(covered.contains(ModeAction.previousLayout.key), "arrange prev covers previousLayout")
    checkSnap(!ConfigActionMap.coveredActionKeys(in: ["alt-backslash": ["layout horizontal vertical"]])
                .contains(ModeAction.previousLayout.key),
              "⌥\\ (layout horizontal vertical) no longer counts as previous layout")
    checkSnap(ConfigActionMap.coveredActionKeys(in: ["alt-comma": ["layout accordion"]])
                .contains(ModeAction.previousLayout.key),
              "Other single layout keys still count as previous layout, as the engine routes them")
    checkSnap(covered.contains(ModeAction.toggleFloating.key), "layout floating tiling covers toggleFloating")
    checkSnap(!covered.contains(ModeAction.applyLayout(nil).key), "Unbound applyLayout is not covered")
    checkSnap(ConfigActionMap.rawKeys(for: .nextLayout, in: configBindings) == ["alt-slash"],
              "layout --root is ignored when matching nextLayout")
    checkSnap(ConfigActionMap.rawKeys(for: .previousLayout, in: configBindings) == ["alt-shift-slash"],
              "Single-target layout floating is ignored when matching previousLayout")
    checkSnap(ConfigActionMap.rawKeys(for: .flipOrientation, in: configBindings) == ["alt-backslash"],
              "Only layout horizontal vertical matches the direction flip")

    // Upgrade migration: previously seeded default ⌃⌥[ / ⌃⌥] are removed once covered by config,
    // whereas a user's custom shortcut on previousLayout is preserved.
    let customPrev = Shortcut(keyCode: 45, modifiers: [.command, .shift]) // ⇧⌘N
    center.set(ModeAction.previousLayout.key, customPrev)
    center.coveredActions = { covered }
    let removed = center.deduplicateDefaultsAgainstConfig()
    checkSnap(removed == 1, "Deduplication removes untouched default nextLayout (⌃⌥]), got \(removed)")
    checkSnap(center.shortcuts[ModeAction.nextLayout.key] == nil, "Default ⌃⌥] removed when ⌥/ covers nextLayout")
    checkSnap(center.shortcuts[ModeAction.previousLayout.key] == customPrev,
              "Custom user-recorded shortcut is never removed by deduplication")
    // Restore defaults does not re-add covered nextLayout.
    let afterRestore = center.applyDefaults(overwriteExisting: true)
    checkSnap(afterRestore == 0 && center.shortcuts[ModeAction.nextLayout.key] == nil,
              "Restore defaults skips config-covered nextLayout")
    checkSnap(ConfigActionMap.effectiveKeys(for: .nextLayout, appShortcuts: center.shortcuts, configBindings: configBindings) == ["⌥/"],
              "Effective key for nextLayout resolves cleanly to config ⌥/")
    checkSnap(ConfigActionMap.effectiveKeys(for: .previousLayout, appShortcuts: center.shortcuts, configBindings: configBindings) == [customPrev.display],
              "Effective key respects explicit user override")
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

// MARK: - Directional slot moves & swaps

@MainActor
private func testMoveSlotAndControllerUndo() async {
    let bounds = CGRect(x: 10, y: 42, width: 1492, height: 930)
    let columns = LayoutSpec.builtIn.first { $0.id == "columns" }!
    let mainLeft = LayoutSpec.builtIn.first { $0.id == "main-left" }!

    // ModeAction parses directional slot actions and reserves their names.
    checkSnap(ModeAction.parse(command: "arrange", action: "move-left") == .moveSlot(.left), "Parses arrange move-left")
    checkSnap(ModeAction.parse(command: "arrange", action: "move-right") == .moveSlot(.right), "Parses arrange move-right")
    checkSnap(ModeAction.parse(command: "arrange", action: "move-up") == .moveSlot(.up), "Parses arrange move-up")
    checkSnap(ModeAction.parse(command: "arrange", action: "move-down") == .moveSlot(.down), "Parses arrange move-down")
    checkSnap(LayoutSpec.reserved.contains("move-left"), "move-left is reserved")

    // Two windows in Columns: moving left window right swaps them cleanly.
    let colSlots = SnapMath.layoutSlots(columns, windowCount: 2, bounds: bounds, gapX: 10, gapY: 10)
    let w1 = LayoutWindow(id: 1, frame: colSlots[0], focused: true)
    let w2 = LayoutWindow(id: 2, frame: colSlots[1], focused: false)
    let swapped = SnapMath.moveSlot(direction: .right, windows: [w1, w2], bounds: bounds, spec: columns, gapX: 10, gapY: 10)
    checkSnap(swapped?.swapped == true && swapped?.frames[1] == colSlots[1] && swapped?.frames[2] == colSlots[0],
              "move right swaps left and right windows in Columns")

    // Already at left edge in Columns: returns nil (clean noop).
    let atEdge = SnapMath.moveSlot(direction: .left, windows: [w1, w2], bounds: bounds, spec: columns, gapX: 10, gapY: 10)
    checkSnap(atEdge == nil, "Moving past edge slot returns nil")

    // Main-and-stack with 3 windows: top-right moving down swaps with bottom-right; moving left swaps with main.
    let mainSlots = SnapMath.layoutSlots(mainLeft, windowCount: 3, bounds: bounds, gapX: 10, gapY: 10)
    let m1 = LayoutWindow(id: 1, frame: mainSlots[0], focused: false)
    let m2 = LayoutWindow(id: 2, frame: mainSlots[1], focused: true)
    let m3 = LayoutWindow(id: 3, frame: mainSlots[2], focused: false)
    let downSwap = SnapMath.moveSlot(direction: .down, windows: [m1, m2, m3], bounds: bounds, spec: mainLeft, gapX: 10, gapY: 10)
    checkSnap(downSwap?.swapped == true && downSwap?.frames[2] == mainSlots[2] && downSwap?.frames[3] == mainSlots[1],
              "move down swaps stacked right windows in Main and stack")
    let leftSwap = SnapMath.moveSlot(direction: .left, windows: [m1, m2, m3], bounds: bounds, spec: mainLeft, gapX: 10, gapY: 10)
    checkSnap(leftSwap?.swapped == true && leftSwap?.frames[2] == mainSlots[0] && leftSwap?.frames[1] == mainSlots[1],
              "move left swaps stacked window into Main slot")

    // Unaligned maximized window snaps into left slot on move-left.
    let maxWin = LayoutWindow(id: 9, frame: bounds, focused: true)
    let snappedLeft = SnapMath.moveSlot(direction: .left, windows: [maxWin], bounds: bounds, spec: columns, gapX: 10, gapY: 10)
    checkSnap(snappedLeft?.swapped == false && snappedLeft?.frames[9] == colSlots[0],
              "Unaligned maximized window snaps into leftmost slot on move-left")

    // WindowModeController executes moveSlot and Undo restores both swapped frames.
    let suite = "WorkspaceMenuMoveSlotTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    let controller = WindowModeController(defaults: defaults, layoutsFile: FileManager.default.temporaryDirectory
        .appendingPathComponent("move-slot-\(UUID().uuidString).json"))
    controller.setDefault(.onDemand)
    controller.setDefaultLayout("columns")
    let engine = SnapFakeEngine()
    engine.bounds = bounds
    engine.windows = [w1, w2]
    engine.frames = [1: colSlots[0], 2: colSlots[1]]
    controller.engine = engine

    let result = await controller.handle(command: "arrange", action: "move-right", workspace: "2")
    checkSnap(result.ok && engine.frames[1] == colSlots[1] && engine.frames[2] == colSlots[0],
              "Controller handles arrange move-right swap")
    checkSnap(controller.canUndo("2"), "Swap records Undo step")

    let undone = await controller.trigger(.undoLayout, workspace: "2")
    checkSnap(undone.ok && engine.frames[1] == colSlots[0] && engine.frames[2] == colSlots[1],
              "Undo restores both swapped windows")

    // Finder-like min-width-clamped window (580pt in a 365pt 4-column slot) still matches by top-left and swaps cleanly.
    let fourCols = SnapMath.layoutSlots(columns, windowCount: 4, bounds: bounds, gapX: 10, gapY: 10)
    let finderFrame = CGRect(x: fourCols[0].minX, y: fourCols[0].minY, width: 580, height: fourCols[0].height)
    let f1 = LayoutWindow(id: 21, frame: finderFrame, focused: true)
    let f2 = LayoutWindow(id: 22, frame: fourCols[1], focused: false)
    let f3 = LayoutWindow(id: 23, frame: fourCols[2], focused: false)
    let f4 = LayoutWindow(id: 24, frame: fourCols[3], focused: false)
    let finderSwap = SnapMath.moveSlot(direction: .right, windows: [f1, f2, f3, f4], bounds: bounds, spec: columns, gapX: 10, gapY: 10)
    checkSnap(finderSwap?.swapped == true && finderSwap?.frames[21] == fourCols[1] && finderSwap?.frames[22] == fourCols[0],
              "Min-width-clamped window swaps cleanly with neighbor slot")

    // Maximize layout fallback: left/right/up/down snap to halves, and repeating same direction returns nil.
    let maximize = LayoutSpec.builtIn.first { $0.id == "maximize" }!
    let freeWin = LayoutWindow(id: 30, frame: CGRect(x: 200, y: 200, width: 600, height: 400), focused: true)
    let maxUp = SnapMath.moveSlot(direction: .up, windows: [freeWin], bounds: bounds, spec: maximize, gapX: 10, gapY: 10)
    checkSnap(maxUp?.swapped == false && (maxUp?.frames[30]?.height ?? 0) < bounds.height * 0.55,
              "Maximize fallback snaps to top half on move-up")
    if let topHalf = maxUp?.frames[30] {
        let repeatUp = SnapMath.moveSlot(direction: .up, windows: [LayoutWindow(id: 30, frame: topHalf, focused: true)],
                                         bounds: bounds, spec: maximize, gapX: 10, gapY: 10)
        checkSnap(repeatUp == nil, "Repeating move-up when already at top half returns nil")
    }

    // AppModel mouseSideButtons preference persists across reload and supports instant Undo.
    let prefSuite = "WorkspaceMenuMousePrefTests.\(UUID().uuidString)"
    let prefDefaults = UserDefaults(suiteName: prefSuite)!
    prefDefaults.removePersistentDomain(forName: prefSuite)
    defer { prefDefaults.removePersistentDomain(forName: prefSuite) }
    let feedback = FeedbackCenter()
    feedback.surface = { .window }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: prefDefaults)
    checkSnap(model.mouseSideButtons == .workspaces, "Default mouseSideButtons mode is .workspaces")
    model.setMouseSideButtons(.forwardOnly)
    checkSnap(model.mouseSideButtons == .forwardOnly, "setMouseSideButtons updates mode")
    let reloadedModel = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: prefDefaults)
    checkSnap(reloadedModel.mouseSideButtons == .forwardOnly, "mouseSideButtons persists in UserDefaults")
    checkSnap(model.feedback.performUndo() && model.mouseSideButtons == .workspaces, "Undo restores previous mouseSideButtons mode")

    // Changing one button starts from what the buttons do now and becomes Custom; matching a preset selects it.
    model.setMouseButton(.middle, .shortcut("panel"))
    checkSnap(model.mouseSideButtons == .custom
              && model.mouseBindings == MouseButtonBindings(back: .previousWorkspace, forward: .nextWorkspace, middle: .shortcut("panel")),
              "Editing a button switches to Custom")
    checkSnap(AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: prefDefaults).mouseBindings == model.mouseBindings, "Custom buttons persist")
    model.setMouseButton(.middle, .passThrough)
    checkSnap(model.mouseSideButtons == .workspaces, "Choices equal to a preset select it")
    checkSnap(model.feedback.performUndo() && model.mouseSideButtons == .custom
              && model.mouseBindings[.middle] == .shortcut("panel"), "Undo restores the previous buttons")
    model.setMouseSideButtons(.forwardOnly)
    checkSnap(model.mouseBindings == .forwardOnly && model.customMouseButtons[.middle] == .shortcut("panel"),
              "Presets keep the Custom choice for later")
}
