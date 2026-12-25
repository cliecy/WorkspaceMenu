@testable import AppBundle
import AppKit
import Common
import DefiMacOS
import Testing

/// A judge that has never found anything proves nothing. On a perfect Mac it has nothing to say, and for each of its questions
/// there is one fault, put into one part, that it has to find.
@Suite(.serializedGlobally) @MainActor struct JudgeProofTest {
    @Test(arguments: [[FakeMac.Display.wide], [.wide, .right], FakeMac.Display.desk]) func aPerfectMacHasNoFindings(_ displays: [FakeMac.Display]) {
        let keys = ["workspace 2", "workspace 3", "workspace 4", "workspace-back-and-forth", "workspace 1", "focus right", "move-node-to-workspace 2", "workspace 2", "workspace 1"]
        let slow = MacSequence(world: .perfect(displays: displays), steps: keys.flatMap { [.key($0), .wait(1500)] }).run(isTraced: true)
        #expect(slow.findings.isEmpty, "\(slow.findings)\n\(slow.log)")
        let fast = MacSequence(world: .perfect(displays: displays), steps: keys.flatMap { [.key($0), .wait(40)] } + [.wait(2000)]).run(isTraced: true)
        #expect(fast.findings.isEmpty, "\(fast.findings)\n\(fast.log)")
        // The pointer follows the focus to another display, or to another window
        for what in [FakeMac.PointerFollows.display, .window] {
            let around: [MacStep] = ["focus-monitor right", "focus-monitor left", "workspace 2", "focus right", "focus left", "move-node-to-monitor --focus-follows-window right", "workspace 1", "workspace 3"].flatMap { [.key($0), .wait(1500)] }
            let followed = MacSequence(world: .following(what), steps: around).run(isTraced: true)
            #expect(followed.findings.isEmpty, "\(what): \(followed.findings)\n\(followed.log)")
        }
        // It ends, or crashes, and starts again
        let again: [MacStep] = [.key("workspace 2"), .wait(1500), .restart(isCrash: false, after: 500), .wait(1500), .key("workspace 3"), .wait(1500), .restart(isCrash: true, after: 500), .wait(1500), .key("workspace 1"), .wait(1500)]
        let restarted = MacSequence(world: .perfect(displays: displays), steps: again).run(isTraced: true)
        #expect(restarted.findings.isEmpty, "\(restarted.findings)\n\(restarted.log)")
    }

    @Test(arguments: Question.allCases) func findsItsFault(_ question: Question) {
        let fault = Fault.of(question), outcome = MacSequence(world: fault.world, steps: fault.steps).run(fault.sabotage(), isTraced: true)
        let red = Set(outcome.findings.map(\.question))
        #expect(red.contains(question), "\(outcome.findings)\n\(outcome.log)")
        #expect(red.subtracting(fault.also).subtracting([question]).isEmpty, "\(outcome.findings)\n\(outcome.log)")
    }

    /// The same with another workspace in between. Then only the last one has old windows.
    @Test(arguments: [Question.bare, .slides, .oldOverNew, .oldStays, .keysLate, .writes, .keysHidden, .homes, .corner, .inView, .place]) func findsItInABurst(_ question: Question) {
        let fault = Fault.of(question), outcome = MacSequence(world: fault.world, steps: [.key("workspace 3"), .wait(40)] + fault.steps).run(fault.sabotage(), isTraced: true)
        #expect(outcome.findings.contains { $0.question == question }, "\(outcome.findings)\n\(outcome.log)")
    }

    /// A window is in front as soon as it opens, and half a second later the one before it takes the keys back.
    @Test func findsThatANewWindowLosesTheKeys() {
        let steps: [MacStep] = [.key("workspace 2"), .wait(1500), .open(app: 2), .wait(3000)]
        let sabotage = Sabotage(hasRun: { engine, _ in engine.mac.later(2000.ms) { engine.mac.comesToFront(engine.mac.windows[2]!.app, engine.mac.windows[2]) } })
        let good = MacSequence(world: .perfect(), steps: steps).run(isTraced: true), bad = MacSequence(world: .perfect(), steps: steps).run(sabotage, isTraced: true)
        #expect(good.findings.isEmpty, "\(good.findings)\n\(good.log)")
        #expect(bad.findings.contains { $0.question == .keysWrong }, "\(bad.findings)\n\(bad.log)")
    }

    enum BrokenPicture: CaseIterable { case none, isNotAllowed, liesOnTheOtherDisplay, staysAfterTheSwitch, staysBesideTheWindow, isOld, isMissing }

    @Test(arguments: BrokenPicture.allCases) func findsABrokenPicture(_ fault: BrokenPicture) {
        var world = MacWorld.pictured
        if fault == .isNotAllowed { world.habits.allowsPictures = false }
        let sabotage: Sabotage = switch fault {
            case .none: Sabotage()
            case .isNotAllowed: Sabotage(mayTakePictures: { _ in true })
            case .liesOnTheOtherDisplay: Sabotage(pictures: { new, _ in new.map { RowPicture(window: $0.window, frame: $0.frame, area: $0.area.union(FakeMac.Display.right.area)) } })
            case .staysAfterTheSwitch: Sabotage(pictures: { new, before in new.isEmpty ? before : new })
            case .staysBesideTheWindow: Sabotage(pictures: { new, before in before.filter { old in !new.contains { $0.window == old.window } } + new })
            case .isOld: Sabotage(takesPicture: { $0 == 1 })
            case .isMissing: Sabotage(pictures: { _, _ in [] })
        }
        let next: [MacStep] = switch fault {
            case .staysBesideTheWindow: [.key("focus right"), .wait(3000)]
            case .isOld: [] // How old it is is asked at rest, so it has to be up then
            default: [.key("workspace 2"), .wait(3000)]
        }
        let outcome = MacSequence(world: world, steps: [.key("resize width +496"), .wait(4000)] + next).run(sabotage, isTraced: true)
        #expect(outcome.findings.isEmpty == (fault == .none), "\(outcome.findings)\n\(outcome.log)")
        #expect(fault == .none || outcome.findings.contains { $0.question == (fault == .isMissing ? .empty : .picture) }, "\(outcome.findings)\n\(outcome.log)")
    }

    enum BrokenRule: CaseIterable { case none, isNotBound, isNotSent, takesAlong }

    /// What the configuration says, and the panel: a workspace that is bound to a display, an app that always opens on one workspace, and a card that
    /// goes to a workspace without the person.
    @Test(arguments: BrokenRule.allCases) func findsABrokenRule(_ fault: BrokenRule) {
        var world = MacWorld.perfect(displays: [.wide, .right])
        (world.habits.binds, world.habits.sends) = (["1": 1, "2": 1, "3": 2], ["app1": "2"])
        let sabotage: Sabotage = switch fault {
            case .none: Sabotage()
            case .isNotBound: Sabotage(hasRun: { _, raw in
                guard raw == "workspace 2" else { return }
                config.workspaceToMonitorForceAssignment = [:]
                _ = unsafe testMonitorInfos[1].bindWorkspace(Workspace.get(byName: "1"))
            })
            case .isNotSent: Sabotage(hasRun: { _, _ in config.onWindowDetected = [] })
            case .takesAlong: Sabotage(hasRun: { _, raw in if raw.contains("--window-id") { _ = Workspace.get(byName: "2").focusWorkspace() } })
        }
        let first: [MacStep] = [.key("workspace 1"), .wait(1500), .key("workspace 2"), .wait(1500), .key("workspace 1"), .wait(1500)]
        let outcome = MacSequence(world: world, steps: first + [.card(0, to: 2), .wait(2500), .open(app: 1), .wait(2500)]).run(sabotage, isTraced: true)
        #expect(outcome.findings.isEmpty == (fault == .none), "\(outcome.findings)\n\(outcome.log)")
        #expect(fault == .none || outcome.findings.contains { [.homes, .shown].contains($0.question) }, "\(outcome.findings)\n\(outcome.log)")
    }

    /// The fingers have pictures of a row, and those stand still (1). Or they stay up when the fingers have gone and the windows are there (2).
    @Test(arguments: 0 ... 2) func findsPicturesThatDontFollow(_ fault: Int) {
        var world = MacWorld.scrolling
        (world.habits.covers, world.habits.swipesPictures) = (.works, true)
        let sabotage = Sabotage(hasRun: { engine, _ in
            engine.motion?.isLame = fault == 1
            engine.motion?.isStuck = fault == 2
        })
        let steps: [MacStep] = [.key("focus right"), .wait(2000), .point(0), .panAndHold(-400, ms: 400), .wait(300), .lift, .wait(6000)]
        let outcome = MacSequence(world: world, steps: steps).run(sabotage, isTraced: true)
        #expect(outcome.findings.isEmpty == (fault == 0), "\(outcome.findings)\n\(outcome.log)")
        #expect(fault == 0 || outcome.findings.contains { $0.question == (fault == 1 ? .fingers : .cover) }, "\(outcome.findings)\n\(outcome.log)")
    }

    /// A window as wide as its display, and another display beside it. As soon as the fingers have the row it goes to its corner.
    @Test func findsARowThatLeavesItsDisplayEmpty() {
        var world = MacWorld.perfect(displays: [.wide, .right], windows: [.init(app: 0, workspace: 1), .init(app: 1, workspace: 3)])
        world.layouts = [1: .scrolling]
        world.habits.hasSeparateSpaces = true
        for isBroken in [false, true] {
            var isGone = false
            let run = MacRun(world, Fault.app { $0.moves = { _, id, point, go in id == 1 && isGone ? .answer(()) : go(point) } }, isTraced: true)
            run.does("resize width +2000; wait 1500; point 0; panHold -300 400")
            if isBroken, let window = run.mac.windows[1] {
                run.mac.put(window, at: CGRect(origin: CGPoint(x: 1919, y: 1079), size: window.own.size))
                isGone = true
            }
            run.does("wait 900")
            isGone = false
            run.does("lift; wait 3000")
            let outcome = run.end()
            #expect(outcome.findings.contains { $0.question == .fingers } == isBroken && (isBroken || outcome.findings.isEmpty), "\(outcome.findings)\n\(outcome.log)")
        }
    }

    /// Some apps always put a window a bit lower than they were asked to. That can't be helped, but it must not add up.
    @Test(arguments: [false, true]) func findsAWindowThatCreeps(_ addsUp: Bool) {
        var world = MacWorld.perfect(displays: [.wide], windows: [.init(app: 0, workspace: 1, isFree: true, frame: CGRect(x: 400, y: 300, width: 640, height: 480)), .init(app: 1, workspace: 2)])
        world.apps[0].traits.shift = CGPoint(x: 0, y: 6)
        var visits: CGFloat = 0
        let sabotage = Fault.app { $0.moves = { app, _, point, go in
            if app.isInView(point), addsUp { visits += 1 }
            return go(Point(x: point.x, y: point.y + 6 * visits))
        } }
        let outcome = MacSequence(world: world, steps: (0 ..< 3).flatMap { _ in [.key("workspace 2"), .wait(1500), .key("workspace 1"), .wait(1500)] }).run(sabotage, isTraced: true)
        #expect(outcome.findings.contains { $0.question == .place } == addsUp, "\(outcome.findings)\n\(outcome.log)")
        #expect(addsUp || outcome.findings.isEmpty, "\(outcome.findings)\n\(outcome.log)")
    }
}

/// One fault, and what else a person would see because of it.
@MainActor
private struct Fault {
    var also: Set<Question> = []
    var world = MacWorld.perfect()
    /// From workspace 1 with windows 1 and 5 to workspace 2 with 2 and 6.
    var steps: [MacStep] = [.key("workspace 2"), .wait(3000)]
    /// Made anew for each run, because some of them count.
    let sabotage: () -> Sabotage

    static func of(_ question: Question) -> Fault {
        switch question {
            // The new windows say yes and come so late that nobody can wait for them
            case .bare: Fault(also: [.keysLate]) { app { $0.moves = { app, id, point, go in if app.isInView(point) { app.later(700.ms) { _ = go(point) }; return .answer(()) } else { return go(point) } } } }
            // The flag isn't switched off, and nobody notices
            case .slides: Fault(also: [.oldOverNew, .oldStays], world: .perfect(flag: true)) { app { $0.flag = { _, value, go in value ? go() : .answer(()) } } }
            // In view it takes one size, and then the right one
            case .sizes: Fault(also: [.writes, .bare]) {
                app { $0.moves = { app, id, point, go in
                    let reply = go(point)
                    guard app.isInView(point), let size = app.mac.windows[id]?.own.size else { return reply }
                    _ = app.fake.setSize(id, CGSize(width: size.width - 100, height: size.height), limit: .seconds(1))
                    app.later(20.ms) { _ = app.fake.setSize(id, size, limit: .seconds(1)) }
                    return reply
                } }
            }
            // Window 4 is on workspace 4, and nobody has asked for that
            case .flashes: Fault { ran { engine, _ in
                guard let window = engine.mac.windows[4] else { return }
                let before = window.own
                engine.mac.put(window, at: CGRect(x: 300, y: 300, width: 400, height: 300))
                engine.mac.later(30.ms) { engine.mac.put(window, at: before) }
            } }
            case .oldOverNew: Fault { parks(after: 250.ms) }
            case .oldStays: Fault(also: [.oldOverNew]) { parks(after: 900.ms) }
            case .keysLate: Fault(also: [.keysHidden]) { fronts { _ in 300.ms } }
            // The app from workspace 2 comes when the person is on workspace 3 already, and what the engine does about it takes effect late
            case .keysTaken: Fault(steps: [.key("workspace 2"), .wait(40), .key("workspace 3"), .wait(3000)]) { fronts { [300.ms, 0, 900.ms][min($0, 2)] } }
            case .writes: Fault { app { $0.moves = { _, _, point, go in
                for _ in 0 ..< 4 { _ = go(point) }
                return go(point)
            } } }
            case .cover: Fault(world: .perfect(covers: .works), steps: [.key("workspace 2"), .wait(6000)]) { ran { engine, _ in engine.motion?.isStuck = true } }
            // Two windows of a workspace in view, and the keys stay where they were
            case .keysWrong: Fault(also: [.model], steps: [.key("focus right"), .wait(3000)]) { fronts { _ in nil } }
            case .keysHidden: Fault(also: [.keysWrong, .model]) { fronts { _ in nil } }
            case .shown: Fault(also: [.flashes]) { ran { _, command in if command == "workspace 2" { _ = Workspace.get(byName: "3").focusWorkspace() } } }
            // The first app shows again when another workspace comes
            case .unhidden: Fault(also: [.order], steps: [.hide(app: 0), .wait(1500), .key("workspace 2"), .wait(3000)]) { ran { engine, _ in for app in engine.mac.apps { engine.mac.unhide(app) } } }
            // Window 3 is on workspace 3
            case .homes: Fault { ran { engine, _ in
                engine.window(3)?.bind(to: Workspace.get(byName: "4").rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            } }
            // Beside it there are two windows, one above the other, and another one than the rule says gets the focus
            case .direction: Fault(world: .stacked, steps: [.key("focus --boundaries all-monitors-outer-frame right"), .wait(3000)]) { ran { engine, _ in _ = engine.window(3)?.focusWindow() } }
            // Window 6 has the keys, and `close` goes to the one beside it
            case .closes: Fault(steps: [.key("workspace 2"), .wait(1500), .key("close"), .wait(3000)]) { Sabotage(closes: { _, _ in 2 }) }
            case .closesNone: Fault(steps: [.key("workspace 2"), .wait(3000), .key("close"), .wait(3000)]) { Sabotage(closes: { _, _ in 0 }) }
            // App 0 has another window on workspace 2, and quits all the same
            case .quits: Fault(world: .perfect(windows: [0, 1, 0, 1].enumerated().map { .init(app: $1, workspace: $0 / 2 + 1) }), steps: [.key("close --quit-if-last-window"), .wait(3000)]) {
                Sabotage(ends: { _, _ in true })
            }
            case .quitsNot: Fault(steps: [.key("workspace 2"), .wait(3000), .key("close --quit-if-last-window"), .wait(3000)]) { Sabotage(ends: { _, _ in false }) }
            case .lost: Fault {
                var sabotage = ran { engine, _ in engine.window(3)?.bind(to: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST) }
                sabotage.kind = { $0 == 3 ? .popup : .window }
                return sabotage
            }
            // Window 6 says yes and stays in its corner
            case .corner: Fault(also: [.writes, .oldOverNew]) { app { $0.moves = { app, id, point, go in id == 6 && app.isInView(point) ? .answer(()) : go(point) } } }
            // Window 5 says yes and stays in view
            case .inView: Fault(also: [.oldOverNew, .oldStays]) { app { $0.moves = { app, id, point, go in id == 5 && !app.isInView(point) ? .answer(()) : go(point) } } }
            // Window 6 comes to a place beside its own, whatever it is asked for
            case .place: Fault(also: [.bare, .writes, .oldOverNew]) { app { $0.moves = { app, id, point, go in go(id == 6 && app.isInView(point) ? Point(x: point.x + 40, y: point.y) : point) } } }
            // Window 2 shows another tab, and the one before still counts as shown
            case .hole: Fault(steps: [.key("workspace 2"), .wait(1500), .tab(-2), .wait(3000)]) { Sabotage(isOnASpace: { $1 || $0.place == .behindTab }) }
            // Four columns, and the left one of the two in view comes to a place where it covers the other
            case .strip: Fault(also: [.place, .writes, .oldOverNew, .slides], world: .scrolling, steps: [.key("focus right"), .wait(1500), .key("focus right"), .wait(3000)]) {
                app { $0.moves = { app, id, point, go in go(id == 2 && app.isInView(point) ? Point(x: point.x + 300, y: point.y) : point) } }
            }
            // The row goes with the fingers, and one of its windows stays where it is
            case .fingers: Fault(also: [.place, .strip], world: .scrolling, steps: [.point(0), .panAndHold(-400, ms: 400), .wait(300), .lift, .wait(3000)]) {
                app { $0.moves = { app, id, point, go in id == 2 && app.isInView(point) ? .answer(()) : go(point) } }
            }
            // A column of the first display comes to a place that is on the second one
            case .beside: Fault(also: [.place, .strip, .writes, .slides], world: .scrolling(displays: [.wide, .right]), steps: [.key("focus right"), .wait(1500), .key("focus right"), .wait(3000)]) {
                app { $0.moves = { app, id, point, go in go(id == 3 && app.isInView(point) ? Point(x: 2100, y: point.y) : point) } }
            }
            // The column with the focus is in the middle. Too little of the next one would be on this display, and so there is nothing beside it
            case .empty: Fault(world: .scrolling(displays: [.wide, .right]), steps: [.key("focus right"), .wait(3000)]) { ran { _, _ in _ = strips["1"]?.strip.center() } }
            // On its way one of them goes back again and again
            case .glides: Fault(also: [.strip, .writes], world: .scrolling(displays: [.wide], glides: true), steps: [.key("focus right"), .wait(1500), .key("focus right"), .wait(1500), .key("focus right"), .wait(3000)]) {
                var count = 0
                return app { $0.moves = { app, id, point, go in
                    count += id == 3 && app.isInView(point) ? 1 : 0
                    return go(id == 3 && count % 4 == 3 ? Point(x: point.x + 90, y: point.y) : point)
                } }
            }
            // It stands beside the place that the row has for its window
            case .picture: Fault(world: .pictured, steps: [.key("resize width +496"), .wait(3000)]) {
                Sabotage(pictures: { new, _ in new.map { RowPicture(window: $0.window, frame: $0.frame.offsetBy(dx: -300, dy: 0), area: $0.area) } })
            }
            // Its two tiles have changed places
            case .order: Fault { ran { engine, _ in if let a = engine.window(2), let b = engine.window(6) { swapWindows(mruDominant: a, b) } } }
            // Behind the back of the person one of their tiles gets wider while its workspace is hidden
            case .stays: Fault(steps: [.key("workspace 2"), .wait(1500), .key("workspace 1"), .wait(3000)]) { ran { engine, command in
                if command == "workspace 2", let window = engine.window(1) { window.setWeight(.h, window.getWeight(.h) + 300) }
            } }
            // "Yes, it is on again"
            case .flag: Fault(world: .perfect(flag: true)) { app {
                $0.flag = { app, value, go in value ? .answer(()) : go() }
                $0.isFlagOn = { app in true }
            } }
            case .waiting: Fault { ran { engine, _ in engine.mac.later(100_000.ms) {} } }
            // It looks again and again
            case .busy: Fault { ran { engine, _ in
                @MainActor func looks() { engine.mac.clock.after(500.ms) { engine.mac.main.post("fault") { looks() } } }
                looks()
            } }
            // Without a command the focus of the engine is another one, long after everything else
            case .model: Fault { ran { engine, _ in engine.mac.later(2500.ms) { engine.mac.main.post("fault") { _ = engine.window(2)?.focusWindow() } } } }
            // Nothing of the file is left
            // The focus goes to the display on the right, and the pointer stays
            case .pointer: Fault(world: .following(.display), steps: [.key("focus-monitor right"), .wait(3000)]) { Sabotage(pointer: { _ in nil }) }
            case .restart: Fault(steps: [.restart(isCrash: false, after: 500), .wait(3000)]) { Sabotage(restores: { _ in nil }) }
            case .blocked: Fault { ran { engine, _ in engine.mac.later(1500.ms) { engine.mac.main.post("fault") { engine.mac.main.spend(150.ms) } } } }
        }
    }

    static func app(_ change: @escaping (inout FaultyApp) -> Void) -> Sabotage {
        Sabotage(app: { app in
            var faulty = FaultyApp(fake: app)
            change(&faulty)
            return faulty
        })
    }

    /// Windows go into their corner this much later than they say.
    private static func parks(after delay: Micro) -> Sabotage {
        app { $0.moves = { app, id, point, go in
            if app.isInView(point) { return go(point) }
            app.later(delay) { _ = go(point) }
            return .answer(())
        } }
    }

    private static func ran(_ body: @escaping @MainActor (EngineOnMac, String) -> Void) -> Sabotage { Sabotage(hasRun: body) }

    /// Each time an app is to come to the front it comes this much later, or never. The count is from the first command on.
    private static func fronts(_ delay: @escaping (Int) -> Micro?) -> Sabotage {
        var count = 0
        return Sabotage(activate: { engine, _, goOn in
            guard engine.isJudged else { return goOn() }
            count += 1
            if let delay = delay(count - 1) { engine.mac.later(delay, goOn) }
        })
    }
}

/// Between a writer and its app. What isn't changed goes on to the app.
struct FaultyApp: WriterApp, @unchecked Sendable {
    let fake: FakeApp
    var mac: FakeMac { fake.mac }
    var moves: (FaultyApp, UInt32, Point, @escaping (Point) -> AppReply<Void>) -> AppReply<Void> = { $3($2) }
    var flag: (FaultyApp, Bool, () -> AppReply<Void>) -> AppReply<Void> = { $2() }
    var isFlagOn: ((FaultyApp) -> Bool)?

    private var isOn: Bool { mac.watcher != nil }

    /// Only the thread for an app can ask it for something.
    func later(_ delay: Micro, _ body: @escaping () -> Void) {
        nonisolated(unsafe) let body = body
        mac.later(delay) { fake.thread.run { unsafe body() } }
    }

    func isInView(_ point: Point) -> Bool { !mac.isOutOfSight(CGRect(x: point.x, y: point.y, width: 200, height: 200)) }

    func readFlag(limit: Duration) -> AppReply<Bool> { isOn ? isFlagOn.map { .answer($0(self)) } ?? fake.readFlag(limit: limit) : fake.readFlag(limit: limit) }
    func setFlag(_ value: Bool, limit: Duration) -> AppReply<Void> { isOn ? flag(self, value) { fake.setFlag(value, limit: limit) } : fake.setFlag(value, limit: limit) }
    func readFrame(_ window: UInt32, limit: Duration) -> AppReply<CGRect> { fake.readFrame(window, limit: limit) }
    func setTopLeft(_ window: UInt32, _ topLeft: Point, limit: Duration) -> AppReply<Void> {
        isOn ? moves(self, window, topLeft) { fake.setTopLeft(window, $0, limit: limit) } : fake.setTopLeft(window, topLeft, limit: limit)
    }
    func setSize(_ window: UInt32, _ size: CGSize, limit: Duration) -> AppReply<Void> { fake.setSize(window, size, limit: limit) }
    func raise(_ window: UInt32, limit: Duration) -> AppReply<Void> { fake.raise(window, limit: limit) }
}

extension MacWorld {
    /// Window 1 is in the upper half of the first display, and beside it are 2 and 3, one above the other.
    fileprivate static var stacked: MacWorld {
        var world = MacWorld.perfect(displays: [.wide, FakeMac.Display(2, CGRect(x: 1920, y: 0, width: 1080, height: 1920))], windows: [1, 3, 3, 1].enumerated().map { Window(app: $0, workspace: $1) })
        world.layouts = [1: .shaped(.evenSplit), 3: .shaped(.evenSplit)]
        return world
    }

    /// Four windows on workspace 1, two of them in view.
    fileprivate static var scrolling: MacWorld { .scrolling(displays: [.wide]) }
    fileprivate static func scrolling(displays: [FakeMac.Display], glides: Bool = false) -> MacWorld {
        var world = MacWorld.perfect(displays: displays, windows: (0 ..< 4).map { Window(app: $0, workspace: 1) })
        world.habits.glides = glides
        world.layouts = [1: .scrolling]
        return world
    }

    /// Beside a column as wide as 1456 points there is no room for a window, so the picture of the next one stands there.
    fileprivate static var pictured: MacWorld {
        var world = MacWorld.scrolling(displays: [.wide, .right])
        (world.habits.allowsPictures, world.habits.hasSeparateSpaces, world.habits.glides) = (true, true, true)
        return world
    }

    /// Two displays, and the pointer follows the focus.
    fileprivate static func following(_ what: FakeMac.PointerFollows) -> MacWorld {
        var world = MacWorld.perfect(displays: [.wide, .right])
        world.habits.pointerFollows = what
        return world
    }

    fileprivate static func perfect(flag: Bool = false, covers: FakeMac.Covers = .none) -> MacWorld {
        var world = MacWorld.perfect(displays: [.wide])
        for index in world.apps.indices { world.apps[index].flag = flag }
        world.habits.covers = covers
        return world
    }
}
