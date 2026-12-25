import AppKit

// Edge cases for window modes on the host side: lenient settings decoding, custom layout validation,
// CLI parsing, layout math corners and the controller against FakeEngine (declared in ModeTests.swift).
// Messages from tr() depend on the system language, so only ok, symbol, settings and engine state are
// asserted, apart from non-localized strings.

private func checkEdge(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/ModeEdgeTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

private func decodeEdge(_ json: String) -> WindowModeSettings? {
    try? JSONDecoder().decode(WindowModeSettings.self, from: Data(json.utf8))
}

/// A fresh controller with its own defaults and layouts file, removed when `body` returns.
@MainActor
private func withEdgeController(detached: Bool = false,
                                _ body: (WindowModeController, FakeEngine?, UserDefaults, URL) async -> Void) async {
    let suite = "WorkspaceMenu.edge.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mode-edges-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("layouts.json")
    let modes = WindowModeController(defaults: defaults, layoutsFile: file)
    let engine: FakeEngine? = detached ? nil : FakeEngine()
    modes.engine = engine
    await body(modes, engine, defaults, file)
}

private let edgeBounds = CGRect(x: 0, y: 25, width: 1200, height: 775)

private func edgeWindows() -> [LayoutWindow] {
    [LayoutWindow(id: 1, frame: CGRect(x: 10, y: 100, width: 300, height: 200), focused: true),
     LayoutWindow(id: 2, frame: CGRect(x: 600, y: 100, width: 300, height: 200), focused: false)]
}

@MainActor
private func addEdgeSpace(_ engine: FakeEngine, _ name: String, root: String = "h_tiles") {
    engine.spaces[name] = EngineWorkspace(name: name, bounds: edgeBounds, gapX: 0, gapY: 0,
                                          windows: edgeWindows(), rootLayout: root)
}

// MARK: - Settings decoding

private func testEdgeSettings() {
    // settingsDecodeEmptyObject
    let empty = decodeEdge("{}")
    checkEdge(empty == WindowModeSettings(), "{} decodes to the defaults")
    checkEdge(empty?.defaultMode == .automatic && empty?.defaultLayout == LayoutSpec.followScreen && empty?.workspaces.isEmpty == true,
              "Defaults are automatic, follow the screen, no workspaces")

    // settingsDecodeUnknownDefaultMode
    let unknown = decodeEdge(#"{"defaultMode":"tiling","defaultLayout":"grid"}"#)
    checkEdge(unknown?.defaultMode == .automatic && unknown?.defaultLayout == "grid",
              "An unknown default mode falls back, the layout is kept")

    // settingsDecodeNulls
    checkEdge(decodeEdge(#"{"defaultMode":null,"defaultLayout":null,"workspaces":null}"#) == WindowModeSettings(),
              "Nulls decode to the defaults")

    // settingsDecodeWrongTypes
    let wrong = decodeEdge(#"{"defaultMode":"native","defaultLayout":5,"workspaces":[]}"#)
    checkEdge(wrong?.defaultMode == .native && wrong?.defaultLayout == LayoutSpec.followScreen && wrong?.workspaces.isEmpty == true,
              "Wrong types fall back field by field")

    // settingsDecodePartialPreference
    let partial = decodeEdge("""
        {"defaultMode":"native","workspaces":{"1":{"mode":"bogus","layout":"grid"},"2":{"mode":"x"},"3":{},\
        "4":{"tiling":"v_accordion","extra":1}}}
        """)
    checkEdge(partial != nil, "Partial preferences decode")
    if let partial {
        checkEdge(partial.workspaces.keys.sorted() == ["1", "4"], "Empty preferences are dropped")
        checkEdge(partial.mode(for: "1") == .native && partial.layout(for: "1") == "grid",
                  "A bogus mode follows the default, the layout is kept")
        checkEdge(partial.tiling(for: "4") == "v_accordion", "Tiling is kept next to unknown keys")
        checkEdge(partial.overrides.isEmpty, "No valid mode means no override")
    }

    // settingsDecodeOldVersionWithoutTiling
    let old = decodeEdge(#"{"defaultMode":"on-demand","defaultLayout":"rows","workspaces":{"5":{"mode":"native","layout":"grid"}}}"#)
    checkEdge(old?.mode(for: "5") == .native && old?.tiling(for: "5") == nil && old?.overrides == ["5": .native],
              "Settings without tiling decode")
    checkEdge(old?.defaultMode == .onDemand && old?.defaultLayout == "rows", "Old defaults decode")

    // settingsDecodeNonObjectEntry (documents): one entry that is not an object makes the whole dictionary
    // fail to decode, so every workspace preference is dropped, including valid ones.
    let nonObject = decodeEdge(#"{"defaultMode":"native","workspaces":{"1":"native","2":{"mode":"on-demand"}}}"#)
    checkEdge(nonObject?.defaultMode == .native, "The default survives a malformed entry")
    checkEdge(nonObject?.workspaces.isEmpty == true, "documents: one malformed entry drops every workspace preference")

    // settingsTopLevelArrayFallsBack
    let suite = "WorkspaceMenu.edge.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    checkEdge(WindowModeSettings.load(defaults) == WindowModeSettings(), "A missing key loads the defaults")
    defaults.set(Data("[]".utf8), forKey: WindowModeSettings.key)
    checkEdge(WindowModeSettings.load(defaults) == WindowModeSettings(), "A top-level array loads the defaults")
    defaults.set("not data", forKey: WindowModeSettings.key)
    checkEdge(WindowModeSettings.load(defaults) == WindowModeSettings(), "A string value loads the defaults")

    // settingsRoundTrip
    checkEdge(WindowModeSettings.key == "workspaceMenu.windowModes", "Settings key")
    var settings = WindowModeSettings()
    settings.defaultMode = .onDemand
    settings.defaultLayout = "grid"
    settings.workspaces["1"] = WorkspacePreference(mode: .native)
    settings.workspaces["2"] = WorkspacePreference(layout: "rows", tiling: "h_accordion")
    settings.save(defaults)
    checkEdge(WindowModeSettings.load(defaults) == settings, "Settings round-trip")

    // settingsUpdateRemovesEmpty
    var updated = WindowModeSettings()
    updated.update("9") { $0.mode = .native }
    checkEdge(updated.workspaces["9"] == WorkspacePreference(mode: .native), "Update stores a preference")
    updated.update("9") { $0.mode = nil }
    checkEdge(updated.workspaces["9"] == nil, "An emptied preference is removed")
    checkEdge(WorkspacePreference().isEmpty, "A blank preference is empty")
    checkEdge(!WorkspacePreference(tiling: "h_tiles").isEmpty, "Tiling alone is not empty")
}

// MARK: - Custom layout validation

private func testEdgeLayoutValidation() {
    // reservedIds
    let reserved = LayoutSpec.reserved
    checkEdge(reserved.count == 31, "31 reserved ids (main-top, follow-screen, even-split, flip, promote, free, scrolling and its words included), got \(reserved.count)")
    checkEdge(reserved.contains(LayoutSpec.followScreen), "The follow-screen default is reserved")
    checkEdge(LayoutSpec.builtIn.allSatisfy { reserved.contains($0.id) }, "Built-in ids are reserved")
    checkEdge(LayoutSpec.tiling.allSatisfy { reserved.contains($0) }, "Tiling layouts are reserved")
    checkEdge(["next", "prev", "previous", "undo", "apply", "move-left", "move-right", "move-up", "move-down"]
        .allSatisfy { reserved.contains($0) }, "Keywords are reserved")
    checkEdge(!reserved.contains("automatic") && !reserved.contains("custom"), "Mode names are not reserved")

    func spec(_ id: String = "ok", columns: [Double]? = nil, slots: [[Double]]? = nil) -> LayoutSpec {
        LayoutSpec(id: id, name: id, kind: .custom, columns: columns, slots: slots)
    }

    // problemIdRules
    for id in ["", "a b", "a\tb"] {
        checkEdge(spec(id, columns: [1]).problem() == tr("The id must not be empty or contain spaces.", "id 不能为空，也不能包含空格。"), "Invalid id '\(id)'")
    }
    for id in ["-x", "apply", "h_tiles", "grid"] {
        checkEdge(spec(id, columns: [1]).problem() == tr("The id “\(id)” is reserved.", "id“\(id)”是保留名称。"), "Reserved id '\(id)'")
    }

    // problemColumns
    let columnsError = tr("columns needs 1 to 12 positive numbers.", "columns 需要 1–12 个正数。")
    for weights: [Double] in [[], Array(repeating: 1, count: 13), [0], [-1], [.nan], [.infinity]] {
        checkEdge(spec(columns: weights).problem() == columnsError, "Reject columns \(weights)")
    }
    checkEdge(spec(columns: Array(repeating: 1, count: 12)).problem() == nil, "12 columns are fine")
    checkEdge(spec(columns: [0.001]).problem() == nil, "A tiny positive weight is fine")

    // problemSlots
    let full: [Double] = [0, 0, 1, 1]
    let slotsCount = tr("slots needs 1 to 24 entries.", "slots 需要 1–24 项。")
    let either = tr("Give either columns or slots.", "请只提供 columns 或 slots 之一。")
    checkEdge(spec(slots: []).problem() == slotsCount, "Reject no slots")
    checkEdge(spec(slots: Array(repeating: full, count: 25)).problem() == slotsCount, "Reject 25 slots")
    checkEdge(spec(slots: Array(repeating: full, count: 24)).problem() == nil, "24 slots are fine")
    let slotError = tr("Each slot is [x, y, width, height] inside 0…1.", "每个 slot 都是 0…1 范围内的 [x, y, 宽, 高]。")
    for slot: [Double] in [[0, 0, 1], [-0.1, 0, 0.5, 1], [0, 0, 0, 1], [0, 0, 1, .nan], [0.5, 0, 0.5011, 1]] {
        checkEdge(spec(slots: [slot]).problem() == slotError, "Reject slot \(slot)")
    }
    checkEdge(spec(slots: [[0.5, 0, 0.50005, 1]]).problem() == nil, "Slots may overshoot by the tolerance")

    // problemNeitherOrBoth
    checkEdge(spec().problem() == either, "Neither columns nor slots")
    checkEdge(spec(columns: [1], slots: [full]).problem() == either, "Both columns and slots")

    // customFileEdgeCases
    let emptyList = CustomLayoutFile.parse(Data(#"{"layouts":[]}"#.utf8))
    checkEdge(emptyList.layouts.isEmpty && emptyList.errors.isEmpty, "An empty list is valid")
    for json in [#"{"layouts":{}}"#, #"{"layouts":[{"name":"x","columns":[1]}]}"#] {
        let parsed = CustomLayoutFile.parse(Data(json.utf8))
        checkEdge(parsed.layouts.isEmpty && parsed.errors.count == 1, "Reject the whole file: \(json)")
    }
    let mixed = CustomLayoutFile.parse(Data("""
        {"layouts":[{"id":"plain","columns":[1,1],"extra":true,"kind":"grid"},
                    {"id":"columns","columns":[1]},
                    {"id":"dup","name":"First","columns":[1,2]},
                    {"id":"dup","name":"Second","columns":[3]}],
         "version":2}
        """.utf8))
    checkEdge(mixed.layouts.map(\.id) == ["plain", "dup"], "Unknown keys are ignored")
    checkEdge(mixed.layouts.first?.name == "plain" && mixed.layouts.first?.kind == .custom, "A missing name uses the id")
    checkEdge(mixed.layouts.last?.columns == [1, 2] && mixed.layouts.last?.name == "First", "Duplicates keep the first entry")
    checkEdge(mixed.errors == ["columns: " + tr("The id “columns” is reserved.", "id“columns”是保留名称。"),
                              "dup: " + tr("this id is used twice.", "此 id 重复。")], "Errors: \(mixed.errors)")

    // ratiosEdgeCases
    checkEdge(CustomLayoutFile.ratios("1/2") == [1, 2], "Slash separates ratios")
    checkEdge(CustomLayoutFile.ratios("1 2") == [1, 2], "Space separates ratios")
    checkEdge(CustomLayoutFile.ratios(" 1:2 ") == [1, 2], "Surrounding spaces are ignored")
    checkEdge(CustomLayoutFile.ratios("1,,2") == [1, 2], "Empty parts are ignored")
    checkEdge(CustomLayoutFile.ratios("0.5") == [0.5], "One ratio")
    checkEdge(CustomLayoutFile.ratios("1e2:1") == [100, 1], "Exponent notation")
    checkEdge(CustomLayoutFile.ratios(Array(repeating: "1", count: 12).joined(separator: ":"))?.count == 12, "12 ratios")
    checkEdge(CustomLayoutFile.ratios(Array(repeating: "1", count: 13).joined(separator: ":")) == nil, "13 ratios")
    for text in ["-1:2", "inf:1", "nan", "1:x"] {
        checkEdge(CustomLayoutFile.ratios(text) == nil, "Reject ratios '\(text)'")
    }
}

// MARK: - Actions

private func testEdgeActions() {
    // modeActionParseEveryAction
    let accepted: [(String, String, ModeAction)] = [
        ("window-mode", "automatic", .setMode(.automatic)), ("window-mode", "on-demand", .setMode(.onDemand)),
        ("window-mode", "native", .setMode(.native)), ("window-mode", "cycle", .cycleMode),
        ("window-mode", "toggle", .toggleAutomaticOnDemand), ("window-mode", "toggle-floating", .toggleFloating),
        ("arrange", "next", .nextLayout), ("arrange", "prev", .previousLayout), ("arrange", "previous", .previousLayout),
        ("arrange", "undo", .undoLayout), ("arrange", "apply", .applyLayout(nil)), ("arrange", "grid", .applyLayout("grid")),
    ]
    for (command, action, expected) in accepted {
        checkEdge(ModeAction.parse(command: command, action: action) == expected, "Parse \(command) \(action)")
    }

    // modeActionParseRejects
    for (command, action) in [("window-mode", "onDemand"), ("window-mode", "next"), ("window-mode", ""),
                              ("arrange", ""), ("arrange", "-x"), ("layout", "next"), ("", "toggle")] {
        checkEdge(ModeAction.parse(command: command, action: action) == nil, "Reject \(command) '\(action)'")
    }
    // documents: arrange accepts any non-flag id, including mode names; the controller rejects it later.
    checkEdge(ModeAction.parse(command: "arrange", action: "automatic") == .applyLayout("automatic"),
              "documents: arrange automatic is a layout id")

    // modeActionMetadata
    for action in ModeAction.bindable {
        checkEdge(!action.title.isEmpty && !action.symbol.isEmpty, "\(action.key) has a title and symbol")
    }
    checkEdge(ModeAction.applyLayout("x").key == "x" && ModeAction.applyLayout(nil).key == "apply", "applyLayout keys")
    checkEdge(ModeAction.setMode(.onDemand).key == "on-demand", "setMode key is the raw value")
    checkEdge(WindowMode.onDemand.next == .native, "On-demand cycles to native")
    for mode in WindowMode.allCases {
        checkEdge(mode.next.next.next == mode, "\(mode) cycles back in three steps")
        checkEdge(!mode.title.isEmpty && !mode.summary.isEmpty && !mode.symbol.isEmpty, "\(mode) metadata")
    }

    // modeActionBindableKeys: shortcut keys of the bindable actions, which the UI maps actions to.
    checkEdge(ModeAction.bindable.contains(.nextLayout) && ModeAction.nextLayout.key == "next", "Bindable action key")
    checkEdge(!ModeAction.bindable.contains(.applyLayout("grid")), "Named layouts are not bindable")
}

// MARK: - Layout math

private func testEdgeLayoutMath() {
    // layoutMathEdges
    checkEdge(LayoutMath.assignment([]) == [], "Empty assignment")
    checkEdge(LayoutMath.assignment([[5]]) == [0], "Single assignment")
    checkEdge(LayoutMath.assignment([[4, 1, 3], [2, 0, 5], [3, 2, 2]]) == [1, 0, 2], "Minimum-cost assignment")
    let bounds = CGRect(x: 100, y: 50, width: 1000, height: 600)
    checkEdge(LayoutMath.place(CGRect(x: 0, y: 0, width: 1, height: 1), in: bounds, gapX: 10, gapY: 10) == bounds,
              "A full slot has no inner gaps")
    checkEdge(LayoutMath.place(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), in: bounds, gapX: 10, gapY: 10).minX == 605,
              "Half an inner gap on an inner edge")
    let tiny = LayoutMath.place(CGRect(x: 0.5, y: 0, width: 0.0001, height: 1), in: bounds, gapX: 10, gapY: 10)
    checkEdge(tiny.width >= 1 && tiny.height >= 1, "A tiny slot still has a visible size")
    let one = [LayoutWindow(id: 1, frame: CGRect(x: 0, y: 0, width: 10, height: 10), focused: true)]
    checkEdge(LayoutMath.frames(LayoutSpec.builtIn[0], windows: one, bounds: CGRect(x: 0, y: 0, width: 100, height: 0),
                                gapX: 0, gapY: 0).isEmpty, "Zero-height bounds give no frames")
    checkEdge(LayoutMath.frames(LayoutSpec.builtIn[0], windows: one, bounds: CGRect(x: 100, y: 50, width: -1, height: 600),
                                gapX: 0, gapY: 0).isEmpty, "Negative-width bounds give no frames")

    // layoutMathCascadeWraps
    let cascade = LayoutSpec.builtIn.first { $0.kind == .cascade }!
    let seven = (1...7).map { LayoutWindow(id: UInt64($0), frame: CGRect(x: $0 * 10, y: 60, width: 100, height: 100), focused: false) }
    let cascaded = LayoutMath.frames(cascade, windows: seven, bounds: bounds, gapX: 10, gapY: 10)
    checkEdge(cascaded.count == 7, "Cascade frames every window")
    checkEdge(cascaded.values.allSatisfy { $0.width == 700 && $0.height == 420 }, "Cascade windows are 70%")
    checkEdge(Set(cascaded.values.map(\.minX)) == [100, 132, 164, 196, 228, 260], "Cascade steps by 32 and wraps")
    checkEdge(cascaded.values.filter { $0.minX == 100 }.count == 2, "The seventh window starts again at the top left")

    // layoutMathRowsAndCentered
    let rows = LayoutSpec.builtIn.first { $0.kind == .rows }!
    let stacked = [LayoutWindow(id: 1, frame: CGRect(x: 0, y: 400, width: 100, height: 100), focused: false),
                   LayoutWindow(id: 2, frame: CGRect(x: 500, y: 60, width: 100, height: 100), focused: false)]
    let rowFrames = LayoutMath.frames(rows, windows: stacked, bounds: bounds, gapX: 0, gapY: 0)
    checkEdge(rowFrames[2]?.minY == bounds.minY && rowFrames[1]!.minY > rowFrames[2]!.minY, "Rows order by y")
    let centered = LayoutSpec.builtIn.first { $0.kind == .centered }!
    let three = (1...3).map { LayoutWindow(id: UInt64($0), frame: CGRect(x: $0 * 200, y: 60, width: 100, height: 100),
                                           focused: $0 == 2) }
    let centeredFrames = LayoutMath.frames(centered, windows: three, bounds: bounds, gapX: 0, gapY: 0)
    checkEdge(centeredFrames[2]?.minX == bounds.minX + 0.25 * bounds.width && centeredFrames[2]?.width == 0.5 * bounds.width,
              "The focused window takes the centre")
    let same = CGRect(x: 300, y: 100, width: 200, height: 200)
    let twins = [LayoutWindow(id: 2, frame: same, focused: false), LayoutWindow(id: 1, frame: same, focused: false)]
    let twinFrames = LayoutMath.frames(LayoutSpec.builtIn[0], windows: twins, bounds: bounds, gapX: 0, gapY: 0)
    checkEdge(twinFrames[1]!.minX < twinFrames[2]!.minX, "Identical frames fall back to id order")
}

// MARK: - Controller

@MainActor
private func testEdgeController() async {
    // controllerAutomaticMatrix
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        var outcome = await modes.trigger(.setMode(.automatic))
        checkEdge(outcome.ok && modes.storedMode("1") == .automatic, "Choosing the default stores it explicitly")
        outcome = await modes.trigger(.applyLayout(nil))
        checkEdge(!outcome.ok && outcome.symbol == WindowMode.automatic.symbol && engine.applied.isEmpty,
                  "Automatic without a tiling preference refuses to arrange")
        outcome = await modes.trigger(.applyLayout("h_tiles"))
        checkEdge(outcome.ok && !modes.canUndo("1"), "Applying the current tiling layout adds no undo step")
        outcome = await modes.trigger(.undoLayout)
        checkEdge(!outcome.ok && outcome.symbol == "arrow.uturn.backward", "Empty undo history")
        outcome = await modes.trigger(.applyLayout("missing"))
        checkEdge(!outcome.ok && engine.applied.isEmpty, "Automatic refuses unknown layouts")
        outcome = await modes.trigger(.previousLayout)
        checkEdge(outcome.ok && engine.spaces["1"]?.rootLayout == "v_accordion", "Previous wraps to v_accordion")
        engine.spaces["1"]?.rootLayout = "weird"
        outcome = await modes.trigger(.nextLayout)
        checkEdge(outcome.ok && engine.spaces["1"]?.rootLayout == "v_tiles", "An unknown root layout counts as h_tiles")
        outcome = await modes.trigger(.applyLayout("v_accordion"))
        checkEdge(outcome.ok && modes.settings.tiling(for: "1") == "v_accordion"
                  && engine.installedTiling["1"] == "v_accordion", "Applying a tiling layout stores and installs it")
        checkEdge(engine.applied.isEmpty, "Automatic never sets frames")
    }

    // controllerMissingWorkspace
    await withEdgeController { modes, _, _, _ in
        var outcome = await modes.trigger(.nextLayout, workspace: "9")
        checkEdge(!outcome.ok && outcome.symbol == "questionmark" && modes.settings.workspaces["9"] == nil,
                  "A missing workspace in automatic")
        modes.setDefault(.onDemand)
        outcome = await modes.trigger(.applyLayout(nil), workspace: "9")
        checkEdge(!outcome.ok && outcome.symbol == "questionmark", "A missing workspace in on-demand")
    }

    // controllerOnDemandMatrix
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        modes.setOverride(.onDemand, for: "1")
        var outcome = await modes.trigger(.applyLayout("h_tiles"))
        checkEdge(!outcome.ok && outcome.symbol == "questionmark", "Tiling names are not on-demand presets")
        outcome = await modes.trigger(.applyLayout("grid"))
        checkEdge(outcome.ok && modes.settings.layout(for: "1") == "grid", "Arrange with grid")
        outcome = await modes.trigger(.setMode(.onDemand))
        checkEdge(outcome.ok && !modes.canUndo("1"), "Setting the same mode clears the history")
        outcome = await modes.trigger(.applyLayout("rows"))
        checkEdge(outcome.ok && modes.canUndo("1"), "Arrange with rows")
        engine.spaces["1"]?.windows = []
        outcome = await modes.trigger(.undoLayout)
        checkEdge(!outcome.ok && !modes.canUndo("1") && modes.settings.workspaces["1"]?.layout == "rows",
                  "Undo with no remaining windows discards expired frames and keeps the current layout")
    }

    // controllerNativeMatrix
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        modes.setOverride(.native, for: "1")
        for action in [ModeAction.nextLayout, .previousLayout, .applyLayout(nil), .applyLayout("grid"), .applyLayout("h_tiles")] {
            let outcome = await modes.trigger(action)
            checkEdge(!outcome.ok && outcome.symbol == WindowMode.native.symbol, "Native refuses \(action.key)")
        }
        checkEdge(engine.applied.isEmpty && engine.spaces["1"]?.rootLayout == "h_tiles", "Native changes nothing")
        checkEdge(await modes.trigger(.undoLayout).ok == false, "Native has nothing to undo")
        _ = await modes.trigger(.toggleAutomaticOnDemand)
        checkEdge(modes.settings.mode(for: "1") == .automatic, "Toggle from native goes to automatic")
        modes.setOverride(.native, for: "1")
        _ = await modes.trigger(.cycleMode)
        checkEdge(modes.settings.mode(for: "1") == .automatic, "Cycle from native goes to automatic")
    }

    // controllerToggleFloatingMapping
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        let expected: [(FloatingToggle, Bool, String)] = [
            (.floated, true, "pin"), (.tiled, true, "pin.slash"), (.excluded, true, "pin"),
            (.included, true, "pin.slash"), (.noWindow, false, "pin"), (.unsupported, false, "pin"),
        ]
        for (toggle, ok, symbol) in expected {
            engine.toggle = toggle
            let outcome = await modes.trigger(.toggleFloating)
            checkEdge(outcome.ok == ok && outcome.symbol == symbol, "Toggle floating result \(toggle)")
        }
        engine.toggle = .unsupported
        modes.setOverride(.native, for: "1")
        let native = await modes.trigger(.toggleFloating)
        modes.setOverride(.onDemand, for: "1")
        let onDemand = await modes.trigger(.toggleFloating)
        checkEdge(native.message != onDemand.message, "Native explains why nothing can be toggled")
    }

    // controllerPausedEveryAction
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        modes.setOverride(.onDemand, for: "1")
        let settings = modes.settings
        engine.paused = true
        for action in ModeAction.bindable {
            let outcome = await modes.trigger(action)
            checkEdge(!outcome.ok && outcome.symbol == "pause.circle", "Paused refuses \(action.key)")
        }
        checkEdge(modes.settings == settings && engine.applied.isEmpty, "Paused changes nothing")
    }

    // controllerNoEngine
    await withEdgeController(detached: true) { modes, _, _, _ in
        for action in ModeAction.bindable {
            let outcome = await modes.trigger(action)
            checkEdge(!outcome.ok && outcome.symbol == "exclamationmark.triangle", "No engine refuses \(action.key)")
        }
    }

    // controllerHandleUnknown
    await withEdgeController { modes, engine, _, _ in
        addEdgeSpace(engine!, "1")
        var announced: [WindowModeController.Outcome] = []
        modes.announce = { announced.append($0) }
        let unknown = await modes.handle(command: "layout", action: "x", workspace: "1")
        checkEdge(unknown == (false, "Unknown action 'x'") && announced.isEmpty, "Unknown CLI actions are not announced")
        let native = await modes.handle(command: "window-mode", action: "native", workspace: "1")
        checkEdge(native.ok && announced.count == 1 && announced[0].symbol == WindowMode.native.symbol,
                  "CLI actions are announced once")
    }

    // controllerUndoPerWorkspace
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        addEdgeSpace(engine, "2")
        modes.setDefault(.onDemand)
        _ = await modes.trigger(.applyLayout("rows"), workspace: "1")
        _ = await modes.trigger(.applyLayout("rows"), workspace: "2")
        checkEdge(modes.canUndo("1") && modes.canUndo("2"), "Both workspaces can undo")
        checkEdge(await modes.trigger(.undoLayout, workspace: "2").ok, "Undo workspace 2")
        checkEdge(modes.canUndo("1") && !modes.canUndo("2"), "Undo history is per workspace")
    }

    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "2")
        modes.setDefault(.onDemand)
        _ = await modes.trigger(.applyLayout("rows"), workspace: "2")
        engine.hidden.insert("2")
        let calls = engine.applied.count
        let blocked = await modes.trigger(.undoLayout, workspace: "2")
        checkEdge(!blocked.ok && blocked.message == tr("Switch to workspace 2 to undo its layout",
                  "请先切回工作区 2 再撤销布局"), "Explain background undo")
        checkEdge(modes.canUndo("2") && engine.applied.count == calls &&
                  modes.settings.workspaces["2"]?.layout == "rows", "Keep hidden frames and preferences")
        engine.hidden.remove("2")
        checkEdge(await modes.trigger(.undoLayout, workspace: "2").ok, "Retry when visible")
        _ = await modes.trigger(.applyLayout("grid"), workspace: "2")
        engine.spaces["2"]?.windows = []
        let gone = await modes.trigger(.undoLayout, workspace: "2")
        checkEdge(!gone.ok && !modes.canUndo("2") && modes.settings.workspaces["2"]?.layout == "grid",
                  "Expired frames cannot change a saved layout")
    }

    // controllerSettingsSetters
    await withEdgeController { modes, engine, _, _ in
        modes.setDefaultLayout("missing")
        checkEdge(modes.settings.defaultLayout == LayoutSpec.followScreen, "An unknown default layout is ignored")
        modes.setDefaultLayout("grid")
        checkEdge(modes.settings.defaultLayout == "grid", "Set the default layout")
        modes.setPreferredLayout("grid", for: "3")
        checkEdge(modes.settings.workspaces["3"]?.layout == "grid", "The default layout picked explicitly is stored")
        modes.setPreferredLayout(nil, for: "3")
        checkEdge(modes.settings.workspaces["3"] == nil, "nil returns to the default layout")
        modes.setPreferredTiling("v_tiles", for: "3")
        checkEdge(engine!.installedTiling == ["3": "v_tiles"], "Tiling preferences are installed")
        modes.setPreferredTiling(nil, for: "3")
        checkEdge(modes.settings.workspaces["3"] == nil && engine!.installedTiling.isEmpty, "Clear the tiling preference")
    }

    // controllerPrunesStaleReferencesOnLoad
    do {
        let suite = "WorkspaceMenu.edge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mode-edges-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        defaults.set(Data(#"{"defaultMode":"on-demand","defaultLayout":"gone","workspaces":{"1":{"layout":"gone"},"2":{"layout":"gone","mode":"native"}}}"#.utf8),
                     forKey: WindowModeSettings.key)
        let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
        checkEdge(modes.settings.defaultLayout == LayoutSpec.followScreen && modes.settings.workspaces["1"] == nil,
                  "Stale layout references are pruned on load")
        checkEdge(modes.settings.workspaces["2"] == WorkspacePreference(mode: .native), "Other preferences survive pruning")
        let stored = WindowModeSettings.load(defaults)
        checkEdge(stored == modes.settings && stored.defaultMode == .onDemand, "Pruned settings are saved")
    }

    // controllerKeepsReferencesWhileFileBroken
    await withEdgeController { modes, _, _, file in
        do {
            let id = try modes.saveColumnLayout(name: "Wide", ratios: [2, 1])
            checkEdge(id == "wide", "Save a custom layout")
        } catch {
            checkEdge(false, "Custom layout file error: \(error)")
        }
        modes.setPreferredLayout("wide", for: "1")
        try? Data(#"{"layouts":[{"id":"bad id","columns":[1]}]}"#.utf8).write(to: file)
        modes.reloadLayouts()
        checkEdge(modes.layoutErrors.count == 1 && modes.customLayouts.isEmpty, "The invalid entry is reported")
        checkEdge(modes.settings.workspaces["1"]?.layout == "wide", "References are kept while the file has errors")
        checkEdge(modes.preferredLayout("1").id == modes.defaultLayout(bounds: nil).id, "A missing layout falls back to the default")
    }

    // controllerSerializesThreeConcurrentActions
    await withEdgeController { modes, engine, _, _ in
        addEdgeSpace(engine!, "1")
        modes.setDefault(.onDemand)
        let start = modes.preferredLayout("1").id
        async let a = modes.trigger(.nextLayout, workspace: "1")
        async let b = modes.trigger(.nextLayout, workspace: "1")
        async let c = modes.trigger(.nextLayout, workspace: "1")
        let results = await [a, b, c]
        checkEdge(results.allSatisfy(\.ok), "Every concurrent action succeeds")
        let ids = modes.layouts.map(\.id)
        checkEdge(modes.preferredLayout("1").id == ids[(ids.firstIndex(of: start)! + 3) % ids.count],
                  "Three concurrent next-layout actions advance three layouts")
    }

    // controllerRearrangeAfterWindowSetChange
    await withEdgeController { modes, engine, _, _ in
        let engine = engine!
        addEdgeSpace(engine, "1")
        modes.setDefault(.onDemand)
        checkEdge(await modes.trigger(.applyLayout("columns")).ok, "Arrange columns")
        let applied = engine.applied.count
        engine.spaces["1"]?.windows.append(LayoutWindow(id: 3, frame: CGRect(x: 300, y: 300, width: 200, height: 200),
                                                         focused: false))
        checkEdge(await modes.trigger(.applyLayout("columns")).ok, "Arrange columns again")
        checkEdge(engine.applied.count == applied + 1, "A new window makes the same layout apply again")
        checkEdge(engine.applied.last?.count == 3 && Set(engine.applied.last!.keys) == [1, 2, 3], "Every window gets a frame")
    }
}

@MainActor
func testModeEdges() async {
    testEdgeSettings()
    testEdgeLayoutValidation()
    testEdgeActions()
    testEdgeLayoutMath()
    await testEdgeController()
}
