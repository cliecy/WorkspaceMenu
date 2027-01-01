import AppKit
@testable import AppBundle

extension FakeMac {
    /// The refreshes of a display have nothing to do with when anything else began.
    func nextRefresh(perSecond rate: Int) -> Micro {
        let frame = 1_000_000 / rate, first = frame / 3
        return first + max(0, (clock.now - first) / frame + 1) * frame
    }
}

/// Tells the main thread of each refresh, as `CADisplayLink` does. Not while a display is gone.
@MainActor final class LinkOnMac: RowDisplayLink {
    private let mac: FakeMac, display: CGDirectDisplayID
    private let told: @MainActor (ContinuousClock.Instant) -> Void
    private var number = 0
    var isPaused = true {
        didSet {
            if isPaused == oldValue { return }
            number += 1
            if !isPaused { waits() }
        }
    }

    init(_ mac: FakeMac, _ display: CGDirectDisplayID, _ told: @escaping @MainActor (ContinuousClock.Instant) -> Void) { (self.mac, self.display, self.told) = (mac, display, told) }

    func stop() { isPaused = true }

    private func waits() {
        let number = number
        mac.clock.at(mac.nextRefresh(perSecond: picturesPerSecond(display))) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.number == number else { return }
                if self.mac.displays.contains(where: { $0.id == self.display }) {
                    let time = self.mac.clock.instant
                    self.mac.main.post("refresh") { [weak self] in if self?.number == number { self?.told(time) } }
                }
                self.waits()
            }
        }
    }
}
