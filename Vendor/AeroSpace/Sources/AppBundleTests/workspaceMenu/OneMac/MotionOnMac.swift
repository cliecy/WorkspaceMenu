import Foundation
import CoreGraphics
@testable import DefiMacOS
@testable import AppBundle

/// The motion host on the fake Mac: pictures over a display, and what it promises about them. The engine's side is the app's own
/// `SwitchMotion` and `SwitchCover`.
@MainActor
final class MotionOnMac: MotionHosting {
    private let mac: FakeMac
    /// Questions without an answer yet.
    private var open: [Int: CheckedContinuation<Bool, Never>] = [:]
    private var count = 0

    init(_ mac: FakeMac) { self.mac = mac }

    var enabled = false { didSet { if !enabled { cancel("off", on: nil, fading: false) } } }
    var standstill: String? { !enabled ? "off" : mac.isLocked ? "locked" : nil }
    var onStill: (@MainActor () -> Void)?
    var onLifted: (@MainActor (CGDirectDisplayID) -> Void)?
    var overlayWindows: Set<CGWindowID> { [] }

    nonisolated var isMoving: Bool { mac.covers.values.contains { $0.stillAt > mac.clock.now } }
    nonisolated func isCovered(_ display: CGDirectDisplayID) -> Bool { mac.covers[display] != nil }

    func begin(_ plans: [MotionPlan], in _: MotionScene, deadline _: ContinuousClock.Instant) async -> [CGDirectDisplayID: MotionAnswer] {
        count += 1
        let number = count, displays = Set(plans.map(\.display))
        let isUp = await withCheckedContinuation { goOn in
            open[number] = goOn
            mac.cover(displays) { [self] in open.removeValue(forKey: number)?.resume(returning: $0) }
        }
        // The windows are about to move without a cover, so an old one must not stay over them
        if !isUp { for display in displays { lift(display) } }
        return Dictionary(uniqueKeysWithValues: displays.map { ($0, isUp && isCovered($0) ? .covered : .plain("no")) })
    }

    func cancel(_: String, on display: CGDirectDisplayID?, fading _: Bool) { for display in display.map({ [$0] }) ?? mac.covers.keys.sorted() { lift(display) } }

    /// A fault: no cover ever ends by itself.
    var isStuck = false

    /// It goes when its pictures stand still. A new `begin` takes this back.
    func land(_ display: CGDirectDisplayID) {
        guard let cover = mac.covers[display], !isStuck else { return }
        mac.later(max(0, cover.stillAt - mac.clock.now)) { [self] in
            if mac.covers[display]?.number == cover.number { mac.main.post("landed") { self.lift(display) } }
        }
    }

    private func lift(_ display: CGDirectDisplayID) {
        if mac.uncover(display) { mac.main.post("lifted") { self.onLifted?(display) } }
    }

    func hold(_ plan: MotionPlan, in scene: MotionScene, deadline: ContinuousClock.Instant) async -> CGFloat? {
        guard await begin([plan], in: scene, deadline: deadline)[plan.display] == .covered else { return nil }
        mac.movesPictures(of: plan.display, to: 0)
        return 0
    }
    /// A fault: the pictures don't go with the fingers.
    var isLame = false
    func travel(_ points: CGFloat, on display: CGDirectDisplayID, at _: TimeInterval) { if mac.rowShifts[display] != nil, !isLame { mac.movesPictures(of: display, to: points) } }
    func letGo(_ display: CGDirectDisplayID, velocity _: CGFloat) { mac.movesPictures(of: display, to: nil) }
    func freshen(_: [MotionWindow]) {}

    /// The pictures of this Mac have no places in between.
    func shift(on display: CGDirectDisplayID) async -> CGFloat? { isCovered(display) ? 0 : nil }
    func displaysChanged() { cancel("displays changed", on: nil, fading: false) }
    func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) { for display in displays { lift(display) } }
    func noteWindows(_: [MotionWindow], isAll _: Bool) {}
    func restack(_: MotionScene) {}
    func health() -> MotionHealth { .init(state: "", covered: 0, plain: [:], watchdog: 0, missingCalls: [], pictureBytes: 0) }

    /// The run is over. Whoever waits goes on.
    func finish() {
        let open = open
        self.open = [:]
        for goOn in open.values { goOn.resume(returning: false) }
    }
}

/// It only lies on top, and nobody waits for it.
@MainActor
final class NoBlur: SoftBlurring {
    func prepare() {}
    func dismantle() {}
    func press(_: CGDirectDisplayID, waits _: Bool) -> Int? { nil }
    func show(_: CGDirectDisplayID) {}
    func lift(_: CGDirectDisplayID, _: Int) {}
    func liftAll() {}
    var overlayWindows: Set<CGWindowID> { [] }
}
