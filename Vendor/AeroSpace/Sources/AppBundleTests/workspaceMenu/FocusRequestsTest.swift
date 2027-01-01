@testable import AppBundle
import Common
import Testing

/// The rules for the focus, without apps, windows or an engine. Times are milliseconds.
struct FocusRequestsTest {
    private let requests = Rules()
    private let start = ContinuousClock.now
    private let one = Self.target(1), two = Self.target(2), nine = Self.target(9), desktop = FocusRequests.Target.desktop

    private static func target(_ number: UInt64, pid: Int32? = nil) -> FocusRequests.Target { .init(window: OpaqueWindowId(number), pid: pid ?? Int32(number)) }
    private func at(_ time: Int) -> ContinuousClock.Instant { start + .milliseconds(time) }

    /// A command decides, asks and sends.
    private func go(_ target: FocusRequests.Target, _ time: Int) -> [FocusRequests.Action] {
        requests.decided(by: requests.nextNumber())
        _ = requests.asked(target, now: at(time))
        return requests.send(requests.newest!.number, now: at(time))
    }

    /// macOS is asked and answers at once.
    private func report(_ target: FocusRequests.Target, _ time: Int, here: Bool = false) -> [FocusRequests.Action] {
        requests.reported(.window(target, isElsewhere: !here), read: requests.nextNumber(), now: at(time))
    }
    private func reportNothing(_ time: Int) -> [FocusRequests.Action] { requests.reported(.nothing, read: requests.nextNumber(), now: at(time)) }
    private func reportPopup(pid: Int32, _ time: Int) -> [FocusRequests.Action] { requests.reported(.popup(pid: pid), read: requests.nextNumber(), now: at(time)) }
    private func comes(_ pid: Int32, _ time: Int, isByShortcut: Bool = false) -> [FocusRequests.Action] {
        requests.cameToFront(pid: pid, isByShortcut: isByShortcut, now: at(time))
    }

    /// The app stays in front unless told otherwise.
    private func ends(_ window: FocusRequests.Target, _ time: Int, isAppGone: Bool = false, inFront: Int32? = nil) -> Bool {
        requests.ended(window, isAppGone: isAppGone, inFront: inFront ?? (isAppGone ? nil : window.pid), now: at(time))
    }

    /// Judge 29. The second time it comes is no choice of the user either.
    @Test func anAppThatWasAskedTwiceIsLateTwice() {
        arrive(two, 0)
        _ = go(one, 2000)
        requests.insisted(pid: 1, now: at(2050))
        _ = go(two, 2080)
        for time in [2120, 2170] {
            _ = comes(1, time)
            #expect(follows(report(one, time, here: true)) == nil && requests.newest?.target == two)
            _ = comes(2, time + 10)
            _ = report(two, time + 10, here: true)
        }
        #expect(requests.newest?.target == two && requests.newest?.state == .confirmed)
    }

    /// The pictures of a slide show it on top before macOS does.
    @Test func aWindowIsRaisedFromTheCommandUntilItIsThere() {
        arrive(one, 0)
        #expect(!requests.isToRaise(one) && requests.isToRaise(two))
        requests.decided(by: requests.nextNumber())
        #expect(requests.isToRaise(two), "Not asked yet")
        _ = requests.asked(two, now: at(100))
        #expect(requests.isToRaise(two))
        _ = requests.send(requests.newest!.number, now: at(100))
        #expect(requests.isToRaise(two))
        _ = comes(2, 110)
        _ = report(two, 110)
        #expect(!requests.isToRaise(two))
    }

    /// It is asked for and comes at once.
    private func arrive(_ target: FocusRequests.Target, _ time: Int) {
        _ = go(target, time)
        _ = comes(target.pid, time)
        #expect(report(target, time) == [] && requests.newest?.state == .confirmed && requests.newest?.target == target)
    }

    private func sends(_ actions: [FocusRequests.Action]) -> [OpaqueWindowId] {
        actions.compactMap { if case .send(let id, _) = $0 { id } else { nil } }
    }
    private func follows(_ actions: [FocusRequests.Action]) -> OpaqueWindowId? {
        actions.compactMap { if case .follow(let id) = $0 { id } else { nil } }.last
    }
    private func check(_ actions: [FocusRequests.Action]) -> (number: Int, at: ContinuousClock.Instant)? {
        actions.compactMap { if case .check(let number, let at) = $0 { (number, at) } else { nil } }.last
    }

    // MARK: Requests

    @Test func onlyAMatchingReportConfirms() {
        arrive(one, 0)
        #expect(sends(go(two, 100)) == [2])
        #expect(report(one, 110) == [] && requests.newest?.state == .sent) // Not there yet
        #expect(comes(2, 115) == [] && requests.newest?.state == .sent) // Which window it has isn't known yet
        #expect(report(two, 120) == [] && requests.newest?.state == .confirmed && requests.isInFront(2))
    }

    @Test func aRequestIsSentOnceAndOnlyWhileItIsTheNewest() {
        _ = requests.asked(one, now: at(0))
        let first = requests.newest!.number
        #expect(requests.asked(two, now: at(1)) == [.withdraw])
        #expect(requests.send(first, now: at(2)) == [])
        let second = requests.newest!.number
        #expect(sends(requests.send(second, now: at(3))) == [2] && requests.send(second, now: at(4)) == [])
        // Asking again for what is under way
        #expect(requests.asked(two, now: at(5)) == [] && requests.newest?.state == .sent)
    }

    /// Cmd-N right after a key. The app has another window than the one it was asked for because the user has opened it.
    @Test(arguments: [true, false]) func aWindowThatOpenedAfterTheRequestIsFollowed(isNew: Bool) {
        let asked = Self.target(5, pid: 7), other = Self.target(6, pid: 7)
        arrive(one, 0)
        _ = go(asked, 100)
        _ = comes(7, 150)
        let actions = requests.reported(.window(other, isElsewhere: false, isNew: isNew), read: requests.nextNumber(), now: at(200))
        #expect(follows(actions) == (isNew ? 6 : nil) && requests.newest?.target == (isNew ? other : asked))
        // On another workspace nobody sees that it is new
        _ = go(asked, 3000)
        #expect(follows(requests.reported(.window(Self.target(8, pid: 7), isElsewhere: true, isNew: true), read: requests.nextNumber(), now: at(3050))) == nil)
    }

    /// The key was pressed before, and the command still waits for a slow app (seed 2172).
    @Test(arguments: [true, false]) func aWindowThatComesByItselfDoesNotOverruleAKey(isChosen: Bool) {
        arrive(one, 0)
        let key = requests.nextNumber()
        if isChosen { requests.pressed(isCommand: true) }
        #expect(follows(report(nine, 3000)) == 9 && requests.isOverruled(key) == isChosen)
    }

    /// Cmd-Tab, and the app that comes was also on its way by itself. Then a shortcut, and only after that another app (seed 3264).
    @Test(arguments: [true, false]) func aShortcutEndsTheWaitForTheAppOfCommandTab(hasShortcut: Bool) {
        arrive(one, 0)
        _ = go(two, 100)
        _ = go(one, 101)
        requests.pressed(isCommand: true)
        _ = comes(2, 150)
        let key = requests.nextNumber()
        if hasShortcut { requests.usedShortcut() }
        _ = comes(9, 200)
        #expect(requests.isOverruled(key) != hasShortcut)
    }

    /// Claude's quick entry closes before its slow app says that it had the keyboard. What the app names then is macOS's pick.
    @Test(arguments: [nil, false, true] as [Bool?]) func anOverlayThatClosedBeforeItsAppAnswered(command: Bool?) {
        let main = Self.target(5, pid: 7)
        arrive(one, 0)
        if let command { requests.pressed(isCommand: command) }
        _ = comes(7, 3000)
        requests.overlayClosed(pid: 7)
        #expect((follows(report(main, 3200)) == 5) == (command == true)) // Cmd-Tab is about the app
        #expect(requests.isUnasked == (command != true)) // The window of the model is asked for again
        // Only this time
        arrive(one, 5000)
        _ = comes(7, 8000)
        #expect(follows(report(main, 8001)) == 5)
    }

    /// ⌘V in the window of the newest request, while an app that was asked for before it still comes (focus-3).
    @Test(arguments: [true, false]) func aShortcutOfTheAppInFrontIsNoCommandTab(isTyped: Bool) {
        _ = go(one, 0)
        _ = go(two, 100)
        _ = comes(2, 150)
        _ = report(two, 151, here: true)
        requests.pressed(isCommand: true)
        let actions = comes(1, 400, isByShortcut: isTyped) + report(one, 420)
        #expect(follows(actions) == (isTyped ? nil : 1))
        #expect(sends(actions).contains(2) == isTyped)
        // What the shortcut opens is followed
        guard isTyped else { return }
        _ = comes(2, 500)
        _ = report(two, 501, here: true)
        requests.pressed(isCommand: true)
        #expect(follows(comes(9, 600, isByShortcut: true) + report(nine, 620)) == 9)
    }

    /// Judge 11, seed 246: a burst, then Cmd-Tab. An app from the burst comes before the one that was chosen.
    @Test(arguments: [true, false]) func aLateAppDoesNotUseUpCommandTab(saysItsWindow: Bool) {
        arrive(one, 0)
        let three = Self.target(3), four = Self.target(4)
        _ = go(three, 100)
        _ = go(one, 101)
        _ = go(two, 102)
        requests.pressed(isCommand: true)
        _ = comes(3, 150)
        if saysItsWindow { _ = report(three, 151) } // It can be the chosen one. Nobody knows yet
        _ = comes(4, 200)
        #expect(follows(report(four, 201)) == 4 && requests.newest?.target == four)
        // Once
        _ = comes(2, 250)
        #expect(follows(report(two, 251)) == nil)
    }

    /// The click brought its app, and not the request from before, which is still on its way.
    @Test func aClickIsNoAnswerToAnEarlierRequest() {
        arrive(one, 0)
        _ = go(two, 100)
        _ = go(nine, 101)
        _ = requests.clicked(two, now: at(102))
        #expect(follows(comes(2, 102)) == 2)
        #expect(report(two, 103, here: true) == [])
        requests.pressed(isCommand: true)
        _ = comes(1, 104)
        #expect(follows(report(one, 104)) == 1)
        _ = comes(2, 180)
        #expect(follows(report(two, 181)) == nil && requests.newest?.target == one)
        // And only that one
        _ = comes(1, 190)
        #expect(report(one, 191, here: true) == [])
        _ = comes(2, 1500)
        #expect(follows(report(two, 1501)) == 2)
    }

    @Test func whatIsInFrontIsNotAskedFor() {
        arrive(one, 0)
        _ = requests.asked(one, now: at(10))
        #expect(requests.newest?.state == .confirmed && requests.send(requests.newest!.number, now: at(10)) == [])
        _ = reportNothing(20) // The desktop, or a panel
        _ = requests.asked(one, now: at(30))
        #expect(sends(requests.send(requests.newest!.number, now: at(30))) == [1])
    }

    @Test func anOlderCommandNoLongerDecides() {
        let old = requests.nextNumber(), new = requests.nextNumber()
        requests.decided(by: old)
        #expect(!requests.isOverruled(old))
        requests.decided(by: new)
        #expect(requests.isOverruled(old) && !requests.isOverruled(new))
        requests.decided(by: old)
        _ = requests.asked(nine, now: at(0))
        #expect(!requests.isUnasked)
    }

    @Test func aReadFromBeforeTheNewestRequestIsDropped() {
        arrive(one, 0)
        let read = requests.nextNumber()
        _ = go(two, 10)
        #expect(requests.reported(.window(nine, isElsewhere: true), read: read, now: at(20)) == [])
        // It was in front before the request, so it is no news afterwards either
        #expect(report(nine, 30) == [] && requests.newest?.target == two)
        #expect(report(two, 40) == [] && requests.newest?.state == .confirmed)
    }

    @Test func anOlderReadThatAnswersLastIsDropped() {
        _ = go(one, 0)
        let slow = requests.nextNumber()
        #expect(report(one, 10) == [])
        #expect(requests.reported(.window(two, isElsewhere: true), read: slow, now: at(20)) == [] && requests.isInFront(1))
    }

    // MARK: Late apps

    @Test(arguments: [false, true]) func aLateAppChangesNothingAndTheNewestIsSentOnceMore(isTold: Bool) {
        _ = go(one, 0); arrive(nine, 40)
        // macOS says that the app came, or the next read finds it in front
        let actions = isTold ? comes(1, 1040) : report(one, 1040)
        #expect(sends(actions) == [9] && check(actions)?.at == at(1540) && follows(actions) == nil)
        #expect(report(one, 1050) == []) // Still in front until the other app comes
        #expect(comes(9, 1055) == [] && report(nine, 1060) == [] && requests.newest?.state == .confirmed)
    }

    /// Nobody told us why. Within a second of the command that means that the user has done nothing. The time counts from when
    /// the app came, not from when it says which window it has.
    @Test(arguments: [FocusRequests.Target.desktop, target(9)]) func whatComesByItselfRightAfterACommandIsNotFollowed(_ target: FocusRequests.Target) {
        for (time, answer) in [(100, 101), (999, 1300), (1001, 1002)] {
            requests.reset()
            arrive(target, 0)
            _ = comes(2, time)
            let actions = report(two, answer)
            #expect(time < 1000 ? sends(actions) == [target.window] && follows(actions) == nil : follows(actions) == 2)
        }
    }

    @Test(arguments: ["Command", "Option", "a click"]) func whatTheUserBringsRightAfterACommandIsFollowed(_ how: String) {
        arrive(nine, 0)
        if how == "a click" { _ = requests.clicked(nil, now: at(90)) } else { requests.pressed(isCommand: how == "Command") }
        _ = comes(2, 100)
        #expect(follows(report(two, 101)) == 2)
    }

    /// The user has started a program, or has swiped to a Space. No key and no click says so.
    /// A command waits for the app in front, and Cmd-Tab or a click in the Dock comes before it decides (s9).
    @Test(arguments: ["Command", "a click"]) func whatTheUserPicksWhileACommandWaitsIsFollowed(_ how: String) {
        arrive(nine, 0)
        let command = requests.nextNumber()
        if how == "a click" { _ = requests.clicked(nil, now: at(90)) } else { requests.pressed(isCommand: true) }
        requests.decided(by: command)
        _ = requests.asked(one, now: at(100))
        _ = requests.send(requests.newest!.number, now: at(100))
        let actions = comes(2, 130) + report(two, 131)
        #expect(follows(actions) == 2)
        _ = comes(1, 170) // Late
        #expect(follows(report(one, 171)) == nil && requests.newest?.target == two)
    }

    /// The app of the clicked window is slow, and the Dock was clicked since. An earlier key had asked for that app too (judge 28).
    @Test(arguments: [true, false]) func aClickInTheDockIsNewerThanTheAnswerToTheClickBefore(isRead: Bool) {
        _ = go(nine, 0)
        _ = go(one, 40)
        _ = comes(1, 60)
        _ = report(one, 61, here: true)
        _ = requests.clicked(two, now: at(100))
        _ = requests.clicked(nil, now: at(160))
        #expect(follows(comes(2, 170)) == 2)
        if isRead { _ = report(two, 175, here: true) }
        let actions = comes(9, 200) + report(nine, 215)
        #expect(follows(actions) == 9 && sends(actions).isEmpty)
    }

    /// A link in the window that has just got the focus opens in an app on another workspace (focus-4).
    @Test(arguments: [true, false]) func whatAClickInTheFocusedWindowOpensIsFollowed(isClicked: Bool) {
        _ = go(two, 0)
        _ = comes(2, 50)
        _ = report(two, 51, here: true)
        if isClicked { _ = requests.clicked(two, now: at(700)) }
        #expect(follows(comes(9, 800) + report(nine, 820)) == (isClicked ? 9 : nil))
        // The click doesn't count for the next command
        _ = go(two, 1000)
        _ = comes(2, 1050)
        _ = report(two, 1051, here: true)
        #expect(follows(comes(9, 1200) + report(nine, 1220)) == nil)
    }

    @Test(arguments: [true, false]) func aNewWindowOrASpaceIsFollowedRightAfterACommand(isNew: Bool) {
        arrive(nine, 0)
        _ = comes(2, 100)
        let actions = requests.reported(.window(two, isElsewhere: true, isNew: isNew, hasSpace: !isNew), read: requests.nextNumber(), now: at(101))
        #expect(follows(actions) == 2)
    }

    @Test func whatComesWhileTheRequestIsStillOnItsWayIsLate() {
        _ = go(nine, 0)
        _ = comes(2, 100)
        #expect(sends(report(two, 110)) == [9])
        _ = comes(9, 120); _ = report(nine, 120)
        _ = comes(2, 1200)
        #expect(follows(report(two, 1201)) == 2)
    }

    /// It was asked twice and never came. Its time is over.
    @Test func whatComesInsteadOfARequestThatIsOverIsFollowed() {
        let first = check(go(nine, 0))!
        _ = comes(1, 1)
        let second = check(requests.due(first.number, now: at(500)) ?? report(one, 501))!
        _ = requests.due(second.number, now: at(1100)) ?? report(one, 1101)
        #expect(requests.newest?.state == .missed)
        _ = comes(2, 1200)
        #expect(follows(report(two, 1201)) == 2)
    }

    @Test func aWindowOnTheSameWorkspaceIsFollowed() {
        arrive(nine, 0)
        #expect(follows(report(two, 100, here: true)) == 2)
    }

    /// `focus right`, `focus left`, and the app on the right comes last.
    @Test func aLateAppOnTheSameWorkspaceChangesNothing() {
        _ = go(two, 0); arrive(nine, 40)
        #expect(sends(report(two, 300, here: true)) == [9])
    }

    @Test func twoAppsThatBothWantToBeInFrontAreNotAskedForEver() {
        _ = go(nine, 0)
        let count = stride(from: 10, to: 900, by: 20).map { time in
            _ = comes(2, time)
            return sends(report(two, time + 1)).count
        }.reduce(0, +)
        #expect(count <= 3)
    }

    @Test func anEmptyDesktopKeepsTheFocusFromLateApps() {
        _ = go(one, 0)
        #expect(sends(go(.desktop, 40)) == [desktop.window])
        #expect(comes(desktop.pid, 41) == [] && report(desktop, 42, here: true) == [] && requests.newest?.state == .confirmed)
        #expect(sends(comes(1, 100)) == [desktop.window] && report(one, 101) == [])
        #expect(comes(desktop.pid, 102) == [] && report(desktop, 103, here: true) == [] && requests.newest?.state == .confirmed)
        // The Dock, also for the app that was just left: it is no longer in front
        _ = requests.clicked(nil, now: at(400))
        _ = comes(1, 410)
        #expect(follows(report(one, 411)) == 1)
    }

    /// Until it comes, the keys go to a hidden window. So it is asked for sooner than a window, but not for ever.
    @Test func theEmptyDesktopIsAskedForAgain() throws {
        arrive(one, 0)
        var sent = try #require(check(go(.desktop, 2000)))
        for time in [2100, 2250, 2500] {
            #expect(sent.at == at(time))
            let actions = requests.due(sent.number, now: sent.at) ?? []
            #expect(sends(actions) == [desktop.window])
            sent = try #require(check(actions))
        }
        #expect(sent.at == at(2750) && requests.due(sent.number, now: sent.at) == [] && requests.newest?.state == .missed)
        #expect(report(one, 2800) == [] && requests.newest?.target == .desktop)
    }

    @Test func theEmptyDesktopIsNotAskedForAgainOnceItIsThereOrTheUserHasGoneOn() {
        arrive(one, 0)
        var sent = check(go(.desktop, 2000))!
        _ = comes(desktop.pid, 2050); _ = report(desktop, 2051, here: true)
        #expect(requests.due(sent.number, now: sent.at) == [])
        arrive(one, 4000)
        sent = check(go(.desktop, 6000))!
        requests.pressed(isCommand: true)
        _ = comes(2, 6050)
        #expect(requests.due(sent.number, now: sent.at).map(sends) == [])
    }

    /// Our settings closed, and AppKit gave the keyboard to our next window.
    @Test func theInvisibleWindowIsNeverFollowed() {
        arrive(one, 0)
        _ = requests.clicked(nil, now: at(3000))
        _ = comes(desktop.pid, 3001)
        #expect(follows(report(desktop, 3002)) == nil && requests.newest?.target != .desktop)
        // It comes late, after a newer command
        arrive(one, 4000)
        _ = go(.desktop, 5000)
        _ = go(two, 5040)
        _ = requests.clicked(nil, now: at(5050))
        #expect(sends(comes(desktop.pid, 5060)) == [2])
    }

    @Test func theChosenAppsAnswerCountsAlsoIfAnotherAppAnsweredFirst() {
        arrive(one, 0)
        requests.pressed(isCommand: true)
        _ = comes(2, 200)
        let read = requests.nextNumber()
        _ = comes(9, 201)
        #expect(report(nine, 202) == [.activate(pid: 2)])
        _ = comes(2, 210)
        #expect(follows(requests.reported(.window(two, isElsewhere: true), read: read, now: at(215))) == 2)
    }

    @Test func anAppThatWasSentForTwiceComesTwice() {
        _ = go(two, 0)
        #expect(sends(report(one, 1)) == [2]) // Another one was on top
        _ = go(nine, 40); _ = comes(9, 41); _ = report(nine, 42)
        for time in [60, 80] {
            #expect(sends(comes(2, time)) == [9]); _ = report(two, time + 1, here: true)
            _ = comes(9, time + 2); _ = report(nine, time + 3)
        }
        #expect(requests.newest?.target == nine)
    }

    /// The user went there before the app got to it, and has gone on.
    @Test func whatTheUserHasOvertakenIsStillOnTheWay() {
        _ = go(two, 0)
        _ = go(nine, 40); _ = comes(9, 41); _ = report(nine, 42)
        requests.pressed(isCommand: true); _ = comes(2, 100); #expect(follows(report(two, 101)) == 2)
        requests.pressed(isCommand: true); _ = comes(9, 200); #expect(follows(report(nine, 201)) == 9)
        #expect(sends(comes(2, 500)) == [9] && report(two, 501, here: true) == [] && requests.newest?.target == nine)
    }

    @Test func cmdTabToTheSameAppAgainIsNewerThanTheKeyBefore() {
        arrive(one, 0)
        requests.pressed(isCommand: true); _ = comes(2, 3000)
        _ = comes(9, 3001) // By itself
        let key = requests.nextNumber()
        requests.pressed(isCommand: true); _ = comes(2, 3010)
        #expect(requests.isOverruled(key))
    }

    @Test func anAppThatWasBroughtBackCanStillComeLate() {
        _ = go(one, 0); _ = comes(1, 1); _ = report(one, 2)
        requests.pressed(isCommand: true); _ = comes(2, 100)
        #expect(comes(9, 101) == [] && report(nine, 102) == [.activate(pid: 2)])
        _ = go(one, 120); _ = comes(1, 121); _ = report(one, 122)
        #expect(sends(comes(2, 220)) == [1] && report(two, 221, here: true) == [])
    }

    @Test func afterAPauseMacOSIsFollowed() {
        arrive(one, 0)
        _ = go(two, 100)
        requests.resumed()
        #expect(follows(report(nine, 200)) == 9)
    }

    /// The hand was on its way to a window that is hidden now. That says nothing about the app chosen before.
    @Test func aMisplacedClickDoesNotUndoCmdTab() {
        _ = go(one, 0); _ = comes(1, 1); _ = report(one, 2)
        requests.pressed(isCommand: true); _ = comes(2, 100)
        #expect(requests.isMisplaced(nine, now: at(101)))
        #expect(comes(9, 102) == [.activate(pid: 2)])
        _ = comes(2, 110)
        #expect(follows(report(two, 111)) == 2)
    }

    /// A new window of the same app comes first. The one that was asked for is still on its way.
    @Test func aLateWindowIsStillLateAfterAnotherOneOfItsApp() {
        let new = Self.target(3, pid: 2)
        _ = go(two, 0)
        _ = go(one, 40)
        #expect(sends(comes(2, 41)) == [1]); _ = report(new, 42)
        _ = comes(1, 43); _ = report(one, 44)
        requests.pressed(isCommand: true); _ = comes(9, 100); #expect(follows(report(nine, 101)) == 9)
        _ = comes(2, 200)
        #expect(follows(report(two, 201)) == nil && requests.newest?.target == nine)
    }

    @Test func aSmallMovementAfterACommandIsNoHover() {
        var hover = Hover()
        #expect(hover.isNew(1) && hover.isNew(1)) // As long as it hasn't got the focus
        hover.entered(1)
        #expect(!hover.isNew(1) && hover.isNew(2))
        hover.commandRan(at: Point(x: 5, y: 5))
        hover.putThere(9)
        #expect(!hover.isNew(9) && hover.isNew(1) && hover.commandAt == nil)
        hover.commandRan(at: Point(x: 5, y: 5))
        hover.putThere(nil) // Over a gap
        #expect(hover.isNew(9))
    }

    @Test func aClickOnTheWindowInFrontOverrulesAnEarlierKey() {
        arrive(one, 0)
        let key = requests.nextNumber()
        #expect(requests.clicked(one, now: at(10)) == [] && requests.isOverruled(key) && requests.newest?.state == .confirmed)
        #expect(!requests.isUnasked && !requests.isOverruled(requests.nextNumber()))
    }

    @Test func aKeyAfterCmdTabDecidesAlsoIfTheAppAnswersLater() {
        arrive(one, 0)
        requests.pressed(isCommand: true)
        _ = comes(2, 3000)
        let key = requests.nextNumber()
        #expect(follows(report(two, 3080)) == 2 && !requests.isOverruled(key))
    }

    @Test func anAppThatComesWhileTheDesktopIsEmptyIsNotTakenForAnEnd() {
        arrive(one, 0)
        _ = go(.desktop, 40); _ = comes(desktop.pid, 41); _ = report(desktop, 42, here: true)
        #expect(requests.leaves(.window(two, isElsewhere: true), read: requests.nextNumber(), now: at(3000)) == nil)
        #expect(follows(report(two, 3001)) == 2)
    }

    @Test func aLateWindowOfTheSameApp() {
        let left = Self.target(1, pid: 7), right = Self.target(2, pid: 7)
        _ = go(left, 0); _ = go(right, 40)
        _ = comes(7, 50)
        // The app is in front, but with the window of the older request
        #expect(sends(report(left, 60)) == [2])
    }

    @Test func theAnswerOfAChosenAppCountsAlsoWhenALateAppHasComeOnTop() {
        arrive(one, 0)
        _ = go(two, 100)
        requests.pressed(isCommand: true); _ = comes(9, 110)
        let read = requests.nextNumber()
        #expect(comes(2, 120) == [.activate(pid: 9)])
        #expect(follows(requests.reported(.window(nine, isElsewhere: true), read: read, now: at(130))) == 9)
        #expect(requests.newest?.state == .sent && !requests.isInFront(9)) // Its app is still on its way back
        _ = comes(9, 140)
        #expect(report(nine, 141, here: true) == [] && requests.newest?.state == .confirmed)
    }

    @Test func aClickWinsOverALateWindowOfTheSameApp() {
        let left = Self.target(1, pid: 5), right = Self.target(2, pid: 5)
        arrive(right, 0)
        _ = go(left, 100)
        _ = go(right, 110)
        _ = requests.clicked(right, now: at(120))
        #expect(sends(report(left, 130, here: true)) == [2] && requests.newest?.target == right)

        // One that nobody has asked for is what the click has opened
        arrive(right, 3000)
        _ = requests.clicked(right, now: at(3100))
        #expect(follows(report(Self.target(3, pid: 5), 3110)) == 3)
    }

    @Test func aLateAppIsStillLateWithAnotherTab() {
        let old = Self.target(2, pid: 5), new = Self.target(3, pid: 5)
        arrive(one, 0)
        _ = go(old, 100)
        _ = go(one, 110)
        #expect(!requests.replaced(2, by: new))
        #expect(sends(report(new, 200, here: true)) == [1])
    }

    /// The new tab is heard of first, and for the engine it is a new window here. Only then it turns out whose tab it is.
    @Test func aLateAppIsStillLateIfItsTabIsHeardOfFirst() {
        let old = Self.target(2, pid: 5), new = Self.target(3, pid: 5)
        arrive(one, 0)
        _ = go(old, 100)
        _ = go(one, 110)
        #expect(follows(report(new, 200, here: true)) == 3)
        #expect(requests.replaced(2, by: new) && requests.isUnasked)
        _ = go(one, 210); _ = comes(1, 211); _ = report(one, 212)
        // It is the user who opens a tab in the window in front
        let tab = Self.target(4, pid: 1)
        #expect(follows(report(tab, 3000, here: true)) == 4)
        #expect(!requests.replaced(1, by: tab))
    }

    /// Workspace 1 is on its way out, and its window gets another tab.
    @Test(arguments: [false, true]) func aNewTabOfTheWindowThatWasLeft(isThere: Bool) {
        let tab = Self.target(3, pid: 1)
        arrive(one, 0)
        _ = go(nine, 3000)
        if isThere { _ = comes(9, 3001); _ = report(nine, 3002) }
        #expect(follows(report(tab, 3010, here: true)) == 3)
        #expect(requests.replaced(1, by: tab, isElsewhere: true) == !isThere)
    }

    @Test func aLateAppIsStillLateAfterAPause() {
        arrive(one, 0)
        _ = go(two, 100)
        requests.resumed()
        #expect(follows(report(one, 110)) == 1) // Where macOS is, whatever was asked for
        #expect(sends(comes(2, 120)) == [1])

        _ = go(two, 2000)
        requests.resumed()
        #expect(comes(2, 2010) == [] && follows(report(two, 2011)) == 2) // The first after the pause is followed
    }

    @Test func aChosenAppWithoutAWindowIsNotLostToALateApp() {
        arrive(one, 0)
        _ = go(two, 100)
        requests.pressed(isCommand: true); _ = comes(9, 110)
        #expect(reportNothing(111) == [])
        #expect(comes(2, 120) == [.activate(pid: 9)])
        #expect(report(two, 121) == [])
        // Two apps that both want to be in front aren't asked for ever
        let answers = (0 ..< 20).map { i in comes(7, 131 + i * 2) + report(Self.target(7), 131 + i * 2) }
        #expect(answers.count { !$0.isEmpty } <= 3)
        _ = comes(9, 200); _ = reportNothing(201)
        _ = comes(7, 210)
        #expect(follows(report(Self.target(7), 211)) == 7)
    }

    // MARK: Apps that don't come

    @Test func anAppThatDoesNotComeIsAskedOnceMoreAndRaised() {
        arrive(one, 0)
        let first = check(go(nine, 40))!
        #expect(first.at == at(540) && requests.due(first.number - 1, now: at(540)) == [])
        // It is known that another app is in front, so nobody has to answer
        let again = requests.due(first.number, now: at(540))!
        #expect(again.first == .send(9, raise: true))
        #expect(requests.due(check(again)!.number, now: at(1040)) == [] && requests.newest?.state == .missed)
        #expect(report(one, 1041) == [] && requests.newest?.target == nine) // The model stays
        // It was slower than that
        #expect(comes(9, 2000) == [] && report(nine, 2001) == [] && requests.newest?.state == .confirmed)
    }

    /// They start an app and press the key of a workspace. The app comes a moment later, and its window takes a while (v3). One that ran before,
    /// or that was asked for earlier, can be a late answer.
    @Test(arguments: [true, false], [true, false]) func anAppThatHasJustBeenStartedKeepsTheKeys(isNew: Bool, isAsked: Bool) {
        arrive(one, 0)
        if isAsked { _ = go(Self.target(7), 20) }
        let first = check(go(nine, 40))!
        _ = comes(7, 100)
        let last = requests.newest?.state == .sent ? first : nil
        let actions = requests.due(last?.number ?? 0, now: at(540), isNew: { $0 == 7 && isNew })
        if isNew, !isAsked {
            #expect(actions == [] && requests.newest?.state == .missed)
            #expect(follows(report(Self.target(7), 600)) == 7)
            #expect(sends(go(nine, 700)) == [9]) // The next key counts
        } else if !isAsked { #expect(actions.map(sends) == [9]) }
    }

    /// It is asked for twice, and its app refuses both times.
    private func giveUp(_ target: FocusRequests.Target, _ time: Int) {
        let second = check(requests.due(check(go(target, time))!.number, now: at(time + 500))!)!
        #expect(requests.due(second.number, now: at(time + 1000)) == [] && requests.newest?.state == .missed)
    }

    /// It refused us and answers again. A window that hasn't come is asked for as if for the first time.
    @Test func anAppThatAnswersAgainIsAskedAgain() {
        arrive(one, 0)
        #expect(requests.tryAgain(nil, now: at(1)) == []) // It is there
        giveUp(nine, 40)
        #expect(requests.tryAgain([1], now: at(60_000)) == [])
        let again = requests.tryAgain([9], now: at(60_000))!
        #expect(again.first == .send(9, raise: false) && requests.onTheWay == [nine]) // The earlier ones don't come any more
        let last = requests.due(check(again)!.number, now: at(60_500))!
        #expect(last.first == .send(9, raise: true))
        #expect(requests.due(check(last)!.number, now: at(61_000)) == [] && requests.newest?.state == .missed)
        // A newer command has decided, and asks for its own window as soon as that is in place
        requests.decided(by: requests.nextNumber())
        #expect(requests.tryAgain(nil, now: at(62_000)) == [])
        _ = requests.asked(two, now: at(62_001))
        #expect(requests.tryAgain(nil, now: at(62_002)) == [] && requests.newest?.state == .waiting)
    }

    /// It may have refused that one as well, and nobody would ask again after the second (seed 8001).
    @Test(arguments: [false, true]) func whatWasSentLatelyIsSentAgain(isRepeated: Bool) {
        arrive(one, 0)
        let first = check(go(nine, 40))!
        if isRepeated { _ = requests.due(first.number, now: at(540)) }
        let again = requests.tryAgain(nil, now: at(600))!
        #expect(sends(again) == [9] && requests.due(first.number, now: at(601)) == [])
        let last = requests.due(check(again)!.number, now: at(1100))!
        #expect(sends(last) == [9])
        #expect(requests.due(check(last)!.number, now: at(1600)) == [] && requests.newest?.state == .missed)
    }

    /// Its app came, but refused to raise the window. So it has another one in front, perhaps on a hidden workspace.
    @Test func anAppThatCameWithAnotherWindowIsAskedAgain() {
        let left = Self.target(1, pid: 7), right = Self.target(2, pid: 7)
        arrive(nine, 0)
        let first = check(go(left, 2000))!
        #expect(comes(7, 2010) == [] && report(right, 2020) == [])
        #expect(requests.due(first.number, now: at(2500)) == nil)
        let second = check(report(right, 2501))!
        #expect(requests.due(second.number, now: at(3001)) == nil && report(right, 3002) == [] && requests.newest?.state == .missed)
        #expect(sends(requests.tryAgain(nil, now: at(60_000))!) == [1])
    }

    /// The user is in System Settings by then, which our panel has opened, so nobody has heard a click.
    @Test func whoeverIsInFrontByThenStaysThere() {
        arrive(one, 0)
        giveUp(nine, 2000)
        #expect(comes(5, 9000) == [] && requests.tryAgain(nil, now: at(60_000)) == [])
        #expect(follows(report(Self.target(5), 60_001)) == 5)
    }

    /// The same, and our request was never settled, because nobody could read anything. It is over all the same: the next command
    /// for that window sends a new one (seed 3081).
    @Test func aRequestFromBeforeIsNotUnderWayForEver() {
        let left = Self.target(1, pid: 7), right = Self.target(2, pid: 7)
        arrive(nine, 0)
        let first = check(go(left, 2000))!
        #expect(comes(7, 2010) == [] && report(right, 2020) == [])
        #expect(requests.due(first.number, now: at(2500)) == nil && requests.newest?.state == .sent)
        #expect(comes(5, 9000) == [] && requests.tryAgain(nil, now: at(60_000)) == [])
        #expect(sends(go(left, 60_100)) == [1])
    }

    /// The user chose an app or clicked another window of the one in front, and nobody could read which window has the keyboard.
    /// Either they are still there, or they have gone on, and then that is over too (seed 24304).
    @Test(arguments: [true, false], [true, false]) func anOldChoiceIsNotUnderWayForEver(isClick: Bool, goesOn: Bool) {
        let left = Self.target(1, pid: 7), right = Self.target(2, pid: 7)
        arrive(left, 0)
        if isClick { _ = requests.clicked(right, now: at(2000)) } else { requests.pressed(isCommand: true); _ = comes(9, 2000) }
        if goesOn { #expect(comes(5, 9000) == []) }
        #expect(requests.tryAgain(nil, now: at(60_000)) == [])
        let last = goesOn ? Self.target(5) : isClick ? right : nine
        #expect(follows(report(last, 60_001)) == last.window)
    }

    /// The user has clicked or typed something since, in the app that is still in front. It can be a new window that nobody
    /// knows yet (seed 2047). Or it was the menu bar, or Cmd-C, and nothing has changed. So macOS is asked first.
    @Test(arguments: [true, false], [true, false]) func theUserMayBeInANewWindowByThen(isNew: Bool, isClick: Bool) {
        arrive(one, 0)
        giveUp(nine, 2000)
        #expect(reportNothing(4000) == []) // The app in front refuses to say which window it has
        if isClick { _ = requests.clicked(nil, now: at(5000)) } else { requests.pressed(isCommand: true) }
        #expect(requests.tryAgain(nil, now: at(60_000)) == nil)
        let actions = report(isNew ? Self.target(10, pid: 1) : one, 60_001, here: isNew)
        #expect(follows(actions) == (isNew ? 10 : nil) && sends(actions) == (isNew ? [] : [9]))
    }

    /// The app in front refused as well, and answers first. It has the same window as before, so the user needn't have gone there,
    /// whatever they have typed since. Had it really had none in between, they would have.
    @Test(arguments: [true, false]) func whatARefusalHidIsNoNews(hasRefused: Bool) {
        arrive(one, 0)
        giveUp(nine, 2000)
        #expect(reportNothing(4000) == [])
        requests.pressed(isCommand: true)
        #expect(requests.tryAgain(hasRefused ? [1] : [9], now: at(5000)) == (hasRefused ? [] : nil))
        #expect(follows(report(one, 5001)) == (hasRefused ? nil : 1))
        if hasRefused { #expect(requests.tryAgain([9], now: at(6000)) == nil && sends(report(one, 6001)) == [9]) }
    }

    /// They opened it right before the key, so its app was in front then already, and nobody has known its window since.
    @Test func thatWindowMayHaveBeenThereBeforeTheKey() {
        arrive(one, 0)
        #expect(comes(5, 1990) == [])
        giveUp(nine, 2000)
        _ = requests.clicked(nil, now: at(5000))
        #expect(requests.tryAgain(nil, now: at(60_000)) == nil)
        #expect(follows(report(Self.target(5), 60_001, here: true)) == 5)
    }

    /// Also if our request has only just been sent: its time isn't up, but it may have been refused.
    @Test func thatIsSettledWithTheNextAnswer() {
        arrive(one, 0)
        let first = check(go(nine, 2000))!
        requests.pressed(isCommand: true)
        #expect(requests.tryAgain(nil, now: at(2100)) == nil && sends(report(one, 2101)) == [9])
        #expect(requests.due(first.number, now: first.at) == [])
    }

    /// The app in front hangs, or has no window of ours.
    @Test func thatIsSettledWithoutAnAnswerToo() {
        arrive(one, 0)
        giveUp(nine, 2000)
        _ = requests.clicked(nil, now: at(5000))
        #expect(requests.tryAgain(nil, now: at(60_000)) == nil && sends(reportNothing(60_001)) == [9])
    }

    /// The user has clicked another window of ours. Its app isn't asked for anything: a read says whether they are in it.
    @Test func aClickMeanwhileCounts() {
        arrive(one, 0)
        giveUp(nine, 2000)
        _ = requests.clicked(two, now: at(5000))
        #expect(requests.tryAgain(nil, now: at(5100)) == [])
        #expect(follows(report(two, 5101)) == 2)
    }

    /// It was asked for earlier, and covers the newest one. Nobody has gone there.
    @Test func aLateAppInFrontIsNoReasonToStay() {
        arrive(one, 0)
        _ = go(Self.target(5), 2000)
        _ = go(nine, 2040)
        let second = check(requests.due(check(comes(5, 2100))!.number, now: at(2600))!)!
        #expect(requests.due(second.number, now: at(3100)) == [] && requests.newest?.state == .missed)
        #expect(sends(requests.tryAgain(nil, now: at(60_000))!) == [9])
    }

    @Test func theAppIsThereWithAnotherWindow() {
        let left = Self.target(1, pid: 7), right = Self.target(2, pid: 7)
        arrive(nine, 0)
        let sent = check(go(right, 2000))!
        _ = comes(7, 2010)
        #expect(report(left, 2011) == []) // It hasn't raised the other one yet
        #expect(requests.due(sent.number, now: at(2500)) == nil) // Only the app can say
        #expect(report(left, 2501).first == .send(2, raise: true))
    }

    /// Its find bar has the keyboard. Raising the window would take it away.
    @Test func aPopupOfTheAppConfirmsToo() {
        arrive(one, 0)
        let sent = check(go(nine, 10))!
        #expect(reportPopup(pid: 9, 20) == [] && requests.newest?.state == .confirmed)
        #expect(requests.due(sent.number, now: at(510)) == [])
    }

    @Test func aPopupOfAnotherAppEndsTheRequest() {
        let sent = check(go(nine, 0))!
        #expect(reportPopup(pid: 5, 20) == [] && requests.newest?.state == .sent)
        #expect(requests.due(sent.number, now: at(500)) == nil)
        #expect(reportPopup(pid: 5, 501) == [] && requests.newest?.state == .missed)
    }

    // MARK: The user

    @Test func aClickWins() {
        arrive(one, 0)
        let command = requests.nextNumber()
        _ = go(nine, 40)
        #expect(requests.clicked(two, now: at(50)).first == .withdraw)
        #expect(requests.isOverruled(command))
        #expect(follows(report(two, 60)) == 2)
        // The app asked for before the click comes late
        #expect(sends(comes(9, 100)) == [2])
    }

    @Test func aLateAppRightAfterTheClickDoesNotCoverIt() {
        _ = go(nine, 0)
        _ = requests.clicked(two, now: at(50))
        #expect(follows(comes(2, 51)) == 2) // The window is known from the click
        #expect(sends(comes(9, 52)) == [2])
    }

    @Test func aLateAppBeforeTheClickWasSeenDoesNotCoverIt() {
        _ = go(nine, 0)
        _ = requests.clicked(two, now: at(50))
        let actions = report(nine, 60) // The app of the click had been in front already
        #expect(follows(actions) == 2 && sends(actions) == [2])
    }

    /// It would open the gate for the late app.
    @Test func aClickInTheRightWindowDoesNotHelpALateApp() {
        _ = go(one, 0); arrive(nine, 40)
        requests.pressed(isCommand: true)
        #expect(requests.clicked(nine, now: at(300)) == [])
        #expect(sends(comes(1, 350)) == [9])
    }

    @Test func aClickOnTheWindowThatIsStillInFrontWins() {
        arrive(one, 0)
        _ = go(nine, 40)
        _ = requests.clicked(one, now: at(50))
        #expect(follows(report(one, 60)) == 1)
    }

    @Test func aClickInTheFocusedWindowDoesNothing() {
        arrive(one, 0)
        #expect(requests.clicked(one, now: at(5)) == [])
    }

    @Test func aClickThatDoesNotMoveTheFocusIsForgotten() {
        arrive(one, 0)
        let actions = requests.clicked(two, now: at(1500)) // With Command held, for example
        #expect(report(one, 1510) == [] && requests.due(check(actions)!.number, now: at(2000)) == nil)
        #expect(report(one, 2001) == [] && requests.isUnasked) // The model asks for what it has
        _ = requests.asked(one, now: at(2002))
        #expect(requests.newest?.state == .confirmed)
    }

    @Test func cmdTabIsFollowedAtOnce() {
        _ = go(one, 0); _ = comes(1, 5); _ = report(one, 6)
        arrive(nine, 40)
        requests.pressed(isCommand: true)
        #expect(comes(1, 300) == [.withdraw] && follows(report(one, 301)) == 1)
    }

    /// The app was asked for, never came, and is now chosen by the user.
    @Test func cmdTabToAnAppThatIsLateIsFollowed() {
        _ = go(one, 0); arrive(nine, 40)
        requests.pressed(isCommand: true)
        #expect(comes(1, 300) == [.withdraw] && follows(report(one, 301)) == 1)
    }

    @Test func oneCmdTabIsNotTwo() {
        _ = go(one, 0); arrive(nine, 40)
        requests.pressed(isCommand: true)
        #expect(comes(2, 300) == [.withdraw] && follows(report(two, 301)) == 2)
        #expect(sends(comes(1, 320)) == [2])
    }

    @Test func aShortcutIsNoCmdTab() {
        _ = go(one, 0); arrive(nine, 40)
        requests.pressed(isCommand: true)
        requests.usedShortcut() // fullscreen, for example
        #expect(sends(comes(1, 300)) == [9])
    }

    /// Our own shortcuts use Option too: the next key of a burst must not help a late app.
    @Test func optionBringsOnlyAnAppThatNobodyAskedFor() {
        _ = go(one, 0); arrive(nine, 40)
        requests.pressed(isCommand: false)
        #expect(sends(comes(1, 300)) == [9])
        _ = comes(9, 310); _ = report(nine, 310)
        #expect(follows(report(two, 320)) == 2) // A launcher
    }

    @Test func aCommandForgetsWhatTheUserDidBefore() {
        _ = go(one, 0)
        requests.pressed(isCommand: true)
        arrive(nine, 40)
        #expect(sends(comes(1, 300)) == [9])
    }

    @Test func theDockIsFollowed() {
        _ = go(one, 0); _ = go(nine, 40)
        _ = requests.clicked(nil, now: at(50))
        _ = comes(1, 60)
        #expect(follows(report(one, 61)) == 1)
    }

    // MARK: Windows that end

    /// Judge 35. ⌘Q, Command is up again, and macOS has the next app in front before anybody hears that the first one has ended.
    @Test func theAppAfterAClosedWindowIsNotFollowedAlsoIfNobodyHasHeardOfTheEnd() {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        _ = requests.cameToFront(pid: 2, isLeftGone: true, now: at(5000))
        #expect(follows(report(two, 5100)) == nil && requests.isUnasked)
    }

    /// The same, and the user has chosen the app: in the Dock, with a click, or with Command after the end was heard or has been seen.
    @Test(arguments: ["Dock", "click", "heard", "seen"]) func aChoiceAfterAClosedWindowIsFollowed(_ how: String) {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        switch how {
            case "Dock": _ = requests.clicked(nil, now: at(5000))
            case "click": _ = requests.clicked(two, now: at(5000))
            case "heard":
                #expect(ends(nine, 4800))
                requests.pressed(isCommand: true)
            default:
                requests.actsAfterEnd()
                requests.pressed(isCommand: true)
        }
        let actions = requests.cameToFront(pid: 2, isLeftGone: true, now: at(5010))
        #expect(follows(actions) == 2 || follows(report(two, 5020)) == 2)
    }

    /// What was heard is about that one window. The next one that closes is news again.
    @Test func theEndOfOneWindowSaysNothingAboutTheNext() {
        arrive(nine, 0)
        requests.actsAfterEnd()
        arrive(one, 3000)
        requests.pressed(isCommand: true)
        _ = requests.cameToFront(pid: 2, isLeftGone: true, now: at(6000))
        #expect(follows(report(two, 6010)) == nil && requests.isUnasked)
    }

    /// ⌘W, and Tab with Command still held. The app of the window still runs, and macOS brings no other one then: this one was chosen, however soon.
    @Test(arguments: [5, 60, 150, 600], [true, false]) func anotherAppAfterTheLastWindowIsFollowedWhileTheFirstOneRuns(_ gap: Int, isHeard: Bool) {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        if isHeard {
            #expect(ends(nine, 5000))
            requests.leaveToMacOS()
        }
        _ = comes(2, 5000 + gap)
        #expect(follows(report(two, 5001 + gap)) == 2)
    }

    /// Cmd-Q: macOS picks the next app, wherever it is.
    @Test func whatMacOSPicksAfterAnAppHasQuitIsNotFollowedToAnotherWorkspace() {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        _ = comes(2, 5000)
        let read = requests.nextNumber()
        #expect(requests.leaves(.window(two, isElsewhere: true), read: read, now: at(5001)) == nine)
        #expect(ends(nine, 5001, isAppGone: true, inFront: 2))
        #expect(requests.reported(.window(two, isElsewhere: true), read: read, now: at(5001)) == [] && requests.isUnasked)
        _ = requests.asked(one, now: at(5002)) // The next window there
        #expect(sends(requests.send(requests.newest!.number, now: at(5002))) == [1])
    }

    /// Its windows close first, and the engine hears of the app only later.
    @Test func anAppThatQuitsALittleAfterItsWindow() {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        #expect(ends(nine, 5000))
        requests.leaveToMacOS()
        _ = comes(2, 5150)
        let read = requests.nextNumber(), report = FocusRequests.Report.window(two, isElsewhere: true)
        #expect(requests.waitsForQuit(report, read: read, now: at(5151)) == 9)
        requests.quit(pid: 9)
        #expect(requests.waitsForQuit(report, read: read, now: at(5160)) == nil)
        #expect(requests.reported(report, read: read, now: at(5160)) == [] && requests.isUnasked)
    }

    @Test func onTheSameWorkspaceItIsFollowed() {
        arrive(nine, 0)
        #expect(ends(nine, 5000, isAppGone: true))
        requests.leaveToMacOS()
        #expect(follows(report(two, 5010, here: true)) == 2)
    }

    /// Another app has been asked for since, and the app of the closed window shows its next one first (judge 22).
    @Test(arguments: [true, false]) func whatMacOSShowsOnTheWayToTheNextWindowIsNoNews(hasCome: Bool) {
        let closed = Self.target(5, pid: 7), other = Self.target(6, pid: 7)
        arrive(closed, 0)
        #expect(ends(closed, 5000))
        _ = requests.asked(two, now: at(5001))
        _ = requests.send(requests.newest!.number, now: at(5001))
        if hasCome { _ = comes(2, 5002); _ = report(two, 5003, here: true); _ = comes(7, 5004) }
        let actions = report(other, 5010, here: true)
        #expect(follows(actions) == nil && requests.newest?.target == two && sends(actions) == (hasCome ? [2] : []))
        _ = comes(2, 5200)
        #expect(report(two, 5201, here: true) == [] && requests.newest?.state == .confirmed)
        // A click there counts
        _ = requests.clicked(other, now: at(5300))
        _ = comes(7, 5310)
        #expect(requests.newest?.target == other)
    }

    @Test func aClosedWindowThatDidNotHaveTheKeyboardOwesNothing() {
        arrive(nine, 0)
        #expect(!ends(two, 5000))
    }

    /// keys-4: Cmd-W, and then Tab with Command still held. The next window has been asked for in the meantime.
    @Test(arguments: [false, true]) func tabWithCommandStillHeldFromCmdWIsFollowed(isThere: Bool) {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        #expect(ends(nine, 5000))
        _ = requests.asked(one, now: at(5001)); _ = requests.send(requests.newest!.number, now: at(5001))
        if isThere { _ = comes(1, 5010); _ = report(one, 5011) }
        _ = comes(2, 5500)
        #expect(follows(report(two, 5501)) == 2)
    }

    @Test func tabWithCommandStillHeldDoesNotHelpALateApp() {
        _ = go(two, 0)
        _ = go(nine, 40); _ = comes(9, 41); _ = report(nine, 42)
        requests.pressed(isCommand: true)
        #expect(ends(nine, 100))
        _ = requests.asked(one, now: at(101)); _ = requests.send(requests.newest!.number, now: at(101))
        _ = comes(1, 110); _ = report(one, 111)
        _ = comes(2, 300)
        #expect(sends(report(two, 301)) == [1])
    }

    @Test func cmdTabAfterAnAppHasQuitIsFollowed() {
        arrive(nine, 0)
        #expect(ends(nine, 5000, isAppGone: true))
        requests.leaveToMacOS()
        requests.pressed(isCommand: true)
        _ = comes(2, 5500)
        #expect(follows(report(two, 5501)) == 2)
    }

    @Test func aSecondLaterTheEndIsForgotten() {
        arrive(nine, 0)
        #expect(ends(nine, 5000, isAppGone: true))
        requests.leaveToMacOS()
        _ = comes(2, 6100)
        #expect(follows(report(two, 6101)) == 2)
    }

    /// keys-6: the user has chosen the other app before the window closed.
    @Test func aWindowThatClosesWhenItLosesTheFrontDoesNotHoldTheUserBack() {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        _ = comes(2, 5000)
        let read = requests.nextNumber()
        #expect(!ends(nine, 5001, inFront: 2))
        #expect(follows(requests.reported(.window(two, isElsewhere: true), read: read, now: at(5002))) == 2)
    }

    /// After a lock, for example, the windows come back one after the other. Random restart 36.
    @Test func aWindowThatComesToAnEmptyWorkspaceIsAskedFor() {
        arrive(nine, 0)
        #expect(ends(nine, 5000))
        requests.leaveToMacOS(isOnEmptyWorkspace: true) // Its app keeps the keys
        #expect(requests.isAskedFor(desktop.window) && !requests.isAskedFor(two.window))
    }

    /// Another window has come back before it, and the model went there. Random restarts 20016, 20017 and 20023.
    @Test func aWindowThatComesBackWithTheKeysIsFollowed() {
        arrive(nine, 0)
        #expect(ends(nine, 5000))
        requests.leaveToMacOS()
        #expect(follows(report(nine, 5500, here: true)) == 9)
        #expect(report(nine, 5600, here: true) == []) // Only once
    }

    /// Its app ends with its last window. The engine may hear of the next one first.
    @Test(arguments: [true, false]) func whatComesWithAClosedWindowIsNotFollowed(isFirst: Bool) {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        if !isFirst { #expect(ends(nine, 5010, isAppGone: true)); requests.leaveToMacOS() }
        _ = comes(2, 5020, isByShortcut: true)
        let read = requests.nextNumber()
        if isFirst { _ = ends(nine, 5021, isAppGone: true, inFront: 2) }
        #expect(follows(requests.reported(.window(two, isElsewhere: true), read: read, now: at(5022))) == nil)
    }

    /// The same as with Command and Tab: the window closes because the user has left it.
    @Test(arguments: ["a launcher's key", "the Dock"]) func aWindowThatClosesWhenItLosesTheFrontHoldsNoOtherChoiceBack(_ how: String) {
        arrive(nine, 0)
        if how == "the Dock" { _ = requests.clicked(nil, now: at(4990)) } else { requests.pressed(isCommand: false) }
        _ = comes(2, 5000)
        let read = requests.nextNumber()
        _ = ends(nine, 5001, inFront: 2)
        #expect(follows(requests.reported(.window(two, isElsewhere: true), read: read, now: at(5002))) == 2)
    }

    /// keys-3: Cmd-H looks like Cmd-Tab, but the app in front is hidden already.
    @Test func whatMacOSPicksAfterCmdHIsNotFollowed() {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        #expect(requests.cameToFront(pid: 2, isLeftHidden: true, now: at(5000)) == [])
        #expect(report(two, 5001) == [] && requests.isUnasked)
    }

    @Test func aClickOnTheDockThatHidesTheAppInFrontIsFollowed() {
        arrive(nine, 0)
        _ = requests.clicked(nil, now: at(5000))
        _ = requests.cameToFront(pid: 2, isLeftHidden: true, now: at(5001))
        #expect(follows(report(two, 5002)) == 2)
    }

    /// Judge 39: "Hide" in a menu is a click, too, but it chooses nothing.
    @Test func whatMacOSPicksAfterHideInAMenuIsNotFollowed() {
        arrive(nine, 0)
        _ = requests.clicked(nil, isMenu: true, now: at(5000))
        #expect(requests.cameToFront(pid: 2, isLeftHidden: true, now: at(5001)) == [])
        #expect(report(two, 5002) == [] && requests.isUnasked)
    }

    /// Judge 41: an app from before comes while Command is held. Either it is just late, or it was ⌘H: then the window with the
    /// keyboard is about to go, and asking for it would show its app again.
    @Test(arguments: [true, false]) func aLateAppLooksLikeTheOneAfterCmdH(isHidden: Bool) {
        arrive(one, 0)
        _ = go(two, 2000)
        arrive(nine, 2100)
        requests.pressed(isCommand: true)
        #expect(comes(2, 2500, isByShortcut: true) == [] && requests.undecided == nine)
        if isHidden {
            requests.leftHasGone(9)
            requests.leftIsHidden(9, now: at(2540))
            #expect(report(two, 2541) == [] && requests.isUnasked)
        } else {
            #expect(sends(requests.leftStays(nine, now: at(2550))) == [9] && requests.undecided == nil)
        }
    }

    /// keys-8: a password dialog has the keyboard, and the window behind it closes.
    @Test func aWindowThatClosesBehindAnotherAppOwesNothing() {
        arrive(nine, 0)
        _ = reportNothing(3000)
        #expect(!ends(nine, 5000, inFront: 77) && !requests.isUnasked && requests.isAskedFor(1))
        arrive(nine, 6000)
        _ = comes(77, 7000)
        #expect(!ends(nine, 9000, isAppGone: true, inFront: 77) && !requests.isUnasked && requests.isAskedFor(1))
    }

    @Test func aWindowThatClosesAfterItWasLeftDoesNotTouchTheNewerRequest() {
        arrive(one, 0)
        _ = go(nine, 3000)
        _ = ends(one, 3010, inFront: 77)
        #expect(requests.newest?.target == nine && requests.newest?.state == .sent)
        #expect(comes(9, 3020) == [] && report(nine, 3021) == [] && requests.newest?.state == .confirmed)
    }

    /// The read came before the news that the window has closed.
    @Test func aWindowThatClosesInFrontOwesTheFocusAlsoIfNothingWasSeen() {
        arrive(nine, 0)
        _ = reportNothing(5000)
        #expect(ends(nine, 5010))
    }

    @Test func aWindowThatClosesBeforeItsAppIsThereOwesTheFocus() {
        arrive(one, 0)
        _ = go(nine, 3000)
        #expect(ends(nine, 3010, inFront: 1))
    }

    // MARK: Popups

    /// A launcher like Claude's quick entry: Option twice, a popup, and when it closes the app has only its window on
    /// another workspace left.
    @Test func whatMacOSPicksAfterAPopupIsNotFollowed() {
        arrive(one, 0)
        requests.pressed(isCommand: false); requests.pressed(isCommand: false)
        _ = comes(9, 3000)
        #expect(reportPopup(pid: 9, 3010) == [] && requests.newest?.state == .confirmed)
        #expect(report(nine, 3100) == [] && requests.isUnasked)
        _ = go(one, 3101); _ = comes(1, 3110); #expect(report(one, 3111) == [])
        // The user means it
        requests.pressed(isCommand: true)
        _ = comes(9, 3200)
        #expect(follows(report(nine, 3201)) == 9)
    }

    /// keys-7: our settings closed, and our invisible window has the keyboard. The window of the model is asked for once.
    @Test func theKeyboardComesBackFromTheInvisibleWindowOnce() {
        arrive(one, 0)
        _ = comes(desktop.pid, 3000); _ = reportNothing(3001) // Our settings
        #expect(!requests.isUnasked)
        #expect(report(desktop, 4000) == [] && requests.isUnasked)
        var sent = check(go(one, 4001))
        for _ in 0 ..< 3 { // It never comes
            guard let time = sent?.at, let number = sent?.number else { break }
            sent = check(requests.due(number, now: time) ?? requests.reported(.window(desktop, isElsewhere: true), read: requests.nextNumber(), now: time))
        }
        #expect(requests.newest?.state == .missed && report(desktop, 6000) == [] && !requests.isUnasked)
    }
}

/// The same struct behind a reference, because `#expect` can't call what changes a value.
private final class Rules {
    private var rules = FocusRequests()
    func reset() { rules = FocusRequests() }
    var newest: FocusRequests.Request? { rules.newest }
    var isUnasked: Bool { rules.isUnasked }
    var onTheWay: [FocusRequests.Target] { rules.onTheWay }
    func tryAgain(_ apps: Set<Int32>?, now: ContinuousClock.Instant) -> [FocusRequests.Action]? { rules.tryAgain(apps, now: now) }
    func isInFront(_ window: OpaqueWindowId) -> Bool { rules.isInFront(window) }
    func isToRaise(_ window: FocusRequests.Target) -> Bool { rules.isToRaise(window) }
    func nextNumber() -> Int { rules.nextNumber() }
    func isOverruled(_ command: Int) -> Bool { rules.isOverruled(command) }
    func decided(by command: Int) { rules.decided(by: command) }
    func due(_ check: Int, now: ContinuousClock.Instant, isNew: (Int32) -> Bool = { _ in false }) -> [FocusRequests.Action]? {
        rules.due(check, now: now, isNew: isNew)
    }
    func asked(_ target: FocusRequests.Target, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.asked(target, now: now) }
    func send(_ number: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.send(number, now: now) }
    func reported(_ report: FocusRequests.Report, read: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.reported(report, read: read, now: now) }
    func leaves(_ report: FocusRequests.Report, read: Int, now: ContinuousClock.Instant) -> FocusRequests.Target? { rules.leaves(report, read: read, now: now) }
    func waitsForQuit(_ report: FocusRequests.Report, read: Int, now: ContinuousClock.Instant) -> Int32? { rules.waitsForQuit(report, read: read, now: now) }
    func quit(pid: Int32) { rules.quit(pid: pid) }
    func isAskedFor(_ focus: OpaqueWindowId) -> Bool { rules.isAskedFor(focus) }
    func ended(_ window: FocusRequests.Target, isAppGone: Bool, inFront: Int32?, now: ContinuousClock.Instant) -> Bool {
        rules.ended(window, isAppGone: isAppGone, inFront: inFront, now: now)
    }
    func leaveToMacOS(isOnEmptyWorkspace: Bool = false) { rules.leaveToMacOS(isOnEmptyWorkspace: isOnEmptyWorkspace) }
    func insisted(pid: Int32, now: ContinuousClock.Instant) { rules.insisted(pid: pid, now: now) }
    func cameToFront(pid: Int32, isLeftHidden: Bool = false, isLeftGone: Bool = false, isByShortcut: Bool = false, now: ContinuousClock.Instant) -> [FocusRequests.Action] {
        rules.cameToFront(pid: pid, isLeftHidden: isLeftHidden, isLeftGone: isLeftGone, isByShortcut: isByShortcut, now: now)
    }
    func actsAfterEnd() { rules.actsAfterEnd() }
    func isMisplaced(_ window: FocusRequests.Target, now: ContinuousClock.Instant) -> Bool { rules.isMisplaced(window, now: now) }
    func clicked(_ window: FocusRequests.Target?, isMenu: Bool = false, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.clicked(window, isMenu: isMenu, now: now) }
    var undecided: FocusRequests.Target? { rules.undecided }
    func leftStays(_ window: FocusRequests.Target, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.leftStays(window, now: now) }
    func leftHasGone(_ pid: Int32) { rules.leftHasGone(pid) }
    func leftIsHidden(_ pid: Int32, now: ContinuousClock.Instant) { rules.leftIsHidden(pid, now: now) }
    func pressed(isCommand: Bool) { rules.pressed(isCommand: isCommand) }
    func usedShortcut() { rules.usedShortcut() }
    func overlayClosed(pid: Int32) { rules.overlayClosed(pid: pid) }
    func resumed() { rules.resumed() }
    func replaced(_ old: OpaqueWindowId, by new: FocusRequests.Target, isElsewhere: Bool = false) -> Bool { rules.replaced(old, by: new, isElsewhere: isElsewhere) }
}
