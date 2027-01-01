import AppKit
import Testing

@testable import DefiMacOS

/// The window of a picture beside a scrolling row. Nothing is put on screen here.
@MainActor @Suite struct RowPictureTests {
    private let area = CGRect(x: 0, y: 25, width: 1920, height: 1055)

    @Test func theWindowEndsAtTheEdgeOfItsDisplay() {
        // 458 points of a window 956 wide are in view at the right
        let picture = RowPicture(window: 1, frame: CGRect(x: 1462, y: 28, width: 956, height: 1049), area: area)
        let place = RowPanel.places(picture, primaryHeight: 1080)
        #expect(place.window == CGRect(x: 1462, y: 3, width: 458, height: 1049))
        #expect(place.picture == CGRect(x: 0, y: 0, width: 956, height: 1049))
    }

    @Test func atTheLeftItsRightEndIsSeen() {
        let picture = RowPicture(window: 1, frame: CGRect(x: -700, y: 28, width: 956, height: 1049), area: area)
        let place = RowPanel.places(picture, primaryHeight: 1080)
        #expect(place.window == CGRect(x: 0, y: 3, width: 256, height: 1049))
        #expect(place.picture == CGRect(x: -700, y: 0, width: 956, height: 1049))
    }

    @Test func onADisplayAboveTheMainOneAndLowerThanItsWindow() {
        // Its area ends above the lower end of the window: the picture keeps its top
        let above = CGRect(x: 100, y: -900, width: 1600, height: 880)
        let picture = RowPicture(window: 1, frame: CGRect(x: 1500, y: -890, width: 800, height: 900), area: above)
        let place = RowPanel.places(picture, primaryHeight: 1080)
        #expect(place.window == CGRect(x: 1500, y: 1100, width: 200, height: 870))
        #expect(place.picture == CGRect(x: 0, y: -30, width: 800, height: 900))
    }

    @Test func outOfViewNothingIsLeft() {
        #expect(RowPicture(window: 1, frame: CGRect(x: 2000, y: 28, width: 956, height: 1049), area: area).part.isEmpty)
    }

    @Test func screenshotsHaveItAndThePictureOfTheWallpaperDoesNot() {
        #expect(RowPanel(press: {}, move: { _ in }).sharingType == .readOnly)
        #expect(!ribbonProxyIsDesktop(layer: RowPanel.level.rawValue))
    }
}
