@testable import AppBundle
import AppKit
import Common
import Testing

private struct Display: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    var visibleRect: Rect { rect }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    var isMain: Bool { rect.topLeftX == 0 }

    init(_ id: Int, x: CGFloat) {
        monitorAppKitNsScreenScreensId = id
        name = "Display \(id)"
        rect = Rect(topLeftX: x, topLeftY: 0, width: 1000, height: 800)
    }
}

/// A display goes while something still speaks of it. This once ended the engine.
@MainActor
@Suite(.serializedGlobally)
struct PassChangesTest {
    private let left = Display(1, x: 0), right = Display(2, x: 1000)

    private func setUp(_ displays: [any MonitorInfo]) {
        setUpWorkspacesForTests()
        unsafe testMonitorInfos = displays
        rearrangeMonitorsForTests()
    }

    @Test func aDisplayThatIsGoneStandsForTheNearestOne() {
        let far = Display(3, x: 5000)
        setUp([left, right])
        #expect(far.toMonitorOrRearrangeMonitors().info.rect.minX == 1000)
        unsafe testMonitorInfos = [left]
        gcMonitors()
        #expect(right.toMonitorOrRearrangeMonitors().info.rect.minX == 0)
        #expect(right.visibleWorkspace === left.visibleWorkspace)
        // While no display is there at all, everything stays as it was
        unsafe testMonitorInfos = []
        #expect(right.toMonitorOrRearrangeMonitors().info.rect.minX == 0)
        unsafe testMonitorInfos = [left]
    }
}
