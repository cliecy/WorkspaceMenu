import AppKit
import Common
import Strip

// WorkspaceMenu extension: a scrolling row follows the fingers on the trackpad.
//
// Each step puts the view of the strip where the fingers have it, and an ordinary wish asks the windows to go there. So the
// shared edges, the corners and late apps are treated as always. At most one step for each picture of the display, and none
// while an app still has to answer the last one: then the next step goes to where the fingers are by that time.

public enum StripPanPhase: Sendable { case began, changed, ended, cancelled }

@MainActor private struct RowPan {
    enum Stage {
        case held
        /// Let go. The row goes to `to`, or if pictures do that, stands until the focus has changed.
        case gliding(from: Double, to: Double, since: ContinuousClock.Instant)
        case waiting
    }

    let number: Int
    let workspace: String
    let display: CGDirectDisplayID
    let frame: Duration
    /// Where the fingers took hold of it, as if there were no end to the row.
    let from: Double
    /// Where the row goes back to.
    let home: Double
    /// Had the focus when it began, or is about to get it.
    let focused: UInt64
    /// Had it when this one began. The end of the pan before may still be about to move the focus.
    let former: UInt64?
    var target: UInt64?
    var stage = Stage.held
    var wanted: Double
    var isFocusDone = false
    var goesHome = false
    var heardAt: ContinuousClock.Instant
    var steppedAt: ContinuousClock.Instant
    var isStepDue = false
}

@MainActor private var pan: RowPan?
@MainActor private var lastPan = 0

private enum PanLimit {
    /// Apps get this long to answer a step.
    static let answer: Duration = .milliseconds(100)
    static let glide: Duration = .milliseconds(220)
    /// The end of a gesture can get lost.
    static let silence: Duration = .seconds(10)
    /// Points per second from which on it is a swipe.
    static let swipe: CGFloat = 250
    /// The row goes on for this many seconds.
    static let throwing: CGFloat = 0.15
}

/// The display whose row is in the hand or on its way after that. Its windows are written one step after the other.
@MainActor func pannedDisplay() -> CGDirectDisplayID? { pan?.display }

/// Whether the view of this strip still belongs to the fingers. Not once somebody has changed the focus or the workspace.
@MainActor func keepsPan(_ strip: ColumnStrip, _ workspace: Workspace) -> Bool {
    guard let pan, pan.workspace == workspace.name else { return false }
    let isOurs = strip.focusedWindow.map { $0 == pan.focused || $0 == pan.former || $0 == pan.target } ?? false
        && workspace.isVisible && currentlyManipulatedWithMouseWindowId == nil && TrayMenuModel.shared.isEnabled
    if !isOurs { drop() }
    return isOurs
}

@MainActor private func drop() { pan = nil }

/// `translation`: points since `began`, positive for fingers that go to the right; the row goes with them. `velocity`: points per
/// second now. `pointer` is a point as in `CGEvent.location`, from the top left. False: there is no row, or something else has it.
@MainActor @discardableResult
public func workspaceMenuStripPan(_ phase: StripPanPhase, translation: CGFloat, velocity: CGFloat, at pointer: CGPoint) -> Bool {
    guard translation.isFinite, velocity.isFinite else { return false }
    if phase == .began { return begin(at: pointer) }
    guard let now = pan, case .held = now.stage else { return false } // Also what comes after the end
    guard let workspace = Workspace.all.first(where: { $0.name == now.workspace }), workspace.isVisible,
          workspace.scrolls, let strip = strips[now.workspace]?.strip, strip.isPanned
    else {
        letGo()
        return false
    }
    let screen = workspace.stripScreen, unit = screen.area.width + CGFloat(screen.columnGap)
    guard unit > 0 else { return false }
    pan!.heardAt = EngineTime.current.now()
    let raw = now.from - translation / unit
    pan!.wanted = strip.gives(raw)
    switch phase {
        case .began, .changed: scheduleStep()
        case .ended where abs(translation) >= 3 || abs(velocity) >= PanLimit.swipe:
            let isSwipe = abs(velocity) >= PanLimit.swipe && translation * velocity > 0
            let landing = raw - velocity * PanLimit.throwing / unit
            end(strip.windowAfterPan(at: landing, from: now.focused, towards: isSwipe ? (velocity < 0 ? 1 : -1) : 0), strip)
        case .ended, .cancelled: goHome()
    }
    return true
}

@MainActor private func begin(at pointer: CGPoint) -> Bool {
    let driver = SwitchDriver.shared
    guard TrayMenuModel.shared.isEnabled, pointer.x.isFinite, pointer.y.isFinite, !globalUnsortedMonitorInfos.isEmpty, currentlyManipulatedWithMouseWindowId == nil,
          !isLeftMouseButtonDown
    else { return false }
    let monitor = Point(x: pointer.x, y: pointer.y).monitorApproximation, workspace = monitor.visibleWorkspace, display = monitor.displayID
    guard workspace.scrolls, driver.mayPan(display), let kept = strips[workspace.name], kept.isCurrent, !kept.isWaiting else { return false }
    // The last one may still be on its way. The new one goes on from there, and from the window that was to get the focus
    let last = pan?.workspace == workspace.name && kept.strip.isPanned ? pan : nil
    if last == nil { letGo() }
    guard var strip = strips[workspace.name]?.strip, !strip.isEmpty, let focused = last?.target.flatMap({ strip.contains($0) ? $0 : nil }) ?? strip.focusedWindow else { return false }
    var home = strip.offset
    if let last { if case .gliding(_, let to, _) = last.stage { home = to } else { home = last.home } }
    strip.beginPan(home: home)
    strips[workspace.name]?.strip = strip
    lastPan += 1
    let now = EngineTime.current.now(), number = lastPan
    let rate = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }?.maximumFramesPerSecond ?? 60
    pan = RowPan(number: number, workspace: workspace.name, display: display, frame: .seconds(1) / max(rate, 30), from: strip.pulled(strip.offset), home: home,
                 focused: focused, former: strip.focusedWindow, wanted: strip.offset, heardAt: now, steppedAt: now - .seconds(1))
    Task.startUnstructured { @MainActor in
        while let it = pan, it.number == number, case .held = it.stage {
            if EngineTime.current.now() >= it.heardAt + PanLimit.silence { return goHome() }
            await EngineTime.current.sleep(it.heardAt + PanLimit.silence)
            if Task.isCancelled { return }
        }
    }
    return true
}

// MARK: Letting go

@MainActor private func end(_ window: UInt64?, _ strip: ColumnStrip) {
    guard let window, let number = pan?.number else { return goHome() }
    pan!.target = window
    if SwitchDriver.shared.slidesPictures { pan!.stage = .waiting } else { glide(to: strip.offsetAfterPan(focusing: window), from: strip.offset) }
    Task.startUnstructured { @MainActor in
        await workspaceMenuSession {
            // A newer pan that began meanwhile counts on it too. Anything else that got the focus keeps it
            guard let now = pan, now.number == number && now.target == window || now.focused == window, let strip = strips[now.workspace]?.strip, strip.isPanned,
                  let it = Window.get(byId: OpaqueWindowId(window)), it.nodeWorkspace?.name == now.workspace, it.nodeWorkspace?.isVisible == true
            else { return }
            _ = it.focusWindow()
            if now.number == number, case .waiting = now.stage { drop() } // The layout after this shows it at its place
        }
        guard let now = pan, now.number == number else { return }
        pan!.isFocusDone = true
        if case .waiting = now.stage { letGo() } // There was no session
    }
}

@MainActor private func goHome() {
    guard let now = pan, let strip = strips[now.workspace]?.strip else { return drop() }
    (pan!.goesHome, pan!.isFocusDone) = (true, true)
    if SwitchDriver.shared.slidesPictures { letGo() } else { glide(to: now.home, from: strip.offset) }
}

@MainActor private func glide(to goal: Double, from start: Double) {
    pan?.stage = .gliding(from: start, to: goal, since: EngineTime.current.now())
    scheduleStep()
}

/// The usual rules have the row again.
@MainActor private func letGo() {
    guard let last = pan else { return }
    drop()
    guard var strip = strips[last.workspace]?.strip, strip.isPanned else { return }
    strip.endPan(goesHome: last.goesHome)
    strips[last.workspace]?.strip = strip
    if FocusTurn.isAnyInBody { return } // It ends with a layout
    SwitchDriver.shared.wish(isCommand: false)
}

// MARK: Steps

@MainActor private func scheduleStep() {
    guard let now = pan, !now.isStepDue else { return }
    pan!.isStepDue = true
    let number = now.number, due = max(now.steppedAt + now.frame, EngineTime.current.now())
    Task.startUnstructured { @MainActor in
        await EngineTime.current.sleep(due)
        guard pan?.number == number else { return }
        pan!.isStepDue = false
        step()
    }
}

@MainActor private func step() {
    guard let now = pan else { return }
    let time = EngineTime.current.now()
    // Nothing waits in a line: the next step goes to where the row is to be by then
    if FocusTurn.isAnyInBody || SwitchDriver.shared.isPlacing(on: now.display) && time < now.steppedAt + PanLimit.answer { return waitForNext() }
    guard let workspace = Workspace.all.first(where: { $0.name == now.workspace }), workspace.scrolls, var strip = strips[now.workspace]?.strip, strip.isPanned else { return letGo() }
    var isOver = false
    switch now.stage {
        case .held: break
        case .waiting: return
        case .gliding(let from, let to, let since):
            let part = min(max((time - since) / PanLimit.glide, 0), 1), left = 1 - part
            pan!.wanted = from + (to - from) * (1 - left * left * left)
            isOver = part >= 1
    }
    let screen = workspace.stripScreen, unit = screen.area.width + CGFloat(screen.columnGap)
    guard unit > 0, let wanted = pan?.wanted else { return letGo() }
    let offset = isOver ? wanted : (wanted * unit).rounded() / unit // Whole points, or the gaps would tremble
    if abs(offset - strip.offset) * unit >= 0.5 {
        strip.movePan(to: offset)
        strips[now.workspace]?.strip = strip
        pan!.steppedAt = time
        SwitchDriver.shared.wish(isCommand: false)
    }
    guard let after = pan, after.number == now.number else { return }
    if isOver, after.isFocusDone { return letGo() }
    if case .gliding = after.stage { waitForNext() }
}

/// One picture later.
@MainActor private func waitForNext() {
    guard let now = pan, !now.isStepDue else { return }
    pan!.isStepDue = true
    let number = now.number, due = EngineTime.current.now() + now.frame
    Task.startUnstructured { @MainActor in
        await EngineTime.current.sleep(due)
        guard pan?.number == number else { return }
        pan!.isStepDue = false
        step()
    }
}
