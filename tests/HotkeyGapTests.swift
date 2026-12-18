import AppKit
import Carbon.HIToolbox
import Foundation

// HotkeyCenter paths that only run after start(): Carbon registration, suspension, stop and set while active.
// start() works in this command-line process: GetEventDispatcherTarget() exists without a run loop, and
// RegisterEventHotKey returns eventHotKeyExistsErr for a combination this process already holds. That lets
// a test probe whether a center really holds a key. Every center uses a throwaway defaults suite and
// ctrl+opt+cmd+shift with F16-F19, so no real app's shortcut is touched, and every center is stopped.
//
// HotkeyCenter.pressed's `active` check is not tested here: whenever `active` is false, `ids` is empty
// (stop() and suspend() unregister first, and registerAll() only runs while active), so removing the
// check changes nothing observable.

private func checkHotkeyGap(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/HotkeyGapTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

private let gapModifiers: NSEvent.ModifierFlags = [.control, .option, .command, .shift]
private let gapA = Shortcut(keyCode: UInt32(kVK_F19), modifiers: gapModifiers)
private let gapB = Shortcut(keyCode: UInt32(kVK_F18), modifiers: gapModifiers)
private let gapC = Shortcut(keyCode: UInt32(kVK_F17), modifiers: gapModifiers)
private let gapD = Shortcut(keyCode: UInt32(kVK_F16), modifiers: gapModifiers)

/// Whether this process already holds the combination, found by trying to register it under another signature.
private func gapHeld(_ shortcut: Shortcut, line: UInt = #line) -> Bool {
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers,
                                     EventHotKeyID(signature: 0x57474150, id: 1), GetEventDispatcherTarget(), 0, &ref)
    if status == noErr, let ref {
        UnregisterEventHotKey(ref)
        return false
    }
    checkHotkeyGap(status == OSStatus(eventHotKeyExistsErr), "probe failed with \(status)", line: line)
    return true
}

/// Holds a combination outside any center, so a center's registration of it fails.
private func gapOccupy(_ shortcut: Shortcut) -> EventHotKeyRef? {
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers,
                                     EventHotKeyID(signature: 0x57474150, id: 2), GetEventDispatcherTarget(), 0, &ref)
    checkHotkeyGap(status == noErr && ref != nil, "could not occupy \(shortcut.display): \(status)")
    return ref
}

@MainActor
private func withGapCenter(_ body: (HotkeyCenter) -> Void) {
    let name = "WorkspaceMenuHotkeyGapTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    let center = HotkeyCenter(defaults: defaults)
    body(center)
    center.stop()
    defaults.removePersistentDomain(forName: name)
    for key in [gapA, gapB, gapC, gapD] { checkHotkeyGap(!gapHeld(key), "\(key.display) released after the test") }
}

@MainActor
private func gapProbeSanity() {
    for key in [gapA, gapB, gapC, gapD] {
        checkHotkeyGap(!gapHeld(key), "\(key.display) is free before the tests; another app may use it")
    }
    withGapCenter { center in
        center.set("a", gapA)
        checkHotkeyGap(!gapHeld(gapA), "an inactive center registers nothing")
        center.start()
        checkHotkeyGap(gapHeld(gapA), "start() registers the stored shortcut")
        checkHotkeyGap(center.failed.isEmpty && center.conflicts.isEmpty, "clean start")
        center.stop()
        checkHotkeyGap(!gapHeld(gapA), "stop() releases it")
    }
}

/// Mutation: set() no longer re-registers while active.
@MainActor
private func gapSetWhileActiveRegisters() {
    withGapCenter { center in
        center.start()
        checkHotkeyGap(center.set("a", gapA), "set while active succeeds")
        checkHotkeyGap(gapHeld(gapA), "set while active registers the new shortcut immediately")
        checkHotkeyGap(center.set("a", gapB), "rebinding succeeds")
        checkHotkeyGap(gapHeld(gapB) && !gapHeld(gapA), "rebinding moves the registration")
        center.set("a", nil)
        checkHotkeyGap(!gapHeld(gapB), "removing while active releases the key")
    }
}

/// Mutations: set() always returns true; conflicts are not added to failed.
@MainActor
private func gapSetReportsFailure() {
    withGapCenter { center in
        center.start()
        let ref = gapOccupy(gapA)
        checkHotkeyGap(!center.set("a", gapA), "set reports false when the keys are already taken")
        checkHotkeyGap(center.failed == ["a"], "the action is marked failed")
        checkHotkeyGap(center.conflicts.isEmpty, "a taken key is not a configuration conflict")
        checkHotkeyGap(center.set("b", gapB), "an unrelated action still succeeds")
        checkHotkeyGap(center.failed == ["a"], "failed is recomputed, not accumulated")
        if let ref { UnregisterEventHotKey(ref) }
        checkHotkeyGap(center.set("a", gapA), "retrying after the key is free succeeds")
        checkHotkeyGap(center.failed.isEmpty && gapHeld(gapA), "and registers it")
    }
}

/// Mutations: conflicts are not added to failed; set() always returns true; set() does not re-register.
@MainActor
private func gapReservedConflicts() {
    withGapCenter { center in
        var reserved: [Shortcut] = [gapA]
        center.reserved = { reserved }
        center.set("a", gapA)
        center.set("b", gapB)
        center.start()
        checkHotkeyGap(center.conflicts == ["a"], "reserved keys conflict on start")
        checkHotkeyGap(center.failed == ["a"], "a conflicting action also counts as failed")
        checkHotkeyGap(!gapHeld(gapA) && gapHeld(gapB), "only the free shortcut is registered")
        checkHotkeyGap(!center.set("c", gapA), "set reports false for a reserved shortcut")
        checkHotkeyGap(center.shortcuts["a"] == nil && center.shortcuts["c"] == gapA, "the shortcut moved to c")
        checkHotkeyGap(center.conflicts == ["c"] && center.failed == ["c"], "the conflict follows the shortcut")
        checkHotkeyGap(center.set("b", gapC), "a free shortcut still succeeds")
        checkHotkeyGap(center.failed == ["c"], "the conflict stays failed after another set")
        reserved = []
        center.bindingsChanged()
        checkHotkeyGap(center.conflicts.isEmpty && center.failed.isEmpty, "a released binding clears the conflict")
        checkHotkeyGap(gapHeld(gapA) && gapHeld(gapC), "and registers the freed shortcut")
        reserved = [gapC]
        center.bindingsChanged()
        checkHotkeyGap(center.conflicts == ["b"] && center.failed == ["b"], "a new binding takes priority")
        checkHotkeyGap(!gapHeld(gapC), "the shortcut is released for the binding")
    }
}

/// Mutation: suspend() acts without a handler (start() never called).
@MainActor
private func gapSuspendWithoutStartRegistersNothing() {
    withGapCenter { center in
        center.reserved = { [gapB] }
        center.set("a", gapA)
        center.set("b", gapB)
        center.suspend(true)
        center.suspend(false)
        checkHotkeyGap(!gapHeld(gapA), "resuming a never-started center registers nothing")
        checkHotkeyGap(center.failed.isEmpty && center.conflicts.isEmpty, "and computes no conflicts")
        center.set("c", gapC)
        checkHotkeyGap(!gapHeld(gapC), "the center is still inactive afterwards")
        center.start()
        checkHotkeyGap(gapHeld(gapA) && gapHeld(gapC), "start() still activates it")
        checkHotkeyGap(center.conflicts == ["b"], "start() computes conflicts")
    }
}

/// Mutation: the max(0, ...) clamp is gone, so an unbalanced resume leaves suspensions negative.
@MainActor
private func gapUnbalancedResumeIsClamped() {
    withGapCenter { center in
        center.set("a", gapA)
        center.start()
        center.suspend(false)
        checkHotkeyGap(gapHeld(gapA), "an unbalanced resume does not unregister")
        center.set("b", gapB)
        checkHotkeyGap(gapHeld(gapB), "the center is still active after an unbalanced resume")
        center.suspend(true)
        checkHotkeyGap(!gapHeld(gapA) && !gapHeld(gapB), "one suspend pauses after an extra resume")
        center.suspend(false)
        checkHotkeyGap(gapHeld(gapA) && gapHeld(gapB), "one resume restores it")
    }
    withGapCenter { center in
        center.set("a", gapA)
        center.suspend(false)
        center.suspend(false)
        center.start()
        checkHotkeyGap(gapHeld(gapA), "extra resumes before start() do not keep the center paused")
    }
}

/// Nested suspensions; also covers the clamp from the other side.
@MainActor
private func gapNestedSuspend() {
    withGapCenter { center in
        center.set("a", gapA)
        center.start()
        center.suspend(true)
        center.suspend(true)
        checkHotkeyGap(!gapHeld(gapA), "suspended")
        center.set("b", gapB)
        checkHotkeyGap(!gapHeld(gapB), "set while suspended does not register")
        center.suspend(false)
        checkHotkeyGap(!gapHeld(gapA), "still suspended after one of two resumes")
        center.suspend(false)
        checkHotkeyGap(gapHeld(gapA) && gapHeld(gapB), "both registered after the last resume")
    }
}

/// Mutation: stop() keeps the suspension count, so a later start() stays paused.
@MainActor
private func gapStopResetsSuspensions() {
    withGapCenter { center in
        center.set("a", gapA)
        center.start()
        center.suspend(true)
        checkHotkeyGap(!gapHeld(gapA), "suspended before stop")
        center.stop()
        center.start()
        checkHotkeyGap(gapHeld(gapA), "a restart after stop() is not left suspended")
        center.set("b", gapB)
        checkHotkeyGap(gapHeld(gapB), "and set() registers again")
    }
    withGapCenter { center in
        center.set("a", gapA)
        center.suspend(true)
        center.stop()
        center.start()
        checkHotkeyGap(gapHeld(gapA), "stop() also clears a suspension made before start()")
    }
}

/// isEnabled keeps a stored shortcut unregistered until it allows the action again, and owner(of:) finds
/// the action that holds a combination.
@MainActor
private func gapEnabledAndOwner() {
    withGapCenter { center in
        center.set("workspace.go.1", gapA)
        center.set("next", gapB)
        checkHotkeyGap(center.owner(of: gapA) == "workspace.go.1" && center.owner(of: gapB) == "next"
                       && center.owner(of: gapC) == nil, "owner(of:) names the holder")
        center.isEnabled = { $0.hasPrefix("workspace.") || $0 == "panel" }
        center.start()
        checkHotkeyGap(gapHeld(gapA) && !gapHeld(gapB), "Only enabled actions register")
        checkHotkeyGap(!center.failed.contains("next") && center.shortcuts["next"] == gapB,
                       "A disabled action keeps its shortcut and is not reported as failed")
        center.isEnabled = { _ in true }
        center.refresh()
        checkHotkeyGap(gapHeld(gapA) && gapHeld(gapB), "refresh() registers actions enabled again")
    }
}

/// Nil when global hot keys work here and the test keys are free, else why the suite is skipped
/// (a CI runner may have no window-server session, or another app may hold a test key).
private func gapUnavailable() -> String? {
    for key in [gapA, gapB, gapC, gapD] {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(key.keyCode, key.carbonModifiers,
                                         EventHotKeyID(signature: 0x57474150, id: 3), GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return "\(key.display) cannot be registered (status \(status))" }
        UnregisterEventHotKey(ref)
    }
    return nil
}

@MainActor
func testHotkeyGaps() {
    if let reason = gapUnavailable() {
        print("SKIP: hot key registration tests: \(reason)")
        return
    }
    gapProbeSanity()
    gapSetWhileActiveRegisters()
    gapSetReportsFailure()
    gapReservedConflicts()
    gapSuspendWithoutStartRegistersNothing()
    gapUnbalancedResumeIsClamped()
    gapNestedSuspend()
    gapStopResetsSuspensions()
    gapEnabledAndOwner()
}
