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
        "d28AnotherAppWhileTheClosedWindowFades": "⌘W closes the only window of a workspace, and with Command still down Tab takes another app. That app is taken back: the empty workspace stays, without a keyboard. A real Mac does it each time. This one names the moment of a key exactly, so here only a window that fades for a quarter of a second shows it",
        "d20TwoAppsGoInARow": "An app is hidden, and 0.1 s later the next one, which is slow, quits. The person is taken to another workspace",
        "d39AnotherAppWhileOneEnds": "⌘W closes the last window of an app that ends with it, and with Command still down Tab takes another app. If the first one ends just as the chosen one comes, that one is taken back",
        "j53ANewTabWhereAWindowHasJustClosed": "A new tab in a window that has opened right after another one closed waits 0.9 s for the keyboard",
        "j55ATabIsKnownLateWhileSomethingCloses": "An app that takes 0.1 s for each answer has a new tab, the person goes to another workspace and closes a window that asks first. The keyboard goes back to the app with the tab",
        "k1TheNextWindowOfTheSameApp": "⌘` to a window on another workspace, in an app that takes 0.12 s for each answer. Its workspace comes only after 1.5 s",
        // `close`
        "e64TheAnswerComesTooLate": "A slow app has just opened a window or a dialog, `close` comes, and before the app has answered they go on with ⌘`. Nothing wrong closes, but the keyboard goes to another window of the app than the one they chose",
        "e68CloseAfterAClickInTheDock": "`close` closes the right window each time, but then its app puts another of its windows in front than the one they used last, and the keyboard stays there",
        // After a restart
        "r10ARuleForTheAppInFront": "An update, and the window in front belongs to an app with the rule that it always opens on another workspace. That workspace is in view, and the window is hidden on its own",
        // New windows
        "v8ADialogWaitsOnItsWorkspace": "An app that takes 0.04 s or more for each answer opens a dialog, and they go to another workspace before it has answered. The dialog comes along",
        "v9ANewWindowStaysWhereItCameUp": "The same with a new window",
        "v10TheFirstWindowOfAWorkspace": "The same with the first window of an empty workspace",
        // Nobody sees it
        "w10TheDesktopIsRevealed": "While a click on the wallpaper moves the windows aside, each is asked back four times for nothing",
        // The mouse
        "p13ATileStaysWhereItIsLetGo": "A tile of a slow app is dragged to the other display and let go at once. It goes back",
        // Tabs
        "j60ANewTabGoesToTheDockAtOnce": "A new tab, and within 0.04 to 0.4 s its window goes to the Dock. Its tile stays empty, and nothing has the keyboard",
        "j54TheNextTabStaysWhereTheClosedOneWas": "`close` closes a tab of a slow app, and the person clicks on the other display. The next tab goes to the workspace there",
        "j56ATabThatChangesUnheard": "A window that isn't in front changes its tab without a word from its app. Until the next look its tile belongs to a tab that isn't there",
    ]

    private static let seeds: [UInt64: Comment] = [
        43: "A command 30 ms after Command and Tab, and overtaken 30 ms later, works on the window that was in front before",
        50_011: "An app is unhidden while its window is behind a full screen. Nothing has the keyboard",
    ]
}
