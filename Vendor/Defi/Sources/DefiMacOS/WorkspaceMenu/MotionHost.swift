import CoreGraphics
import DefiModel
import Foundation
import OSLog
import QuartzCore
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

    enum SystemEvent: Sendable { case displays, settings, space, lock, unlock, sessionLeft, sessionBack, sleep, wake, quit }

    private nonisolated let stage: any MotionStage
    private nonisolated let clock: MotionClock
    /// Set once in `init`; it needs `self` for its reports.
    private nonisolated let watchdog: MotionWatchdog
    private nonisolated let runner: MotionRunner
    private nonisolated let relay: Relay
    private static let logger = Logger(subsystem: "local.cliecy.WorkspaceMenu", category: "motion")

    private var pending: [MotionStart] = []
    /// What the fingers hold, and the number of the hold.
    private var holds: [CGDirectDisplayID: UInt64] = [:]
    private var lastHold: UInt64 = 0
    private var heart: Timer?
    private var fullscreen: Set<CGDirectDisplayID> = []
    private var away: Set<Away> = []
    private var observing = false
    private var running = false
    private var travelling = false
    private var obstacle: String?
    /// The last known answer about the Screen Recording permission. Nil: not known yet, which counts as no.
    private var permitted: Bool?
    private var askedAt: ContinuousClock.Instant?
    private var asking = false
    /// Something happened while the question was on its way: its answer may be older than that.
    private var askAgain = false
    /// The displays at the last change that counted.
    private var displays: [MotionDisplay] = []
    /// The wallpaper pictures may show the Space before the last change, or the slide between the two.
    private var wallpaperIsOld = false
    private var spaceChanges = 0
    /// The windows as last told, for the moment motion can run again: its pictures are gone by then.
    private var noted: [MotionWindow] = []
    private var notesAll = true
    private var covered = 0
    private var plain: [String: Int] = [:]
    private var watchdogs = 0

    private enum Away { case locked, session, asleep, quitting }

    public var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled, !observing { observing = true; stage.observe(self) }
            if enabled { displays = stage.displays }
            if !enabled { noted = []; cancel(MotionReason.off, on: nil, fading: false) }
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
        // Up already, and with the row anywhere. Taken away now it would jump, so nothing but a real end refuses these.
        let isHeld = !plans.isEmpty && plans.keys.allSatisfy { holds[$0] != nil && stage.isCovering($0) }
        for display in plans.keys {
            endHold(display)
            if isHeld, standstill == nil, !fullscreen.contains(display) { continue }
            if let reason = standstill ?? (wallpaperIsOld ? MotionReason.wallpaper : nil) {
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
            answers = await start(plans, refused: refused, in: scene, deadline: isHeld ? clock.now() + .seconds(1) : deadline)
        }
        count(answers)
        if answers.values.contains(.covered) {
            travelling = true
            // Should it have stopped before this line, after the engine has its answer.
            DispatchQueue.main.async { self.settle() }
        }
        return answers
    }

    // MARK: - In the hand

    public func hold(_ plan: MotionPlan, in scene: MotionScene, deadline: ContinuousClock.Instant) async -> CGFloat? {
        update()
        let display = plan.display
        let refused: String? = if let reason = standstill ?? (wallpaperIsOld ? MotionReason.wallpaper : nil) {
            reason
        } else if fullscreen.contains(display) {
            MotionReason.fullscreen
        } else if holds[display] != nil {
            MotionReason.held
        } else if !stage.findOverlay(display) {
            MotionReason.display
        } else {
            nil
        }
        if let refused {
            count([display: .plain(refused)])
            return nil
        }
        lastHold += 1
        let number = lastHold, start = MotionStart(deadline: deadline), clock = clock, runner = runner
        holds[display] = number
        pending.append(start)
        defer { pending.removeAll { $0 === start } }
        let answer: Result<CGFloat, MotionPlain> = await withCheckedContinuation { continuation in
            clock.at(deadline) {
                if start.expire() { continuation.resume(returning: .failure(MotionPlain(reason: MotionReason.late))) }
            }
            NavigationActor.enqueue {
                switch start.claim(now: clock.now()) {
                case .won(let dropped):
                    continuation.resume(returning: dropped(display).map { .failure(MotionPlain(reason: $0)) } ?? runner.hold(plan, number, in: scene))
                case .late: continuation.resume(returning: .failure(MotionPlain(reason: MotionReason.late)))
                case .tooLate: break
                }
            }
        }
        switch answer {
        case .success(let shift):
            count([display: .covered])
            travelling = true
            // Ended while the answer was on its way: whatever did that has taken the pictures away behind this one.
            guard holds[display] == number else { return nil }
            keepAlive()
            return shift
        case .failure(let plain):
            count([display: .plain(plain.reason)])
            if holds[display] == number { endHold(display) }
            return nil
        }
    }

    public func travel(_ points: CGFloat, on display: CGDirectDisplayID, at time: TimeInterval) {
        if let number = holds[display] { stage.travel(points, number: number, at: time) }
    }

    public func letGo(_ display: CGDirectDisplayID, velocity: CGFloat) {
        let runner = runner
        NavigationActor.enqueue { runner.throwing(display, velocity) }
    }

    public func freshen(_ windows: [MotionWindow]) {
        guard running, standstill == nil, !stage.isMoving else { return }
        let input = CACurrentMediaTime() - stage.secondsSinceInput
        let missing = windows.filter { stage.pictureTakenAt($0.id) == nil }
        let old = windows.filter { window in stage.pictureTakenAt(window.id).map { $0 < input } ?? false }
        // Without one a window would be gone while the fingers move the row, so those come first
        let due = missing.prefix(6) + old.prefix(max(3 - missing.count, 0))
        if !due.isEmpty { stage.capture(Array(due)) }
    }

    private func endHold(_ display: CGDirectDisplayID) {
        holds[display] = nil
        if holds.isEmpty { heart?.invalidate(); heart = nil }
    }

    /// Tells the watchdog that the main thread, which moves the row, still runs.
    private func keepAlive() {
        guard heart == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        RunLoop.main.add(timer, forMode: .common)
        heart = timer
    }

    func beat() { for display in holds.keys { watchdog.beat(display) } }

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
        for display in display.map({ [$0] }) ?? Array(holds.keys) { endHold(display) }
        let runner = runner
        NavigationActor.enqueue { runner.cancel(reason, on: display, fading: fading) }
    }

    public func land(_ display: CGDirectDisplayID) {
        let runner = runner, clock = clock
        NavigationActor.enqueue { runner.land(display, clock) }
    }

    public func restack(_ scene: MotionScene) {
        let stage = stage
        NavigationActor.enqueue { stage.restack(scene.order) }
    }

    public func shift(on display: CGDirectDisplayID) async -> CGFloat? {
        guard isCovered(display) else { return nil }
        let stage = stage
        return await withCheckedContinuation { answer in
            NavigationActor.enqueue { answer.resume(returning: stage.isCovering(display) ? stage.shift(on: display) : nil) }
        }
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
                self.endHold(display)
                self.watchdogs += 1
                Self.logger.error("watchdog")
                self.onLifted?(display)
            }
        }
    }

    // MARK: - State

    public var standstill: String? {
        if away.contains(.quitting) { return MotionReason.quitting }
        if !enabled { return MotionReason.off }
        if away.contains(.locked) || away.contains(.session) { return MotionReason.locked }
        if let obstacle { return obstacle }
        if permitted != true { return MotionReason.permission }
        return away.contains(.asleep) ? MotionReason.asleep : nil
    }

    /// Turns Defi on or off to match. Whatever makes every answer plain also ends the captures and drops the pictures,
    /// except sleep, after which they are still good.
    private func update(readAgain: Bool = false) {
        if enabled {
            obstacle = stage.obstacle()
            askPermission(readAgain)
        }
        let reason = standstill
        let run = reason == nil || reason == MotionReason.asleep
        guard run != running else { return }
        running = run
        if !run, let reason { cancel(reason, on: nil, fading: false) }
        stage.setRunning(run)
        // Defi turns on by way of its queue and the main thread, and takes no pictures before that.
        guard run else { return }
        NavigationActor.enqueue { DispatchQueue.main.async { self.noteAgain() } }
    }

    private func noteAgain() {
        if running, !noted.isEmpty { stage.noteWindows(noted, isAll: notesAll) }
    }

    /// Asking the system can take 10 to 30 ms, so nobody waits for it: the answer counts from the next motion on.
    private func askPermission(_ now: Bool) {
        guard !asking else { askAgain = askAgain || now; return }
        let time = clock.now(), pause: Duration = permitted == true ? .seconds(1) : .seconds(5)
        guard now || askedAt.map({ time >= $0 + pause }) ?? true else { return }
        asking = true
        askedAt = time
        stage.askPermission { [weak self] granted in self?.permissionIs(granted) }
    }

    private func permissionIs(_ granted: Bool) {
        asking = false
        if askAgain {
            askAgain = false
            askPermission(true)
        } else {
            permitted = granted
            update()
        }
    }

    func system(_ event: SystemEvent) {
        switch event {
        case .displays: displaysChanged()
        case .settings: update(readAgain: true)
        case .space: spaceChanged()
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
        if kind == .asleep, wallpaperIsOld { spaceChanged() }
        update(readAgain: true)
    }

    /// The notice does not say on which display. Defi waits 1 s here as well, so that the new picture shows
    /// the desktop and nothing in between.
    private func spaceChanged() {
        wallpaperIsOld = true
        spaceChanges += 1
        let change = spaceChanges
        clock.at(clock.now() + .seconds(1)) { [weak self] in
            DispatchQueue.main.async { self?.spaceSettled(change) }
        }
    }

    private func spaceSettled(_ change: Int) {
        // A picture taken of a sleeping display would be black. Waking starts the wait again.
        guard change == spaceChanges, !away.contains(.asleep) else { return }
        // From here on the missing picture itself keeps the answers plain, until the new one is there.
        if running { stage.renewWallpapers() }
        wallpaperIsOld = false
    }

    public func displaysChanged() {
        let now = stage.displays
        // macOS also sends this notice for each step of an HDR display's brightness.
        guard now != displays else { return update(readAgain: true) }
        displays = now
        cancel(MotionReason.displays, on: nil, fading: false)
        update(readAgain: true)
        if running { stage.refreshDisplays() }
    }

    public func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) {
        for display in displays.subtracting(fullscreen) { cancel(MotionReason.fullscreen, on: display, fading: false) }
        fullscreen = displays
        stage.setFullscreenDisplays(displays)
    }

    public func noteWindows(_ windows: [MotionWindow], isAll: Bool = true) {
        if enabled { (noted, notesAll) = (windows, isAll) }
        update()
        if running { stage.noteWindows(windows, isAll: isAll) }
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
    /// Counts the starts and the landings of each display, so that a newer one ends the wait of an older one.
    @NavigationActor private var landings: [CGDirectDisplayID: Int] = [:]
    @NavigationActor private var managedBefore: Set<CGWindowID> = []
    @NavigationActor private var tracked: Set<CGWindowID> = []
    /// How fast the row leaves the hand, for the start that follows.
    @NavigationActor private var velocities: [CGDirectDisplayID: CGFloat] = [:]
    /// Closed windows that macOS still lists, because it is animating them out.
    @NavigationActor private var gone: Set<CGWindowID> = []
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
        let managed = plans.values.reduce(scene.managed.union(scene.hideAtOnce)) { $0.union($1.windows.map(\.id)) }
        gone.formUnion(tracked.subtracting(managed))
        gone.subtract(managed)
        if !scene.onScreen.isEmpty { gone.formIntersection(scene.onScreen.map(\.id)) }
        tracked = managed
        var answers: [CGDirectDisplayID: MotionAnswer] = [:]
        // In a fixed order, so that two displays always start the same way.
        for (display, plan) in plans.sorted(by: { $0.key < $1.key }) {
            landings[display, default: 0] += 1
            answers[display] = begin(plan, on: display, in: scene, rows: rows, refused: refused(display))
        }
        return answers
    }

    @NavigationActor func hold(_ plan: MotionPlan, _ number: UInt64, in scene: MotionScene) -> Result<CGFloat, MotionPlain> {
        let display = plan.display
        guard let planner = stage.planner(for: display) else { return .failure(MotionPlain(reason: MotionReason.display)) }
        // The watchdog has hidden the row in the hand, and the word of that hasn't come here yet.
        if runs[display]?.isHeld == true {
            takeFromHand(display)
            stage.cancel(MotionReason.held, on: display, fading: false)
            runs[display] = nil
        }
        let isUp = stage.isCovering(display)
        // The motion that runs goes on as if nobody had asked.
        guard let (slide, row) = planner.hold(plan, in: scene, running: isUp ? runs[display] : nil) else {
            return .failure(MotionPlain(reason: MotionReason.noPictures))
        }
        landings[display, default: 0] += 1
        velocities[display] = nil
        _ = known.withLock { $0.insert(display) }
        watchdog.starting(display)
        let answer = stage.hold(slide, row: row, rows: scene.onScreen, floating: scene.floating, number: number, on: display)
        guard case .success = answer else {
            watchdog.refused(display)
            runs[display] = nil
            return answer
        }
        runs[display] = slide.run
        guard watchdog.started(display) else {
            cancel(MotionReason.watchdog, on: display, fading: false)
            return .failure(MotionPlain(reason: MotionReason.watchdog))
        }
        watchdog.holds(display)
        return answer
    }

    @NavigationActor func throwing(_ display: CGDirectDisplayID, _ velocity: CGFloat) {
        if runs[display]?.isHeld == true { velocities[display] = velocity }
    }

    /// First of all in every start and every end: while the fingers have it, nothing else moves the row, and it cannot land.
    @NavigationActor private func takeFromHand(_ display: CGDirectDisplayID) {
        guard runs[display]?.isHeld == true else { return }
        stage.letGo(display, velocity: velocities.removeValue(forKey: display) ?? 0)
    }

    @NavigationActor private func begin(_ plan: MotionPlan, on display: CGDirectDisplayID, in scene: MotionScene,
        rows: [MotionScene.Row], refused: String?) -> MotionAnswer {
        func answerPlain(_ reason: String) -> MotionAnswer {
            // The windows are about to move without a cover: the old one must not stay over them.
            leave([display], reason)
            return .plain(reason)
        }
        takeFromHand(display)
        if let refused { return answerPlain(refused) }
        guard let planner = stage.planner(for: display) else { return answerPlain(MotionReason.display) }
        let running = stage.isCovering(display) ? runs[display] : nil

        switch planner.plan(plan, in: scene, running: running) {
        case .running:
            stage.restack(scene.order)
            return .covered
        case .plain(let reason):
            return answerPlain(reason)
        case .slide(let slide):
            _ = known.withLock { $0.insert(display) }
            watchdog.starting(display)
            // The closing picture belongs into a layout that closes the gap. Over a workspace that slides away
            // the window would flash up once more.
            let isWorkspace = if case .workspace = plan.kind { true } else { false }
            if let reason = stage.begin(slide, rows: isWorkspace ? scene.onScreen : rows, floating: scene.floating,
                closed: isWorkspace ? scene.closed.union(gone) : scene.closed, on: display) {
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

    /// Defi ends a motion by itself within 50 ms after the pictures stop, unless a window is not where it was asked to be.
    static let grace: Duration = .milliseconds(60)

    @NavigationActor func land(_ display: CGDirectDisplayID, _ clock: MotionClock) {
        landings[display, default: 0] += 1
        land(display, landings[display]!, stillSince: nil, clock)
    }

    @NavigationActor private func land(_ display: CGDirectDisplayID, _ number: Int, stillSince: ContinuousClock.Instant?,
        _ clock: MotionClock) {
        guard landings[display] == number, stage.isCovering(display) else { return }
        let now = clock.now(), since = stage.isMoving(display) ? nil : stillSince ?? now
        if let since, now >= since + Self.grace { return leave([display], MotionReason.landed) }
        clock.at(now + .milliseconds(15)) {
            NavigationActor.enqueue { self.land(display, number, stillSince: since, clock) }
        }
    }

    /// Fades out whatever is still up on these displays.
    @NavigationActor func leave(_ displays: some Sequence<CGDirectDisplayID>, _ reason: String) {
        for display in displays where stage.isCovering(display) {
            takeFromHand(display)
            stage.cancel(reason, on: display, fading: true)
            runs[display] = nil
        }
    }

    @NavigationActor func cancel(_ reason: String, on display: CGDirectDisplayID?, fading: Bool) {
        for display in display.map({ [$0] }) ?? displays where stage.isCovering(display) {
            takeFromHand(display)
            stage.cancel(reason, on: display, fading: fading)
            runs[display] = nil
        }
    }

    /// The watchdog has hidden this overlay. Unless a new motion has covered the display since, Defi must let go of it.
    @NavigationActor func cancelExpired(_ display: CGDirectDisplayID) {
        guard !stage.isCovering(display) else { return }
        takeFromHand(display)
        stage.cancel(MotionReason.watchdog, on: display, fading: false)
        runs[display] = nil
    }
}
