import AppKit
import Common
import Strip

// WorkspaceMenu extension: a scrolling row follows the fingers on the trackpad.
//
// Each step puts the view of the strip where the fingers have it, and an ordinary wish asks the windows to go there. So the
// shared edges, the corners and late apps are treated as always. One step for each refresh of the display. No app waits for another
// one: whoever still has to answer the last step goes to the newest place after that, and nothing waits in a line.

public enum StripPanPhase: Sendable { case began, changed, ended, cancelled }

public enum StripPanAnswer: Sendable {
    /// The row follows.
    case taken
    /// There is a row, but something else has it. After `began` it may be free a moment later: ask again if you like. Later on
    /// the rest of the gesture counts for nothing.
    case busy
    /// Only after `began`: nothing scrolls there.
    case noRow
}

@MainActor private struct RowPan {
    enum Stage {
        case held
        /// Let go. The row is on its way to the strip's `panGoal`.
        case gliding(PanGlide, since: ContinuousClock.Instant)
        /// Let go, and pictures take it to its goal. Its windows are asked to go there, and only the focus is still to come.
        case waiting
    }

    let number: Int
    let workspace: String
    let display: CGDirectDisplayID
    let ticks: RowTicks
    /// Had the focus when it began, or was about to get it.
    var focused: UInt64
    /// Had it when this one began. The end of the pan before may still be about to move the focus.
    var former: UInt64?
    var target: UInt64?
    /// When a move takes at least two frames, coalesce the tail of the target window.
    var landsEarly = false
    /// The window with the focus closed meanwhile, or left the row, and when. Whichever has it right after that got it from macOS.
    var lost: (window: UInt64, at: ContinuousClock.Instant)?
    /// The pictures of the scroll before still slide there. The row goes on from where they are seen, and they stay until its
    /// windows are there too.
    var pictures = Pictures.none
    enum Pictures {
        case none, asked, up(until: ContinuousClock.Instant)
        /// Pictures of the whole row are to come for the fingers, and no window moves before they let go.
        case wanted
        case held(Hand)
        var isForHand: Bool { switch self { case .wanted, .held: true; default: false } }
    }
    /// The row in pictures. The strip itself stands still meanwhile, so whatever lays out finds it where its windows are.
    struct Hand {
        /// Where the view of the strip was seen at first, and how far that is right of its windows in points.
        let seen: Double, shift: CGFloat
    }
    /// Timestamp of the latest report, including those received during capture.
    var reportTime: TimeInterval?
    /// The last time that `SwitchDriver.hold` was told of the fingers.
    var toldAt: ContinuousClock.Instant
    var stage = Stage.held
    /// In screens, positive towards the end of the row.
    var share = 0.0
    /// The row has gone anywhere at all.
    var hasMoved = false
    /// No sampling on pictures. A direct step also covers a failed picture
    /// request, a takeover without a shift, or a cover that has just gone.
    var needsLead = false
    var columns: [UInt32]?
    var nextLeadCheck: ContinuousClock.Instant?
    var fellBack = false
    /// Allow one correction if the early step repeats a slow window's last position.
    enum Advance { case ready, sent, repeated, corrected }
    var advance = Advance.ready
    /// A high-rate report already used the upcoming display step.
    var spent = false
    var heardAt: ContinuousClock.Instant
}

/// The last way of a row that was let go. It goes on as fast as the hand was: a row that a slow hand has left standing sets off
/// gently, and one that was thrown doesn't hold back.
struct PanGlide {
    static let time = 0.22
    /// To the goal, at the beginning.
    let distance: Double
    /// In seconds.
    let time: Double
    /// How much of the way it would go in `time` at the speed of the hand. With more than 3 it would go past the goal.
    private let push: Double

    /// `speed`: of the view, in the units of `distance` per second and in its direction.
    init(distance: Double, speed: Double) {
        self.distance = distance
        let push = distance == 0 || !speed.isFinite ? 0 : max(0, -speed * Self.time / distance)
        (time, self.push) = push > 3 ? (Self.time * 3 / push, 3) : (Self.time, push)
    }

    /// How far it is from the goal after so many seconds.
    func left(after seconds: Double) -> Double {
        let part = min(max(seconds / time, 0), 1)
        return distance * (1 - part) * (1 - part) * (1 + (2 - push) * part)
    }
}

@MainActor private var pan: RowPan?
@MainActor private var lastPan = 0
/// Pans that have been let go and whose window still has to get the focus. The app in front may take its time, and a new pan may
/// have begun by then: it counts on that focus.
@MainActor private var focusing: Set<Int> = []

private enum PanLimit {
    /// Its windows get this long to be below the pictures.
    static let cover: Duration = .milliseconds(250)
    /// After a window with the focus is gone, macOS says this long which one has it now.
    static let heir: Duration = .milliseconds(300)
    /// The end of a gesture can get lost.
    static let silence: Duration = .seconds(10)
    /// The same while pictures hide what somebody might want to click or type into.
    static let quiet: Duration = .milliseconds(1500)
    /// So often the owner hears that the fingers are still there.
    static let tell: Duration = .seconds(3)
    /// Points per second from which on it is a swipe.
    static let swipe: CGFloat = 250
    /// The row goes on for this many seconds.
    static let throwing: CGFloat = 0.15
}

/// How many pictures a second the display shows. Tests say it themselves.
@MainActor var picturesPerSecond: (CGDirectDisplayID) -> Int = { display in
    NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }?.maximumFramesPerSecond ?? 60
}

/// Whether the fingers move pictures of the row instead of its windows, with the slide or the soft style and Screen Recording. On unless
/// `defaults write local.cliecy.WorkspaceMenu swipesPictures -bool NO` was set when the app started.
@MainActor var swipesPictures = UserDefaults.standard.object(forKey: "swipesPictures") as? Bool ?? true { didSet { SwitchMotion.swipesChanged() } }

/// A gesture of the trackpad moves the row, and somebody listens to it. Without one the soft style takes no picture.
@MainActor var rowGestureIsOn = false { didSet { if rowGestureIsOn != oldValue { SwitchMotion.swipesChanged() } } }
@MainActor public func workspaceMenuSetRowGesture(_ isOn: Bool) { rowGestureIsOn = isOn }

/// Three fingers have come down and may be about to move the row there. Pictures that are too old are taken again.
@MainActor public func workspaceMenuFingersDown(at pointer: CGPoint) {
    guard swipesPictures, TrayMenuModel.shared.isEnabled, pointer.x.isFinite, pointer.y.isFinite, !globalUnsortedMonitorInfos.isEmpty else { return }
    let monitor = Point(x: pointer.x, y: pointer.y).monitorApproximation
    if monitor.visibleWorkspace.scrolls { SwitchDriver.shared.freshen(monitor.displayID) }
}

/// Why a swipe came to nothing, for the switch log. No names and no titles. Tests listen themselves.
@MainActor var notesSwipe: (String) -> Void = { SwitchLog.shared?.note("swipe: \($0)") }

/// The same from the app, for a swipe that it didn't pass on.
@MainActor public func workspaceMenuNoteSwipe(_ text: String) { notesSwipe(text) }

/// The display whose row is in the hand or on its way after that. Its windows are written one step after the other.
@MainActor func pannedDisplay() -> CGDirectDisplayID? { pan?.display }

/// The same while no pictures hide its windows. Until then, and when the last way goes to pictures, it is an ordinary scroll.
@MainActor func bareDisplay() -> CGDirectDisplayID? {
    guard let pan, case .none = pan.pictures else { return nil }
    if case .waiting = pan.stage { return nil }
    return pan.display
}

/// Whether the view of this strip still belongs to the fingers. Not once somebody has changed the focus or the workspace.
@MainActor func keepsPan(_ strip: inout ColumnStrip, _ workspace: Workspace) -> Bool {
    guard let now = pan, now.workspace == workspace.name else { return false }
    if workspace.workspaceMonitorInfo.displayID != now.display { drop(); return false }
    if let window = strip.focusedWindow, ![now.focused, now.former, now.target].contains(window) {
        let time = EngineTime.current.now()
        if now.lost == nil, !strip.contains(now.focused) { pan!.lost = (now.focused, time) }
        if let lost = pan!.lost, time < lost.at + PanLimit.heir {
            pan!.focused = window
            strip.rehomePan()
        }
    }
    let pan = pan!
    let isOurs = strip.focusedWindow.map { $0 == pan.focused || $0 == pan.former || $0 == pan.target } ?? false
        && workspace.isVisible && currentlyManipulatedWithMouseWindowId == nil && TrayMenuModel.shared.isEnabled
    if !isOurs { drop() }
    return isOurs
}

@MainActor private func drop() {
    guard let last = pan else { return }
    noteStill()
    last.ticks.stop()
    pan = nil
    guard case .held = last.stage, last.pictures.isForHand else { return }
    // Somebody else has the row now. This can be in the middle of a wish, and whatever that one changes ends the hold as well
    unsafe EngineTime.soon { if pan?.display != last.display { SwitchDriver.shared.letGo(last.display) } }
}

/// The pan is over, and the row has not moved at all.
@MainActor private func noteStill() {
    guard let pan, !pan.hasMoved else { return }
    let strip = strips[pan.workspace]?.strip, stage = switch pan.stage { case .held: "held"; case .gliding: "gliding"; case .waiting: "waiting" }
    let pictures = switch pan.pictures { case .none: "none"; case .asked: "asked"; case .up: "up"; case .wanted: "wanted"; case .held: "held" }
    notesSwipe("ended without a step, \(stage), fingers \(Int((pan.share * 1000).rounded())) of 1000, view \(strip.map { Int(($0.offset * 1000).rounded()) } ?? -1), "
        + "goal \(strip?.panGoal.map { Int(($0 * 1000).rounded()) }.map(String.init) ?? "-"), panned \(strip?.isPanned == true), pictures \(pictures), "
        + "command \(FocusTurn.isAnyInBody), focus to come \(focusing.count)")
}

/// A native tab takes over the place of another one of its window.
@MainActor func renameInPan(_ old: UInt64, _ new: UInt64) {
    if pan?.focused == old { pan!.focused = new }
    if pan?.former == old { pan!.former = new }
    if pan?.target == old { pan!.target = new }
    if pan?.lost?.window == old { (pan!.focused, pan!.lost) = (new, nil) }
}

/// A pause, the lock screen or the end of the app: the row is where it was before, or where it was going, without another step.
/// Whoever calls this lays out.
@MainActor func interruptPan() {
    RowGlides.shared.end()
    guard let last = pan else { return }
    drop()
    guard var strip = strips[last.workspace]?.strip, strip.isPanned else { return }
    if strip.panGoal == nil { strip.returnPan() }
    strip.endPan()
    strips[last.workspace]?.strip = strip
}

/// `translation`: points since `began`, positive for fingers that go to the right; the row goes with them. `velocity`: points per
/// second now. `time`: when the fingers were there, in seconds since the Mac started. `pointer` is a point as in `CGEvent.location`, from the top left.
@MainActor @discardableResult
public func workspaceMenuStripPan(
    _ phase: StripPanPhase, translation: CGFloat, velocity: CGFloat, at pointer: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime,
) -> StripPanAnswer {
    guard translation.isFinite, velocity.isFinite else { return .busy }
    if phase == .began { return begin(at: pointer) }
    guard let now = pan, case .held = now.stage else { return .busy } // Also what comes after the end
    guard let workspace = Workspace.all.first(where: { $0.name == now.workspace }), workspace.isVisible, workspace.workspaceMonitorInfo.displayID == now.display,
          workspace.scrolls, strips[now.workspace]?.strip.isPanned == true, let unit = unit(of: workspace)
    else {
        letGo()
        return .busy
    }
    pan!.heardAt = EngineTime.current.now()
    pan!.share = -translation / unit
    pan!.reportTime = time
    switch phase {
        case .began, .changed:
            if case .held(let hand) = now.pictures { move(hand, workspace, at: time) }
            else {
                scheduleStep()
                // Allow 20% jitter around one report per refresh. With faster
                // input the display takes the first step, then the first report
                // in each interval can spend the next step ahead of time.
                if now.advance == .repeated, !FocusTurn.isAnyInBody {
                    pan!.advance = .corrected
                    _ = step(at: pan!.heardAt)
                } else if now.needsLead, now.advance == .ready, !FocusTurn.isAnyInBody, case .none = now.pictures {
                    let highRate = pan!.heardAt - now.heardAt < now.ticks.frame * 4 / 5
                    if highRate && !now.hasMoved { return .taken }
                    pan!.advance = .sent
                    let moved = step(at: pan!.heardAt)
                    if pan?.number == now.number { pan?.spent = highRate && moved }
                }
            }
        case .ended where abs(translation) >= 3 || abs(velocity) >= PanLimit.swipe:
            let isSwipe = abs(velocity) >= PanLimit.swipe && translation * velocity > 0
            end(at: -(translation + velocity * PanLimit.throwing) / unit, towards: isSwipe ? (velocity < 0 ? 1 : -1) : 0, speed: -velocity / unit)
        case .ended, .cancelled: goHome()
    }
    return .taken
}

/// The points of one screen of the strip.
@MainActor private func unit(of workspace: Workspace) -> CGFloat? {
    let screen = workspace.stripScreen, unit = screen.area.width + CGFloat(screen.columnGap)
    return unit > 0 ? unit : nil
}

@MainActor private func begin(at pointer: CGPoint) -> StripPanAnswer {
    let driver = SwitchDriver.shared
    guard TrayMenuModel.shared.isEnabled, pointer.x.isFinite, pointer.y.isFinite, !globalUnsortedMonitorInfos.isEmpty else { return refused("paused, or no display") }
    let monitor = Point(x: pointer.x, y: pointer.y).monitorApproximation, workspace = monitor.visibleWorkspace, display = monitor.displayID
    guard workspace.scrolls, !workspace.rootTilingContainer.allLeafWindowsRecursive.isEmpty else {
        noteOnce("no row under the pointer, on display \(display)")
        return .noRow
    }
    if isLeftMouseButtonDown { return refused("the left button is down") }
    if currentlyManipulatedWithMouseWindowId != nil { return refused("a window counts as in the hand, and the button is up") }
    guard driver.mayPan(display) else { return refused("the display is busy: \(driver.whyNoPan(display))") }
    guard let kept = strips[workspace.name], kept.isCurrent, !kept.isWaiting else { return refused("the row is not in line with its windows") }
    // The last one may still be on its way. The new one goes on from there, and from the window that was to get the focus
    if pan?.workspace != workspace.name || !kept.strip.isPanned { letGo() }
    guard var strip = strips[workspace.name]?.strip, !strip.isEmpty else { return refused("the row is empty") }
    strip.beginPan(at: RowGlides.shared.take(display).map { strip.offset - $0 })
    guard let focused = strip.panWindow else { return refused("no window of the row has the focus") }
    strips[workspace.name]?.strip = strip
    lastPan += 1
    let now = EngineTime.current.now(), number = lastPan
    let ticks = RowTicks(display) { time in
        guard pan?.number == number else { return false }
        pan!.advance = .ready
        // Never defer the glide or focus hand-off. If input stops, the
        // following refresh still picks up the last coalesced report.
        if pan!.spent, case .held = pan!.stage {
            pan!.spent = false
            return true
        }
        return step(at: time)
    }
    if case .held = pan?.stage { noteStill() } // Let go, it is only caught again
    pan?.ticks.stop()
    pan = RowPan(number: number, workspace: workspace.name, display: display, ticks: ticks, focused: focused, former: strip.focusedWindow, toldAt: now, heardAt: now)
    if swipesPictures, driver.hold(display, isScroll: true) {
        pan!.pictures = .wanted
        ticks.run()
    } else if driver.hasRowPictures(display) {
        takeOver(number)
    } else {
        checkLead(workspace, at: now)
    }
    Task.startUnstructured { @MainActor in
        while let it = pan, it.number == number, case .held = it.stage {
            let limit = it.pictures.isForHand ? PanLimit.quiet : PanLimit.silence
            if EngineTime.current.now() >= it.heardAt + limit { return end(at: it.share, towards: 0) }
            await EngineTime.current.sleep(it.heardAt + limit)
            if Task.isCancelled { return }
        }
    }
    return .taken
}

@MainActor private func refused(_ reason: String) -> StripPanAnswer {
    noteOnce("not taken: \(reason)")
    return .busy
}

/// The fingers ask again at every step, and the same reason is told once.
@MainActor private func noteOnce(_ reason: String) {
    let now = EngineTime.current.now()
    if lastRefusal.map({ $0.reason != reason || now - $0.at > .milliseconds(300) }) ?? true { notesSwipe(reason) }
    lastRefusal = (reason, now)
}
@MainActor private var lastRefusal: (reason: String, at: ContinuousClock.Instant)?

/// Takes the row out of the hands of the pictures.
@MainActor private func takeOver(_ number: Int) {
    guard let display = pan?.display else { return }
    pan!.pictures = .asked
    Task.startUnstructured { @MainActor in
        let shift = await SwitchDriver.shared.pictureShift(on: display)
        guard let now = pan, now.number == number else { return }
        guard case .held = now.stage, var strip = strips[now.workspace]?.strip, strip.isPanned, let shift,
              let unit = Workspace.all.first(where: { $0.name == now.workspace }).flatMap(unit)
        else { return pan!.pictures = .none }
        strip.beginPan(at: strip.offset - shift / unit)
        strips[now.workspace]?.strip = strip
        pan!.pictures = .up(until: EngineTime.current.now() + PanLimit.cover)
        SwitchDriver.shared.wish(isCommand: false)
        scheduleStep()
    }
}

// MARK: Pictures in the hand

/// Whether the pictures have the row, or are about to.
@MainActor private func stepPictures(_ now: RowPan) -> Bool {
    let driver = SwitchDriver.shared, time = EngineTime.current.now()
    guard driver.isHeld(now.display) else {
        if case .held = now.pictures {
            letGo() // Something else has ended it: a lock, a click, another Space
            return true
        }
        pan!.fellBack = true
        pan!.pictures = .none // There are none, so its windows move themselves
        return false
    }
    if time >= now.toldAt + PanLimit.tell {
        pan!.toldAt = time
        _ = driver.hold(now.display, isScroll: true)
    }
    if case .wanted = now.pictures { rowPicturesReady(on: now.display) }
    return true
}

/// The picture starts at the captured view. Reports are relative to the
/// beginning of the gesture, even if the fingers stopped before capture.
@MainActor func rowPicturesReady(on display: UInt32) {
    guard let now = pan, now.display == display, case .held = now.stage, case .wanted = now.pictures,
          let shift = SwitchDriver.shared.heldShift(display), let strip = strips[now.workspace]?.strip, strip.isPanned,
          let workspace = Workspace.all.first(where: { $0.name == now.workspace }), workspace.isVisible,
          workspace.workspaceMonitorInfo.displayID == display, let unit = unit(of: workspace) else { return }
    let hand = RowPan.Hand(seen: strip.offset - shift / unit, shift: shift)
    pan!.pictures = .held(hand)
    if let time = now.reportTime { move(hand, workspace, at: time) }
}

/// Where the fingers have the view, and how far right of its windows that is.
@MainActor private func place(_ hand: RowPan.Hand, _ share: Double, _ workspace: Workspace) -> (offset: Double, shift: CGFloat)? {
    guard let strip = strips[workspace.name]?.strip, let unit = unit(of: workspace) else { return nil }
    var copy = strip
    copy.beginPan(at: hand.seen)
    guard let wanted = copy.offset(pannedBy: share) else { return nil }
    copy.movePan(to: wanted)
    return (copy.offset, (strip.offset - copy.offset) * unit)
}

@MainActor private func move(_ hand: RowPan.Hand, _ workspace: Workspace, at time: TimeInterval) {
    guard let now = pan, let place = place(hand, now.share, workspace) else { return }
    if abs(place.shift - hand.shift) >= 0.5 { pan!.hasMoved = true }
    SwitchDriver.shared.travel(place.shift - hand.shift, on: now.display, at: time)
}

/// The strip is where the fingers have left its pictures. Right before it goes to a place, in the same turn as the wish for that.
/// `speed`: of the hand, in screens per second. Beyond the ends of the row it is slower than they are.
@MainActor private func takePictures(speed: Double) {
    guard let now = pan, now.pictures.isForHand else { return }
    pan!.pictures = .none
    var way: CGFloat = 0
    if case .held(let hand) = now.pictures, let workspace = Workspace.all.first(where: { $0.name == now.workspace }), let unit = unit(of: workspace),
       let here = place(hand, now.share, workspace), let next = place(hand, now.share + speed * 0.01, workspace)
    {
        way = (next.shift - here.shift) / 0.01
        strips[now.workspace]?.strip.beginPan(at: hand.seen)
        strips[now.workspace]?.strip.movePan(to: here.offset)
    }
    SwitchDriver.shared.throwing(now.display, way)
    SwitchDriver.shared.releases(now.display)
}

// MARK: Letting go

/// `speed`: of the hand, in screens per second.
@MainActor private func end(at share: Double, towards: Int, speed: Double = 0) {
    takePictures(speed: speed)
    guard let now = pan, let window = strips[now.workspace]?.strip.releasePan(at: share, towards: towards) else { return goHome() }
    let number = now.number
    pan!.target = window
    if !SwitchDriver.shared.goesOnPictures(now.display), let target = Window.get(byId: OpaqueWindowId(window)) {
        pan!.landsEarly = SwitchDriver.shared.needsPanLead(target, frame: now.ticks.frame * 2)
    }
    focusing.insert(number)
    glide(speed)
    OrderPlace.run {
        if let token: RunSessionGuard = .isServerEnabled { try? await runLightSession(.menuBarButton, token) {
            // A newer pan that began meanwhile counts on it too. Anything else that got the focus keeps it
            guard let now = pan, now.number == number && now.target == window || now.focused == window, strips[now.workspace]?.strip.isPanned == true,
                  let it = Window.get(byId: OpaqueWindowId(window)), it.nodeWorkspace?.name == now.workspace, it.nodeWorkspace?.isVisible == true
            else { return }
            _ = it.focusWindow()
            focusing.remove(number)
            if focusing.isEmpty, case .waiting = now.stage { drop() } // The layout after this shows it at its place
        } }
        focusing.remove(number) // Also if there was no session, or somebody else has the focus
        if focusing.isEmpty, let now = pan, case .waiting = now.stage { letGo() }
    }
}

@MainActor private func goHome() {
    takePictures(speed: 0)
    guard let now = pan, strips[now.workspace] != nil else { return drop() }
    strips[now.workspace]?.strip.returnPan()
    if SwitchDriver.shared.goesOnPictures(now.display), focusing.isEmpty {
        guard now.fellBack else { return letGo() }
        // A replacement begins in the same turn as the cancellation. Let it
        // take the current offset before a new cover can send the row home.
        pan!.stage = .waiting
        unsafe EngineTime.soon { if pan?.number == now.number { letGo() } }
    } else { glide() }
}

@MainActor private func glide(_ speed: Double = 0) {
    guard let now = pan, let strip = strips[now.workspace]?.strip, let goal = strip.panGoal else { return letGo() }
    if SwitchDriver.shared.goesOnPictures(now.display) {
        // At once, and not only with the layout after the focus: until then the row would stand still under a hand that has just thrown it
        var strip = strip
        strip.movePan(to: goal)
        strips[now.workspace]?.strip = strip
        pan!.stage = .waiting
        pan!.hasMoved = true
        if !FocusTurn.isAnyInBody { SwitchDriver.shared.wish(isCommand: false) } // It ends with a layout
        return
    }
    pan!.stage = .gliding(PanGlide(distance: strip.offset - goal, speed: speed), since: EngineTime.current.now())
    scheduleStep()
}

/// The usual rules have the row again.
@MainActor private func letGo() {
    takePictures(speed: 0)
    guard let last = pan else { return }
    drop()
    guard strips[last.workspace]?.strip.isPanned == true else { return }
    strips[last.workspace]?.strip.endPan()
    if mouseLocation.monitorApproximation.displayID == last.display { pointerIsOverSomethingNew() }
    if FocusTurn.isAnyInBody { return } // It ends with a layout
    SwitchDriver.shared.wish(isCommand: false)
}

/// A slow target cannot show each of the last two steps. In the second
/// half of a glide, use its known landing if those steps already round to
/// it. Other windows and cancelled gestures keep the original glide.
@MainActor func panLanding(_ workspace: Workspace, strip: ColumnStrip, unit: Double) -> StripLag {
    var lag = StripLag()
    guard let now = pan, now.workspace == workspace.name, now.landsEarly,
          case .gliding(let glide, let since) = now.stage, let target = now.target, let goal = strip.panGoal,
          abs(strip.offset - goal) * unit >= 0.5 else { return lag }
    let elapsed = (EngineTime.current.now() - since) / .seconds(1)
    if elapsed >= glide.time / 2, abs(glide.left(after: elapsed + 2 * (now.ticks.frame / .seconds(1)))) * unit < 0.5 {
        lag.shifts[target] = strip.offset - goal
    }
    return lag
}

/// The next real report can replace a redundant move before it goes out.
/// Without a report the normal write proceeds, including its flag check.
@MainActor func noteRepeatedPanMove(_ writer: AppWriter, _ window: Window) {
    guard let now = pan, now.advance == .sent, case .held = now.stage,
          writer.repeatsPosition(window.number), window.nodeWorkspace?.name == now.workspace else { return }
    pan!.advance = .repeated
}

/// A fast app can slow down, or have too few replies when the pan starts.
/// Recheck only on active steps, at most once per writer turn budget.
@MainActor private func checkLead(_ workspace: Workspace, at time: ContinuousClock.Instant) {
    guard let now = pan, !now.needsLead, now.nextLeadCheck.map({ time >= $0 }) ?? true else { return }
    let driver = SwitchDriver.shared
    let columns = now.columns ?? driver.panColumns(workspace)
    pan!.columns = columns
    pan!.needsLead = driver.needsPanLead(columns, frame: now.ticks.frame)
    pan!.nextLeadCheck = time + AppWriter.longestTurn
}

// MARK: Steps

@MainActor private func scheduleStep() { pan?.ticks.run() }

/// Whether there was something to do, or will be.
@MainActor private func step(at time: ContinuousClock.Instant) -> Bool {
    guard let now = pan else { return false }
    if FocusTurn.isAnyInBody { return true }
    switch now.pictures {
        case .none: break
        case .asked: return true
        case .wanted, .held: if stepPictures(now) { return true }
        case .up(let until):
            if case .held = now.stage, SwitchDriver.shared.isRowCovered(now.display), time < until { return true }
            pan!.pictures = .none
    }
    guard let workspace = Workspace.all.first(where: { $0.name == now.workspace }), workspace.scrolls, var strip = strips[now.workspace]?.strip, strip.isPanned,
          let unit = unit(of: workspace)
    else {
        letGo()
        return false
    }
    var isOver = false
    let wanted: Double?
    switch now.stage {
        case .held:
            checkLead(workspace, at: time)
            wanted = strip.offset(pannedBy: now.share)
        case .waiting: return false
        case .gliding(let glide, let since):
            let seconds = (time - since) / .seconds(1)
            wanted = strip.panGoal.map { $0 + glide.left(after: seconds) }
            isOver = seconds >= glide.time
    }
    guard let wanted else {
        letGo()
        return false
    }
    let offset = isOver ? wanted : (wanted * unit).rounded() / unit // Whole points, or the gaps would tremble
    let before = strip.offset
    strip.movePan(to: offset)
    strips[now.workspace]?.strip = strip
    let hasMoved = abs(strip.offset - before) * unit >= 0.5
    if hasMoved {
        pan!.hasMoved = true
        SwitchDriver.shared.wish(isCommand: false)
    }
    guard let after = pan, after.number == now.number else { return false }
    if isOver, focusing.isEmpty {
        letGo()
        return false
    }
    if case .gliding = after.stage { return true }
    return hasMoved
}

/// For tests.
@MainActor func resetPanForTests() {
    drop()
    focusing = []
    lastRefusal = nil
}
