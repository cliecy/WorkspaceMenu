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
