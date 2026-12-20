import AppKit

// Grid and Centered main have a side-by-side and a stacked version, stored as the workspace's layoutStacked.

private func checkDirection(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/LayoutDirectionTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

private func near(_ a: [CGRect], _ b: [CGRect]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy {
        abs($0.minX - $1.minX) < 0.001 && abs($0.minY - $1.minY) < 0.001
            && abs($0.width - $1.width) < 0.001 && abs($0.height - $1.height) < 0.001
    }
}

private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

private let third: CGFloat = 1.0 / 3

@MainActor
func testLayoutDirection() async {
    let grid = LayoutSpec.builtIn.first { $0.id == "grid" }!
    let centered = LayoutSpec.builtIn.first { $0.id == "centered" }!
    let tallGrid = grid.with(stacked: true)
    let stackedCentered = centered.with(stacked: true)

    // Grid side by side (unchanged): ⌈√n⌉ columns, filled row by row. Stacked: mirrored, filled column by column.
    let wide: [Int: [CGRect]] = [
        3: [r(0, 0, 0.5, 0.5), r(0.5, 0, 0.5, 0.5), r(0, 0.5, 1, 0.5)],
        4: [r(0, 0, 0.5, 0.5), r(0.5, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)],
        5: [r(0, 0, third, 0.5), r(third, 0, third, 0.5), r(2 * third, 0, third, 0.5), r(0, 0.5, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)],
        6: [r(0, 0, third, 0.5), r(third, 0, third, 0.5), r(2 * third, 0, third, 0.5),
            r(0, 0.5, third, 0.5), r(third, 0.5, third, 0.5), r(2 * third, 0.5, third, 0.5)],
    ]
    let tall: [Int: [CGRect]] = [
        3: [r(0, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5), r(0.5, 0, 0.5, 1)],
        4: [r(0, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5), r(0.5, 0, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)],
        5: [r(0, 0, 0.5, third), r(0, third, 0.5, third), r(0, 2 * third, 0.5, third), r(0.5, 0, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)],
        6: [r(0, 0, 0.5, third), r(0, third, 0.5, third), r(0, 2 * third, 0.5, third),
            r(0.5, 0, 0.5, third), r(0.5, third, 0.5, third), r(0.5, 2 * third, 0.5, third)],
    ]
    for n in 3...6 {
        checkDirection(near(LayoutMath.slots(grid, count: n), wide[n]!), "Grid side by side, \(n) windows")
        checkDirection(near(LayoutMath.slots(tallGrid, count: n), tall[n]!), "Grid stacked, \(n) windows")
    }
    checkDirection(LayoutMath.slots(grid, count: 4) != LayoutMath.slots(tallGrid, count: 4),
                   "2 × 2: the same cells, filled across first ⇄ down first")

    // On real displays the unit slots scale to the bounds (no gaps here), landscape and portrait alike.
    let landscape = CGRect(x: 0, y: 25, width: 1920, height: 1055)
    let portrait = CGRect(x: 1920, y: 0, width: 1080, height: 1920)
    for bounds in [landscape, portrait] {
        for n in 3...6 {
            for (spec, expected) in [(grid, wide[n]!), (tallGrid, tall[n]!)] {
                let windows = (0..<n).map {
                    LayoutWindow(id: UInt64($0 + 1), frame: CGRect(x: bounds.minX + CGFloat($0) * 10, y: bounds.minY + 10,
                                                                    width: 100, height: 100), focused: false)
                }
                let frames = Set(LayoutMath.frames(spec, windows: windows, bounds: bounds, gapX: 0, gapY: 0).values.map {
                    CGRect(x: ($0.minX - bounds.minX) / bounds.width, y: ($0.minY - bounds.minY) / bounds.height,
                           width: $0.width / bounds.width, height: $0.height / bounds.height)
                }.map { r(($0.minX * 100).rounded() / 100, ($0.minY * 100).rounded() / 100,
                          ($0.width * 100).rounded() / 100, ($0.height * 100).rounded() / 100) })
                let want = Set(expected.map { r(($0.minX * 100).rounded() / 100, ($0.minY * 100).rounded() / 100,
                                                ($0.width * 100).rounded() / 100, ($0.height * 100).rounded() / 100) })
                checkDirection(frames == want, "\(spec.stacked ? "Stacked" : "Side-by-side") grid frames, \(n) windows on \(bounds)")
            }
        }
    }
    let portraitTall = LayoutMath.frames(tallGrid, windows: (1...5).map {
        LayoutWindow(id: UInt64($0), frame: CGRect(x: 1920 + CGFloat($0) * 10, y: 10, width: 100, height: 100), focused: false)
    }, bounds: portrait, gapX: 0, gapY: 0)
    checkDirection(Set(portraitTall.values.map(\.minX)) == [1920, 2460] && portraitTall.values.contains(r(1920, 0, 540, 640)),
                   "5 windows stacked on a portrait display: 2 columns, 3 rows on the left")

    // Centered main: the others left and right ⇄ above and below.
    checkDirection(near(LayoutMath.slots(centered, count: 5),
                        [r(0.25, 0, 0.5, 1), r(0.75, 0, 0.25, 0.5), r(0.75, 0.5, 0.25, 0.5), r(0, 0, 0.25, 0.5), r(0, 0.5, 0.25, 0.5)]),
                   "Centered main side by side")
    checkDirection(near(LayoutMath.slots(stackedCentered, count: 5),
                        [r(0, 0.25, 1, 0.5), r(0, 0.75, 0.5, 0.25), r(0.5, 0.75, 0.5, 0.25), r(0, 0, 0.5, 0.25), r(0.5, 0, 0.5, 0.25)]),
                   "Centered main stacked: the others above and below")
    checkDirection(near(LayoutMath.slots(stackedCentered, count: 3), [r(0, 0.25, 1, 0.5), r(0, 0.75, 1, 0.25), r(0, 0, 1, 0.25)]),
                   "Centered main stacked, 3 windows")
    let focusedMain = LayoutMath.frames(stackedCentered, windows: [
        LayoutWindow(id: 1, frame: r(1930, 10, 100, 100), focused: false),
        LayoutWindow(id: 2, frame: r(1940, 10, 100, 100), focused: true),
        LayoutWindow(id: 3, frame: r(1950, 10, 100, 100), focused: false),
    ], bounds: portrait, gapX: 0, gapY: 0)
    checkDirection(focusedMain[2] == r(1920, 480, 1080, 960), "The focused window takes the middle band on a portrait display")

    // Which layouts have a direction; the toggle dims the others.
    checkDirection(grid.hasDirection && centered.hasDirection && grid.isStackedVersion == false && tallGrid.isStackedVersion == true,
                   "Grid and Centered main have a direction")
    for id in ["maximize", "cascade"] {
        let spec = LayoutSpec.builtIn.first { $0.id == id }!
        checkDirection(!spec.hasDirection && spec.isStackedVersion == nil && spec.with(stacked: true) == spec,
                       "\(id) has no direction")
        checkDirection(DirectionToggle.look(integrated: true, mode: .onDemand, rootLayout: nil, layout: spec)
                       == .shown(stacked: nil, enabled: false), "\(id): ⇆ dimmed")
    }
    checkDirection(L.layoutHasNoDirection == tr("This layout has no direction", "这个布局没有方向"), "The dimmed ⇆ tooltip")
    checkDirection(DirectionToggle.look(integrated: true, mode: .onDemand, rootLayout: nil, layout: tallGrid)
                   == .shown(stacked: true, enabled: true), "Stacked grid: ⇆ shows stacked and is enabled")
    checkDirection(DirectionToggle.look(integrated: true, mode: .onDemand, rootLayout: nil, layout: centered)
                   == .shown(stacked: false, enabled: true), "Centered main: ⇆ shows side by side and is enabled")
    // Thumbnails draw three windows in the current direction, so ⇆ redraws them.
    checkDirection(LayoutMath.slots(tallGrid, count: 3) != LayoutMath.slots(grid, count: 3)
                   && LayoutMath.slots(stackedCentered, count: 3) != LayoutMath.slots(centered, count: 3),
                   "The thumbnails follow the direction")

    // ⇆ and ⌥\ (arrange flip) both run .flipOrientation: stored per workspace, arranged right away, undoable.
    let suite = "WorkspaceMenu.direction.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("direction-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    let engine = FakeEngine()
    modes.engine = engine
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 1200)
    let five = (1...5).map { LayoutWindow(id: UInt64($0), frame: r(CGFloat($0) * 50, 100, 300, 200), focused: $0 == 1) }
    engine.spaces["2"] = EngineWorkspace(name: "2", bounds: bounds, gapX: 0, gapY: 0, windows: five, rootLayout: "h_tiles")
    engine.spaces["3"] = EngineWorkspace(name: "3", bounds: bounds, gapX: 0, gapY: 0, windows: five, rootLayout: "h_tiles")
    checkDirection(ModeAction.parse(command: "arrange", action: "flip") == .flipOrientation, "⌥\\ is arrange flip")
    _ = await modes.trigger(.setMode(.onDemand), workspace: "2")
    _ = await modes.trigger(.applyLayout("grid"), workspace: "2")
    func widths(_ name: String) -> Set<CGFloat> { Set(engine.spaces[name]!.windows.map { $0.frame.width.rounded() }) }
    checkDirection(widths("2") == [400, 600], "Grid side by side: 3 columns over 2")
    var outcome = await modes.trigger(.flipOrientation, workspace: "2")
    checkDirection(outcome.ok && modes.settings.workspaces["2"]?.layout == "grid"
                   && modes.settings.workspaces["2"]?.layoutStacked == true, "⇆ stores the stacked grid for the workspace")
    checkDirection(widths("2") == [600] && modes.preferredLayout("2").stacked, "Stacked grid: 2 columns, 3 rows")
    checkDirection(modes.settings.workspaces["3"]?.layoutStacked == nil, "Other workspaces keep their direction")
    outcome = await modes.trigger(.undoLayout, workspace: "2")
    checkDirection(outcome.ok && modes.settings.workspaces["2"]?.layoutStacked == nil && widths("2") == [400, 600],
                   "Undo brings back the side-by-side grid")
    _ = await modes.trigger(.flipOrientation, workspace: "2")
    outcome = await modes.trigger(.flipOrientation, workspace: "2")
    checkDirection(outcome.ok && modes.settings.workspaces["2"]?.layoutStacked == false && widths("2") == [400, 600],
                   "⇆ again goes back to side by side, stored as an explicit false")
    _ = await modes.trigger(.flipOrientation, workspace: "2")
    _ = await modes.trigger(.applyLayout("grid"), workspace: "2")
    checkDirection(modes.settings.workspaces["2"]?.layoutStacked == true && widths("2") == [600],
                   "Picking Grid again keeps the chosen direction")
    _ = await modes.trigger(.applyLayout("centered"), workspace: "2")
    let main = engine.spaces["2"]!.windows.first { $0.id == 1 }!.frame
    checkDirection(main == r(0, 300, 1200, 600), "Centered main in the stored direction: the others above and below")
    modes.setDefaultLayout("columns")
    checkDirection(modes.settings.layout(for: "2") == "centered" && modes.preferredLayout("2").stacked,
                   "A changed default keeps the workspace's choice")
    _ = await modes.trigger(.applyLayout("maximize"), workspace: "2")
    outcome = await modes.trigger(.flipOrientation, workspace: "2")
    checkDirection(!outcome.ok && outcome.message.isEmpty, "Maximize all has no direction: nothing to say")

    // ⌥\ reaches the host as `arrange flip` (LayoutCommand's bridge). On a layout without a direction it does
    // what the dimmed ⇆ does: nothing. No arrangement, no stored value, no undo step, no message.
    let custom = try! modes.saveColumnLayout(name: "Wide middle", ratios: [1, 2, 1])
    checkDirection(modes.layout(custom) != nil, "A custom layout to test with")
    var announced: [WindowModeController.Outcome] = []
    let announce = modes.announce
    modes.announce = { announced.append($0) }
    engine.spaces["5"] = EngineWorkspace(name: "5", bounds: bounds, gapX: 0, gapY: 0, windows: five, rootLayout: "h_tiles")
    _ = await modes.trigger(.setMode(.onDemand), workspace: "5")
    for id in ["maximize", "cascade", custom] {
        _ = await modes.trigger(.applyLayout(id), workspace: "5")
        let stored = modes.settings.workspaces["5"]
        let frames = engine.spaces["5"]!.windows.map(\.frame)
        let applied = engine.applied.count
        let undoable = modes.canUndo("5")
        announced = []
        let result = await modes.handle(command: "arrange", action: "flip", workspace: "5")
        checkDirection(!result.ok && result.message.isEmpty && announced.isEmpty, "\(id): ⌥\\ shows nothing")
        checkDirection(modes.settings.workspaces["5"] == stored, "\(id): ⌥\\ stores nothing")
        checkDirection(engine.applied.count == applied && engine.spaces["5"]!.windows.map(\.frame) == frames,
                       "\(id): ⌥\\ moves no window")
        checkDirection(modes.canUndo("5") == undoable, "\(id): ⌥\\ adds no undo step")
    }
    // Layouts with a direction still flip through the same bridge, and Auto-tile still flips the root.
    _ = await modes.trigger(.applyLayout("columns"), workspace: "5")
    var flipped = await modes.handle(command: "arrange", action: "flip", workspace: "5")
    checkDirection(flipped.ok && modes.settings.workspaces["5"]?.layout == "rows", "Columns still flips to Rows")
    _ = await modes.trigger(.applyLayout("grid"), workspace: "5")
    flipped = await modes.handle(command: "arrange", action: "flip", workspace: "5")
    checkDirection(flipped.ok && modes.settings.workspaces["5"]?.layoutStacked != nil, "Grid still flips")
    _ = await modes.trigger(.setMode(.automatic), workspace: "5")
    flipped = await modes.handle(command: "arrange", action: "flip", workspace: "5")
    checkDirection(flipped.ok && engine.spaces["5"]?.rootLayout == "v_tiles", "Auto-tile still flips the root")
    modes.announce = announce
    // A workspace that follows the screen still flips Main and stack ⇄ Main on top by id.
    _ = await modes.trigger(.setMode(.onDemand), workspace: "3")
    modes.setDefaultLayout(LayoutSpec.followScreen)
    outcome = await modes.trigger(.flipOrientation, workspace: "3")
    checkDirection(outcome.ok && modes.settings.workspaces["3"]?.layout == "main-top", "Follow screen flips by id as before")

    // Without a stored direction, Grid and Centered main follow the display: side by side on landscape,
    // stacked on portrait. ⇆ flips from what shows and stores true or false, which no display change undoes.
    let tallBounds = CGRect(x: 1200, y: 0, width: 1080, height: 1920)
    let wideBounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    func move(_ name: String, to bounds: CGRect) async {
        let windows = engine.spaces[name]!.windows.map { LayoutWindow(id: $0.id, frame: CGRect(x: bounds.minX + 10, y: bounds.minY + 10,
                                                                                               width: 300, height: 200), focused: $0.focused) }
        engine.spaces[name] = EngineWorkspace(name: name, bounds: bounds, gapX: 0, gapY: 0, windows: windows, rootLayout: "h_tiles")
        modes.displayShapeChanged(name)
        try? await Task.sleep(nanoseconds: 400_000_000)
    }
    // Windows in the top row: 3 for the side-by-side 5-window grid (3 columns), 2 for the stacked one (2 columns).
    func columns(_ name: String) -> Int {
        let space = engine.spaces[name]!
        return space.windows.filter { abs($0.frame.minY - space.bounds.minY) < 1 }.count
    }
    engine.spaces["4"] = EngineWorkspace(name: "4", bounds: wideBounds, gapX: 0, gapY: 0, windows: five, rootLayout: "h_tiles")
    _ = await modes.trigger(.setMode(.onDemand), workspace: "4")
    modes.setDefaultAutoSnap(true)
    _ = await modes.trigger(.applyLayout("grid"), workspace: "4")
    checkDirection(modes.settings.workspaces["4"]?.layoutStacked == nil && !modes.preferredLayout("4", bounds: wideBounds).stacked
                   && modes.preferredLayout("4", bounds: tallBounds).stacked, "nil: side by side on landscape, stacked on portrait")
    checkDirection(columns("4") == 3 && modes.directionFollowsScreen("4"), "Landscape: 3 columns × 2 rows")
    await move("4", to: tallBounds)
    checkDirection(columns("4") == 2, "Moved to a portrait display, a grid without a direction is arranged again: 2 columns × 3 rows")
    outcome = await modes.trigger(.flipOrientation, workspace: "4")
    checkDirection(outcome.ok && modes.settings.workspaces["4"]?.layoutStacked == false && columns("4") == 3,
                   "⇆ on portrait from nil stores false: side by side")
    outcome = await modes.trigger(.undoLayout, workspace: "4")
    checkDirection(outcome.ok && modes.settings.workspaces["4"]?.layoutStacked == nil && columns("4") == 2, "Undo brings back nil")
    _ = await modes.trigger(.flipOrientation, workspace: "4")
    outcome = await modes.trigger(.flipOrientation, workspace: "4")
    checkDirection(outcome.ok && modes.settings.workspaces["4"]?.layoutStacked == true && columns("4") == 2,
                   "⇆ again stores true: stacked")
    checkDirection(!modes.directionFollowsScreen("4"), "A stored direction no longer follows the display")
    let appliedBefore = engine.applied.count
    await move("4", to: wideBounds)
    checkDirection(engine.applied.count == appliedBefore && modes.preferredLayout("4", bounds: wideBounds).stacked,
                   "true stays stacked on a landscape display and is not re-arranged")
    _ = await modes.trigger(.flipOrientation, workspace: "4")
    await move("4", to: tallBounds)
    checkDirection(modes.settings.workspaces["4"]?.layoutStacked == false && !modes.preferredLayout("4", bounds: tallBounds).stacked,
                   "false stays side by side on a portrait display")
    _ = await modes.trigger(.applyLayout("centered"), workspace: "4")
    checkDirection(modes.settings.workspaces["4"]?.layoutStacked == false && !modes.preferredLayout("4").stacked,
                   "Another mirrored layout keeps the stored direction")

    // Stored settings: old grid and centered read as before; the direction has its own key that 1.2.0 ignores.
    func decode(_ json: String) -> WindowModeSettings? { try? JSONDecoder().decode(WindowModeSettings.self, from: Data(json.utf8)) }
    let old = decode(#"{"defaultMode":"on-demand","workspaces":{"1":{"layout":"centered"},"2":{"layout":"grid"}},"version":2}"#)
    checkDirection(old?.workspaces["1"]?.layoutStacked == nil && old?.layout(for: "2") == "grid", "1.2.0 settings read unchanged")
    let new = decode(#"{"workspaces":{"2":{"mode":"on-demand","layout":"grid","layoutStacked":true}},"version":2}"#)
    checkDirection(new?.workspaces["2"]?.layoutStacked == true, "The stored direction is read back")
    checkDirection(decode(#"{"workspaces":{"2":{"layoutStacked":"yes"}}}"#)?.workspaces["2"] == nil, "A broken value is dropped")
    let saved = try! JSONEncoder().encode(modes.settings)
    checkDirection(String(decoding: saved, as: UTF8.self).contains(#""layoutStacked":true"#), "Saved as its own key")
    // 1.2.0's workspace preference decodes only these four keys and ignores the rest.
    struct Preference120: Decodable { var mode: String?; var layout: String?; var tiling: String?; var autoSnap: Bool? }
    struct Settings120: Decodable { var workspaces: [String: Preference120] }
    let rolledBack = try? JSONDecoder().decode(Settings120.self, from: saved)
    checkDirection(rolledBack?.workspaces["2"]?.layout == "maximize", "1.2.0 reads the new settings and keeps the layout")
    let layoutJSON = String(decoding: try! JSONEncoder().encode(tallGrid), as: UTF8.self)
    checkDirection(!layoutJSON.contains("stacked"), "The direction is never written into a layout")

    print("PASS: Grid and Centered main directions")
}
