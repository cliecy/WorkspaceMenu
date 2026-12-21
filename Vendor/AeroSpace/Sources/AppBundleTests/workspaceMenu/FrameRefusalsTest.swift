@testable import AppBundle
import AppKit
import Common
import Testing

// WorkspaceMenu: the engine stops writing a frame macOS keeps undoing (workspaceMenu/FrameRefusals.swift).
@MainActor
@Suite
struct FrameRefusalsTest {
    private var clock = Date(timeIntervalSince1970: 0)
    private let id: OpaqueWindowId = 7
    private let wanted = Point(x: 10, y: 40)
    private let size = CGSize(width: 972, height: 1030)

    private func refusals(_ time: @escaping () -> Date) -> FrameRefusals {
        FrameRefusals(threshold: 8, window: 1, now: time)
    }

    @Test func aWindowThatKeepsUndoingItsFrameIsLeftAlone() {
        var now = clock
        let refusals = refusals { now }
        // The loop from the bug: write, macOS moves the window back, the notification asks for the same frame.
        for _ in 0 ..< 7 {
            assertTrue(refusals.shouldApply(id, wanted, size))
            refusals.noteChange(id)
            now += 0.03
        }
        assertTrue(refusals.shouldApply(id, wanted, size))
        refusals.noteChange(id)
        assertTrue(refusals.isRefusing(id))
        assertFalse(refusals.shouldApply(id, wanted, size))
        assertFalse(refusals.shouldApply(id, wanted, size))
    }

    @Test func aDifferentFrameIsWrittenAgain() {
        var now = clock
        let refusals = refusals { now }
        for _ in 0 ..< 8 {
            _ = refusals.shouldApply(id, wanted, size)
            refusals.noteChange(id)
            now += 0.03
        }
        assertFalse(refusals.shouldApply(id, wanted, size))
        let settled = Point(x: 10, y: 43)
        assertTrue(refusals.shouldApply(id, settled, CGSize(width: 740, height: 929)))
        assertFalse(refusals.isRefusing(id))
    }

    @Test func aDragClearsTheRefusal() {
        var now = clock
        let refusals = refusals { now }
        for _ in 0 ..< 8 {
            _ = refusals.shouldApply(id, wanted, size)
            refusals.noteChange(id)
            now += 0.03
        }
        refusals.forget(id)
        assertTrue(refusals.shouldApply(id, wanted, size))
    }

    @Test func ordinaryLayoutChangesNeverCount() {
        var now = clock
        let refusals = refusals { now }
        // Each write sends up to three notifications. Writes a second apart never add up to a refusal.
        for step in 0 ..< 20 {
            assertTrue(refusals.shouldApply(id, Point(x: CGFloat(step), y: 40), size))
            for _ in 0 ..< 3 { refusals.noteChange(id) }
            now += 1
        }
        assertFalse(refusals.isRefusing(id))
    }

    @Test func otherWindowsAreUnaffected() {
        var now = clock
        let refusals = refusals { now }
        for _ in 0 ..< 8 {
            _ = refusals.shouldApply(id, wanted, size)
            refusals.noteChange(id)
            now += 0.03
        }
        assertTrue(refusals.shouldApply(8, wanted, size))
    }

    @Test func closedWindowsAreForgotten() {
        var now = clock
        let refusals = refusals { now }
        for _ in 0 ..< 8 {
            _ = refusals.shouldApply(id, wanted, size)
            refusals.noteChange(id)
            now += 0.03
        }
        _ = refusals.shouldApply(8, wanted, size)
        assertEquals(refusals.trackedCount, 2)
        refusals.prune(keeping: [8])
        assertEquals(refusals.trackedCount, 1)
        assertFalse(refusals.isRefusing(id))
    }

    @Test func theHostHearsWhenTheListChanges() {
        var now = clock
        let refusals = refusals { now }
        var reports: [[OpaqueWindowId]] = []
        refusals.onChange = { reports.append($0) }
        for _ in 0 ..< 12 {
            _ = refusals.shouldApply(id, wanted, size)
            refusals.noteChange(id)
            now += 0.03
        }
        assertEquals(reports, [[id]]) // Once, not on every notification
        _ = refusals.shouldApply(id, Point(x: 10, y: 43), size)
        assertEquals(reports, [[id], []])
    }
}
