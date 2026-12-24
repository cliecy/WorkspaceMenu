@testable import AppBundle
import AppKit
import Common
import Testing

/// What happens when macOS takes the permission away while the engine runs, and gives it back. The answers are made up.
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
        permission.registered = { [mac] in mac.apps }
        permission.isPaused = { [mac] in mac.isPaused }
        permission.refresh = { [mac] _ in mac.refreshes += 1 }
        permission.onChange = { [mac] in mac.news += 1 }
        apps.onChange = {}
    }

    /// Whether the app had to be registered with anew when it answered.
    private func isRegisteredAnew(_ pid: pid_t) -> Bool {
        var isAnew = false
        apps.answered(pid) {
            isAnew = true
            return true
        }
        return isAnew
    }

    private func news() async -> Int {
        await Task.startUnstructured { @MainActor in }.value // Behind the news on their way
        defer { mac.news = 0 }
        return mac.news
    }

    // MARK: - Orders of events

    @Test func nothingBeginsUntilThePermissionIsBack() async {
        #expect(permission.mayRefresh() && permission.mayRun())
        #expect(await news() == 0)

        mac.saysYes = false
        for _ in 1 ... 3 { #expect(!permission.mayRefresh() && !permission.mayRun()) }
        #expect(await news() == 1)

        mac.saysYes = true
        // A command may be the first to notice. It doesn't have to wait until the apps were asked
        #expect(permission.mayRun() && permission.mayRefresh())
        #expect(await news() == 1)
        #expect(isRegisteredAnew(1) && isRegisteredAnew(2))
        #expect(!isRegisteredAnew(1))
    }

    @Test func startIsNeverStopped() {
        mac.saysYes = false
        #expect(permission.mayRefresh(.startup) && permission.mayRun(.startup))
        #expect(!permission.mayRefresh(.hotkeyBinding) && !permission.mayRun(.hotkeyBinding))
    }

    /// macOS says yes all the while. Only the apps tell.
    @Test func commandsWaitWhileEveryAppRefuses() {
        apps.refused(1)
        #expect(permission.mayRun()) // The other one's windows can move
        apps.refused(2)
        apps.refused(3) // Never registered
        #expect(!permission.mayRun())
        #expect(permission.mayRefresh()) // This is how they are asked again
        apps.answered(2)
        #expect(permission.mayRun())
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

    @Test func resumingWorksAfterEveryAppRefusedBeforeThePause() {
        apps.refused(1)
        apps.refused(2)
        #expect(!permission.mayRun())
        mac.isPaused = true
        // Nothing asks the apps now. If their old answer counted, `enable` would be turned away for good
        #expect(permission.mayRun())
        mac.isPaused = false
        #expect(permission.mayRun())
        #expect(isRegisteredAnew(1))
    }

    @Test func resumingRegistersAnewWhenThePermissionCameAndWentInThePause() {
        mac.isPaused = true
        mac.saysYes = false // Nobody looks
        mac.saysYes = true
        #expect(permission.mayRun())
        #expect(isRegisteredAnew(1) && isRegisteredAnew(2))
    }

    @Test func resumingWithoutThePermissionIsTurnedAway() {
        mac.isPaused = true
        mac.saysYes = false
        #expect(!permission.mayRun())
        mac.saysYes = true
        #expect(permission.mayRun())
    }

    // MARK: - For the host

    @Test func hostMakesTheEngineLookAgain() {
        #expect(permission.mayRunForHost())
        #expect(mac.refreshes == 0)

        mac.saysYes = false
        #expect(!permission.mayRunForHost() && !permission.mayRunForHost())
        #expect(mac.refreshes == 0) // Nobody would answer
        mac.saysYes = true
        #expect(permission.mayRunForHost())
        #expect(mac.refreshes == 1)
        #expect(permission.mayRunForHost())
        #expect(mac.refreshes == 1)

        apps.refused(1)
        apps.refused(2)
        #expect(!permission.mayRunForHost() && !permission.mayRunForHost())
        #expect(mac.refreshes == 3)
        apps.answered(1)
        #expect(permission.mayRunForHost())
        #expect(mac.refreshes == 3)
    }

    /// A paused engine doesn't refresh, so the host would wait for an answer that never comes.
    @Test func hostIsNotKeptWaitingByAPausedEngine() {
        apps.refused(1)
        apps.refused(2)
        mac.isPaused = true
        #expect(permission.mayRunForHost())
        mac.saysYes = false
        #expect(!permission.mayRunForHost())
        mac.saysYes = true
        #expect(permission.mayRunForHost())
        #expect(mac.refreshes == 0)
    }

    // MARK: - Sessions

    /// Whether the engine's own sessions ask. The app in front cancels a session at its first question, so none goes on to
    /// the real apps of this Mac even if this is broken.
    @Test func sessionsAskFirst() async throws {
        let front = Front()
        appForTests = front
        let ask = WindowPermission.shared.ask
        WindowPermission.shared.ask = { false }
        defer {
            WindowPermission.shared.ask = ask
            _ = WindowPermission.shared.mayRefresh()
            appForTests = nil
        }
        let before = globalFocus.workspace
        await #expect(throws: WindowPermissionMissing.self) {
            try await runLightSession(.hotkeyBinding, .forceRun) { _ = Workspace.get(byName: "other").focusWorkspace() }
        }
        #expect(globalFocus.workspace === before)
        await runHeavyCompleteRefreshSession(.globalObserver("test"), assumeCancellable: true)
        #expect(front.questions == 0)

        WindowPermission.shared.ask = { true }
        await #expect(throws: CancellationError.self) { try await runLightSession(.hotkeyBinding, .forceRun) {} }
        await runHeavyCompleteRefreshSession(.globalObserver("test"), assumeCancellable: true)
        #expect(front.questions == 2)
    }

    /// The panel opens to say that the permission is missing. A question by macOS would close it again.
    @Test func openingThePanelAsksNoApp() async {
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        _ = window.focusWindow()
        #expect(await workspaceMenuFocusedWindowState().title == window.description)

        let ask = WindowPermission.shared.ask
        WindowPermission.shared.ask = { false }
        defer {
            WindowPermission.shared.ask = ask
            _ = WindowPermission.shared.mayRefresh()
        }
        let info = await workspaceMenuFocusedWindowState()
        #expect(info.state == .tiled)
        #expect(info.title == nil)
    }
}

/// What the engine finds out from macOS.
@MainActor private final class Mac {
    var saysYes = true
    var apps: Set<pid_t> = [1, 2]
    var isPaused = false
    var refreshes = 0
    var news = 0
}

private final class Front: AbstractApp {
    let pid: Int32 = -3
    let name: String? = nil, rawAppBundleId: String? = nil, execPath: String? = nil, bundlePath: String? = nil
    @MainActor var questions = 0
    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        questions += 1
        throw CancellationError()
    }
}
