@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct CloseHidesTest {
    init() {
        setUpWorkspacesForTests()
        CloseHides.shared.reset()
    }

    @Test func hideRightAfterCloseKeepsTheAppHidden() {
        let hides = CloseHides.shared
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        hides.noteClose(pid: 42, now: t0)
        assertEquals(hides.hidAfterClose(pid: 42, now: t0.addingTimeInterval(0.3)), true)
        assertEquals(hides.keepsHidden(pid: 42, isHidden: true), true)
    }

    @Test func hideWithoutCloseIsAnOrdinaryHide() {
        let hides = CloseHides.shared
        assertEquals(hides.hidAfterClose(pid: 42), false)
        assertEquals(hides.keepsHidden(pid: 42, isHidden: true), false)
    }

    @Test func lateHideIsAnOrdinaryHide() {
        let hides = CloseHides.shared
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        hides.noteClose(pid: 42, now: t0)
        assertEquals(hides.hidAfterClose(pid: 42, now: t0.addingTimeInterval(CloseHides.answerWindow + 1)), false)
        assertEquals(hides.keepsHidden(pid: 42, isHidden: true), false)
    }

    @Test func closeOfAnotherAppDoesNotCount() {
        let hides = CloseHides.shared
        hides.noteClose(pid: 7)
        assertEquals(hides.hidAfterClose(pid: 42), false)
    }

    @Test func oneCloseAnswersOneHide() {
        let hides = CloseHides.shared
        hides.noteClose(pid: 42)
        assertEquals(hides.hidAfterClose(pid: 42), true)
        _ = hides.keepsHidden(pid: 42, isHidden: false) // the user brought it back
        assertEquals(hides.hidAfterClose(pid: 42), false) // a later Cmd-H is an ordinary hide
    }

    @Test func unhiddenAppIsForgotten() {
        let hides = CloseHides.shared
        hides.noteClose(pid: 42)
        _ = hides.hidAfterClose(pid: 42)
        assertEquals(hides.keepsHidden(pid: 42, isHidden: false), false)
        // Hidden again later without a close: automatic unhide applies again.
        assertEquals(hides.keepsHidden(pid: 42, isHidden: true), false)
    }

    @Test func closeCommandNotesTheApp() async {
        Workspace.get(byName: name).rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
            TestWindow.new(id: 2, parent: $0)
        }
        await parseCommand("close").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(CloseHides.shared.hidAfterClose(pid: TestApp.shared.pid), true)
    }
}
