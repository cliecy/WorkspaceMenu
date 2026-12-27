import AppKit
import DefiModel
import Metal
import QuartzCore
import Testing

@testable import DefiMacOS

/// The row in the hand, on layers that no screen shows. Defi has no test for `pan` and `endPan`.
@Suite(.serialized) struct PanLayerTests {
    private struct Held: @unchecked Sendable {
        let presenter: RibbonProxyPresenter
        let root: CALayer
        let display: CGDirectDisplayID
        var windows: [RibbonProxyWindow]
        let area: Rect
        /// The layers of the windows, by the place where they rest.
        func layer(restingAt x: Double) -> CALayer? { layers.first { abs($0.frame.minX - x) < 1 } }
        var layers: [CALayer] { (root.sublayers ?? []).filter { $0.zPosition > -1_000 } }
    }

    /// Far away from every real display, so that nothing of this Mac takes part.
    private static let origin = 90_000.0
    private static func window(_ id: UInt64, x: Double, floats: Bool = false) -> RibbonProxyWindow {
        let frame = Rect(x: origin + x, y: 100, width: 400, height: 600)
        return RibbonProxyWindow(id: WindowID(rawValue: 7_000_000 + id), appID: "test", processID: 1, from: frame, to: frame, floats: floats)
    }

    @NavigationActor private func withRow(_ display: CGDirectDisplayID, _ body: (Held) throws -> Void) throws {
        let store = RibbonProxyStore.shared, wasOn = RibbonProxyPresenter.enabled
        RibbonProxyPresenter.isAlone = true
        let frame = Rect(x: Self.origin, y: 0, width: 1000, height: 800)
        store.update(screens: [RibbonProxyScreen(displayID: display, frame: frame, visibleFrame: frame, scale: 1)], authorized: true)
        store.onScreen = [RibbonProxyOnScreenWindow(id: WindowID(rawValue: 1), processID: 1, layer: 25, frame: frame)]
        RibbonProxyPresenter.enabled = true
        let context = try #require(CGContext(data: nil, width: 1000, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        WindowCaptureStore.shared.setBackground(try #require(context.makeImage()), for: display)
        let root = CALayer(), backdrop = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        root.isHidden = true
        backdrop.zPosition = -1_000
        root.addSublayer(backdrop)
        // Core Animation drops the animations of layers that nothing draws
        let device = try #require(MTLCreateSystemDefaultDevice())
        let picture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        picture.usage = .renderTarget
        let renderer = CARenderer(mtlTexture: try #require(device.makeTexture(descriptor: picture)), options: nil)
        renderer.layer = root
        renderer.bounds = root.bounds
        defer { renderer.layer = nil }
        let presenter = RibbonProxyPresenter(display: display)
        presenter.adopt(RibbonProxyLayers(root: root, backdrop: backdrop, area: frame))
        defer {
            presenter.cancel("test")
            WindowCaptureStore.shared.retainBackgrounds([])
            RibbonProxyPresenter.enabled = wasOn
            RibbonProxyPresenter.isAlone = false
            store.onScreen = []
            store.update(screens: [], authorized: false)
        }
        try body(Held(presenter: presenter, root: root, display: display,
            windows: [Self.window(1, x: 0), Self.window(2, x: 410), Self.window(3, x: 820)], area: frame))
    }

    @NavigationActor private func pan(_ row: Held, _ id: UInt64 = 1, windows: [RibbonProxyWindow]? = nil, selected: UInt64? = nil) -> Double? {
        let windows = windows ?? row.windows
        return row.presenter.pan(id, windows: windows, ribbon: Set(windows.filter { !$0.floats }.map(\.id)), vertical: false, viewport: row.area,
            generation: id, selectedWindowID: selected.map { WindowID(rawValue: 7_000_000 + $0) }, scale: 1, bounds: -1e7...1e7, dimension: 1000, stiffness: 1)
    }
    /// The fingers rest here.
    private func fingers(_ id: UInt64, at travel: Double) {
        let now = CACurrentMediaTime()
        RibbonProxyPointerTrack.shared.setPanTravel((id, travel), at: now - 1)
        RibbonProxyPointerTrack.shared.setPanTravel((id, travel), at: now - 0.9)
        RibbonProxyPointerTrack.shared.move(to: .zero, at: now)
    }

    @Test @NavigationActor func aRefreshFromAnOldLinkCannotMoveTheNewRow() throws {
        try withRow(9_081) { row in
            #expect(pan(row, 81) == 0)
            let track = RibbonProxyPointerTrack.shared, now = CACurrentMediaTime()
            let layers = row.layers, rest = layers.map(\.position)
            track.setPanTravel((81, -75), at: now)
            // Generation zero predates the first hold.
            #expect(!track.movesPan(at: now, generation: 0))
            #expect(layers.map(\.position) == rest)
            #expect(track.movesPan(at: now))
            #expect(layers.map(\.position.x) == rest.map { $0.x - 75 })
        }
    }

    @Test @NavigationActor func allColumnsMoveTogether() throws {
        try withRow(9_001) { row in
            #expect(pan(row) == 0)
            #expect(!row.root.isHidden)
            let layers = row.layers, rest = layers.map(\.position)
            #expect(layers.count == 3)
            fingers(1, at: -120)
            #expect(layers.map(\.position.x) == rest.map { $0.x - 120 })
            #expect(layers.map(\.position.y) == rest.map(\.y))
            #expect(layers.allSatisfy { !$0.hasPositionAnimations })
        }
    }

    /// The display keeps its full rate as long as the fingers have the row, and not a moment longer.
    @Test(arguments: ["let go", "ended"]) @NavigationActor func theDisplayKeepsItsPaceForTheHand(_ end: String) throws {
        try withRow(9_011) { row in
            let key = RibbonProxyPointerTrack.paceKey
            #expect(row.root.animation(forKey: key) == nil)
            _ = pan(row)
            fingers(1, at: -120)
            let pace = try #require(row.root.animation(forKey: key))
            #expect(pace.preferredFrameRateRange.preferred == pace.preferredFrameRateRange.maximum)
            #expect(row.root.presentation().map { $0.frame == row.root.frame } ?? true)
            if end == "let go" { row.presenter.endPan(velocity: 0, vertical: false) } else { row.presenter.cancel("test") }
            #expect(row.root.animation(forKey: key) == nil)
        }
    }

    @Test @NavigationActor func whatIsNotInTheRowStandsStill() throws {
        try withRow(9_002) { row in
            _ = pan(row, windows: row.windows + [Self.window(4, x: 300, floats: true)])
            let floating = try #require(row.layer(restingAt: 300)), place = floating.position
            fingers(1, at: 80)
            #expect(floating.position == place)
            // Nor does it get the speed of the hand
            row.presenter.endPan(velocity: 900, vertical: false)
            #expect(begin(row, 2, row.windows + [Self.window(4, x: 300, floats: true)]))
            #expect(!floating.hasPositionAnimations)
        }
    }

    @Test @NavigationActor func theRowGoesOnFromTheFingers() throws {
        try withRow(9_003) { row in
            _ = pan(row)
            fingers(1, at: -300)
            let first = try #require(row.layer(restingAt: -300))
            row.presenter.endPan(velocity: -500, vertical: false)
            let target = row.windows.map { window in
                RibbonProxyWindow(id: window.id, appID: "test", processID: 1, from: window.from,
                    to: Rect(x: window.to.x - 410, y: window.to.y, width: window.to.width, height: window.to.height))
            }
            #expect(begin(row, 2, target))
            #expect(first.frame.minX == -410)
            let spring = try #require(first.animation(forKey: "position") as? CASpringAnimation)
            let from = try #require(spring.fromValue as? NSValue).pointValue
            #expect(abs(from.x + 300 - 200) < 1) // The middle of a window of 400 points
        }
    }

    /// A tick that comes late finds nothing to move.
    @Test @NavigationActor func aLateTickLeavesTheReleaseAlone() throws {
        try withRow(9_004) { row in
            for round in 1...40 as ClosedRange<UInt64> {
                _ = pan(row, round)
                let layers = row.layers
                nonisolated(unsafe) var goesOn = true
                let lock = NSLock(), over = DispatchSemaphore(value: 0)
                let ticks = Thread {
                    var travel = 0.0
                    while lock.withLock({ goesOn }) {
                        travel -= 3
                        RibbonProxyPointerTrack.shared.setPanTravel((round, travel), at: CACurrentMediaTime())
                        RibbonProxyPointerTrack.shared.move(to: .zero, at: CACurrentMediaTime())
                    }
                    over.signal()
                }
                ticks.start()
                Thread.sleep(forTimeInterval: 0.004)
                row.presenter.endPan(velocity: 0, vertical: false)
                #expect(begin(row, 1000 + round, row.windows), "\(row.presenter.lastFallback)")
                Thread.sleep(forTimeInterval: 0.002)
                lock.withLock { goesOn = false }
                over.wait()
                #expect(Set(layers.map { ($0.frame.minX).rounded() }) == [0, 410, 820], "round \(round)")
            }
        }
    }

    /// A timer in place of the display.
    private final class Refreshes: TickSource {
        private let heard: () -> Void
        private var timer: Timer?
        init(_ heard: @escaping () -> Void) { self.heard = heard }
        func add(to loop: RunLoop) {
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [heard] _ in heard() }
            loop.add(timer, forMode: .default)
            self.timer = timer
        }
        func pause(_ isPaused: Bool) { timer?.fireDate = isPaused ? .distantFuture : .now }
        func end() { timer?.invalidate() }
    }

    private func waits(_ seconds: Double = 2, until isTrue: () -> Bool) -> Bool {
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end { if isTrue() { return true }; Thread.sleep(forTimeInterval: 0.001) }
        return isTrue()
    }

    /// The main thread does something else. The row still follows, until it is let go or taken away, and then the thread is gone.
    @Test(arguments: ["let go", "ended"]) @NavigationActor func theRowMovesWhileTheMainThreadIsBusy(_ end: String) throws {
        try withRow(9_012) { row in
            let id: UInt64 = end == "let go" ? 5_001 : 5_002 // The travel of a pan stays with its number
            _ = pan(row, id)
            let layer = try #require(row.layer(restingAt: 0)), rest = layer.position.x
            let isBusy = DispatchSemaphore(value: 0), goesOn = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { isBusy.signal(); goesOn.wait() }
            isBusy.wait()
            var isFree = false
            defer { if !isFree { goesOn.signal() } }
            let now = CACurrentMediaTime()
            RibbonProxyPointerTrack.shared.setPanTravel((id, -120), at: now - 1)
            RibbonProxyPointerTrack.shared.setPanTravel((id, -120), at: now - 0.9)
            let ticks = TickThread(Refreshes { RibbonProxyPointerTrack.shared.movesPan(at: CACurrentMediaTime()) }, name: "test")
            #expect(waits { layer.position.x == rest - 120 })
            // The next word of the fingers, with the main thread still busy
            RibbonProxyPointerTrack.shared.setPanTravel((id, -200), at: CACurrentMediaTime())
            #expect(waits { abs(layer.position.x - (rest - 200)) < 1 })
            goesOn.signal()
            isFree = true
            if end == "let go" { row.presenter.endPan(velocity: 0, vertical: false) } else { row.presenter.cancel("test") }
            let place = layer.position
            RibbonProxyPointerTrack.shared.setPanTravel((id, -500), at: CACurrentMediaTime())
            Thread.sleep(forTimeInterval: 0.05)
            #expect(layer.position == place)
            ticks.stop()
            #expect(waits { ticks.thread.isFinished })
        }
    }

    @Test func aThreadThatIsPausedOrStoppedHearsNothing() {
        nonisolated(unsafe) var count = 0
        let lock = NSLock(), heard = { lock.withLock { count += 1 } }, all = { lock.withLock { count } }
        let ticks = TickThread(Refreshes(heard), name: "test")
        #expect(waits { all() > 3 })
        ticks.pause(true)
        Thread.sleep(forTimeInterval: 0.03)
        let paused = all()
        Thread.sleep(forTimeInterval: 0.05)
        #expect(all() == paused && !ticks.thread.isFinished)
        ticks.pause(false)
        #expect(waits { all() > paused })
        ticks.stop()
        #expect(waits { ticks.thread.isFinished })
        let last = all()
        Thread.sleep(forTimeInterval: 0.05)
        #expect(all() == last)
        // Stopped before it has begun
        for _ in 0..<50 {
            let short = TickThread(Refreshes(heard), name: "test")
            short.stop()
            #expect(waits { short.thread.isFinished })
        }
    }

    /// The focus is on another display, or in no window.
    @Test @NavigationActor func theRowIsTakenWhereItIsSeen() throws {
        try withRow(9_005) { row in
            _ = pan(row, 1)
            fingers(1, at: -200)
            row.presenter.endPan(velocity: 0, vertical: false)
            #expect(begin(row, 2, row.windows))
            // Its spring has begun. A row taken now is where it is drawn, whoever has the focus
            let shift = try #require(pan(row, 3))
            #expect(shift < -100)
            #expect(shift >= -201)
        }
    }

    @Test @NavigationActor func aReleaseKeepsTheWallpaperItHas() throws {
        try withRow(9_006) { row in
            _ = pan(row)
            fingers(1, at: -50)
            WindowCaptureStore.shared.retainBackgrounds([])
            row.presenter.endPan(velocity: 0, vertical: false)
            #expect(begin(row, 2, row.windows))
            #expect(!row.root.isHidden)
        }
    }

    @NavigationActor private func begin(_ row: Held, _ number: UInt64, _ windows: [RibbonProxyWindow]) -> Bool {
        row.presenter.begin(windows: windows, viewport: row.area, generation: number, nativeTargets: [:], duration: 0.3, selectedWindowID: nil)
    }
}
