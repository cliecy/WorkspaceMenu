import AppKit
import Common
import Testing
@testable import AppBundle

/// One to four displays in any arrangement, with direction keys, fingers on a scrolling row, mouse buttons that stand for shortcuts, and tabs
/// that change by themselves.
@Suite(.serializedGlobally) @MainActor struct DeskTest {
    /// On a Mac where everything happens at once the engine and `DirectionRule` go the same way, on every desk.
    @Test(arguments: 1 ... 40) func everyKeyLeadsWhereTheRuleSays(_ number: Int) {
        judge(MacSequence.quietDesks + UInt64(number)) { $0.findings }
    }

    /// The sizes that people give their tiles, and the layouts they choose, stay until they change them.
    @Test(arguments: 1 ... 40) func whatAPersonHasSetStays(_ number: Int) {
        judge(MacSequence.arrangedDesks + UInt64(number)) { $0.findings }
    }

    /// With everything that apps and people do.
    @Test func randomDesks() {
        for number in 1 ... 40 as ClosedRange<UInt64> { judge(MacSequence.desks + number) { $0.faults } }
        for number in 1 ... 20 as ClosedRange<UInt64> { judge(MacSequence.fullDesks + number) { $0.faults } }
    }

    private func judge(_ seed: UInt64, at place: SourceLocation = #_sourceLocation, _ what: (MacRun.Outcome) -> [Finding]) {
        let found = what(MacSequence(seed: seed).run()), open = OpenFaults.of(seed)
        withKnownIssue(open, isIntermittent: true) {
            #expect(found.isEmpty, "Seed \(seed). To see it: WM_HUNT_LOOK=\(seed)\n\(found.map(\.description).joined(separator: "\n"))", sourceLocation: place)
        } when: { open != nil }
    }
}
