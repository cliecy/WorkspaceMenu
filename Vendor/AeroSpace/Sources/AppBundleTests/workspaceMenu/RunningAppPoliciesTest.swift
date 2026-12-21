@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: a refresh asks LaunchServices about a background process at most once every few seconds
// (workspaceMenu/RunningAppPolicies.swift).
@MainActor
@Suite
struct RunningAppPoliciesTest {
    @Test func aBackgroundProcessIsAskedAgainOnlyAfterTheDelay() {
        var now = Date(timeIntervalSince1970: 0)
        var asked = 0
        let policies = RunningAppPolicies(retryAfter: 3, now: { now })
        func check() -> Bool { policies.isRegular(pid: 42) { asked += 1; return .accessory } }
        assertFalse(check())
        assertFalse(check())
        now += 2
        assertFalse(check())
        assertEquals(asked, 1)
        now += 1.5
        assertFalse(check())
        assertEquals(asked, 2)
    }

    @Test func aHelperThatBecomesRegularIsPickedUp() {
        var now = Date(timeIntervalSince1970: 0)
        var policy = NSApplication.ActivationPolicy.accessory
        let policies = RunningAppPolicies(retryAfter: 3, now: { now })
        assertFalse(policies.isRegular(pid: 7) { policy })
        policy = .regular
        now += 3
        assertTrue(policies.isRegular(pid: 7) { policy })
    }

    @Test func regularAppsAreNotRemembered() {
        var asked = 0
        let policies = RunningAppPolicies(retryAfter: 3, now: { Date(timeIntervalSince1970: 0) })
        assertTrue(policies.isRegular(pid: 9) { asked += 1; return .regular })
        assertTrue(policies.isRegular(pid: 9) { asked += 1; return .regular })
        assertEquals(asked, 2)
        assertEquals(policies.rememberedCount, 0)
    }

    @Test func exitedProcessesAreForgotten() {
        let policies = RunningAppPolicies(retryAfter: 3, now: { Date(timeIntervalSince1970: 0) })
        _ = policies.isRegular(pid: 1) { .prohibited }
        _ = policies.isRegular(pid: 2) { .accessory }
        policies.prune(pids: [2])
        assertEquals(policies.rememberedCount, 1)
        var asked = false
        _ = policies.isRegular(pid: 1) { asked = true; return .regular }
        assertTrue(asked)
    }
}
