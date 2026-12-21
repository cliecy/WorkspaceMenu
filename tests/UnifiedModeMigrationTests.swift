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
    checkUnified(auto.defaultKeepLayout == true && auto.defaultFreeTiling == true, "Auto-tile default → keep layout, free tree")
    checkUnified(auto.defaultLayout == "grid", "The chosen default layout is kept for later")
    checkUnified(!auto.keepLayout(for: "1") && !auto.keepLayout(for: "2"), "Manual and Arrange by layout → keep layout off")
    checkUnified(auto.unifiedLayout(for: "2") == "rows", "Arrange by layout keeps its layout (D3)")
    checkUnified(auto.keepLayout(for: "3") && auto.unifiedLayout(for: "3") == WindowModeSettings.freeLayout,
                 "Auto-tile → keep layout with a free tree (D2)")
    checkUnified(auto.tiling(for: "3") == "v_tiles", "The Auto-tile root layout is kept")
    checkUnified(auto.keepLayout(for: "4") && auto.unifiedLayout(for: "4") == WindowModeSettings.freeLayout,
                 "A workspace following an Auto-tile default is written as an explicit free tree")
    checkUnified(auto.workspaces["4"]?.layout == "main-left", "…and keeps its Arrange-by-layout choice")
    checkUnified(auto.keepLayout(for: "new") && auto.unifiedLayout(for: "new") == WindowModeSettings.freeLayout,
                 "An unseen workspace gets a free tree, not a shaped layout")
    checkUnified(auto.mode(for: "1") == .native && auto.mode(for: "3") == .automatic && auto.defaultMode == .automatic,
                 "Version 2 keys are left as they were")

    // Arrange by layout by default.
    var byLayout = decodeSettings(#"""
    {"defaultMode":"on-demand","defaultLayout":"main-left","autoSnap":true,"version":2,"workspaces":{
      "1":{"layout":"maximize"},"2":{"mode":"automatic"}}}
    """#)
    byLayout.migrateToUnifiedMode()
    checkUnified(byLayout.defaultKeepLayout == false && byLayout.defaultFreeTiling == nil, "Arrange by layout default → off")
    checkUnified(!byLayout.keepLayout(for: "1") && byLayout.unifiedLayout(for: "1") == "maximize",
                 "A workspace following it stays off with its layout")
    checkUnified(byLayout.workspaces["1"]?.keepLayout == nil, "…and keeps following the default")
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
    settings.setKeepLayout(nil, for: "1")
    checkUnified(settings.workspaces["1"]?.mode == nil && settings.workspaces["1"]?.keepLayout == nil, "nil follows the default")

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
    checkUnified(!json.description.contains("\"free\"") && workspaces["2"]?["layout"] as? String == "main-top",
                 "The stored version 2 keys hold only values 1.3.3 knows")

    settings.setUnifiedLayout("maximize", for: "3")
    checkUnified(settings.tiling(for: "3") == "h_accordion", "Maximize all → accordion")
    settings.setUnifiedLayout("grid", for: "4")
    checkUnified(settings.tiling(for: "4") == "h_tiles", "Grid side by side → horizontal tiles")

    settings.setDefaultKeepLayout(false)
    checkUnified(settings.defaultMode == .onDemand && settings.autoSnap, "Default off → Arrange by layout; the global auto-snap is left alone")
    settings.setDefaultKeepLayout(true)
    checkUnified(settings.defaultMode == .automatic && settings.autoSnap, "Default on → Auto-tile, auto-snap still as it was")
    settings.setDefaultUnifiedLayout("rows")
    checkUnified(settings.defaultFreeTiling == nil && settings.defaultLayout == "rows" && settings.unifiedLayout(for: "new") == "rows",
                 "A default layout replaces the free default")
    settings.setDefaultUnifiedLayout(WindowModeSettings.freeLayout)
    checkUnified(settings.defaultLayout == "rows" && settings.unifiedLayout(for: "new") == WindowModeSettings.freeLayout,
                 "A free default keeps the version 2 default layout")
}

private func testLenientVersion3Decoding() {
    let settings = decodeSettings(#"""
    {"defaultMode":"automatic","defaultKeepLayout":"yes","defaultFreeTiling":1,"version":3,"workspaces":{
      "1":{"keepLayout":true,"ratios":[0.6,"x"]},"2":{"ratios":[0,1]},"3":{"ratios":[]},"4":{"freeTiling":"no","layout":"rows"}}}
    """#)
    checkUnified(settings.defaultKeepLayout == nil && settings.defaultFreeTiling == nil, "Bad top-level values are dropped")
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
        checkUnified(fresh?.defaultKeepLayout == true && fresh?.unifiedLayout(for: "1") == LayoutSpec.followScreen,
                     "First launch keeps layouts, following the display (D9)")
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
    checkUnified(modes.settings.workspaces["2"]?.keepLayout == nil, "Following the default again follows its Keep layout")
    _ = await modes.handle(command: "window-mode", action: "automatic", workspace: "1")
    checkUnified(modes.settings.keepLayout(for: "1"), "The CLI's mode switch carries over too")

    modes.setOverride(.onDemand, for: "3")
    var settings = modes.settings
    settings.setUnifiedLayout(WindowModeSettings.freeLayout, for: "3")
    modes.replaceSettings(settings)
    modes.setPreferredLayout("grid", for: "3")
    checkUnified(modes.settings.unifiedLayout(for: "3") == "grid", "An Arrange-by-layout pick replaces a free tree")

    modes.setDefault(.native)
    checkUnified(modes.settings.defaultKeepLayout == false && !modes.settings.keepLayout(for: "new"), "Default → Manual turns the default off")
    modes.setDefault(.automatic)
    checkUnified(modes.settings.defaultKeepLayout == true && modes.settings.unifiedLayout(for: "new") == WindowModeSettings.freeLayout,
                 "Default → Auto-tile keeps layouts with a free tree")
    checkUnified(WindowModeSettings.load(defaults) == modes.settings, "Saved")
}
