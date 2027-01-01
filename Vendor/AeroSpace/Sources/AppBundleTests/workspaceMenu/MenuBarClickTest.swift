@testable import AppBundle
import Common
import Testing

/// The engine's left-mouse-up observer focuses another display's workspace when the click lands on that display's
/// desktop. A click in a display's menu bar (WorkspaceMenu's status item, a menu) is not a desktop click, even where
/// NSScreen.visibleFrame doesn't leave the menu bar out. Top-left coordinates throughout.
struct MenuBarClickTest {
    // Main display: visibleFrame leaves out a 30 pt menu bar.
    let main = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
    let mainVisible = Rect(topLeftX: 0, topLeftY: 30, width: 1920, height: 1050)
    // Raised portrait display whose visibleFrame equals its frame: nothing left out for the menu bar.
    let portrait = Rect(topLeftX: 1920, topLeftY: -367, width: 1080, height: 1920)
    // Notched display: a 38 pt safe area at the top.
    let notched = Rect(topLeftX: -1512, topLeftY: 0, width: 1512, height: 982)
    let notchedVisible = Rect(topLeftX: -1512, topLeftY: 38, width: 1512, height: 944)

    @Test func testMenuBarHeightTakesTheTallest() {
        // The status bar thickness can be shorter than the real menu bar (24 vs 30): the insets win.
        #expect(menuBarHeight(thickness: 24, topInsets: [0, 30, 0, 0]) == 30)
        #expect(menuBarHeight(thickness: 24, topInsets: [38, 38, 0, 30]) == 38)
        #expect(menuBarHeight(thickness: 24, topInsets: [0, 0]) == 24)
        #expect(menuBarHeight(thickness: 24, topInsets: []) == 24)
    }

    @Test func testMainDisplay() {
        let height = menuBarHeight(thickness: 24, topInsets: [0, 30, 0, 0])
        #expect(!isDesktopClick(Point(x: 1500, y: 12), monitor: main, visible: mainVisible, menuBarHeight: height))
        #expect(isDesktopClick(Point(x: 1500, y: 30), monitor: main, visible: mainVisible, menuBarHeight: height))
        #expect(isDesktopClick(Point(x: 900, y: 600), monitor: main, visible: mainVisible, menuBarHeight: height))
    }

    @Test func testDisplayWhoseVisibleFrameKeepsTheMenuBar() {
        let height = menuBarHeight(thickness: 24, topInsets: [0, 30, 0, 0])
        // Before the patch visibleRect alone decided, so these counted as desktop clicks and moved focus.
        #expect(portrait.contains(Point(x: 2400, y: -367 + 10)))
        #expect(!isDesktopClick(Point(x: 2400, y: -367 + 10), monitor: portrait, visible: portrait, menuBarHeight: height))
        // Below the 24 pt thickness but still in a 30 pt menu bar
        #expect(!isDesktopClick(Point(x: 2400, y: -367 + 27), monitor: portrait, visible: portrait, menuBarHeight: height))
        // Under the menu bar it is the desktop again, so a click there still focuses that display's workspace.
        #expect(isDesktopClick(Point(x: 2400, y: -367 + 30), monitor: portrait, visible: portrait, menuBarHeight: height))
        #expect(isDesktopClick(Point(x: 2400, y: 800), monitor: portrait, visible: portrait, menuBarHeight: height))
    }

    @Test func testNotchedDisplay() {
        let height = menuBarHeight(thickness: 24, topInsets: [38, 38, 0, 30])
        #expect(!isDesktopClick(Point(x: -700, y: 33), monitor: notched, visible: notchedVisible, menuBarHeight: height))
        #expect(isDesktopClick(Point(x: -700, y: 40), monitor: notched, visible: notchedVisible, menuBarHeight: height))
    }

    @Test func testOutsideTheDisplayIsNeverADesktopClick() {
        #expect(!isDesktopClick(Point(x: 3100, y: 500), monitor: portrait, visible: portrait, menuBarHeight: 30))
    }
}

@MainActor
@Suite(.serializedGlobally)
struct MenuPointerTest {
    @Test func menuCallbackStillRunsOtherCommands() async {
        setUpWorkspacesForTests()
        let saved = workspaceMenuHandlingClick
        defer { workspaceMenuHandlingClick = saved }
        workspaceMenuHandlingClick = { true }
        await checkOnFocusChangedCallbacks_nonCancellable()
        // No window exists. An unsuppressed window-lazy-center would fail and break the AND chain.
        config.onFocusChanged = parseCommand("move-mouse window-lazy-center && workspace after").cmdOrDie
        #expect(Workspace.get(byName: "before").focusWorkspace())
        await $refreshSessionEvent.withValue(.globalObserverLeftMouseUp) {
            await checkOnFocusChangedCallbacks_nonCancellable()
        }
        #expect(globalFocus.workspace.name == "after")
    }

    /// Issue 78. A configuration that lets the pointer follow the focus means the windows beside each other. A switch on the same display
    /// leaves the pointer where the user has it, and it still comes along to another display.
    @Test(arguments: [("2", true, true), ("2", false, false), ("9", true, false)]) func aSwitchOnTheSameDisplayLeavesThePointer(_ to: String, _ stays: Bool, _ isLeft: Bool) async {
        setUpWorkspacesForTests()
        let saved = workspaceMenuPointerStaysOnSwitch
        defer { workspaceMenuPointerStaysOnSwitch = saved }
        workspaceMenuPointerStaysOnSwitch = stays
        unsafe testMonitorInfos = [makeTestMonitorInfo(id: 1, name: "Left", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)),
                                   makeTestMonitorInfo(id: 2, name: "Right", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080))]
        rearrangeMonitorsForTests()
        config.workspaceToMonitorForceAssignment = ["9": [.pattern("Right")!], "1": [.pattern("Left")!], "2": [.pattern("Left")!], "after": [.pattern("Left")!]]
        Workspace.forceAssignWorkspaces()
        #expect(Workspace.get(byName: "1").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        // No window exists, so a pointer that would move fails and breaks the AND chain. It never really moves in a test
        config.onFocusChanged = parseCommand("move-mouse window-lazy-center && workspace after").cmdOrDie
        #expect(Workspace.get(byName: to).focusWorkspace())
        await $refreshSessionEvent.withValue(.hotkeyBinding) { await checkOnFocusChangedCallbacks_nonCancellable() }
        #expect(globalFocus.workspace.name == (isLeft ? "after" : to))
    }

    @Test func thePointerStaysOnTheWindowInTheHand() {
        setUpWorkspacesForTests()
        let saved = workspaceMenuHandlingClick
        defer { (workspaceMenuHandlingClick, currentlyManipulatedWithMouseWindowId) = (saved, nil) }
        workspaceMenuHandlingClick = { false }
        #expect(!automaticFocusEnv(.ax("moved")).keepMenuPointer)
        currentlyManipulatedWithMouseWindowId = OpaqueWindowId(1)
        #expect(automaticFocusEnv(.ax("moved")).keepMenuPointer)
        #expect(!automaticFocusEnv(.hotkeyBinding).keepMenuPointer)
        currentlyManipulatedWithMouseWindowId = nil
        #expect(automaticFocusEnv(.resetManipulatedWithMouse).keepMenuPointer) // It has just been dropped
    }

    @Test func automaticCallbacksOnly() async throws {
        setUpWorkspacesForTests()
        let saved = workspaceMenuHandlingClick
        defer { workspaceMenuHandlingClick = saved }
        workspaceMenuHandlingClick = { false }
        #expect(!automaticFocusEnv(.globalObserverLeftMouseUp).keepMenuPointer)
        workspaceMenuHandlingClick = { true }
        #expect(automaticFocusEnv(.globalObserverLeftMouseUp).keepMenuPointer)
        #expect(automaticFocusEnv(.globalObserver("activation")).keepMenuPointer)
        #expect(automaticFocusEnv(.ax("focus")).keepMenuPointer)
        #expect(automaticFocusEnv(.menuBarButton).keepMenuPointer)
        #expect(!automaticFocusEnv(.hotkeyBinding).keepMenuPointer)
        #expect(!automaticFocusEnv(.socketServer(WorkspaceCmdArgs(rawArgs: []))).keepMenuPointer)
        #expect(!CmdEnv.defaultEnv.keepMenuPointer)

        // An invalid target guarantees the test can never move the real pointer. Skipping must precede resolution.
        let env = automaticFocusEnv(.menuBarButton).withWindowId(OpaqueWindowId(.max))
        for target in ["monitor-lazy-center", "window-lazy-center", "window-force-center", "monitor-force-center"] {
            let command = try #require(parseCommand(["move-mouse", target]).cmdOrNil as? MoveMouseCommand)
            let status = await command.run(env, CmdIoImpl.emptyStdinIgnoringOut)
            #expect(status == .succ)
        }
        let strict = try #require(parseCommand(["move-mouse", "--fail-if-noop", "window-lazy-center"]).cmdOrNil as? MoveMouseCommand)
        let status = await strict.run(env, CmdIoImpl.emptyStdinIgnoringOut)
        #expect(status == .fail)
    }
}
