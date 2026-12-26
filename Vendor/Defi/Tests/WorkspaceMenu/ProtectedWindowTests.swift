import CoreGraphics
import DefiModel
import Foundation
import Testing

@testable import DefiMacOS

/// Windows whose app lets nobody picture them, such as a password manager's.
struct ProtectedWindowTests {
    private let store = WindowCaptureStore()

    private func window(_ id: CGWindowID, state: Int?, layer: Int = 0) -> NSDictionary {
        var info: [String: Any] = [kCGWindowNumber as String: NSNumber(value: id), kCGWindowLayer as String: NSNumber(value: layer)]
        if let state { info[kCGWindowSharingState as String] = NSNumber(value: state) }
        return info as NSDictionary
    }
    private func shareable(_ windows: NSDictionary...) -> [CGWindowID] {
        windowCaptureShareable(windows.compactMap(\.cgWindowID), store: store) { _ in windows }.compactMap(\.cgWindowID)
    }
    private func remember(_ id: CGWindowID) {
        store.setPicture(WindowPicture(contents: NSObject(), size: CGSize(width: 1, height: 1), capturedAt: 1),
            for: RibbonProxyRefresh(id: id.motion, appID: "app", processID: 1,
                frame: Rect(x: 0, y: 0, width: 1, height: 1), distance: 0))
    }

    @Test func onlyAStateOfZeroIsProtected() {
        #expect(shareable(window(1, state: 0), window(2, state: 1), window(3, state: 2), window(4, state: nil)) == [2, 3, 4])
    }

    @Test func theDesktopAlwaysCounts() {
        #expect(shareable(window(1, state: 0, layer: -2147483603), window(2, state: 0, layer: 3)) == [1])
    }

    @Test func aPictureFromBeforeIsDropped() {
        remember(1)
        remember(2)
        #expect(shareable(window(1, state: 1)) == [1])
        #expect(store.pictureIDs == Set([WindowID(rawValue: 1), WindowID(rawValue: 2)]))
        #expect(shareable(window(1, state: 0)).isEmpty)
        #expect(store.pictureIDs == Set([WindowID(rawValue: 2)]))
    }

    /// Through Defi's service: neither call pictures it, so what lies behind it is not pictured either,
    /// and the service does not hand the old picture back.
    @Test(arguments: [nil, false, true]) func neitherCallPicturesIt(_ backdrop: Bool?) {
        remember(1)
        if let backdrop {
            var picture = store.picture(CGWindowID(1).motion)!
            picture.backdropRequired = backdrop
            store.setPicture(picture, for: RibbonProxyRefresh(id: CGWindowID(1).motion, appID: "app", processID: 1,
                frame: Rect(x: 0, y: 0, width: 1, height: 1), distance: 0))
        }
        let protected = window(1, state: 0), store = store, taken = Box(0)
        nonisolated(unsafe) let rows = [protected]
        let allows: @Sendable ([CGWindowID]) -> Bool = { ids in
            !windowCaptureShareable(ids, store: store) { _ in rows }.isEmpty
        }
        let service = WindowCaptureService(
            direct: { ids in if allows(ids) { taken.change { $0 += 1 } }; return nil },
            composite: { id, _ in if allows([id]) { taken.change { $0 += 1 } }; return nil },
            nativeFrame: { _ in Rect(x: 0, y: 0, width: 1, height: 1) }, isFullyOnScreen: { _ in true }, store: store)
        if case .image = service.capture(number: 1, id: CGWindowID(1).motion, processID: 1,
            fallbackFrame: Rect(x: 0, y: 0, width: 1, height: 1)) { Issue.record("pictured") }
        #expect(taken.value == 0)
        #expect(store.pictureIDs.isEmpty)
    }
}

/// With the soft style only the windows of a scrolling row have a picture that lasts.
@Suite(.serialized) @MainActor struct OnlyTheseWindowsTests {
    private func refresh(_ id: UInt64) -> RibbonProxyRefresh {
        RibbonProxyRefresh(id: WindowID(rawValue: 6_000_000 + id), appID: "app", processID: 1, frame: Rect(x: 0, y: 0, width: 1, height: 1), distance: 0)
    }

    @Test func thePicturesOfTheOthersAreDropped() {
        let store = WindowCaptureStore.shared, cache = WindowCaptureCache.shared
        // Other suites use the same store at the same time, also its wallpaper
        let own = Set((1...3 as ClosedRange<UInt64>).map { refresh($0).id })
        defer { cache.only = nil; store.retainPictures(store.pictureIDs.subtracting(own)) }
        for id in 1...3 as ClosedRange<UInt64> {
            store.setPicture(WindowPicture(contents: NSObject(), size: CGSize(width: 1, height: 1), capturedAt: 1), for: refresh(id))
        }
        cache.only = [refresh(1).id, refresh(2).id]
        #expect(store.pictureIDs.intersection(own) == [refresh(1).id, refresh(2).id])
        // One that comes in between lasts until the next word, also if that says the same
        store.setPicture(WindowPicture(contents: NSObject(), size: CGSize(width: 1, height: 1), capturedAt: 1), for: refresh(3))
        cache.only = [refresh(1).id, refresh(2).id]
        #expect(store.pictureIDs.intersection(own) == [refresh(1).id, refresh(2).id])
        cache.only = nil
        #expect(store.pictureIDs.intersection(own).count == 2)
    }
}
