import Foundation

private final class FakeStage: StageManagerSwitch {
    var value: Bool?
    var writes: [Bool] = []
    init(_ value: Bool?) { self.value = value }
    var isOn: Bool? { value }
    func set(_ on: Bool) { value = on; writes.append(on) }
}

private func checkStage(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/StageManagerTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
private func freshGuard(_ stage: FakeStage) -> (StageManagerGuard, UserDefaults) {
    let name = "StageManagerTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return (StageManagerGuard(defaults: defaults, system: stage), defaults)
}

@MainActor
func testStageManager() {
    for text in [WindowMode.native.summary, L.pauseTooltip] {
        checkStage(!text.contains("Stage Manager") && !text.contains("台前调度"), "Basic actions need no Stage Manager knowledge")
    }
    // Tiling turns it off and native restores it.
    do {
        let stage = FakeStage(true)
        let (g, _) = freshGuard(stage)
        g.update(tiling: true)
        checkStage(stage.value == false && g.overriding, "tiling turns Stage Manager off")
        g.update(tiling: true)
        checkStage(stage.writes == [false], "no repeated writes while still tiling")
        g.update(tiling: false)
        checkStage(stage.value == true && !g.overriding, "native restores the user's setting")
        checkStage(stage.writes == [false, true], "exactly one write each way")
    }
    // Off already: nothing is touched, and native does not turn it on.
    do {
        let stage = FakeStage(false)
        let (g, _) = freshGuard(stage)
        g.update(tiling: true); g.update(tiling: false); g.update(tiling: nil)
        checkStage(stage.writes.isEmpty && !g.overriding, "a user who keeps it off is never changed")
    }
    // Native first: never touched.
    do {
        let stage = FakeStage(true)
        let (g, _) = freshGuard(stage)
        g.update(tiling: false)
        checkStage(stage.writes.isEmpty, "native leaves Stage Manager alone")
    }
    // Turned on by hand inside a tiling workspace is respected until the next change.
    do {
        let stage = FakeStage(true)
        let (g, _) = freshGuard(stage)
        g.update(tiling: true)
        stage.value = true
        g.update(tiling: true)
        checkStage(stage.value == true && stage.writes == [false], "manual choice is not fought")
        g.update(tiling: false)
        checkStage(stage.value == true && stage.writes == [false] && !g.overriding, "restoring an equal value writes nothing")
        g.update(tiling: true)
        checkStage(stage.value == false && stage.writes == [false, false], "the next tiling change turns it off again")
    }
    // Stopping management (quit, AeroSpace disabled, companion) restores.
    do {
        let stage = FakeStage(true)
        let (g, _) = freshGuard(stage)
        g.update(tiling: true)
        g.update(tiling: nil)
        checkStage(stage.value == true && !g.overriding, "nil restores")
    }
    // Turning the feature off restores at once and stops further changes; turning it on resumes.
    do {
        let stage = FakeStage(true)
        let (g, defaults) = freshGuard(stage)
        checkStage(g.enabled, "enabled by default")
        g.update(tiling: true)
        g.enabled = false
        checkStage(stage.value == true && !g.overriding, "disabling restores")
        checkStage(defaults.object(forKey: StageManagerGuard.enabledKey) as? Bool == false, "disabled is stored")
        g.update(tiling: true)
        checkStage(stage.value == true, "disabled guard never turns it off")
        g.enabled = true
        g.update(tiling: true)
        checkStage(stage.value == false, "re-enabled guard turns it off")
    }
    // A crash while overriding: the next launch still knows the user's setting.
    do {
        let stage = FakeStage(true)
        let (g, defaults) = freshGuard(stage)
        g.update(tiling: true)
        let relaunched = StageManagerGuard(defaults: defaults, system: stage)
        checkStage(relaunched.overriding, "restore value survives a relaunch")
        relaunched.update(tiling: true)
        checkStage(stage.writes == [false] && relaunched.overriding, "still off, still remembers the setting")
        relaunched.update(tiling: false)
        checkStage(stage.value == true && !relaunched.overriding, "restored after the relaunch")
        let crashedNative = FakeStage(false)
        let (g2, d2) = freshGuard(crashedNative)
        d2.set(true, forKey: StageManagerGuard.restoreKey)
        _ = g2
        let next = StageManagerGuard(defaults: d2, system: crashedNative)
        next.update(tiling: nil)
        checkStage(crashedNative.value == true && !next.overriding, "a launch outside tiling restores a leftover override")
    }
    // Unreadable setting: nothing is written and nothing is remembered.
    do {
        let stage = FakeStage(nil)
        let (g, _) = freshGuard(stage)
        g.update(tiling: true); g.update(tiling: false)
        checkStage(stage.writes.isEmpty && !g.overriding, "unknown state is left alone")
    }
}
