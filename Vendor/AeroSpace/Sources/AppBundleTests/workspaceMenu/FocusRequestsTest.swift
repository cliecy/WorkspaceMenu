@testable import AppBundle
import Common
import Testing

/// The rules for the focus, without apps, windows or an engine. Times are milliseconds.
struct FocusRequestsTest {
    private let requests = Rules()
    private let start = ContinuousClock.now
    private let one = Self.target(1), two = Self.target(2), nine = Self.target(9)

    private static func target(_ number: UInt64, pid: Int32? = nil) -> FocusRequests.Target { .init(window: OpaqueWindowId(number), pid: pid ?? Int32(number)) }
    private func at(_ time: Int) -> ContinuousClock.Instant { start + .milliseconds(time) }

    /// A command decides, asks and sends.
    private func go(_ target: FocusRequests.Target?, _ time: Int) -> [FocusRequests.Action] {
        requests.decided(by: requests.nextNumber())
        _ = requests.asked(target, now: at(time))
        return requests.send(requests.newest!.number, now: at(time))
    }

    /// macOS is asked and answers at once.
    private func report(_ target: FocusRequests.Target?, _ time: Int) -> [FocusRequests.Action] {
        requests.reported(target, read: requests.nextNumber(), now: at(time))
    }

    private func sends(_ actions: [FocusRequests.Action]) -> [OpaqueWindowId] {
        actions.compactMap { if case .send(let id, _) = $0 { id } else { nil } }
    }
    private func check(_ actions: [FocusRequests.Action]) -> (number: Int, at: ContinuousClock.Instant)? {
        actions.compactMap { if case .check(let number, let at) = $0 { (number, at) } else { nil } }.last
    }

    @Test func onlyAMatchingReportConfirms() {
        _ = go(one, 0); _ = report(one, 1)
        #expect(sends(go(two, 100)) == [2])
        #expect(report(one, 110) == [] && requests.newest?.state == .sent) // Not there yet
        #expect(report(two, 120) == [] && requests.newest?.state == .confirmed && requests.lastKnown == 2)
    }

    @Test func aReadFromBeforeTheNewestRequestIsDropped() {
        _ = go(one, 0); _ = report(one, 1)
        let read = requests.nextNumber()
        _ = go(two, 10)
        #expect(requests.reported(nine, read: read, now: at(20)) == [] && requests.lastKnown == 1)
        // It was in front before the request, so it is no news afterwards either
        #expect(report(nine, 30) == [] && requests.lastKnown == 1)
        #expect(report(two, 40) == [] && requests.newest?.state == .confirmed)
        // Now it is
        #expect(report(nine, 50) == [.follow(9)])
    }

    @Test func anOlderReadThatAnswersLastIsDropped() {
        _ = go(one, 0)
        let slow = requests.nextNumber()
        #expect(report(one, 10) == [])
        #expect(requests.reported(two, read: slow, now: at(20)) == [] && requests.lastKnown == 1)
    }

    @Test(arguments: [false, true]) func aLateAppChangesNothingAndTheNewestIsSentOnceMore(isTold: Bool) {
        _ = go(one, 0); _ = go(nine, 40)
        _ = report(nine, 50)
        // macOS says that the app came, or the next read finds it in front
        let actions = isTold ? requests.cameToFront(pid: 1, now: at(1040)) : report(one, 1040)
        #expect(sends(actions) == [9] && check(actions)?.at == at(1540))
        #expect(requests.lastKnown == 9)
        #expect(report(one, 1050) == []) // Still in front until the other app comes
        #expect(report(nine, 1060) == [] && requests.newest?.state == .confirmed)
        // It has come. The next time is the user
        #expect(report(one, 1070) == [.follow(1)])
    }

    @Test func aLateAppAfterASecondIsFollowed() {
        _ = go(one, 0); _ = go(nine, 40); _ = report(nine, 50)
        #expect(report(one, 1041) == [.follow(1)])
    }

    @Test func whatStaysInFrontIsFollowedAfterTheCheck() {
        _ = go(one, 0); _ = go(nine, 40); _ = report(nine, 50)
        let actions = report(one, 600)
        #expect(sends(actions) == [9])
        #expect(!requests.due(check(actions)!.number - 1))
        #expect(requests.due(check(actions)!.number))
        #expect(report(one, 1100) == [.follow(1)])
        #expect(requests.newest?.target == one)
    }

    @Test func anAppThatNeverComesIsAskedOnceMoreAndThenMacOSIsRight() {
        _ = go(one, 0); _ = report(one, 1)
        let first = check(go(nine, 40))!
        #expect(first.at == at(540) && requests.due(first.number))
        let second = report(one, 541)
        #expect(sends(second) == [9])
        #expect(requests.due(check(second)!.number))
        #expect(report(one, 1041) == [.follow(1)])
        // It was slower than that
        #expect(requests.cameToFront(pid: 9, now: at(1200)) == [] && report(nine, 1201) == [.follow(9)])
    }

    @Test func anAppGetsAFullSecond() {
        _ = go(one, 0); _ = go(nine, 40)
        let late = requests.cameToFront(pid: 1, now: at(100))
        #expect(requests.due(check(late)!.number))
        let actions = report(one, 600)
        #expect(sends(actions).isEmpty && check(actions)?.at == at(1040))
    }

    @Test func aClickWins() {
        _ = go(one, 0); _ = report(one, 1)
        let command = requests.nextNumber()
        _ = go(nine, 40)
        #expect(requests.clicked(two, now: at(50)).first == .withdraw)
        #expect(requests.isOverruled(command))
        #expect(report(two, 60) == [.follow(2)])
        // The app asked for before the click comes late
        #expect(sends(requests.cameToFront(pid: 9, now: at(100))) == [2])
    }

    @Test func aClickOnTheWindowThatIsStillInFrontWins() {
        _ = go(one, 0); _ = report(one, 1)
        _ = go(nine, 40)
        _ = requests.clicked(one, now: at(50))
        #expect(report(one, 60) == [.follow(1)])
    }

    @Test func aClickInTheFocusedWindowDoesNothing() {
        _ = go(one, 0); _ = report(one, 1)
        #expect(requests.clicked(one, now: at(5)) == [])
    }

    @Test func aClickThatDoesNotMoveTheFocusIsForgotten() {
        _ = go(one, 0); _ = report(one, 1)
        let actions = requests.clicked(two, now: at(1500)) // With Command held, for example
        #expect(report(one, 1510) == [] && requests.due(check(actions)!.number))
        let last = report(one, 2000)
        #expect(requests.due(check(last)!.number) && report(one, 2500) == [.follow(1)])
    }

    @Test func cmdTabToAnyOtherAppIsFollowedAtOnce() {
        _ = go(one, 0); _ = report(one, 1); _ = go(nine, 40); _ = report(nine, 50)
        #expect(requests.cameToFront(pid: 2, now: at(60)) == [] && report(two, 61) == [.follow(2)])
    }

    @Test func cmdTabBackIsFollowedAlthoughNoReadSawTheAppCome() {
        _ = go(one, 0); _ = requests.cameToFront(pid: 1, now: at(5)); _ = report(one, 6)
        _ = go(nine, 40); _ = requests.cameToFront(pid: 9, now: at(45))
        _ = requests.cameToFront(pid: 1, now: at(300))
        #expect(report(one, 301) == [.follow(1)])
    }

    @Test func theDockIsFollowed() {
        _ = go(one, 0); _ = go(nine, 40)
        _ = requests.clicked(nil, now: at(50))
        _ = requests.cameToFront(pid: 1, now: at(60))
        #expect(report(one, 61) == [.follow(1)])
    }

    @Test func anEmptyDesktopKeepsTheFocusFromLateApps() {
        _ = go(one, 0)
        #expect(go(nil, 40) == [] && requests.newest?.state == .confirmed)
        #expect(requests.cameToFront(pid: 1, now: at(100)) == [] && report(one, 101) == [])
        #expect(requests.newest != nil && requests.newest?.target == nil)
        #expect(report(two, 200) == [.follow(2)])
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

    @Test func twoWindowsOfOneApp() {
        let left = Self.target(1, pid: 7), right = Self.target(2, pid: 7)
        _ = go(left, 0); _ = go(right, 40)
        _ = requests.cameToFront(pid: 7, now: at(50))
        // The app is in front, but with the window of the older request
        #expect(sends(report(left, 60)) == [2])
    }
}

/// The same struct behind a reference, because `#expect` can't call what changes a value.
private final class Rules {
    private var rules = FocusRequests()
    var newest: FocusRequests.Request? { rules.newest }
    var lastKnown: OpaqueWindowId? { rules.lastKnown }
    var isUnasked: Bool { rules.isUnasked }
    func nextNumber() -> Int { rules.nextNumber() }
    func isOverruled(_ command: Int) -> Bool { rules.isOverruled(command) }
    func decided(by command: Int) { rules.decided(by: command) }
    func due(_ check: Int) -> Bool { rules.due(check) }
    func asked(_ target: FocusRequests.Target?, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.asked(target, now: now) }
    func send(_ number: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.send(number, now: now) }
    func reported(_ window: FocusRequests.Target?, read: Int, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.reported(window, read: read, now: now) }
    func cameToFront(pid: Int32, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.cameToFront(pid: pid, now: now) }
    func clicked(_ window: FocusRequests.Target?, now: ContinuousClock.Instant) -> [FocusRequests.Action] { rules.clicked(window, now: now) }
}
