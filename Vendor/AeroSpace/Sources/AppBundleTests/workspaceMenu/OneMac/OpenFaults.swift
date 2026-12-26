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
        "f56ToADisplayInNativeFullscreen": "The window in front goes to a display where an app is in full screen. It stays behind the full screen, and nothing has the keyboard",
        "d28AnotherAppWhileTheClosedWindowFades": "⌘W closes the only window of a workspace, and with Command still down Tab takes another app. That app is taken back: the empty workspace stays, without a keyboard. A real Mac does it each time. This one names the moment of a key exactly, so here only a window that fades for a quarter of a second shows it",
        "j53ANewTabWhereAWindowHasJustClosed": "A new tab in a window that has opened right after another one closed waits 0.9 s for the keyboard",
        "j55ATabIsKnownLateWhileSomethingCloses": "An app that takes 0.1 s for each answer has a new tab, the person goes to another workspace and closes a window that asks first. The keyboard goes back to the app with the tab",
        "k1TheNextWindowOfTheSameApp": "⌘` to a window on another workspace, in an app that takes 0.12 s for each answer. Its workspace comes only after 1.5 s",
        "v3TheyGoOnBeforeItComes": "An app is started, and 0.03 s later they go to another workspace. Its window comes to them, and after 0.1 s the keyboard goes back to the one before",
        // `close`
        "e64TheAnswerComesTooLate": "A slow app has just opened a window or a dialog, and before it has answered `close` they are in another of its windows. That one closes",
        "e65AwayFromAWindowOnTop": "A window that stays on top of all others has the keyboard. They take another app with ⌘Tab, and `close` comes within 0.03 s of its window: the one on top closes",
        "e66SomethingElseHasComeFirst": "`workspace 2`, 5 ms later Cmd-` and 30 ms later `close`: the window of workspace 2 closes",
        "e67AWindowOnTopThatIsHidden": "The app in front has another window that stays on top, on a workspace that isn't in view. `close` does nothing",
        // After a restart
        "r10ARuleForTheAppInFront": "An update, and the window in front belongs to an app with the rule that it always opens on another workspace. That workspace is in view, and the window is hidden on its own",
        // New windows
        "v8ADialogWaitsOnItsWorkspace": "An app that takes 0.04 s or more for each answer opens a dialog, and they go to another workspace before it has answered. The dialog comes along",
        "v9ANewWindowStaysWhereItCameUp": "The same with a new window",
        "v10TheFirstWindowOfAWorkspace": "The same with the first window of an empty workspace",
        // Nobody sees it
        "w10TheDesktopIsRevealed": "While a click on the wallpaper moves the windows aside, each is asked back four times for nothing",
        // Tabs
        "j54TheNextTabStaysWhereTheClosedOneWas": "`close` closes a tab of a slow app, and the person clicks on the other display. The next tab goes to the workspace there",
        "j56ATabThatChangesUnheard": "A window that isn't in front changes its tab without a word from its app. Until the next look its tile belongs to a tab that isn't there",
    ]

    private static let seeds: [UInt64: Comment] = [
        43: "A command 30 ms after Command and Tab, and overtaken 30 ms later, works on the window that was in front before",
        50_011: "An app is unhidden while its window is behind a full screen. Nothing has the keyboard",
    ]
}
