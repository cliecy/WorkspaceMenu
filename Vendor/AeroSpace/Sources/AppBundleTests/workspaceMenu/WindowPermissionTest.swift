@testable import AppBundle
import AppKit
import Common
import Testing

/// When a session may begin, and what follows when macOS takes the permission away or gives it back. The answers are made
/// up. What becomes of windows and keys is in PermissionLossTest.
@MainActor
@Suite(.serializedGlobally)
struct WindowPermissionTest {
    private let apps = RefusedApps()
    private let permission: WindowPermission
    private let mac = Mac()

    init() {
        setUpWorkspacesForTests()
        permission = WindowPermission(refused: apps)
        permission.ask = { [mac] in mac.saysYes }
        permission.askApps = { [mac] in
            mac.questions += 1
            mac.saysYes = mac.saysYesAfterwards ?? mac.saysYes
            return mac.answers
        }
        permission.registered = { [mac] in mac.apps }
        permission.isPaused = { [mac] in mac.isPaused }
        permission.leaveMode = { [mac] in mac.follows.append(.leaveMode) }
        permission.tryAgain = { [mac] in mac.follows.append(.tryAgain($0)) }
        permission.refresh = { [mac] in mac.follows.append(.refresh($0)) }
        permission.tellHost = { [mac] in mac.follows.append(.tellHost) }
        apps.onChange = { [permission] in permission.appsChanged() }
    }

    /// What has followed since the last time.
    private func follows() async -> [Mac.Step] {
        await newsHasArrived()
        defer { mac.follows = [] }
        return mac.follows
    }

    // MARK: - Orders of events

    @Test func nothingBeginsUntilThePermissionIsBack() async {
        #expect(permission.mayRefresh() && permission.mayRun())
        #expect(await follows() == [])

        mac.saysYes = false
        for _ in 1 ... 3 { #expect(!permission.mayRefresh() && !permission.mayRun()) }
        #expect(permission.isAway && !permission.mayAsk)
        #expect(await follows() == [.leaveMode, .tellHost])

        mac.saysYes = true
        // A command may be the first to notice. It doesn't have to wait until the apps were asked
        #expect(permission.mayRun() && permission.mayRefresh())
        #expect(!permission.isAway && permission.mayAsk)
        #expect(await follows() == [.tryAgain(nil), .refresh(.displays), .tellHost])
        #expect(apps.takeLapsed(1) && apps.takeLapsed(2))
    }

    @Test func startIsNeverStopped() {
        mac.saysYes = false
        #expect(permission.mayRun(.startup))
        #expect(!permission.mayRun(.hotkeyBinding))
    }

    /// macOS says yes all the while. Only the apps tell.
    @Test func commandsWaitWhileEveryAppRefuses() async {
        apps.refused(1)
        #expect(permission.mayRun()) // The other one's windows can move
        #expect(await follows() == [.tellHost])
        apps.refused(2)
        apps.refused(3) // Never registered
        #expect(!permission.mayRun())
        #expect(permission.mayRefresh() && permission.mayAsk) // This is how they are asked again
        #expect(await follows().first == .leaveMode)
        apps.answered(2)
        #expect(permission.mayRun())
        #expect(await follows() == [.tryAgain(nil), .refresh(.displays), .tellHost])
        #expect(!apps.takeLapsed(1) && apps.takeLapsed(2))
    }

    /// Without any session, refresh or question from the host in between.
    @Test func whatTheAppsSayIsEnough() async {
        apps.refused(1)
        apps.refused(2)
        #expect(await follows().filter { $0 != .tellHost } == [.leaveMode])
        #expect(permission.isAway)
        apps.answered(1)
        #expect(await follows() == [.tryAgain(nil), .refresh(.displays), .tellHost])
        #expect(!permission.isAway)
    }

    /// If a hung app counted as one that lets us move its windows, commands would go on although nothing moves.
    @Test func appThatHangsDoesNotHideTheLoss() async {
        mac.apps = [1, 2, 3]
        apps.silent(3)
        #expect(permission.mayRun())
        apps.refused(1)
        apps.refused(2)
        #expect(!permission.mayRun())
        _ = await follows()
        apps.answered(3)
        #expect(permission.mayRun())
        #expect(await follows() == [.tryAgain(nil), .refresh(.displays), .tellHost])
    }

    /// The others have never stopped. Its windows may be where the last refused request left them.
    @Test func whatAnAppRefusedIsTriedAgainOnceItAnswers() async {
        apps.refused(1)
        #expect(await follows() == [.tellHost])
        apps.answered(1)
        #expect(await follows() == [.tryAgain([1]), .tellHost])
    }

    @Test func refusalFromBeforeTheLossDoesNotOutliveIt() {
        apps.refused(1)
        apps.refused(2)
        mac.saysYes = false
        #expect(!permission.mayRun())
        mac.saysYes = true
        #expect(permission.mayRun())
        apps.refused(1)
        apps.refused(2)
        #expect(!permission.mayRun()) // It was not for them
    }

    /// The mode is left behind the command that found out. By then the permission can be back.
    @Test func modeStaysIfThePermissionIsBackAtOnce() async {
        mac.saysYes = false
        #expect(!permission.mayRun())
        mac.saysYes = true
        #expect(permission.mayRun())
        #expect(await follows() == [.tellHost, .tryAgain(nil), .refresh(.displays), .tellHost])
    }

    // MARK: - Paused

    @Test func resumingWorksAfterEveryAppRefusedBeforeThePause() {
        mac.apps = [1, 2, 3]
        apps.silent(3)
        apps.refused(1)
        apps.refused(2)
        #expect(!permission.mayRun())
        mac.isPaused = true
        // Nothing asks the apps now. If their old answer counted, nobody would see how things are after the pause
        #expect(permission.mayRun())
        mac.isPaused = false
        #expect(permission.mayRun())
        #expect(apps.takeLapsed(1) && apps.takeLapsed(2))
    }

    /// It costs about eleven requests for each window, and a slow app would keep its own answer waiting for seconds.
    @Test func resumingRegistersNothingAnew() {
        mac.isPaused = true
        #expect(permission.mayRun())
        mac.isPaused = false
        #expect(permission.mayRun())
        #expect(!apps.takeLapsed(1) && !apps.takeLapsed(2))
    }

    /// The host asks when macOS says that something changed, also in a pause.
    @Test func lossInThePauseIsNoticedByTheHost() async {
        mac.isPaused = true
        mac.saysYes = false
        #expect(!permission.mayRunForHost())
        #expect(await follows() == [.leaveMode, .tellHost])
        mac.saysYes = true
        #expect(permission.mayRunForHost())
        #expect(await follows() == [.tryAgain(nil), .refresh(.displays), .tellHost])
        #expect(apps.takeLapsed(1) && apps.takeLapsed(2))
    }

    /// A paused engine doesn't refresh, so the host would wait for an answer that never comes.
    @Test func hostIsNotKeptWaitingByAPausedEngine() async {
        apps.refused(1)
        apps.refused(2)
        #expect(!permission.mayRunForHost())
        _ = await follows()
        mac.isPaused = true
        #expect(permission.mayRunForHost())
        #expect(!(await follows()).contains(.refresh(.everything)))
    }

    // MARK: - For the host

    @Test func hostMakesTheEngineLookAgain() async {
        #expect(permission.mayRunForHost())
        #expect(await follows() == [])

        mac.saysYes = false
        #expect(!permission.mayRunForHost() && !permission.mayRunForHost())
        #expect(await follows() == [.leaveMode, .tellHost]) // Nobody would answer
        mac.saysYes = true
        #expect(permission.mayRunForHost() && permission.mayRunForHost())
        #expect(await follows() == [.tryAgain(nil), .refresh(.displays), .tellHost])

        apps.refused(1)
        apps.refused(2)
        _ = await follows()
        #expect(!permission.mayRunForHost() && !permission.mayRunForHost())
        #expect(await follows() == [.refresh(.everything), .refresh(.everything)])
        apps.answered(1)
        #expect(permission.mayRunForHost())
        #expect(!(await follows()).contains(.refresh(.everything)))
    }

    /// Before a mouse tap is switched on again.
    @Test func anAppHasToConfirmWhatMacOSSays() async {
        #expect(await permission.isConfirmed())
        mac.answers = false
        #expect(await !permission.isConfirmed())
        mac.answers = true
        mac.saysYesAfterwards = false // It goes while the app answers
        #expect(await !permission.isConfirmed())
        #expect(mac.questions == 3)
        #expect(await !permission.isConfirmed())
        #expect(mac.questions == 3) // Nobody is asked while macOS says no
    }

    /// The panel opens to say that the permission is missing. A question by macOS would close it again.
    @Test func openingThePanelAsksNoApp() async {
        defer { WindowPermission.shared = WindowPermission(refused: .shared) }
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        _ = window.focusWindow()
        #expect(await workspaceMenuFocusedWindowState().title == window.description)
        WindowPermission.shared.ask = { false }
        let info = await workspaceMenuFocusedWindowState()
        #expect(info.state == .tiled)
        #expect(info.title == nil)
    }
}

/// What the engine finds out from macOS, and what it does about it.
@MainActor private final class Mac {
    enum Step: Equatable { case leaveMode, tryAgain(Set<pid_t>?), refresh(RefreshRequests.Subject), tellHost }

    var saysYes = true
    /// Once an app has been asked.
    var saysYesAfterwards: Bool?
    var answers = true
    var questions = 0
    var apps: Set<pid_t> = [1, 2]
    var isPaused = false
    var follows: [Step] = []
}
