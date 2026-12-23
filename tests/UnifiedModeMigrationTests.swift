import AppKit

// Unified window mode settings (version 3, WorkspaceMenu/UnifiedMode.swift): the version 2 → 3 migration, its
// idempotence, writing version 2 values back for older versions, lenient decoding, the hidden flag and
// first-launch settings.

private func checkUnified(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/UnifiedModeMigrationTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

private func decodeSettings(_ json: String) -> WindowModeSettings {
    try! JSONDecoder().decode(WindowModeSettings.self, from: Data(json.utf8))
}

private func stored(_ settings: WindowModeSettings) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
}

private func withDefaults(_ body: (UserDefaults) -> Void) {
    let suite = "WorkspaceMenu.unified.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    body(defaults)
}

@MainActor
func testUnifiedModeMigration() async {
    await testVersion2SettersKeepVersion3InStep()
    testMigrationTable()
    testMigrationFromAnEarlierVersion3()
    testAllActions()
    testDeletedLayoutFallsBackToFollowScreen()
    testMigrationIsIdempotent()
    testVersion2KeysAreWrittenBack()
    testLenientVersion3Decoding()
    testFlagGatesTheMigration()
    testFreshSettings()
}

private func testMigrationTable() {
    // Auto-tile by default, with one workspace of each kind.
    var auto = decodeSettings(#"""
    {"defaultMode":"automatic","defaultLayout":"grid","version":2,"workspaces":{
      "1":{"mode":"native"},"2":{"mode":"on-demand","layout":"rows","autoSnap":true},"3":{"mode":"automatic","tiling":"v_tiles"},
      "4":{"layout":"main-left"}}}
    """#)
    checkUnified(auto.migrateToUnifiedMode(), "Version 2 settings migrate")
    checkUnified(auto.newWorkspaceKeepLayout == true && auto.newWorkspaceLayout == WindowModeSettings.freeLayout,
                 "Auto-tile default → new workspaces keep a free tree")
    checkUnified(auto.defaultKeepLayout == true && auto.defaultFreeTiling == true, "…and older versions read the same")
    checkUnified(auto.defaultLayout == "grid", "The chosen default layout is kept for later")
    checkUnified(!auto.keepLayout(for: "1") && !auto.keepLayout(for: "2"), "Manual and Arrange by layout → keep layout off")
    checkUnified(auto.unifiedLayout(for: "2") == "rows", "Arrange by layout keeps its layout (D3)")
    checkUnified(auto.keepLayout(for: "3") && auto.unifiedLayout(for: "3") == WindowModeSettings.freeLayout,
                 "Auto-tile → keep layout with a free tree (D2)")
    checkUnified(auto.tiling(for: "3") == "v_tiles", "The Auto-tile root layout is kept")
    checkUnified(auto.workspaces["4"]?.keepLayout == true && auto.workspaces["4"]?.freeTiling == true,
                 "A workspace following an Auto-tile default gets its state as its own: keep layout, a free tree")
    checkUnified(auto.workspaces["4"]?.layout == "main-left", "…and keeps its Arrange-by-layout choice")
    checkUnified(auto.keepLayout(for: "new") && auto.unifiedLayout(for: "new") == WindowModeSettings.freeLayout,
                 "An unseen workspace gets a free tree, not a shaped layout")
    checkUnified(auto.mode(for: "1") == .native && auto.mode(for: "3") == .automatic && auto.defaultMode == .automatic,
                 "Version 2 behaviours are left as they were")
    checkUnified(auto.workspaces["4"]?.mode == .automatic, "…and a follower's is written out, the same as it was")
    checkUnified(Set(auto.workspaces.keys) == ["1", "2", "3", "4"] && auto.workspaces.values.allSatisfy { $0.keepLayout != nil },
                 "Every stored workspace has its own Keep layout")

    // Arrange by layout by default.
    var byLayout = decodeSettings(#"""
    {"defaultMode":"on-demand","defaultLayout":"main-left","autoSnap":true,"version":2,"workspaces":{
      "1":{"layout":"maximize"},"2":{"mode":"automatic"}}}
    """#)
    byLayout.migrateToUnifiedMode()
    checkUnified(byLayout.newWorkspaceKeepLayout == false && byLayout.newWorkspaceLayout == "main-left",
                 "Arrange by layout default → new workspaces start off, with its layout")
    checkUnified(byLayout.defaultKeepLayout == false && byLayout.defaultFreeTiling == nil, "…and older versions read the same")
    checkUnified(!byLayout.keepLayout(for: "1") && byLayout.unifiedLayout(for: "1") == "maximize",
                 "A workspace following it stays off with its layout")
    checkUnified(byLayout.workspaces["1"]?.keepLayout == false && byLayout.workspaces["1"]?.mode == .onDemand,
                 "…as a state of its own")
    checkUnified(byLayout.keepLayout(for: "2"), "An Auto-tile workspace keeps tiling")
    checkUnified(byLayout.unifiedLayout(for: "new") == "main-left", "Unseen workspaces use the default layout")

    // Manual by default (fresh 1.3.x installs).
    var manual = decodeSettings(#"{"defaultMode":"native","version":2}"#)
    manual.migrateToUnifiedMode()
    checkUnified(manual.defaultKeepLayout == false && !manual.keepLayout(for: "1"), "Manual default → off")
    checkUnified(manual.unifiedLayout(for: "1") == LayoutSpec.followScreen, "…with the factory layout")

    // Version 1 settings migrate through version 2's rules.
    var v1 = decodeSettings(#"{"defaultMode":"on-demand","defaultLayout":"columns"}"#)
    v1.migrateToUnifiedMode()
    checkUnified(v1.unifiedLayout(for: "1") == LayoutSpec.followScreen, "Version 1's unchosen columns still follow the screen")
}

/// Settings an earlier build already migrated to version 3 with a default: nothing behaves differently afterwards.
private func testMigrationFromAnEarlierVersion3() {
    // The default was turned off after the migration had written followers (2) as explicitly on.
    var settings = decodeSettings(#"""
    {"defaultMode":"on-demand","defaultLayout":"follow-screen","defaultKeepLayout":false,"defaultFreeTiling":true,"version":3,
     "workspaces":{"1":{"mode":"automatic","keepLayout":true,"freeTiling":true},"2":{"layout":"rows","keepLayout":true,"freeTiling":true},
      "3":{"mode":"on-demand","keepLayout":false,"autoSnap":false},"4":{"layout":"grid"},"5":{"mode":"native"}}}
    """#)
    checkUnified(settings.migrateToUnifiedMode(), "An earlier version 3 migrates")
    checkUnified(settings.keepLayout(for: "1") && settings.unifiedLayout(for: "1") == WindowModeSettings.freeLayout, "1 tiles as before")
    checkUnified(settings.keepLayout(for: "2") && settings.unifiedLayout(for: "2") == WindowModeSettings.freeLayout,
                 "2 keeps the free tree it had, though the default is off")
    checkUnified(settings.workspaces["2"]?.mode == .automatic, "…and 1.3.5 sees Auto-tile for it, not the default")
    checkUnified(!settings.keepLayout(for: "3") && settings.workspaces["3"]?.autoSnap == false, "3 stays off")
    checkUnified(!settings.keepLayout(for: "4") && settings.unifiedLayout(for: "4") == "grid", "4 followed the off default with its layout")
    checkUnified(!settings.keepLayout(for: "5") && settings.mode(for: "5") == .native, "Manual stays Manual for 1.3.5")
    checkUnified(settings.newWorkspaceKeepLayout == false && settings.newWorkspaceLayout == WindowModeSettings.freeLayout,
                 "New workspaces start the way the default made them start")
    checkUnified(settings.restorePoint == nil, "Nothing to restore yet")
}

private func testAllActions() {
    var settings = decodeSettings(#"{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"automatic"},"2":{"mode":"native"}}}"#)
    settings.migrateToUnifiedMode()
    let names = ["1", "2", "3"] // 3 exists but has nothing stored
    let original = settings.states
    checkUnified(settings.keepLayoutEverywhere(names) == nil && !settings.canRestore, "Mixed, nothing to restore")

    settings.setKeepLayoutForAll(false, names: names)
    checkUnified(names.allSatisfy { !settings.keepLayout(for: $0) } && !settings.keepLayout(for: "new"),
                 "Keep none: every workspace, and new ones")
    checkUnified(settings.workspaces["3"]?.keepLayout == false, "…written for a workspace that only exists")
    checkUnified(settings.keepLayoutEverywhere(names) == false && settings.canRestore, "Restore is offered")
    checkUnified(settings.mode(for: "1") == .onDemand && settings.defaultMode == .onDemand, "1.3.5 sees Arrange by layout")
    settings.setKeepLayoutForAll(true, names: names)
    checkUnified(settings.restorePoint?.before == original, "Consecutive \"all\" actions keep the first snapshot")
    let reread = decodeSettings(String(decoding: try! JSONEncoder().encode(settings), as: UTF8.self))
    checkUnified(reread == settings && reread.canRestore, "The snapshot survives a restart")
    checkUnified(settings.restorePrevious() && settings.states == original, "Restore puts back the first snapshot")
    checkUnified(!settings.canRestore && !settings.restorePrevious(), "Then nothing is left to restore")

    // Restore also undoes a single workspace changed since the "all" action.
    settings.setKeepLayoutForAll(false, names: names)
    let snapshot = settings.restorePoint?.before
    settings.setKeepLayout(true, for: "2")
    checkUnified(settings.restorePrevious() && settings.states == snapshot, "Restore covers workspaces changed since")

    // An "all" action after a single change takes a new snapshot.
    settings.setKeepLayoutForAll(false, names: names)
    settings.setKeepLayout(true, for: "2")
    let afterChange = settings.states
    settings.setKeepLayoutForAll(true, names: names)
    checkUnified(settings.restorePoint?.before == afterChange, "A change in between starts a new snapshot")
    checkUnified(settings.keepLayout(for: "2"), "A single workspace can still be changed after an \"all\" action")

    settings.setLayoutForAll("rows", names: names)
    checkUnified(names.allSatisfy { settings.unifiedLayout(for: $0) == "rows" } && settings.unifiedLayout(for: "new") == "rows",
                 "Use this layout for all: every workspace and new ones")
    checkUnified(settings.usesLayoutEverywhere("rows", names) && !settings.usesLayoutEverywhere("columns", names), "…and says so")
    checkUnified(settings.restorePoint?.before == afterChange, "…and Restore covers it too")
    checkUnified(settings.defaultLayout == "rows" && settings.defaultFreeTiling == nil, "Older versions see the layout")
    settings.setLayoutForAll(WindowModeSettings.freeLayout, names: names)
    checkUnified(settings.unifiedLayout(for: "1") == WindowModeSettings.freeLayout && settings.defaultLayout == "rows"
                 && settings.defaultFreeTiling == true, "Free tiling for all keeps the older-version layout")

    // ⌃⌥⇧M and the links look at the workspaces only, not at how new ones start.
    var fresh = decodeSettings(#"{"version":2}"#)
    fresh.newWorkspaceKeepLayout = true
    fresh.newWorkspaceLayout = LayoutSpec.followScreen
    for name in names { fresh.setKeepLayout(false, for: name) }
    checkUnified(fresh.keepLayoutEverywhere(names) == false, "Every workspace off by hand counts as none, so ⌃⌥⇧M turns all on")
    checkUnified(fresh.keepLayoutEverywhere([]) == false, "With no workspace listed, the stored ones")
    var empty = decodeSettings(#"{"version":2}"#)
    empty.newWorkspaceKeepLayout = true
    checkUnified(empty.keepLayoutEverywhere([]) == true, "With no workspace known at all, how new ones start")

    // Restore is offered only when it would change how a workspace behaves.
    var setup = decodeSettings(#"{"version":2}"#)
    setup.newWorkspaceKeepLayout = true
    setup.newWorkspaceLayout = LayoutSpec.followScreen
    setup.setKeepLayoutForAll(false, names: names)
    setup.setKeepLayoutForAll(true, names: names)
    checkUnified(!setup.canRestore, "Setup's switch off and on again leaves nothing to restore")

    // An "all" action that changes nothing keeps the earlier restore point, but a change made since still starts a
    // new one at the next real "all" action.
    var keepPoint = decodeSettings(#"{"version":2}"#)
    keepPoint.newWorkspaceKeepLayout = true
    keepPoint.newWorkspaceLayout = LayoutSpec.followScreen
    let start = keepPoint.states
    keepPoint.setKeepLayoutForAll(false, names: names)
    keepPoint.setUnifiedLayout("rows", for: "1")
    let changedSince = keepPoint.states
    keepPoint.setKeepLayoutForAll(false, names: names)
    checkUnified(keepPoint.restorePoint?.before == start && keepPoint.canRestore,
                 "A no-op \"all\" action keeps the earlier snapshot")
    keepPoint.setLayoutForAll("columns", names: names)
    checkUnified(keepPoint.restorePoint?.before == changedSince,
                 "…and doesn't make a change since then look consecutive")
}

/// A layout that disappears is replaced by Follow screen, also for new workspaces and in the restore point.
@MainActor
private func testDeletedLayoutFallsBackToFollowScreen() {
    withDefaults { defaults in
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Unified prune \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var settings = decodeSettings(#"{"version":2}"#)
        settings.newWorkspaceKeepLayout = true
        settings.newWorkspaceLayout = WindowModeSettings.freeLayout
        settings.setUnifiedLayout("gone", for: "1")
        settings.setLayoutForAll("gone", names: ["1"])
        settings.setUnifiedLayout("rows", for: "2")
        settings.setUnifiedLayout(LayoutSpec.followScreen, for: "3")
        settings.save(defaults)
        let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
        modes.pruneLayouts()
        let pruned = modes.settings
        checkUnified(pruned.unifiedLayout(for: "1") == LayoutSpec.followScreen, "A workspace's deleted layout becomes Follow screen")
        checkUnified(pruned.unifiedLayout(for: "2") == "rows" && pruned.unifiedLayout(for: "3") == LayoutSpec.followScreen,
                     "Existing layouts and Follow screen stay")
        checkUnified(pruned.newWorkspaceLayout == LayoutSpec.followScreen && pruned.defaultLayout == LayoutSpec.followScreen,
                     "New workspaces, and older versions, use Follow screen")
        checkUnified(pruned.restorePoint?.after.workspaces["1"]?.layout == LayoutSpec.followScreen
                     && pruned.restorePoint?.after.newWorkspaceLayout == LayoutSpec.followScreen,
                     "The restore point loses the deleted layout too")
        checkUnified(pruned.restorePoint?.before.workspaces["1"]?.layout != "gone", "…before and after")
    }
    // With the three behaviours back, a deleted layout returns a workspace to the version 2 default, as before.
    withDefaults { defaults in
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Unified prune off \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: UnifiedMode.key)
        var settings = decodeSettings(#"{"version":2}"#)
        settings.newWorkspaceKeepLayout = true
        settings.newWorkspaceLayout = "rows"
        settings.writeOlderVersionDefaults()
        settings.defaultLayout = "columns" // chosen with the flag off
        settings.update("1") { $0.layout = "gone" }
        settings.save(defaults)
        let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
        modes.pruneLayouts()
        checkUnified(modes.settings.workspaces["1"]?.layout == nil, "Flag off: the workspace follows the default again")
        checkUnified(modes.settings.defaultLayout == "columns", "Flag off: the default layout isn't overwritten")
    }
}

private func testMigrationIsIdempotent() {
    var settings = decodeSettings(#"{"defaultMode":"automatic","workspaces":{"1":{"mode":"native"},"2":{}}}"#)
    checkUnified(settings.migrateToUnifiedMode(), "First migration runs")
    let once = settings
    checkUnified(!settings.migrateToUnifiedMode() && settings == once, "A second migration changes nothing")
    let reread = decodeSettings(String(decoding: try! JSONEncoder().encode(once), as: UTF8.self))
    checkUnified(reread == once, "Version 3 settings round-trip")
    var again = reread
    checkUnified(!again.migrateToUnifiedMode() && again == once, "Re-read settings are not migrated again")
    checkUnified(stored(once)["version"] as? Int == 3, "Migrated settings are version 3")
    checkUnified(stored(WindowModeSettings())["version"] as? Int == 2, "Unmigrated settings stay version 2")
    checkUnified(stored(WindowModeSettings())["defaultKeepLayout"] == nil, "…without version 3 keys")
}

private func testVersion2KeysAreWrittenBack() {
    var settings = decodeSettings(#"{"defaultMode":"automatic","workspaces":{"1":{"mode":"native"}}}"#)
    settings.migrateToUnifiedMode()

    settings.setKeepLayout(true, for: "1")
    checkUnified(settings.keepLayout(for: "1") && settings.mode(for: "1") == .automatic, "Keep layout on → Auto-tile for 1.3.3")
    settings.setKeepLayout(false, for: "1")
    checkUnified(settings.mode(for: "1") == .onDemand && settings.autoSnap(for: "1") == false,
                 "Keep layout off → Arrange by layout without auto-snap for 1.3.3")

    settings.setUnifiedLayout("main-top", for: "2")
    checkUnified(settings.unifiedLayout(for: "2") == "main-top", "A shaped layout is chosen")
    checkUnified(settings.layout(for: "2") == "main-top" && settings.tiling(for: "2") == "v_tiles",
                 "…and 1.3.3 sees the layout and the nearest Auto-tile root layout")
    settings.setRatios([0.7, 0.3], for: "2")
    checkUnified(settings.ratios(for: "2") == [0.7, 0.3], "Ratios are stored")
    settings.setUnifiedLayout(WindowModeSettings.freeLayout, for: "2")
    checkUnified(settings.unifiedLayout(for: "2") == WindowModeSettings.freeLayout, "A free tree is chosen")
    checkUnified(settings.tiling(for: "2") == nil, "…and 1.3.3 tiles it with its default root layout, not the old shape's")
    checkUnified(settings.layout(for: "2") == "main-top", "…without writing an id 1.3.3 doesn't know into `layout`")
    checkUnified(settings.ratios(for: "2") == nil, "A new layout forgets the old ratios")
    let json = stored(settings)
    let workspaces = json["workspaces"] as! [String: [String: Any]]
    checkUnified(!workspaces.description.contains("\"free\"") && json["defaultLayout"] as? String != "free"
                 && workspaces["2"]?["layout"] as? String == "main-top",
                 "The stored version 2 keys hold only values 1.3.3 knows")

    settings.setUnifiedLayout("maximize", for: "3")
    checkUnified(settings.tiling(for: "3") == "h_accordion", "Maximize all → accordion")
    settings.setUnifiedLayout("grid", for: "4")
    checkUnified(settings.tiling(for: "4") == "h_tiles", "Grid side by side → horizontal tiles")

    settings.setKeepLayoutForAll(false, names: [])
    checkUnified(settings.defaultMode == .onDemand && settings.autoSnap, "All off → Arrange by layout; the global auto-snap is left alone")
    settings.setKeepLayoutForAll(true, names: [])
    checkUnified(settings.defaultMode == .automatic && settings.autoSnap, "All on → Auto-tile, auto-snap still as it was")
}

private func testLenientVersion3Decoding() {
    let settings = decodeSettings(#"""
    {"defaultMode":"automatic","defaultKeepLayout":"yes","defaultFreeTiling":1,"version":3,"workspaces":{
      "1":{"keepLayout":true,"ratios":[0.6,"x"]},"2":{"ratios":[0,1]},"3":{"ratios":[]},"4":{"freeTiling":"no","layout":"rows"}}}
    """#)
    checkUnified(settings.defaultKeepLayout == nil && settings.defaultFreeTiling == nil, "Bad top-level values are dropped")
    let badNew = decodeSettings(#"{"newWorkspaceKeepLayout":"yes","newWorkspaceLayout":3,"restorePoint":{"before":1},"version":3}"#)
    checkUnified(badNew.newWorkspaceKeepLayout == nil && badNew.newWorkspaceLayout == nil && badNew.restorePoint == nil,
                 "Bad values of the per-workspace model are dropped")
    checkUnified(settings.workspaces["1"]?.keepLayout == true && settings.ratios(for: "1") == nil, "Bad ratios are dropped, the rest kept")
    checkUnified(settings.workspaces["2"] == nil && settings.workspaces["3"] == nil, "Non-positive or empty ratios are dropped")
    checkUnified(settings.workspaces["4"]?.layout == "rows" && settings.workspaces["4"]?.freeTiling == nil, "Bad freeTiling is dropped")
    // Version 2 decoders (1.3.3) ignore the new keys; ours reads a version 3 file without them as version 2.
    let plain = decodeSettings(#"{"defaultMode":"automatic","version":3}"#)
    checkUnified(!plain.isUnified, "Version 3 without the new keys is not treated as migrated")
}

private func testFlagGatesTheMigration() {
    // On by default; only an explicit false turns it off. (The test run registers false for the older tests.)
    checkUnified(UnifiedMode.isEnabled(stored: nil) && UnifiedMode.isEnabled(stored: true)
                 && !UnifiedMode.isEnabled(stored: false), "The unified mode is on unless turned off")
    // With the three behaviours back, an Arrange-by-layout default with Columns is what new workspaces get on return.
    var back = decodeSettings(#"{"defaultMode":"automatic","version":2,"workspaces":{}}"#)
    back.migrateToUnifiedMode()
    back.defaultMode = .onDemand
    back.followVersion2DefaultMode()
    back.defaultLayout = "columns"
    back.followVersion2DefaultLayout()
    checkUnified(!back.keepLayout(for: "9") && back.unifiedLayout(for: "9") == "columns",
                 "A version 2 default layout carries into new workspaces: \(back.unifiedLayout(for: "9"))")
    let v2 = #"{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"native"}}}"#
    withDefaults { defaults in
        defaults.set(Data(v2.utf8), forKey: WindowModeSettings.key)
        defaults.set(false, forKey: UnifiedMode.key)
        let off = WindowModeSettings.load(defaults)
        checkUnified(!off.isUnified, "Flag off: settings are not migrated")
        checkUnified(String(decoding: defaults.data(forKey: WindowModeSettings.key)!, as: UTF8.self) == v2, "Flag off: nothing is saved")

        defaults.set(true, forKey: UnifiedMode.key)
        let on = WindowModeSettings.load(defaults)
        checkUnified(on.isUnified && !on.keepLayout(for: "1") && on.keepLayout(for: "2"), "Flag on: settings are migrated")
        checkUnified(WindowModeSettings.load(defaults) == on, "The migration is saved and runs once")

        defaults.set(false, forKey: UnifiedMode.key)
        let back = WindowModeSettings.load(defaults)
        checkUnified(back.mode(for: "1") == .native && back.defaultMode == .automatic, "Flag off again: version 2 values unchanged")
    }
    // An upgrade that never stored window settings (an aerospace.toml at first launch, or an install older than
    // 1.2.0) switches at once, with the tiling it has today, and nothing is saved for a fresh install to trip on.
    withDefaults { defaults in
        defaults.set(true, forKey: EngineMode.onboardedKey)
        defaults.set(true, forKey: UnifiedMode.key)
        let upgraded = WindowModeSettings.load(defaults)
        checkUnified(upgraded.isUnified && upgraded.keepLayout(for: "1")
                     && upgraded.unifiedLayout(for: "1") == WindowModeSettings.freeLayout,
                     "No key, flag on: unified, keeping a free tree like Auto-tile")
        checkUnified(defaults.object(forKey: WindowModeSettings.key) == nil, "…migrated in memory only")
        defaults.set(false, forKey: UnifiedMode.key)
        checkUnified(!WindowModeSettings.load(defaults).isUnified, "No key, flag off: the three behaviours")
    }
}

private func testFreshSettings() {
    withDefaults { defaults in
        let fresh = UnifiedMode.freshSettings(defaults, hasUserConfig: false)
        checkUnified(fresh?.newWorkspaceKeepLayout == true && fresh?.unifiedLayout(for: "1") == LayoutSpec.followScreen,
                     "First launch keeps layouts, following the display")
        checkUnified(fresh?.defaultMode == .automatic, "…and 1.3.3 would see Auto-tile")
        let withConfig = UnifiedMode.freshSettings(defaults, hasUserConfig: true)
        checkUnified(withConfig?.keepLayout(for: "1") == true && withConfig?.unifiedLayout(for: "1") == WindowModeSettings.freeLayout,
                     "With an aerospace.toml, a free tree")
        defaults.set(true, forKey: EngineMode.onboardedKey)
        checkUnified(UnifiedMode.freshSettings(defaults, hasUserConfig: false) == nil, "Not after onboarding")
    }
    withDefaults { defaults in
        WindowModeSettings().save(defaults)
        checkUnified(UnifiedMode.freshSettings(defaults, hasUserConfig: false) == nil, "Not over existing settings")
    }
}

/// Settings, the panel and the CLI still change version 2 values; with the flag on, version 3 follows.
@MainActor
private func testVersion2SettersKeepVersion3InStep() async {
    let suite = "WorkspaceMenu.unified.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unified-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    defaults.set(Data(#"{"defaultMode":"automatic","version":2,"workspaces":{"1":{"mode":"automatic"},"2":{"mode":"on-demand","layout":"rows"}}}"#.utf8),
                 forKey: WindowModeSettings.key)
    defaults.set(true, forKey: UnifiedMode.key)
    let modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    modes.engine = FakeEngine()
    checkUnified(modes.settings.isUnified && modes.settings.keepLayout(for: "1"), "Migrated on load")

    modes.setOverride(.native, for: "1")
    checkUnified(!modes.settings.keepLayout(for: "1"), "Auto-tile → Manual turns Keep layout off")
    modes.setOverride(.automatic, for: "2")
    checkUnified(modes.settings.keepLayout(for: "2") && modes.settings.unifiedLayout(for: "2") == WindowModeSettings.freeLayout,
                 "Arrange by layout → Auto-tile keeps a free tree, like the migration")
    modes.setOverride(nil, for: "2")
    checkUnified(modes.settings.workspaces["2"]?.keepLayout == nil, "Following the version 2 default again starts like a new workspace")
    _ = await modes.handle(command: "window-mode", action: "automatic", workspace: "1")
    checkUnified(modes.settings.keepLayout(for: "1"), "The CLI's mode switch carries over too")

    modes.setOverride(.onDemand, for: "3")
    var settings = modes.settings
    settings.setUnifiedLayout(WindowModeSettings.freeLayout, for: "3")
    modes.replaceSettings(settings)
    modes.setPreferredLayout("grid", for: "3")
    checkUnified(modes.settings.unifiedLayout(for: "3") == "grid", "An Arrange-by-layout pick replaces a free tree")

    modes.setDefault(.native)
    checkUnified(modes.settings.newWorkspaceKeepLayout == false && !modes.settings.keepLayout(for: "new")
                 && modes.settings.defaultMode == .native, "Version 2 default → Manual: new workspaces start off")
    modes.setDefault(.automatic)
    checkUnified(modes.settings.newWorkspaceKeepLayout == true && modes.settings.unifiedLayout(for: "new") == WindowModeSettings.freeLayout,
                 "Version 2 default → Auto-tile: new workspaces keep a free tree")
    checkUnified(WindowModeSettings.load(defaults) == modes.settings, "Saved")
}
