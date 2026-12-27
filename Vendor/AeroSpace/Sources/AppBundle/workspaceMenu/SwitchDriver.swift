import AppKit
import Common
import DefiMacOS

/// WorkspaceMenu: the wire between the parts of a switch. It decides nothing.
///
/// `FramePlan` says from the live tree what belongs where, `SwitchOwner` says what to do for that and when, and this carries
/// it out: `AppWriter` asks the apps, `WindowSight` looks at the screen, `FocusOwner` sends the focus. What they answer goes
/// back to the owner. All of it runs on the main thread and nothing here waits.
///
/// Who gets the keys is `FocusOwner`'s decision, and only the moment is the switch owner's. So the owner is never told what is
/// in front, and its order to focus means "now", whatever is wanted by then.
@MainActor
final class SwitchDriver {
    static var shared = SwitchDriver()

    /// What is outside the engine. Tests bring their own.
    struct Outside {
        var list: WindowListSource
        var writer: @MainActor (Window) -> AppWriter?
        /// All of them, also those of apps without a frame to write.
        var writers: @MainActor () -> [AppWriter]
        /// For a window that the engine may not have met. Nil: it has nothing to do with its app.
        var strayWriter: @MainActor (UInt32, Int32) -> AppWriter?
        /// Asks an app for the size of a window, off the main thread, and passes it on.
        var askSize: @MainActor (Window, @escaping @MainActor (CGSize?) -> Void) -> Void
        /// Hears of every frame that is asked for.
        var note: @MainActor (Window, WantedFrame) -> Void = { _, _ in }
        /// What is to be seen between two workspaces. Nil: nothing.
        var motion: (@MainActor (SwitchDriver) -> SwitchMotion)?

        static let live = Outside(
            list: .live,
            writer: { ($0.app as? MacApp)?.writer },
            writers: { MacApp.allAppsMap.values.map(\.writer) },
            strayWriter: { MacApp.allAppsMap[$1]?.strayWriter($0) },
            askSize: { window, answer in
                Task.startUnstructured { @MainActor in answer(try? await (window.app as? MacApp)?.getAxSize(window.windowId, .nonCancellable)) }
            },
            motion: { $0.makeMotion() },
        )
    }

    private let outside: Outside
    private let sight: WindowSight
    private let start = EngineTime.current.now()
    private(set) var state = SwitchOwner.State(displays: [], now: 0)
    private(set) var plan: FramePlan?

    init(_ outside: Outside = .live) {
        self.outside = outside
        sight = WindowSight(from: outside.list)
    }

    // MARK: - The owner

    private var now: ContinuousClock.Instant { EngineTime.current.now() }
    /// Rounded up, so that a timer never comes before its time.
    private var time: Int { Int(((now - start) / .milliseconds(1)).rounded(.up)) }
    private var untold: [SwitchOwner.Event] = []
    private var isTelling = false
    /// For tests: hears of every step.
    static var trace: ((SwitchOwner.Event, [SwitchOwner.Action]) -> Void)?
    private var timer: Task<Void, Never>?

    private func tell(_ event: SwitchOwner.Event) {
        untold.append(event)
        if isTelling { return }
        isTelling = true
        defer { isTelling = false }
        while !untold.isEmpty {
            let event = untold.removeFirst(), time = time
            let (before, (state, actions)) = (self.state, SwitchOwner.step(state, event, now: time))
            self.state = state
            SwitchLog.shared?.note(event, actions, state, time) { [self] in windows[$0]?.app.name }
            Self.trace?(event, actions)
            motion?.carryOut(actions, from: before, to: state)
            for action in actions { carryOut(action) }
            if case .cover(let display, let number, true) = event,
               state.stages.contains(where: { $0.display.id == display && $0.phase == .held && $0.cover?.number == number }) {
                rowPicturesReady(on: display)
            }
        }
        RowFill.shared.settle(state)
        if !owesFocus { endFocusWaits() }
        if !isMoving {
            sizeHiddenTiles()
            endRestWaits()
        }
    }

    private func carryOut(_ action: SwitchOwner.Action) {
        switch action {
            case .ask(let id, let frame, let sizing, let number):
                write(id, WantedFrame(topLeft: Point(x: frame.minX, y: frame.minY), size: sizing ? frame.size : nil), number, isParking: false)
            case .park(let id, _, let number):
                guard let corner = corners[id] else { return later { $0.tell(.answered(number, .failed)) } }
                sentAway.insert(id)
                parkedAt[id] = corner
                // A tile takes the size of its slot where nobody sees it, and comes back in one step
                let size = missingSize(id)
                if let size { sizedFor[id] = size }
                write(id, WantedFrame(topLeft: corner, size: size), number, isParking: true, canWait: .size)
            case .focus: sendFocus()
            case .dropFocus: break // `FocusOwner` has taken it back when it was asked for something else
            case .look: lookSoon()
            case .refresh: if !isWishing { RefreshOwner.shared.request(.layout, .globalObserver("switch")) }
            case .wake(let time):
                timer?.cancel()
                timer = time.map { time in
                    let due = start + .milliseconds(time)
                    return Task.startUnstructured { @MainActor in
                        await EngineTime.current.sleep(due)
                        if !Task.isCancelled { self.tell(.timer) }
                    }
                }
            // `motion` answers these, if there is one
            case .hold(let display, let number): if motion == nil { later { $0.tell(.cover(display, number: number, isUp: false)) } }
            case .cover(let display, let number): if motion == nil { later { $0.tell(.cover(display, number: number, isUp: false)) } }
            case .land(let display), .cancelCover(let display): if motion == nil { later { $0.tell(.lifted(display)) } }
        }
    }

    /// In the order asked for, after what runs now.
    private func later(_ body: @escaping @MainActor (SwitchDriver) -> Void) {
        unsafe EngineTime.soon { body(self) }
    }

    /// The size that a hidden tile was last asked for.
    private var sizedFor: [UInt32: CGSize] = [:]

    /// Nil if it has the size of its slot, or as near to it as its app is known to go: that one refuses again each time.
    private func missingSize(_ id: UInt32) -> CGSize? {
        guard let slot = slots[id] else { return nil }
        let smallest = windows[id].flatMap { smallestSizes[$0.windowId.rawId] } ?? .zero
        let (width, height) = (max(slot.width, smallest.width), max(slot.height, smallest.height))
        if let seen = state.windows[id]?.seen?.size, abs(seen.width - width) <= 1, abs(seen.height - height) <= 1 { return nil }
        return slot
    }

    /// The slot of a window that already waits in its corner has changed, or it has waited there since before the engine
    /// started. Nobody waits for that, so it comes after everything else, and only once for each size: the app may refuse.
    private func sizeHiddenTiles() {
        if state.isPaused || state.isLocked || state.hasQuit { return }
        for (id, window) in state.windows.sorted(by: { $0.key < $1.key }) where window.ask == nil && window.opensUntil == nil {
            let isRefusing = refusesItsCorner(id, window)
            guard isRefusing || SwitchOwner.isAway(id, state), let corner = corners[id] else { continue }
            let size = missingSize(id).flatMap { sizedFor[id] == $0 ? nil : $0 }
            // Its app keeps a part of it in view, and in this corner that is less
            let isBetter = (isRefusing || keptIn[window.app] != nil) && (parkedAt[id] ?? firstCorners[id]).map { abs($0.x - corner.x) > 2 || abs($0.y - corner.y) > 2 } ?? false
            if isRefusing ? !isBetter : size == nil && !isBetter { continue }
            if let size { sizedFor[id] = size }
            parkedAt[id] = corner
            if isRefusing, let seen = window.seen { movedOn[id] = (seen, time) }
            write(id, WantedFrame(topLeft: corner, size: size), 0, isParking: false, canWait: .all)
        }
    }

    // MARK: - Wishes

    /// The windows of the tree, by the window server's number.
    private var windows: [UInt32: Window] = [:]
    /// Where the plan hides each window. The owner only says that it has to go.
    private var corners: [UInt32: Point] = [:]
    /// The corner it was last asked to go to, and the first one that a plan had for it: a window may wait there already.
    private var parkedAt: [UInt32: Point] = [:]
    private var firstCorners: [UInt32: Point] = [:]
    /// The size of its slot, if it is a tile.
    private var slots: [UInt32: CGSize] = [:]
    /// Where a tile would be if its workspace were shown. Its home if it becomes free before anybody has seen it there.
    private var slotHomes: [UInt32: FramePlan.Home] = [:]
    /// What commands want of windows, until they are seen there.
    private var asks: [UInt32: FramePlan.Ask] = [:]
    /// Which one it is, and which one the last plan has carried out.
    private var askNumbers: [UInt32: Int] = [:]
    private var carriedOut: [UInt32: Int] = [:]
    private var lastAsk = 0
    /// Where the app or the window list had a window that the owner doesn't know yet.
    private var told: [UInt32: Rect] = [:]
    /// Where a window can be, the newest first: where it was on screen last, and everywhere it was asked to go meanwhile. The
    /// owner forgets that when it leaves the screen.
    private var places: [UInt32: [CGRect]] = [:]
    /// Minimized, in native fullscreen, or hidden with their app. The owner has heard of it.
    private var away: Set<UInt32> = []
    /// Asked away, and not seen at rest in sight since.
    private var sentAway: Set<UInt32> = []
    private var beforeFocus: (@MainActor () -> Void)?
    /// A wish follows at once, so nobody has to ask for one.
    private var isWishing = false
    private var isWishDue = false
    /// The next wish says them.
    private var hasNewAsks = false
    /// The window under the mouse, at the last wish.
    private var lastHeld: OpaqueWindowId?
    /// The mouse took a window to another display. What was seen of it before is no place on this one.
    private var isCarried = false

    /// The end of every command and of every refresh: what the tree says now is what is wanted. The window modes have been
    /// applied. `beforeFocus` runs right before the focus goes out.
    func wish(isCommand: Bool, beforeFocus: (@MainActor () -> Void)? = nil) {
        if let beforeFocus { self.beforeFocus = beforeFocus }
        (isWishDue, hasNewAsks) = (false, false)
        if isCommand { endFocusWaits() }
        guard TrayMenuModel.shared.isEnabled else {
            if !state.isPaused { pause() }
            return sendFocus()
        }
        if state.hasQuit { return }
        if globalUnsortedMonitorInfos.isEmpty { return sendFocus() } // For a moment, while displays change
        isWishing = true
        defer { isWishing = false }
        motion = motion ?? outside.motion?(self)
        FramePlan.prepareDisplays()
        keepFocusedWorkspaceVisible()
        takeDisplays()
        if state.isPaused {
            tell(.resume)
            look() // The user may have moved anything
        }
        if isCommand, state.isLocked { tell(.wake) } // Somebody pressed a key
        conformWorkspaceLayouts()
        RowGlides.shared.prepare()
        takeTree()
        let held = currentlyManipulatedWithMouseWindowId
        if isCarried || lastHeld != nil && held != lastHeld { look() } // The user has let go of it, somewhere
        (lastHeld, isCarried) = (held, false)
        if isCommand { SwitchLog.shared?.reached(.tree) }

        let known = knowledge(), plan = FramePlan.make(known, held: held, paused: false)
        plan.store()
        self.plan = plan
        RowFill.shared.follow(plan, state, behind: displaysBehindFullscreen())
        for display in plan.displays {
            for shown in display.windows {
                let id = shown.window.number
                away.remove(id)
                switch shown.source {
                    // A free window is made fullscreen only once
                    case .fullscreen where shown.window.isFloating:
                        asks[id] = FramePlan.Ask(topLeft: shown.topLeft, size: shown.size, display: display.rect)
                        lastAsk += 1
                        (askNumbers[id], carriedOut[id]) = (lastAsk, lastAsk)
                    case .fullscreen, .slot: asks[id] = nil
                    case .ask: carriedOut[id] = askNumbers[id]
                    default: break
                }
            }
        }
        for window in plan.displays.flatMap(\.stays) { away.remove(window.window.number) }
        for hidden in plan.hidden {
            away.remove(hidden.window.number)
            corners[hidden.window.number] = hidden.topLeft
            if firstCorners[hidden.window.number] == nil { firstCorners[hidden.window.number] = hidden.topLeft }
            // A free window that was asked for a size while it is hidden takes it there too
            slots[hidden.window.number] = hidden.size ?? asks[hidden.window.number]?.size
            if let slot = hidden.slot, let display = hidden.window.nodeMonitorInfo { slotHomes[hidden.window.number] = FramePlan.Home(slot, on: display.rect) }
            if hidden.window.isFloating, let it = known[hidden.window.windowId], it.sight == .stays, let seen = it.seen { hidden.window.lastFloatingSize = seen.size }
        }
        for window in plan.leftAlone {
            switch window.reason {
                case .nativeFullscreen, .minimized, .hiddenApp, .takesNoSpace, .popup:
                    let id = window.window.number
                    if away.insert(id).inserted, state.windows[id] != nil { tell(.away(id)) }
                case .heldByMouse: asks[window.window.number] = nil
                case .workspaceFloats, .displayShowsNothing, .displayGone: break
            }
        }

        let request = FocusOwner.shared.requests.newest.flatMap { $0.state == .waiting ? $0 : nil }
        tell(.wish(translated(plan, known, hasFocus: isCommand || request != nil, isCommand: isCommand)))
        releasedDisplay = nil
        if let request, !request.waitsForFrame { sendFocus() }
    }

    /// Every window comes out to where its workspace would show it, and then the engine lets go.
    private func pause() {
        interruptPan()
        if !globalUnsortedMonitorInfos.isEmpty, !state.isLocked {
            FramePlan.prepareDisplays()
            takeDisplays()
            takeTree()
            let known = knowledge(), plan = FramePlan.make(known, held: currentlyManipulatedWithMouseWindowId, paused: true)
            plan.store()
            tell(.wish(translated(plan, known, hasFocus: false)))
        }
        tell(.pause)
        // A slow app shows its next tab only a while after the one before has closed
        strayLooks?.cancel()
        strayLooks = Task.startUnstructured { @MainActor [weak self] in
            for wait in [0, 300, 700, 1000, 2000] {
                await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(wait))
                guard let self, !Task.isCancelled, state.isPaused, !state.hasQuit else { return }
                bringOutStrays([:])
            }
        }
    }

    private var strayLooks: Task<Void, Never>?

    /// The engine lets go, and only what it knows of has been asked back. A window or tab that has closed a moment ago can have another one
    /// behind it in the same corner. `asked` are the frames that go before what the owner wants.
    private func bringOutStrays(_ asked: [UInt32: CGRect]) {
        if state.isLocked || !(WindowPermission.shared.mayAsk || state.hasQuit) { return }
        let onScreen = sight.onScreen(), shown = Set(onScreen.map(\.id)), frames = displays.map(\.frame)
        for window in onScreen where window.layer == 0 && asked[window.id] == nil && WindowPlaces.isStuck(window.frame, screens: frames) {
            // The owner asks for those itself, as often as it takes. And an app may keep something of its own out there
            if case .at = state.windows[window.id]?.goal { continue }
            guard min(window.frame.width, window.frame.height) >= 100, frames.contains(where: { $0.intersects(window.frame) }),
                  Window.all.first(where: { $0.number == window.id })?.inNativeSpace != true,
                  let writer = outside.strayWriter(window.id, window.pid) else { continue }
            // Where the one goes that was in front of it
            let gone = state.windows.filter { $0.value.app == window.pid && !shown.contains($0.key) }.sorted { $0.key < $1.key }
            let places = gone.compactMap { id, it in asked[id] ?? { if case .at(let frame) = it.goal { frame } else { nil } }() }
            let place = places.first { abs($0.width - window.frame.width) <= 3 && abs($0.height - window.frame.height) <= 12 }
            guard let home = place ?? WindowPlaces.home(ofStuck: window.frame, recorded: nil, on: displays.map { ScreenArea(frame: $0.frame, visible: $0.area) }) else { continue }
            writer.ask(window.id, WantedFrame(topLeft: Point(x: home.minX, y: home.minY), size: home.size))
        }
    }

    /// Where a command or the host wants a window. The wish that carries it out comes at the end of the command, or at once.
    func wants(_ window: Window, _ topLeft: Point?, _ size: CGSize?) {
        let id = window.number
        var ask = asks[id] ?? FramePlan.Ask()
        if let topLeft {
            ask.topLeft = topLeft
            ask.display = window.nodeMonitorInfo?.rect
        }
        ask.size = size ?? ask.size
        asks[id] = ask
        lastAsk += 1
        askNumbers[id] = lastAsk
        hasNewAsks = true
        if FocusTurn.isAnyInBody || isWishDue { return }
        isWishDue = true
        later { if $0.isWishDue { $0.wish(isCommand: false) } }
    }

    private func translated(_ plan: FramePlan, _ known: FramePlan.Knowledge, hasFocus: Bool, isCommand: Bool = false) -> SwitchOwner.Wish {
        let covered = displaysBehindFullscreen()
        var scenes: [UInt32: SwitchOwner.Scene] = [:]
        for display in plan.displays {
            guard let workspace = display.workspace else { continue }
            let placed = display.windows.map { shown in
                let it = known[shown.window.windowId]
                let size = shown.size ?? it?.seen?.size ?? it?.home?.size ?? shown.window.lastFloatingSize
                let place = size.map { SwitchOwner.Place.frame(CGRect(origin: shown.topLeft.asCGPoint, size: $0)) }
                return SwitchOwner.Shown(window: shown.window.number, app: shown.window.app.pid, place: place ?? .ownPlace)
            }
            let staying = display.stays.map { SwitchOwner.Shown(window: $0.window.number, app: $0.window.app.pid, place: $0.frame.map { .stays($0.cgRect) } ?? .ownPlace) }
            let out: [SwitchOwner.Shown] = plan.broughtOut.filter { $0.display == display.id }.map { out in
                let size = out.size ?? known[out.window.windowId]?.seen?.size ?? out.window.lastFloatingSize
                let place = size.map { SwitchOwner.Place.frame(CGRect(origin: out.topLeft.asCGPoint, size: $0)) }
                return SwitchOwner.Shown(window: out.window.number, app: out.window.app.pid, place: place ?? .ownPlace)
            }
            scenes[display.id] = SwitchOwner.Scene(workspace: workspace.name, windows: placed + staying + out, isOutOfSight: covered.contains(display.id),
                                                         strip: display.strip)
        }
        return SwitchOwner.Wish(
            number: state.wish + 1, scenes: scenes, hidden: Dictionary(plan.hidden.map { ($0.window.number, $0.window.app.pid) }) { $1 },
            focus: hasFocus ? currentFocus.live.windowOrNil.map { .window($0.number) } ?? .desktop : nil, slides: motion?.slides ?? false,
            held: slidesPictures ? [] : Set(state.stages.map(\.display.id).filter { goesOnPictures($0) }),
            panned: RowGlides.shared.displays.union(bareDisplay().map { [$0] } ?? []),
            isCommand: isCommand,
            released: releasedDisplay,
        )
    }

    // MARK: Pictures

    /// Made with the first wish, so not before the engine runs.
    private var motion: SwitchMotion?
    func makeMotion(host: any MotionHosting = MotionHost.shared, blur: any SoftBlurring = SoftBlur.shared) -> SwitchMotion {
        SwitchMotion(host: host, blur: blur, world: { [weak self] in self?.world() ?? .init() }, isDragging: { [weak self] in self?.isDragging ?? false },
                     tell: { [weak self] in self?.tell($0) })
    }

    /// It isn't a window that has just opened: there was time for a picture of it.
    func hasHad(_ window: UInt64) -> Bool { state.windows[UInt32(truncatingIfNeeded: window)] != nil }

    /// Pictures would slide if a row scrolled now.
    var slidesPictures: Bool { motion?.slides ?? false }
    /// The row of this display goes to its place on pictures: always with the slide style, else if the fingers had pictures of it.
    func goesOnPictures(_ display: UInt32) -> Bool { slidesPictures || releasedDisplay == display || hasHeldPictures(display) }
    private func hasHeldPictures(_ display: UInt32) -> Bool { motion?.holdsRows == true && hasRowPictures(display) }
    /// A row that scrolls glides there without them.
    var glidesRows: Bool { motion?.glides ?? false }

    /// The pictures of a row that scrolls are up there and hide its windows. False once the windows are in place below them.
    func isRowCovered(_ display: UInt32) -> Bool {
        guard let cover = state.stages.first(where: { $0.display.id == display })?.cover else { return false }
        return cover.isScroll && cover.phase != .landing
    }
    /// The same until the last picture is gone.
    func hasRowPictures(_ display: UInt32) -> Bool { state.stages.first { $0.display.id == display }?.cover?.isScroll ?? false }
    func pictureShift(on display: UInt32) async -> CGFloat? { await motion?.shift(on: display) }

    func needsPanLead(_ window: Window, frame: Duration) -> Bool {
        outside.writer(window)?.needsLead(for: frame) == true
    }

    /// A parked app entering halfway through a drag must not change the
    /// cadence of the columns already following the hand.
    func panColumns(_ workspace: Workspace) -> [UInt32] {
        workspace.rootTilingContainer.allLeafWindowsRecursive.compactMap { window in
            guard case .at = state.windows[window.number]?.goal else { return nil }
            return window.number
        }
    }

    func needsPanLead(_ columns: [UInt32], frame: Duration) -> Bool {
        columns.contains { id in
            guard case .at = state.windows[id]?.goal, let window = windows[id] else { return false }
            return needsPanLead(window, frame: frame)
        }
    }

    /// Nothing else is going on there that a row in the hand would disturb.
    func mayPan(_ display: UInt32) -> Bool {
        guard !state.isPaused, !state.isLocked, !state.hasQuit, plan != nil, let stage = state.stages.first(where: { $0.display.id == display }) else { return false }
        return !stage.isOutOfSight && stage.cover?.isScroll ?? true
    }

    /// For the switch log.
    func whyNoPan(_ display: UInt32) -> String {
        if state.isPaused { return "paused" }
        if state.isLocked { return "locked" }
        if state.hasQuit || plan == nil { return "no plan" }
        guard let stage = state.stages.first(where: { $0.display.id == display }) else { return "unknown" }
        return stage.isOutOfSight ? "a native fullscreen Space" : stage.cover.map { "pictures \($0.phase)" } ?? "nothing"
    }

    // MARK: Held by the fingers

    /// Fingers begin to move what this display shows: the pictures come up, and no window there is asked for anything until they let go.
    /// Call it once more every few seconds while they are there, or the hold ends. False: there will be no pictures, so the windows have
    /// to be moved themselves. If it is true and `isHeld` is false later, somebody else has ended it, or there were none after all.
    func hold(_ display: UInt32, isScroll: Bool) -> Bool {
        guard state.stages.contains(where: { $0.display.id == display && $0.isHeld }) || (isScroll ? motion?.holdsRows == true && mayPan(display) : slidesPictures && mayHold(display)) else { return false }
        tell(.hold(display, isScroll: isScroll))
        return isHeld(display)
    }

    func isHeld(_ display: UInt32) -> Bool { state.stages.contains { $0.display.id == display && $0.isHeld } }

    /// Any workspace can be held, also while the pictures of the last swipe or switch are still on their way.
    private func mayHold(_ display: UInt32) -> Bool {
        !state.isPaused && !state.isLocked && !state.hasQuit && plan != nil && state.stages.contains { $0.display.id == display && !$0.isOutOfSight }
    }

    /// How far right of its places the row was drawn when the fingers got it. Nil: there are no pictures of it yet.
    func heldShift(_ display: UInt32) -> CGFloat? { isHeld(display) ? motion?.heldShift(on: display) : nil }
    /// The row is this far right of there. `time`: when the fingers were there, in seconds since the Mac started.
    func travel(_ points: CGFloat, on display: UInt32, at time: TimeInterval) { motion?.travel(points, on: display, at: time) }
    /// Its speed in points per second, right before `releases`.
    func throwing(_ display: UInt32, _ velocity: CGFloat) { motion?.letGo(display, velocity: velocity) }
    /// Three fingers have come down.
    func freshen(_ display: UInt32) {
        if motion?.holdsRows == true, mayPan(display), let stage = state.stages.first(where: { $0.display.id == display }) { motion?.freshen(stage.display, state) }
    }

    /// They have let go, and the next wish says where it goes, also if that is where it was. Follow it with that wish in the same turn.
    func releases(_ display: UInt32) { if isHeld(display) { releasedDisplay = display } }

    /// The gesture is lost: back to where it was.
    func letGo(_ display: UInt32? = nil) { tell(.release(display)) }

    func spaceChanged() { tell(.spaceChanged) }

    private var releasedDisplay: UInt32?

    private var hasDragged = false
    private var isDragging: Bool { hasDragged && isLeftMouseButtonDown }

    /// The mouse has taken a window, and moves it.
    func drags() {
        if isDragging { return }
        hasDragged = true
        motion?.dragBegan()
    }

    func carried() { isCarried = true }

    /// What the windows made of their places when the left button went down.
    private var restedAtPress: [UInt32: SwitchOwner.Rest]?

    func pressed() {
        restedAtPress = state.windows.compactMapValues(\.rested)
        if state.stages.contains(where: \.isHeld) { letGo() } // A click is for what is there, and not for a picture of it
    }

    /// A window that somebody holds can't take its place, and where it came to rest meanwhile was the hand's doing and not its app's.
    /// That happens right after a switch, when nobody can tell its move from the one we asked for.
    func released() {
        guard let before = restedAtPress else { return }
        restedAtPress = nil
        let numbers = Set(state.windows.filter { id, window in window.rested != nil && window.rested != before[id] }.keys)
        if !numbers.isEmpty { tell(.askAnew(numbers)) }
    }

    /// Where the window list has it now, without asking its app, which may be slow. Nil while it is on its way for us, and if
    /// nobody can say.
    func frameInHand(of window: Window) -> Rect? {
        let id = window.number
        guard asks[id] == nil, state.windows[id]?.ask == nil else { return nil }
        var reading = sight.look(at: [id])
        if reading.seenOrNil?.isProven == false { reading = sight.lookAtAll(and: [id]) }
        guard let seen = reading.seenOrNil, isForTheseDisplays(seen), case .here(let it) = seen[id] else { return nil }
        return Rect(it.frame)
    }

    private func world() -> SwitchCover.World {
        var world = SwitchCover.World()
        world.workspaces = Workspace.all.map(\.name)
        world.clipsWindows = displaysClipWindows()
        for (id, window) in windows where !window.inNativeSpace && !(window.parent is MacosPopupWindowsContainer) {
            let isClosed = window.parent is MacosMinimizedWindowsContainer || window.parent is MacosHiddenAppsWindowsContainer
            world.windows[id] = .init(pid: window.app.pid, bundleId: window.app.rawAppBundleId ?? "", isFree: window.isFloating, isClosed: isClosed, parking: corners[id]?.asCGPoint)
        }
        let ours = (motion?.overlayWindows ?? []).union(RowFill.shared.overlayWindows)
        world.onScreen = sight.onScreen().filter { !ours.contains($0.id) }.map { .init(id: $0.id, pid: $0.pid, layer: $0.layer, frame: $0.frame) }
        let focus = currentFocus.live.windowOrNil
        world.focused = focus?.number
        if let focus, FocusOwner.shared.isToRaise(focus) { world.raised = focus.number }
        return world
    }

    /// What opened and closed since the last wish.
    private func takeTree() {
        windows = Dictionary(Window.all.map { ($0.number, $0) }) { $1 }
        sight.keepSuspects(among: windows.keys)
        for id in state.windows.keys.sorted() where windows[id] == nil { tell(.closed(id)) }
        for id in Set(asks.keys).union(told.keys).union(corners.keys).union(away).union(sentAway) where windows[id] == nil {
            (asks[id], told[id], corners[id], slots[id], sizedFor[id], askNumbers[id], carriedOut[id]) = (nil, nil, nil, nil, nil, nil, nil)
            (slotHomes[id], parkedAt[id], firstCorners[id], movedOn[id]) = (nil, nil, nil, nil)
            away.remove(id)
            sentAway.remove(id)
        }
        let known = Set(windows.values.map(\.windowId.rawId))
        smallestSizes = smallestSizes.filter { known.contains($0.key) }
        narrowWidths = narrowWidths.filter { known.contains($0.key) }
        answeredAt = answeredAt.filter { windows[$0.key] != nil }
        retried = retried.filter { windows[$0] != nil }
        places = places.filter { windows[$0.key] != nil }
        let unseen = windows.filter { id, window in state.windows[id]?.seen == nil && window.nodeWorkspace != nil && !window.inNativeSpace }
        if !state.hasLooked || !unseen.isEmpty { look(also: Set(unseen.keys)) }
    }

    /// Those that were carried out are over once their window is there, or the user has taken it elsewhere. What the app
    /// made of it counts from then on. A newer one stays.
    private func endAsks() {
        for (id, number) in carriedOut {
            guard let window = state.windows[id] else { carriedOut[id] = nil; continue }
            guard window.ask == nil && window.reachedAt != nil || window.isAdrift else { continue }
            carriedOut[id] = nil
            if askNumbers[id] == number { asks[id] = nil }
        }
    }

    private func knowledge() -> FramePlan.Knowledge {
        endAsks()
        noteKeptIn()
        var knowledge: FramePlan.Knowledge = [:]
        for (id, window) in windows {
            var known = FramePlan.Known()
            if let it = state.windows[id] {
                known.sight = sentAway.contains(id) || it.goal == .hidden ? .returns : it.isFromHome || away.contains(id) ? .appears : .stays
                known.seen = it.seen.map { Rect($0) }
                if it.ask != nil, case .at(let frame) = it.goal { known.seen = Rect(frame) } // Else a slide would send it to a new place
                known.home = home(of: it) ?? slotHomes[id]
            }
            known.seen = known.seen ?? told[id]
            known.ask = asks[id]
            known.keptIn = keptIn[window.app.pid] ?? .zero
            known.refusedCorners = refusedCorners[window.app.pid] ?? []
            knowledge[window.windowId] = known
        }
        return knowledge
    }

    /// How much further in than asked an app keeps its windows that wait in a corner, by its pid. The most that was ever seen.
    private var keptIn: [Int32: CGSize] = [:]

    /// Corners that an app has refused, by its pid.
    private var refusedCorners: [Int32: [Point]] = [:]
    /// Where a window stood when it was asked into another corner, and when. A slow app needs its time for that.
    private var movedOn: [UInt32: (from: CGRect, at: SwitchOwner.Time)] = [:]

    /// It was asked into this corner again and again, and stands somewhere in view.
    private func refusesItsCorner(_ id: UInt32, _ window: SwitchOwner.Window) -> Bool {
        guard window.goal == .hidden, window.ask == nil, window.tries >= SwitchOwner.Limit.tries, let corner = parkedAt[id], let seen = window.seen else { return false }
        if let last = movedOn[id], last.from == seen, time - last.at < 3000 { return false }
        return max(abs(seen.minX - corner.x), abs(seen.minY - corner.y)) > SwitchOwner.Limit.sliver && !SwitchOwner.isAway(id, state)
    }

    /// True if it is news.
    @discardableResult
    private func noteKeptIn() -> Bool {
        let before = keptIn
        var hasRefused = false
        refusedCorners = refusedCorners.filter { it in windows.values.contains { $0.app.pid == it.key } }
        for (id, window) in state.windows where refusesItsCorner(id, window) {
            guard let corner = parkedAt[id], let pid = windows[id]?.app.pid, !(refusedCorners[pid] ?? []).contains(where: { $0.x == corner.x && $0.y == corner.y }) else { continue }
            refusedCorners[pid, default: []].append(corner)
            hasRefused = true
        }
        defer { keptIn = keptIn.filter { it in windows.values.contains { $0.app.pid == it.key } } }
        for (id, window) in state.windows where window.goal == .hidden && window.ask == nil {
            guard let corner = parkedAt[id] ?? firstCorners[id] ?? corners[id], let seen = window.seen, let pid = windows[id]?.app.pid else { continue }
            let (x, y) = (abs(seen.minX - corner.x), corner.y - seen.minY)
            // Further away it is no sliver any more: somebody has moved it, or it is on its way
            guard max(x, y) > 2, x <= SwitchOwner.Limit.sliver, 0 ... SwitchOwner.Limit.sliver ~= y else { continue }
            keptIn[pid] = CGSize(width: max(keptIn[pid]?.width ?? 0, x), height: max(keptIn[pid]?.height ?? 0, y))
        }
        return keptIn != before || hasRefused
    }

    /// Where a window comes to rest once the next wish is carried out, as far as it is in view, without asking its app. If its
    /// workspace isn't shown, where it would be. Nil if the plan has no place for it.
    func placeToBe(of window: Window) -> Rect? {
        guard TrayMenuModel.shared.isEnabled, let workspace = window.nodeWorkspace else { return nil }
        if FocusCallback.isRunning { workspace.normalizeContainers() } // It comes right after the callbacks
        // The next tab of another window, or one that comes back after a restart, gets its slot only in the pass
        let isSettled = !SavedPlaces.shared.isWaiting && !workspace.allLeafWindowsRecursive.contains { NativeTabs.shared.isUnseen($0.windowId) }
        if workspace.keptRecipe != nil, isSettled { workspace.conformToLayout() }

        let plan = FramePlan.make(knowledge(), held: currentlyManipulatedWithMouseWindowId, paused: false)
        for display in plan.displays {
            let frame: Rect
            if let shown = display.windows.first(where: { $0.window === window }) {
                guard let size = shown.size ?? state.windows[window.number]?.seen?.size else { return nil }
                frame = Rect(CGRect(origin: shown.topLeft.asCGPoint, size: shown.source == .slot || shown.source == .fullscreen ? sizeTaken(by: window, of: size) : size))
            } else if let seen = display.stays.first(where: { $0.window === window })?.frame {
                frame = seen
            } else {
                continue
            }
            return Self.inView(frame, on: display.visibleRect)
        }
        guard !window.isFloating, let slot = plan.hidden.first(where: { $0.window === window })?.slot,
              let display = plan.displays.first(where: { $0.rect.topLeftCorner == window.nodeMonitorInfo?.rect.topLeftCorner }) else { return nil }
        return Self.inView(Rect(CGRect(origin: slot.topLeftCorner.asCGPoint, size: sizeTaken(by: window, of: slot.size))), on: display.visibleRect)
    }

    private static func inView(_ frame: Rect, on area: Rect) -> Rect {
        let part = frame.cgRect.intersection(area.cgRect)
        return part.isEmpty ? frame : Rect(part)
    }

    /// What its app makes of a size: what it made of the last one. One that stayed larger or smaller than it was asked to be goes no
    /// further this time either.
    func sizeTaken(by window: Window, of size: CGSize) -> CGSize {
        guard let it = state.windows[window.number] else { return size }
        let last: (asked: CGSize, taken: CGSize)? = if it.ask == nil, !it.isSizeOpen, let seen = it.seen {
            if case .at(let frame) = it.goal { (frame.size, seen.size) } else { sizedFor[window.number].map { ($0, seen.size) } }
        } else if let rested = it.rested, case .at(let frame) = rested.goal {
            (frame.size, rested.at.size)
        } else {
            nil
        }
        guard let last else { return size }
        func length(_ wanted: CGFloat, _ asked: CGFloat, _ taken: CGFloat) -> CGFloat {
            abs(taken - asked) <= 1 ? wanted : taken > asked ? max(wanted, taken) : min(wanted, taken)
        }
        return CGSize(width: length(size.width, last.asked.width, last.taken.width), height: length(size.height, last.asked.height, last.taken.height))
    }

    // MARK: Focus

    private func sendFocus() {
        let before = beforeFocus
        beforeFocus = nil
        before?()
        FocusOwner.shared.sendNow()
    }

    private var owesFocus: Bool { state.focus.map { !$0.isSent } ?? false && !state.isLocked && !state.isPaused && !state.hasQuit }
    private var focusWaits: [CheckedContinuation<Void, Never>] = []

    private func endFocusWaits() {
        for wait in focusWaits { wait.resume() }
        focusWaits = []
    }

    /// Returns when the focus of the last command has been sent, or a newer command has replaced it. At once if none is owed.
    func focusSent() async {
        guard owesFocus else { return }
        await withCheckedContinuation { focusWaits.append($0) }
    }

    // MARK: At rest

    /// A window is on its way, or a wish is due that may send one.
    var isMoving: Bool { !state.hasQuit && !state.isPaused && (hasNewAsks || state.awaitsWish || state.windows.values.contains { $0.ask != nil }) }
    private var restWaits: [CheckedContinuation<Void, Never>] = []

    private func endRestWaits() {
        for wait in restWaits { wait.resume() }
        restWaits = []
    }

    /// Returns when every window is where it was asked to be, or has been given up.
    func atRest() async {
        if isMoving { await withCheckedContinuation { restWaits.append($0) } }
    }

    // MARK: - Frames

    private struct Request {
        let window: UInt32
        /// The owner's.
        let number: Int
        var isPlaced = false
    }

    /// By app and by the writer's number.
    private var requests: [pid_t: [Int: Request]] = [:]
    private var answeredAt: [UInt32: ContinuousClock.Instant] = [:]
    /// macOS tells of a move up to this long after the app has answered.
    private static let echo: Duration = .milliseconds(300)

    private func write(_ id: UInt32, _ wanted: WantedFrame, _ number: Int, isParking: Bool, canWait: AppWriter.Waiting = .nothing) {
        // When quitting it is tried all the same: a window in its corner has no other chance
        guard WindowPermission.shared.mayAsk || state.hasQuit, let window = windows[id], !window.inNativeSpace, let writer = outside.writer(window) else {
            return later { $0.tell(.answered(number, .failed)) }
        }
        outside.note(window, wanted)
        if let topLeft = wanted.topLeft { note(id, at: CGRect(origin: topLeft.asCGPoint, size: wanted.size ?? places[id]?.first?.size ?? .zero)) }
        // The home of a tile is its place in the layout. A window of a hidden app is in neither tree, and may be a free one
        let key = writer.ask(id, wanted, isFocused: currentFocus.live.windowOrNil === window, wantsFrameBefore: isParking && !(window.parent is TilingContainer), canWait: canWait)
        if !isParking { noteRepeatedPanMove(writer, window) }
        let pid = window.app.pid, same = requests[pid]?[key]
        requests[pid, default: [:]][key] = Request(window: id, number: number, isPlaced: same?.isPlaced ?? false)
        guard let same else { return }
        // It joined the one that is open, which may be half done
        later { $0.replaced(same.number) }
        if same.isPlaced { later { $0.tell(.answered(number, .moved)) } }
    }

    /// The newer one has an end of its own. But if this was the old tab, the ask belongs to the new one now.
    private func replaced(_ number: Int) {
        if state.windows.values.contains(where: { $0.ask?.number == number }) { tell(.answered(number, .failed)) }
    }

    /// From any thread, in the order things happened.
    nonisolated static func hear(_ news: WriteNews, from pid: pid_t) {
        unsafe EngineTime.soon { shared.heard(news, pid) }
    }

    private func heard(_ news: WriteNews, _ pid: pid_t) {
        guard let request = requests[pid]?[news.number] else {
            if case .ended = news.what { MacApp.raised(news.number, by: pid) }
            return
        }
        answeredAt[request.window] = now
        switch news.what {
            case .placed:
                requests[pid]?[news.number]?.isPlaced = true
                tell(.answered(request.number, .moved))
            case .ended(let end, let before):
                requests[pid]?[news.number] = nil
                switch end {
                    case .taken(let frame):
                        noteSize(request.window, frame?.size)
                        let isHidden = state.windows[request.window]?.ask?.goal == .hidden
                        tell(.answered(request.number, isHidden ? .parked(from: before) : frame.map { .took($0) } ?? .done))
                    case .failed where windows[request.window].flatMap(outside.writer)?.isSilent == true: tell(.answered(request.number, .silent))
                    case .failed, .withdrawn, .gone: tell(.answered(request.number, .failed))
                    case .replaced: replaced(request.number)
                }
        }
    }

    /// What an app made of the size its window was asked for, if it is a larger one. The writer has asked twice.
    private var refusals: [UInt32: CGSize] = [:]

    private func noteSize(_ id: UInt32, _ answer: CGSize?) {
        guard let answer, let slot = slotSize(id) else { return }
        let isWider = answer.width > slot.width + Self.width, isHigher = answer.height > slot.height + Self.height
        refusals[id] = isWider || isHigher ? CGSize(width: isWider ? answer.width : 0, height: isHigher ? answer.height : 0) : nil
        if refusals[id] != nil { lookAfterEcho() } else { retried.remove(id) }
    }

    /// Windows the user wants smaller although they refused before.
    private var retried: Set<UInt32> = []

    /// The next wish may ask for sizes these have refused before. `says`: once they refuse again, the user hears why the
    /// columns are as they were.
    func askAnew(_ ids: [UInt64], says: Bool) {
        let numbers = Set(windows.filter { ids.contains($0.value.windowId.rawId) }.keys)
        if numbers.isEmpty { return }
        for id in numbers { sizedFor[id] = nil }
        if says { retried.formUnion(numbers) }
        tell(.askAnew(numbers))
    }

    /// The size a tile was asked for. Some apps snap to whole lines, so a small difference says nothing.
    private static let width: CGFloat = 3, height: CGFloat = 12
    private func slotSize(_ id: UInt32) -> CGSize? {
        guard windows[id]?.parent is TilingContainer else { return nil }
        if case .at(let frame) = state.windows[id]?.goal { return frame.size }
        return slots[id]
    }

    /// The app may only have been late. If its window still has that size when everything has calmed down, it is the smallest
    /// it takes, and a scrolling workspace makes room for it.
    private func learnSmallestSizes() {
        var hasLearned = false
        for (id, refused) in refusals {
            guard let window = windows[id] else { refusals[id] = nil; continue }
            guard state.windows[id]?.ask == nil, answeredAt[id].map({ now - $0 >= Self.echo }) ?? true, let seen = state.windows[id]?.seen?.size else { continue }
            refusals[id] = nil
            var smallest = smallestSizes[window.windowId.rawId] ?? .zero
            if refused.width > 0, abs(seen.width - refused.width) <= 1 { smallest.width = refused.width }
            if refused.height > 0, abs(seen.height - refused.height) <= 1 { smallest.height = refused.height }
            if smallest == .zero || smallest == smallestSizes[window.windowId.rawId] { continue }
            smallestSizes[window.windowId.rawId] = smallest
            hasLearned = hasLearned || window.scrollingWorkspace != nil
            if retried.remove(id) != nil, window.scrollingWorkspace != nil { workspaceMenuStripRefused?(.smallest) }
        }
        // It takes a smaller one after all
        for (id, window) in windows {
            guard let smallest = smallestSizes[window.windowId.rawId], let seen = state.windows[id]?.seen?.size else { continue }
            let new = CGSize(width: seen.width < smallest.width - 1 ? 0 : smallest.width, height: seen.height < smallest.height - 1 ? 0 : smallest.height)
            if new != smallest { smallestSizes[window.windowId.rawId] = new == .zero ? nil : new }
        }
        // Over the edge to another display it counts how wide a window is, not its column
        for (id, window) in windows {
            guard let it = state.windows[id], it.ask == nil, case .at(let frame) = it.goal, let seen = it.seen, answeredAt[id].map({ now - $0 >= Self.echo }) ?? true else { continue }
            let width = window.scrollingWorkspace != nil && seen.width < frame.width - Self.width ? Double(seen.width) : nil
            if width == narrowWidths[window.windowId.rawId] { continue }
            narrowWidths[window.windowId.rawId] = width
            hasLearned = true
        }
        if hasLearned { RefreshOwner.shared.request(.layout, .globalObserver("smallest size")) }
    }

    /// The app has ended, or isn't managed any more.
    func forget(app pid: pid_t) { requests[pid] = nil }

    /// A window that has just moved did so because we asked.
    func isOurs(_ window: Window) -> Bool {
        let id = window.number
        if state.windows[id]?.ask != nil { return true }
        guard let until = answeredAt[id].map({ $0 + Self.echo }), now < until else { return false }
        lookAfterEcho() // Most likely. If somebody else moved it right after us, one more look says so
        return true
    }

    private func lookAfterEcho() {
        guard echoLook == nil else { return }
        let until = now + Self.echo
        echoLook = Task.startUnstructured { @MainActor in
            await EngineTime.current.sleep(until)
            self.echoLook = nil
            self.lookSoon()
        }
    }

    // MARK: Looking

    private var nextLook: Task<Void, Never>?
    private var echoLook: Task<Void, Never>?

    private func lookSoon() {
        if nextLook != nil { return }
        let due = sight.nextLook
        if due <= now { return later { if $0.nextLook == nil { $0.look() } } }
        nextLook = Task.startUnstructured { @MainActor in
            await EngineTime.current.sleep(due)
            // Another look came first, and its answer may have ordered the next one already
            if !Task.isCancelled { self.look() }
        }
    }

    /// So many looks in a row were made for other displays than these.
    private var mismatches = 0
    private var restLook: Task<Void, Never>?

    /// The window server hears of a display change before `NSScreen` does, and then windows are elsewhere for another
    /// reason. That lasts a moment. If it lasts longer, the two will never agree.
    private func isForTheseDisplays(_ seen: SeenWindows) -> Bool {
        func isSame() -> Bool {
            let mine = displays.map(\.frame)
            return mine.count == seen.displays.count && mine.allSatisfy { frame in
                seen.displays.contains { abs($0.minX - frame.minX) <= 1 && abs($0.minY - frame.minY) <= 1 && abs($0.width - frame.width) <= 1 && abs($0.height - frame.height) <= 1 }
            }
        }
        if isSame() { mismatches = 0; return true }
        if mismatches >= 20 { return true }
        mismatches += 1
        return false
    }

    /// Whether a window really is as small as it looks shows only once it rests.
    private func lookAtRest() {
        if restLook != nil { return }
        restLook = Task.startUnstructured { @MainActor in
            await EngineTime.current.sleep(self.now + WindowSight.restsBeforeAsking)
            self.restLook = nil
            self.lookSoon()
        }
    }

    private func look(also others: Set<UInt32> = []) {
        nextLook?.cancel()
        nextLook = nil
        let ids = others.union(state.windows.keys).sorted()
        if ids.isEmpty { return tell(.looked([:])) }
        // Asked for a size and maybe not there yet
        let resizing = Set(requests.values.flatMap(\.values).map(\.window)).union(answeredAt.filter { now - $0.value < Self.echo }.keys)
        let parked = state.windows.filter { $0.value.goal == .hidden && $0.value.ask == nil && $0.value.seen != nil && $0.value.opensUntil == nil }.keys.sorted()
        var reading = sight.look(at: ids, witnesses: parked, resizing: resizing)
        // It may be Mission Control, whose frames must not become a window's own place. The whole list tells
        if reading.seenOrNil?.isProven == false { reading = sight.lookAtAll(and: ids, resizing: resizing) }
        // Without the permission no app can say it. The look that follows its return asks them
        if WindowPermission.shared.mayAsk {
            for id in sight.sizesToAsk {
                guard let window = windows[id] else { continue }
                outside.askSize(window) { [self] in
                    sight.appSays(id, $0)
                    lookSoon()
                }
            }
            // Mission Control passes. A window may have moved meanwhile, and without a request nobody else would look again
            if sight.hasSuspects || reading == .unusable(.missionControl) { lookAtRest() }
        }
        guard let seen = reading.seenOrNil else { return tell(.looked(nil)) }
        if !isForTheseDisplays(seen) {
            takeDisplays()
            return lookSoon()
        }
        var frames: [UInt32: CGRect?] = [:]
        for id in ids {
            switch seen[id] {
                // In its own Space it is as large as the display
                case .here where away.contains(id) || windows[id]?.inNativeSpace == true: frames[id] = .some(nil)
                case .here(let window):
                    frames[id] = .some(window.frame)
                    if state.windows[id]?.ask == nil { places[id] = nil }
                    note(id, at: window.frame)
                    told[id] = state.windows[id] == nil ? Rect(window.frame) : nil
                case .offScreen, .gone: frames[id] = .some(nil)
                case .notAsked, .unclear: break
            }
        }
        tell(.looked(frames))
        learnSmallestSizes()
        // Its windows that wait already may have a better corner
        if noteKeptIn(), !state.isPaused { RefreshOwner.shared.request(.layout, .globalObserver("kept in view")) }
        endAsks()
        let usable = displays.map { Rect($0.area) }
        for id in sentAway {
            guard let window = state.windows[id], window.ask == nil, window.goal != .hidden, let seen = window.seen else { continue }
            if !FramePlan.isHidden(Rect(seen), on: usable) { sentAway.remove(id) }
        }
    }

    /// A native fullscreen window that is on screen has a Space of its own in front of the workspace.
    private func displaysBehindFullscreen() -> Set<UInt32> { Set(windowsInFullscreenSpaces(windows.values.map { $0 }, displays).keys) }

    /// The one whose Space is in front there. Looks at the window list.
    func windowInFullscreenSpace(on display: MonitorInfo) -> Window? {
        windowsInFullscreenSpaces(Workspace.all.flatMap { $0.macOsNativeFullscreenWindowsContainer.children.filterIsInstance(of: Window.self) },
                                  [Display(id: display.displayID, frame: display.rect.cgRect, area: display.visibleRect.cgRect)])[display.displayID]
    }

    private func windowsInFullscreenSpaces(_ windows: [Window], _ displays: [Display]) -> [UInt32: Window] {
        let away = Dictionary(windows.filter(\.inNativeSpace).map { ($0.number, $0) }, uniquingKeysWith: { old, _ in old })
        if away.isEmpty { return [:] }
        guard let seen = sight.look(at: away.keys.sorted()).seenOrNil else { return [:] }
        return displays.reduce(into: [:]) { result, display in
            result[display.id] = seen.windows.first { away[$0.id] != nil && abs($0.frame.midX - display.frame.midX) <= 2 && $0.frame.width >= display.frame.width - 2 }.flatMap { away[$0.id] }
        }
    }

    // MARK: Displays, sleep and quit

    private struct Display: Equatable {
        let id: UInt32
        /// The owner's homes only know the usable part.
        let frame: CGRect
        let area: CGRect
        var known: SwitchOwner.Display { SwitchOwner.Display(id: id, area: area) }
    }

    private var displays: [Display] = []
    private var formerDisplays: [Display] = []

    /// They changed, or may have.
    func takeDisplays() {
        let new = globalUnsortedMonitorInfos.map { Display(id: $0.displayID, frame: $0.rect.cgRect, area: $0.visibleRect.cgRect) }
        if new.isEmpty || new == displays { return }
        formerDisplays.removeAll { old in new.contains { $0.known == old.known } }
        formerDisplays = Array((formerDisplays + displays.filter { old in !new.contains { $0.known == old.known } }).suffix(20))
        displays = new
        mismatches = 0
        tell(.displays(new.map(\.known)))
    }

    func locked() {
        interruptPan()
        tell(.lock)
    }
    func woke() { tell(.wake) }
    /// Apps that refused us may answer again.
    func tryAgain() {
        if plan == nil { return } // Nothing has been asked for yet
        sizedFor = [:]
        tell(.tryAgain)
    }

    /// `frames` go before what the owner wants. Needs no answer on the main thread, and never takes longer than `timeout`.
    func quit(_ frames: [UInt32: CGRect], timeout: Duration) {
        askForQuit(frames)
        _ = AppWriter.finish(outside.writers(), within: timeout)
    }

    func askForQuit(_ frames: [UInt32: CGRect]) {
        interruptPan()
        takeDisplays() // One may have gone a moment ago
        tell(.quit)
        nextLook?.cancel()
        for (id, frame) in frames.sorted(by: { $0.key < $1.key }) {
            guard let window = windows[id] ?? Window.all.first(where: { $0.number == id }), !window.inNativeSpace else { continue }
            // Made for a display that is gone by now. The owner knows better
            guard displays.contains(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) else { continue }
            let wanted = WantedFrame(topLeft: Point(x: frame.minX, y: frame.minY), size: frame.size)
            outside.note(window, wanted)
            outside.writer(window)?.ask(id, wanted)
        }
        bringOutStrays(frames)
    }

    // MARK: - What others ask

    /// Any window, also one that has no place yet.
    func glance(at window: Window) -> WindowGlance? { sight.glance(at: window.number) }

    /// See `FocusOwner.cameToFront`.
    func overlays(of pid: Int32) -> Set<UInt32> { sight.overlays(of: pid) }
    func isGone(_ id: UInt32) -> Bool { sight.isGone(id) }
    /// The windows of apps on the screen, front to back, also those that stay on top and file dialogs. Without bars, tooltips, and what programs
    /// that are no apps draw. Nil if the list can't be read.
    func order() -> [SeenWindow]? {
        let windows = sight.onScreen()
        if windows.isEmpty { return nil }
        return windows.filter {
            $0.layer >= 0 && !WindowGlance(layer: $0.layer, isOnScreen: true).isAboveAll && !FocusOwner.shared.isNoApp($0.pid)
                && (min($0.frame.width, $0.frame.height) >= 100 || Window.get(byId: OpaqueWindowId(UInt64($0.id))) != nil)
        }
    }
    /// The window server has it, but shows it nowhere: hidden, minimized or on another desktop.
    func isOffScreen(_ id: UInt32) -> Bool { sight.glance(at: id)?.isOnScreen == false }
    /// Those that people work in, and not what lies above everything.
    func windowsOnScreen() -> [UInt32] { sight.onScreen().filter { !WindowGlance(layer: $0.layer, isOnScreen: true).isAboveAll }.map(\.id) }
    func isOnScreen(_ id: UInt32) -> Bool { sight.glance(at: id)?.isOnScreen == true }
    /// The menu bar, or a menu of any app, also of the Dock.
    func isMenu(_ id: UInt32) -> Bool { sight.glance(at: id).map { $0.layer == CGWindowLevelForKey(.mainMenuWindow) || $0.layer == CGWindowLevelForKey(.popUpMenuWindow) } ?? false }

    /// A new window, before anybody has seen it on screen.
    func appears(_ id: UInt32, at rect: Rect?) { if state.windows[id] == nil { told[id] = rect ?? told[id] } }

    /// A native tab took the place of another one.
    func tabChanged(from old: UInt32, to new: UInt32) {
        (asks[new], told[new], corners[new], slots[new]) = (asks[old], told[old], corners[old], slots[old])
        (asks[old], told[old], corners[old], slots[old]) = (nil, nil, nil, nil)
        slotHomes[new] = slotHomes.removeValue(forKey: old)
        parkedAt[new] = parkedAt.removeValue(forKey: old)
        firstCorners[new] = firstCorners.removeValue(forKey: old)
        (places[old], places[new]) = (nil, places[old])
        (sizedFor[old], sizedFor[new]) = (nil, nil)
        refusals[old] = nil
        (askNumbers[new], carriedOut[new]) = (askNumbers[old], carriedOut[old])
        (askNumbers[old], carriedOut[old]) = (nil, nil)
        away.remove(new)
        if sentAway.remove(old) != nil { sentAway.insert(new) } else { sentAway.remove(new) }
        if state.windows[old] != nil { tell(.tab(from: old, to: new)) }
    }

    /// Where it is, as far as a command is concerned: home if it is hidden, where it was sent if it is on its way, else where
    /// it was seen last. Nil if nobody knows.
    func frame(of window: Window) -> Rect? {
        let id = window.number
        if asks[id] == nil, sight.isSuspect(id) { return nil }
        guard var frame = state.windows[id].flatMap(frame) ?? told[id] else { return nil }
        if let ask = asks[id] {
            frame = Rect(CGRect(origin: ask.topLeft?.asCGPoint ?? frame.topLeftCorner.asCGPoint, size: ask.size ?? frame.size))
        }
        return frame
    }

    private func frame(of it: SwitchOwner.Window) -> Rect? {
        if it.goal == .hidden || it.isFromHome, let home = it.home { return Rect(home.frame) }
        if it.ask != nil, case .at(let frame) = it.goal { return Rect(frame) }
        return it.seen.map { Rect($0) }
    }

    /// If it left the screen on its way, it was at one of them.
    func places(of id: UInt32) -> [CGRect] { places[id] ?? [] }

    private func note(_ id: UInt32, at frame: CGRect) {
        places[id] = Array(([frame] + (places[id] ?? []).filter { $0 != frame }).prefix(20)) // Some apps slide a window
    }

    /// Its app has made it too small to work in, and nobody has asked for that.
    func hasShrunk(_ window: Window) -> Bool {
        guard let it = state.windows[window.number], it.ask == nil, asks[window.number] == nil, it.seen?.size.isTooSmallToUse == true else { return false }
        if case .at(let frame) = it.goal { return !frame.size.isTooSmallToUse }
        return slots[window.number]?.isTooSmallToUse != true
    }

    /// It was asked away.
    func isHidden(_ window: Window) -> Bool { state.windows[window.number]?.goal == .hidden }

    /// It may still be in its corner, also if it was asked back.
    func mayBeParked(_ window: Window) -> Bool { state.windows[window.number].map { $0.goal == .hidden || $0.isFromHome } ?? false }

    /// Where it comes back to: where it was asked to go meanwhile, or from where it was hidden.
    /// The frame it was asked for, if it still stands exactly where it came to rest after that, with whatever size it took.
    func askedWhereItRests(_ window: Window) -> CGRect? {
        guard asks[window.number] == nil, let it = state.windows[window.number], it.ask == nil else { return nil }
        return it.seen.flatMap(it.asked)
    }

    func home(of window: Window) -> FramePlan.Home? {
        let home = state.windows[window.number].flatMap(home)
        guard let ask = asks[window.number], let topLeft = ask.topLeft, let display = ask.display,
              let size = ask.size ?? home?.size ?? window.lastFloatingSize else { return home }
        return FramePlan.Home(Rect(CGRect(origin: topLeft.asCGPoint, size: size)), on: display)
    }

    private func home(of it: SwitchOwner.Window) -> FramePlan.Home? {
        it.home.flatMap { home in (displays + formerDisplays.reversed()).first { $0.known == home.display }.map { FramePlan.Home(Rect(home.frame), on: Rect($0.frame)) } }
    }

    // periphery:ignore - for tests
    var waiting: String {
        "timer \(state.timer.map { $0 - time }.map(String.init) ?? "none"), look \(nextLook != nil), echo \(echoLook != nil), wish \(isWishDue), asks \(state.windows.filter { $0.value.ask != nil }.map { "\($0.key): \($0.value)" })"
    }

    // periphery:ignore - for tests
    /// Nothing is on its way, and nothing will happen by itself. Paused, nobody waits.
    var isAtRest: Bool {
        state.hasQuit || state.timer == nil && nextLook == nil && echoLook == nil && !isWishDue && state.windows.values.allSatisfy { $0.ask == nil }
    }
}

extension Window {
    /// The window server's number.
    @MainActor var number: UInt32 { (app as? MacApp)?.nativeWindowId(of: windowId) ?? UInt32(truncatingIfNeeded: windowId.rawId) }
}

extension Rect {
    init(_ rect: CGRect) { self.init(topLeftX: rect.minX, topLeftY: rect.minY, width: rect.width, height: rect.height) }
}
