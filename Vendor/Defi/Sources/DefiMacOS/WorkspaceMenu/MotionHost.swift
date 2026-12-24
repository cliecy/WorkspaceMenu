import CoreGraphics
import DefiModel
import Foundation
import OSLog
import Synchronization

/// The clock of the deadline and the watchdog.
struct MotionClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant
    /// Runs the work at this moment, from any thread, even while the main thread or Defi's queue hangs.
    var at: @Sendable (ContinuousClock.Instant, @escaping @Sendable () -> Void) -> Void

    static let live = MotionClock(
        now: { .now },
        at: { instant, work in
            let queue = DispatchQueue.global(qos: .userInteractive)
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            let wait = max(ContinuousClock.now.duration(to: instant) / .nanoseconds(1), 0)
            timer.schedule(deadline: .now() + .nanoseconds(Int(wait)), leeway: .nanoseconds(0))
            // Keeps the timer until it has fired.
            timer.setEventHandler { work(); timer.cancel() }
            timer.activate()
        }
    )
}

/// Decides between the start of a motion and its deadline: whoever comes first wins, and only once.
final class MotionStart: Sendable {
    private enum Phase { case waiting, started, late }
    private struct State {
        var phase = Phase.waiting
        var droppedAll: String?
        var dropped: [CGDirectDisplayID: String] = [:]
    }
    private let state = Mutex(State())
    private let deadline: ContinuousClock.Instant

    init(deadline: ContinuousClock.Instant) { self.deadline = deadline }

    enum Claim {
        /// Start, except on the displays that were cancelled while this waited.
        case won(dropped: @Sendable (CGDirectDisplayID) -> String?)
        /// Past the deadline, and the caller is the one to say so.
        case late
        /// Past the deadline, which has been said already.
        case tooLate
    }

    /// Called on Defi's queue right before the start.
    func claim(now: ContinuousClock.Instant) -> Claim {
        state.withLock { state in
            guard state.phase == .waiting else { return .tooLate }
            guard now < deadline else { state.phase = .late; return .late }
            state.phase = .started
            let all = state.droppedAll, some = state.dropped
            return .won(dropped: { all ?? some[$0] })
        }
    }

    /// Called at the deadline. True if nothing had started, and nothing will.
    func expire() -> Bool {
        state.withLock { state in
            guard state.phase == .waiting else { return false }
            state.phase = .late
            return true
        }
    }

    /// A cancel that comes before the start: this display must not be covered any more.
    func drop(_ display: CGDirectDisplayID?, _ reason: String) {
        state.withLock { state in
            if let display { state.dropped[display] = reason } else { state.droppedAll = reason }
        }
    }
}

@MainActor public final class MotionHost: MotionHosting {
    public static let shared = MotionHost(stage: DefiStage(), clock: .live)

    enum SystemEvent: Sendable { case displays, settings, lock, unlock, sessionLeft, sessionBack, sleep, wake, quit }

    private nonisolated let stage: any MotionStage
    private nonisolated let clock: MotionClock
    /// Set once in `init`; it needs `self` for its reports.
    private nonisolated let watchdog: MotionWatchdog
    private nonisolated let runner: MotionRunner
    private nonisolated let relay: Relay
    private static let logger = Logger(subsystem: "local.cliecy.WorkspaceMenu", category: "motion")

    private var pending: [MotionStart] = []
    private var fullscreen: Set<CGDirectDisplayID> = []
    private var away: Set<Away> = []
    private var observing = false
    private var running = false
    private var travelling = false
    private var obstacle: String?
    private var obstacleReadAt: ContinuousClock.Instant?
    private var covered = 0
    private var plain: [String: Int] = [:]
    private var watchdogs = 0

    private enum Away { case locked, session, asleep, quitting }

    public var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled, !observing { observing = true; stage.observe(self) }
            if !enabled { cancel(MotionReason.off, on: nil, fading: false) }
            update(readAgain: true)
        }
    }
    public var onStill: (@MainActor () -> Void)?
    public var onLifted: (@MainActor (CGDirectDisplayID) -> Void)?

    /// Carries the watchdog's reports, which come from its thread, to the host.
    private final class Relay: Sendable {
        private struct Target: Sendable { weak var host: MotionHost? }
        private let target = Mutex(Target())
        func aim(at host: MotionHost) { target.withLock { $0.host = host } }
        func report(_ event: MotionWatchdog.Event) {
            guard let host = target.withLock({ $0.host }) else { return }
            host.watched(event)
        }
    }

    init(stage: any MotionStage, clock: MotionClock, watchdogThread: Bool = true) {
        self.stage = stage
        self.clock = clock
        let relay = Relay()
        self.relay = relay
        watchdog = MotionWatchdog(
            isCovering: { stage.isCovering($0) }, isMoving: { stage.isMoving }, hide: { stage.hide($0) },
            now: clock.now, ownThread: watchdogThread, report: { relay.report($0) }
        )
        runner = MotionRunner(stage: stage, watchdog: watchdog)
        relay.aim(at: self)
    }

    // MARK: - Start

    public func begin(_ plans: [MotionPlan], in scene: MotionScene, deadline: ContinuousClock.Instant) async
        -> [CGDirectDisplayID: MotionAnswer] {
        update()
        // The last plan of a display counts.
        let plans = Dictionary(plans.map { ($0.display, $0) }, uniquingKeysWith: { $1 })
        var refused: [CGDirectDisplayID: String] = [:]
        for display in plans.keys {
            if let reason = standstill {
                refused[display] = reason
            } else if fullscreen.contains(display) {
                refused[display] = MotionReason.fullscreen
            } else if !stage.findOverlay(display) {
                // A new display: its overlay is made now and serves the next motion.
                stage.refreshDisplays()
                if !stage.findOverlay(display) { refused[display] = MotionReason.display }
            }
        }
        var answers: [CGDirectDisplayID: MotionAnswer]
        if refused.count == plans.count, !plans.keys.contains(where: stage.isCovering) {
            answers = refused.mapValues { .plain($0) }
        } else {
            answers = await start(plans, refused: refused, in: scene, deadline: deadline)
        }
        count(answers)
        if answers.values.contains(.covered) {
            travelling = true
            // Should it have stopped before this line, after the engine has its answer.
            DispatchQueue.main.async { self.settle() }
        }
        return answers
    }

    private func start(_ plans: [CGDirectDisplayID: MotionPlan], refused: [CGDirectDisplayID: String],
        in scene: MotionScene, deadline: ContinuousClock.Instant) async -> [CGDirectDisplayID: MotionAnswer] {
        let start = MotionStart(deadline: deadline), clock = clock, runner = runner
        pending.append(start)
        defer { pending.removeAll { $0 === start } }
        let late = plans.keys.map { ($0, MotionAnswer.plain(refused[$0] ?? MotionReason.late)) }
        let lateAnswers = Dictionary(uniqueKeysWithValues: late)
        return await withCheckedContinuation { continuation in
            clock.at(deadline) {
                if start.expire() { continuation.resume(returning: lateAnswers) }
            }
            NavigationActor.enqueue {
                switch start.claim(now: clock.now()) {
                case .won(let dropped):
                    continuation.resume(returning: runner.begin(plans, in: scene) { refused[$0] ?? dropped($0) })
                case .late:
                    continuation.resume(returning: lateAnswers)
                    runner.leave(plans.keys, MotionReason.late)
                case .tooLate:
                    runner.leave(plans.keys, MotionReason.late)
                }
            }
        }
    }

    private func count(_ answers: [CGDirectDisplayID: MotionAnswer]) {
        for case .plain(let reason) in answers.values {
            plain[reason, default: 0] += 1
            Self.logger.notice("plain \(reason, privacy: .public)")
        }
        covered += answers.values.count { $0 == .covered }
    }

    // MARK: - End

    public func cancel(_ reason: String, on display: CGDirectDisplayID?, fading: Bool) {
        for start in pending { start.drop(display, reason) }
        let runner = runner
        NavigationActor.enqueue { runner.cancel(reason, on: display, fading: fading) }
    }

    public nonisolated var isMoving: Bool { stage.isMoving }
    public nonisolated func isCovered(_ display: CGDirectDisplayID) -> Bool { stage.isCovering(display) }

    /// Defi says on its queue that the last picture stopped. The watchdog notices the same by itself,
    /// for the cases in which Defi says nothing, such as a display that was unplugged.
    nonisolated func motionStopped() { DispatchQueue.main.async { self.settle() } }

    /// What the watchdog's thread does all the time, for tests without one.
    func lookAtOverlays() { watchdog.check() }

    private func settle() {
        guard travelling, !stage.isMoving else { return }
        travelling = false
        onStill?()
    }

    private nonisolated func watched(_ event: MotionWatchdog.Event) {
        if case .expired(let display) = event {
            // The overlay is hidden already; this puts Defi's own state in order.
            let runner = runner
            NavigationActor.enqueue { runner.cancelExpired(display) }
        }
        DispatchQueue.main.async {
            switch event {
            case .still:
                self.settle()
            case .lifted(let display):
                self.onLifted?(display)
            case .expired(let display):
                self.watchdogs += 1
                Self.logger.error("watchdog")
                self.onLifted?(display)
            }
        }
    }

    // MARK: - State

    /// Why no display can be covered at the moment.
    private var standstill: String? {
        if away.contains(.quitting) { return MotionReason.quitting }
        if !enabled { return MotionReason.off }
        if away.contains(.locked) || away.contains(.session) { return MotionReason.locked }
        if let obstacle { return obstacle }
        return away.contains(.asleep) ? MotionReason.asleep : nil
    }

    /// Turns Defi on or off to match. Whatever makes every answer plain also ends the captures and drops the pictures,
    /// except sleep, after which they are still good.
    private func update(readAgain: Bool = false) {
        if enabled {
            let now = clock.now()
            // An obstacle is read again only every 5 s, because asking for a denied permission is slow.
            if readAgain || obstacle == nil || obstacleReadAt.map({ now >= $0 + .seconds(5) }) ?? true {
                obstacle = stage.obstacle()
                obstacleReadAt = now
            }
        }
        let reason = standstill
        let run = reason == nil || reason == MotionReason.asleep
        guard run != running else { return }
        running = run
        if !run, let reason { cancel(reason, on: nil, fading: false) }
        stage.setRunning(run)
    }

    func system(_ event: SystemEvent) {
        switch event {
        case .displays: displaysChanged()
        case .settings: update(readAgain: true)
        case .lock: leave(.locked, MotionReason.locked)
        case .unlock: comeBack(.locked)
        case .sessionLeft: leave(.session, MotionReason.locked)
        case .sessionBack: comeBack(.session)
        case .sleep: leave(.asleep, MotionReason.asleep)
        case .wake: comeBack(.asleep)
        case .quit:
            // Nothing queued may run any more, so this one goes straight to the overlays.
            for display in runner.displays { stage.hide(display) }
            leave(.quitting, MotionReason.quitting)
        }
    }

    private func leave(_ kind: Away, _ reason: String) {
        away.insert(kind)
        cancel(reason, on: nil, fading: false)
        update()
    }

    private func comeBack(_ kind: Away) {
        guard away.remove(kind) != nil else { return }
        update(readAgain: true)
    }

    public func displaysChanged() {
        cancel(MotionReason.displays, on: nil, fading: false)
        update(readAgain: true)
        if running { stage.refreshDisplays() }
    }

    public func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) {
        for display in displays.subtracting(fullscreen) { cancel(MotionReason.fullscreen, on: display, fading: false) }
        fullscreen = displays
        stage.setFullscreenDisplays(displays)
    }

    public func noteWindows(_ windows: [MotionWindow]) {
        update()
        if running { stage.noteWindows(windows) }
    }

    public nonisolated func noteInput(click: Bool) {
        stage.noteInput()
        guard click, !runner.displays.isEmpty else { return }
        let runner = runner
        NavigationActor.enqueue { runner.cancel(MotionReason.click, on: nil, fading: true) }
    }

    public var overlayWindows: Set<CGWindowID> { stage.overlayWindows }

    public func health() -> MotionHealth {
        MotionHealth(
            state: standstill ?? "ready", covered: covered, plain: plain, watchdog: watchdogs,
            missingCalls: stage.missingCalls, pictureBytes: stage.pictureBytes
        )
    }
}

/// The part of the host that lives on Defi's queue: what runs on each display.
final class MotionRunner: Sendable {
    private let stage: any MotionStage
    private let watchdog: MotionWatchdog
    @NavigationActor private var runs: [CGDirectDisplayID: MotionPlanner.Run] = [:]
    @NavigationActor private var managedBefore: Set<CGWindowID> = []
    /// Every display that was ever covered, for whoever cannot wait for the queue.
    private let known = Mutex<Set<CGDirectDisplayID>>([])

    init(stage: any MotionStage, watchdog: MotionWatchdog) {
        self.stage = stage
        self.watchdog = watchdog
    }

    /// Displays that are covered at this moment.
    var displays: Set<CGDirectDisplayID> { known.withLock { $0 }.filter { stage.isCovering($0) } }

    @NavigationActor func begin(_ plans: [CGDirectDisplayID: MotionPlan], in scene: MotionScene,
        refused: (CGDirectDisplayID) -> String?) -> [CGDirectDisplayID: MotionAnswer] {
        let rows = MotionPlanner.rows(scene, before: stage.lastRows, managedBefore: managedBefore)
        managedBefore = scene.managed
        var answers: [CGDirectDisplayID: MotionAnswer] = [:]
        // In a fixed order, so that two displays always start the same way.
        for (display, plan) in plans.sorted(by: { $0.key < $1.key }) {
            answers[display] = begin(plan, on: display, in: scene, rows: rows, refused: refused(display))
        }
        return answers
    }

    @NavigationActor private func begin(_ plan: MotionPlan, on display: CGDirectDisplayID, in scene: MotionScene,
        rows: [MotionScene.Row], refused: String?) -> MotionAnswer {
        func answerPlain(_ reason: String) -> MotionAnswer {
            // The windows are about to move without a cover: the old one must not stay over them.
            leave([display], reason)
            return .plain(reason)
        }
        if let refused { return answerPlain(refused) }
        guard let planner = stage.planner(for: display) else { return answerPlain(MotionReason.display) }
        let running = stage.isCovering(display) ? runs[display] : nil

        switch planner.plan(plan, in: scene, running: running) {
        case .running:
            return .covered
        case .plain(let reason):
            return answerPlain(reason)
        case .slide(let slide):
            _ = known.withLock { $0.insert(display) }
            watchdog.starting(display)
            if let reason = stage.begin(slide, rows: rows, floating: scene.floating, closed: scene.closed, on: display) {
                watchdog.refused(display)
                runs[display] = nil
                return .plain(reason)
            }
            guard watchdog.started(display) else {
                stage.cancel(MotionReason.watchdog, on: display, fading: false)
                runs[display] = nil
                return .plain(MotionReason.watchdog)
            }
            runs[display] = slide.run
            return .covered
        }
    }

    /// Fades out whatever is still up on these displays.
    @NavigationActor func leave(_ displays: some Sequence<CGDirectDisplayID>, _ reason: String) {
        for display in displays where stage.isCovering(display) {
            stage.cancel(reason, on: display, fading: true)
            runs[display] = nil
        }
    }

    @NavigationActor func cancel(_ reason: String, on display: CGDirectDisplayID?, fading: Bool) {
        for display in display.map({ [$0] }) ?? displays where stage.isCovering(display) {
            stage.cancel(reason, on: display, fading: fading)
            runs[display] = nil
        }
    }

    /// The watchdog has hidden this overlay. Unless a new motion has covered the display since, Defi must let go of it.
    @NavigationActor func cancelExpired(_ display: CGDirectDisplayID) {
        guard !stage.isCovering(display) else { return }
        stage.cancel(MotionReason.watchdog, on: display, fading: false)
        runs[display] = nil
    }
}
