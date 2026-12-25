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
    private func comes(_ pid: Int32, _ time: Int) -> [FocusRequests.Action] { requests.cameToFront(pid: pid, now: at(time)) }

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

    /// No request explains it, but nor does the user: a link clicked before the key, or a program that comes by itself.
    @Test func anAppThatComesByItselfWithinASecondChangesNothing() {
        arrive(nine, 0)
        _ = comes(2, 900)
        #expect(sends(report(two, 910)) == [9])
        _ = comes(9, 920); _ = report(nine, 920)
        _ = comes(2, 1500)
        #expect(follows(report(two, 1501)) == 2)
    }

    @Test func itsReadCanTakeLonger() {
        arrive(nine, 0)
        _ = comes(2, 900)
        #expect(sends(report(two, 1300)) == [9])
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
        arrive(nine, 0)
        var count = 0
        for time in stride(from: 10, to: 900, by: 20) {
            _ = comes(2, time)
            count += sends(report(two, time + 1)).count
            _ = comes(9, time + 10); _ = report(nine, time + 11)
        }
        #expect(count == 3)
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

    @Test func theEmptyDesktopIsAskedForOnce() {
        arrive(one, 0)
        let sent = check(go(.desktop, 2000))!
        #expect(requests.due(sent.number, now: sent.at) == [] && requests.newest?.state == .missed)
        #expect(report(one, 2600) == [] && requests.newest?.target == .desktop)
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
        #expect(hover.isNew(one.window) && !hover.isNew(one.window) && hover.isNew(two.window))
        hover.commandRan()
        #expect(!hover.isNew(nine.window) && !hover.isNew(nine.window) && hover.isNew(one.window))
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
        requests.replaced(2, by: new)
        #expect(sends(report(new, 200, here: true)) == [1])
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
        let answers = (0 ..< 20).map { i in
            _ = comes(9, 130 + i * 2); _ = reportNothing(130 + i * 2)
            return comes(7, 131 + i * 2) + report(Self.target(7), 131 + i * 2)
        }
        #expect(answers.first == [.activate(pid: 9)] && answers.last == [] && answers.count { !$0.isEmpty } == 3)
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

    /// Cmd-Q, Cmd-W: macOS picks the next app, wherever it is.
    @Test func whatMacOSPicksAfterAWindowClosedIsNotFollowedToAnotherWorkspace() {
        arrive(nine, 0)
        requests.pressed(isCommand: true)
        _ = comes(2, 5000)
        let read = requests.nextNumber()
        #expect(requests.leaves(.window(two, isElsewhere: true), read: read, now: at(5001)) == 9)
        #expect(requests.ended(9, now: at(5001)))
        #expect(requests.reported(.window(two, isElsewhere: true), read: read, now: at(5001)) == [] && requests.isUnasked)
        _ = requests.asked(one, now: at(5002)) // The next window there
        #expect(sends(requests.send(requests.newest!.number, now: at(5002))) == [1])
    }

    @Test func onTheSameWorkspaceItIsFollowed() {
        arrive(nine, 0)
        #expect(requests.ended(9, now: at(5000)))
        requests.leaveToMacOS()
        #expect(follows(report(two, 5010, here: true)) == 2)
    }

    @Test func aClosedWindowThatDidNotHaveTheKeyboardOwesNothing() {
        arrive(nine, 0)
        #expect(!requests.ended(2, now: at(5000)))
    }

    @Test func cmdTabAfterAWindowClosedIsFollowed() {
        arrive(nine, 0)
        #expect(requests.ended(9, now: at(5000)))
        requests.leaveToMacOS()
        requests.pressed(isCommand: true)
        _ = comes(2, 5500)
        #expect(follows(report(two, 5501)) == 2)
    }

    @Test func aSecondLaterTheEndIsForgotten() {
        arrive(nine, 0)
        #expect(requests.ended(9, now: at(5000)))
        requests.leaveToMacOS()
        _ = comes(2, 6100)
        #expect(follows(report(two, 6101)) == 2)
    }
}

/// The same struct behind a reference, because `#expect` can't call what changes a value.
private final class Rules {
    private var rules = FocusRequests()
    var newest: FocusRequests.Request? { rules.newest }
    var isUnasked: Bool { rules.isUnasked }
    func isInFront(_ window: OpaqueWindowId) -> Bool { rules.isInFront(window) }
    func nextNumber() -> Int { rules.nextNumber() }
    func isOverruled(_ command: Int) -> Bool { rules.isOverruled(command) }
    func decided(by command: Int) { rules.decided(by: command) }
    func due(_ check: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action]? { rules.due(check, now: now) }
    func asked(_ target: FocusRequests.Target, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.asked(target, now: now) }
    func send(_ number: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.send(number, now: now) }
    func reported(_ report: FocusRequests.Report, read: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.reported(report, read: read, now: now) }
    func leaves(_ report: FocusRequests.Report, read: Int, now: ContinuousClock.Instant) -> OpaqueWindowId? { rules.leaves(report, read: read, now: now) }
    func ended(_ window: OpaqueWindowId, now: ContinuousClock.Instant) -> Bool { rules.ended(window, now: now) }
    func leaveToMacOS() { rules.leaveToMacOS() }
    func cameToFront(pid: Int32, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.cameToFront(pid: pid, now: now) }
    func isMisplaced(_ window: FocusRequests.Target, now: ContinuousClock.Instant) -> Bool { rules.isMisplaced(window, now: now) }
    func clicked(_ window: FocusRequests.Target?, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.clicked(window, now: now) }
    func pressed(isCommand: Bool) { rules.pressed(isCommand: isCommand) }
    func usedShortcut() { rules.usedShortcut() }
    func resumed() { rules.resumed() }
    func replaced(_ old: OpaqueWindowId, by new: FocusRequests.Target) { rules.replaced(old, by: new) }
}
