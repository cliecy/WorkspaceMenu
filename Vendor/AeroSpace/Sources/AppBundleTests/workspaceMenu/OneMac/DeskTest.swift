import AppKit
import Common
import Testing
@testable import AppBundle

/// One to four displays in any arrangement, with direction keys, fingers on a scrolling row, mouse buttons that stand for shortcuts, and tabs
/// that change by themselves.
@Suite(.serializedGlobally) @MainActor struct DeskTest {
    /// On a Mac where everything happens at once the engine and `DirectionRule` go the same way, on every desk.
    @Test(arguments: 1 ... 40) func everyKeyLeadsWhereTheRuleSays(_ number: Int) {
        let seed = MacSequence.quietDesks + UInt64(number), found = MacSequence(seed: seed).run().findings
        #expect(found.isEmpty, "To see it: WM_HUNT_LOOK=direction:\(seed)\n\(found.map(\.description).joined(separator: "\n"))")
    }

    /// The sizes that people give their tiles, and the layouts they choose, stay until they change them.
    @Test(arguments: 1 ... 40) func whatAPersonHasSetStays(_ number: Int) {
        let seed = MacSequence.arrangedDesks + UInt64(number), found = MacSequence(seed: seed).run().findings
        #expect(found.isEmpty, "To see it: WM_HUNT_LOOK=\(seed)\n\(found.map(\.description).joined(separator: "\n"))")
    }

    /// With everything that apps and people do.
    @Test func randomDesks() {
        for seed in MacSequence.desks + 1 ... MacSequence.desks + 40 {
            let found = MacSequence(seed: seed).run().faults
            #expect(found.isEmpty, "Seed \(seed). To see it: WM_HUNT_LOOK=\(seed)")
        }
    }
}
