import Foundation
import Testing

/// What is wrong and not fixed yet, in words of what a person sees, by the named case or the seed that shows it. `make test` goes on with these; with
/// WM_OPEN_FAULTS=1 they are red like any other. Whoever fixes one takes its line out. None of them is here to stay.
enum OpenFaults {
    private static let isStrict = ProcessInfo.processInfo.environment["WM_OPEN_FAULTS"] != nil

    static func of(_ test: String) -> Comment? { isStrict ? nil : cases[String(test.prefix { $0 != "(" })] }
    static func of(_ seed: UInt64) -> Comment? { isStrict ? nil : seeds[seed] }

    private static let cases: [String: Comment] = [
        // Which window has the keyboard
        "f15AChoiceAfterThatIsFollowed": "The last window of an app that takes 0.1 s for each answer closes, and 0.7 s later another app is clicked in the Dock. Its window waits 0.6 s for the keyboard",
        "f56ToADisplayInNativeFullscreen": "The window in front goes to a display where an app is in full screen. It stays behind the full screen, and nothing has the keyboard",
        "d28AnotherAppWhileTheClosedWindowFades": "The only window of a workspace closes and fades for a quarter of a second, and with Command still down another app is taken. The empty workspace stays, without a keyboard",
        "j53ANewTabWhereAWindowHasJustClosed": "A new tab in a window that has opened right after another one closed waits 0.9 s for the keyboard",
        "j55ATabIsKnownLateWhileSomethingCloses": "An app that takes 0.1 s for each answer has a new tab, the person goes to another workspace and closes a window that asks first. The keyboard goes back to the app with the tab",
        "j57ANewWindowRightAfterAClosedOne": "Within a second after a window has closed, a launcher opens a new one. The window that was there before takes the keyboard from it",
        "j58AnAppThatTakesOverIsHeardLate": "The last window of a workspace closes, and its app hands over to the next one more than 0.1 s later. The person is taken to the workspace of that app",
        // Tabs
        "j54TheNextTabStaysWhereTheClosedOneWas": "`close` closes a tab of a slow app, and the person clicks on the other display. The next tab goes to the workspace there",
        "j56ATabThatChangesUnheard": "A window that isn't in front changes its tab without a word from its app. Until the next look its tile belongs to a tab that isn't there",
        "s10ANewTabWhileTheFingersHaveTheRow": "A new tab while the fingers have the scrolling row. Its column jumps aside, or an empty column stands there",
        // Tiles
        "p2ATileIsLetGoAndTheNextClickIsOnTheOtherDisplay": "A tile is moved a little with the mouse and let go, and the next click is on the other display. If the app is slow the tile goes there",
        "p3ATileIsLetGoAndTheNextClickIsOnTheTileBesideIt": "The same with a click on the tile beside it. The two change places",
        "r8TheProgramStartsBehindNativeFullscreen": "WorkspaceMenu starts while a window is in full screen. The first time back on that workspace one tile gets its place in three steps",
        "s12NoPartOfTheRowStaysEmpty": "Beside another display a part of the scrolling row stays empty, although a column is out of view",
    ]

    private static let seeds: [UInt64: Comment] = [
        30: "`close` 30 ms after a click in the Dock closes the window that was in front before",
        43: "A command 30 ms after Command and Tab, and overtaken 30 ms later, works on the window that was in front before",
        30_033: "A window that its app keeps in sight in the corner is not asked to go once more. Half a second long a part of a hidden workspace shows",
        50_011: "An app is unhidden while its window is behind a full screen. Nothing has the keyboard",
        60_010: "WorkspaceMenu crashes while it moves the windows of an app. What VoiceOver needs of that app stays switched off until the app starts again",
        60_011: "While a scrolling row glides, an app that rounds its sizes is asked for every step twice, and nothing moves",
    ]
}
