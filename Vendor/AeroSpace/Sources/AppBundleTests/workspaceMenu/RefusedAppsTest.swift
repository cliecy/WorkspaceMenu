@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct RefusedAppsTest {
    private let apps = RefusedApps()
    private let start = ContinuousClock.now

    init() { setUpWorkspacesForTests() }

    // MARK: - What a refusal means

    @Test func refusalIsNoAnswer() {
        #expect(AxResult<Int>(.apiDisabled).asResOrTimeout == .timeout)
        #expect(AxResult<Int>(.cannotComplete).asResOrTimeout == .timeout)
        // These are answers: the window is gone, the app doesn't have it
        #expect(AxResult<Int>(.invalidUIElement).asResOrTimeout == .succ(nil))
        #expect(AxResult<Int>(.attributeUnsupported).asResOrTimeout == .succ(nil))
        // `FrameWriter` owes an app its animations until the app has taken them back. Electron does, and says this
        #expect(AXError.success.isAnswer && AXError.notImplemented.isAnswer)
        #expect(!AXError.apiDisabled.isAnswer && !AXError.cannotComplete.isAnswer)
    }

    @Test func refusalIsNotedForTheAppThatWasAsked() {
        let asked: pid_t = 4242
        defer { RefusedApps.shared.answered(asked) }
        $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: asked, idForDebug: "test")) {
            _ = AxResult<Int>(.cannotComplete)
            #expect(!RefusedApps.shared.all.contains(asked))
            _ = AxResult<Int>(.apiDisabled)
        }
        #expect(RefusedApps.shared.all == [asked])
        _ = AxResult<Int>(.apiDisabled) // Not on an app's thread
        #expect(RefusedApps.shared.all == [asked])
    }

    @Test func windowStaysWhereItIsWithoutAnAnswer() {
        let workspace = Workspace.get(byName: name)
        let tiled = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let fullscreen = TestWindow.new(id: 2, parent: workspace.macOsNativeFullscreenWindowsContainer)
        let minimized = TestWindow.new(id: 3, parent: macosMinimizedWindowsContainer)
        defer { minimized.unbindFromParent() }

        #expect(tiled.nativeState(isFullscreen: nil, isMinimized: nil) == .normal)
        #expect(fullscreen.nativeState(isFullscreen: nil, isMinimized: nil) == .nativeFullscreen)
        #expect(minimized.nativeState(isFullscreen: nil, isMinimized: nil) == .nativeMinimized)

        #expect(tiled.nativeState(isFullscreen: true, isMinimized: nil) == .nativeFullscreen)
        #expect(tiled.nativeState(isFullscreen: nil, isMinimized: true) == .nativeMinimized)
        #expect(fullscreen.nativeState(isFullscreen: false, isMinimized: nil) == .normal)
        // An app that never says anything about fullscreen must not keep its window in the Dock
        #expect(minimized.nativeState(isFullscreen: nil, isMinimized: false) == .normal)
    }

    // MARK: - When an app without a thread is tried again

    @Test func eachRefusedTryMakesTheNextWaitLonger() {
        #expect(apps.mayTry(1, now: start))
        apps.refused(1, now: start)
        apps.refused(1, now: start) // One try, two refused requests
        #expect(!apps.mayTry(1, now: start + RefusedApps.firstWait - .nanoseconds(1)))
        #expect(apps.mayTry(1, now: start + RefusedApps.firstWait))

        let second = start + RefusedApps.firstWait
        apps.refused(1, now: second)
        #expect(!apps.mayTry(1, now: second + RefusedApps.firstWait))
        #expect(apps.mayTry(1, now: second + RefusedApps.firstWait * 2))
        #expect(apps.mayTry(2, now: start)) // Another app has nothing to do with it
    }

    @Test func waitHasALimit() {
        var now = start
        for _ in 1 ... 20 {
            apps.refused(1, now: now)
            now += RefusedApps.longestWait
            #expect(apps.mayTry(1, now: now))
        }
        apps.refused(1, now: now)
        #expect(!apps.mayTry(1, now: now + RefusedApps.longestWait - .nanoseconds(1)))
    }

    @Test func answerForgetsTheRefusal() {
        var now = start
        for _ in 1 ... 5 {
            apps.refused(1, now: now)
            now += RefusedApps.longestWait
        }
        apps.answered(1)
        #expect(apps.all.isEmpty)
        #expect(apps.mayTry(1, now: now))
        // Refused later on, it starts with the short wait again
        apps.refused(1, now: now)
        #expect(apps.mayTry(1, now: now + RefusedApps.firstWait))
    }

    @Test func everyAppMayBeTriedAtOnceWhenThePermissionIsBack() {
        var now = start
        for _ in 1 ... 5 {
            apps.refused(1, now: now)
            now += RefusedApps.longestWait
        }
        apps.refused(1, now: now)
        apps.refused(2, now: now)
        apps.startOver(registered: [])
        #expect(apps.mayTry(1, now: now) && apps.mayTry(2, now: now))
        #expect(apps.all.isEmpty)
        apps.refused(1, now: now) // The permission was not for this app
        #expect(!apps.mayTry(1, now: now))
        #expect(apps.mayTry(1, now: now + RefusedApps.firstWait))
        #expect(apps.mayTry(2, now: now))
    }

    @Test func appThatQuitIsForgotten() {
        apps.startOver(registered: [1, 2])
        apps.refused(1, now: start)
        apps.refused(2, now: start)
        apps.forgetQuit(running: [2, 3])
        #expect(apps.all == [2])
        // A new app with the same number
        #expect(apps.mayTry(1, now: start))
        #expect(registrations(whenAnswered: 1) == 0)
        #expect(registrations(whenAnswered: 2) == 1)
    }

    // MARK: - When we register with an app anew

    /// How often `answered` asked to register, which it did with this outcome.
    private func registrations(whenAnswered pid: pid_t, works: Bool = true) -> Int {
        var count = 0
        let isRegistered = apps.answered(pid) {
            count += 1
            return works
        }
        #expect(isRegistered == (works || count == 0))
        return count
    }

    @Test func appIsRegisteredAnewAfterARefusal() {
        #expect(registrations(whenAnswered: 1) == 0) // It has answered all along
        apps.refused(1, now: start)
        #expect(registrations(whenAnswered: 1) == 1)
        #expect(registrations(whenAnswered: 1) == 0)
        #expect(registrations(whenAnswered: 2) == 0)
    }

    @Test func registeringGoesOnUntilItHasWorked() {
        apps.refused(1, now: start)
        #expect(registrations(whenAnswered: 1, works: false) == 1)
        #expect(apps.all.isEmpty) // It did answer
        // A newer refresh takes over in the middle
        #expect(throws: CancellationError.self) { try apps.answered(1) { throw CancellationError() } }
        #expect(registrations(whenAnswered: 1) == 1)
        #expect(registrations(whenAnswered: 1) == 0)
    }

    @Test func refusalInTheMiddleOfRegisteringCounts() {
        apps.refused(1, now: start)
        apps.answered(1) {
            apps.refused(1, now: start) // One of the app's windows
            return true
        }
        #expect(apps.all == [1])
        #expect(registrations(whenAnswered: 1) == 1)
        #expect(registrations(whenAnswered: 1) == 0)
    }

    @Test func everyAppIsRegisteredAnewWhenThePermissionIsBack() {
        apps.refused(3, now: start) // Never registered: it refused from the start
        apps.startOver(registered: [1, 2])
        for pid: pid_t in 1 ... 3 { #expect(registrations(whenAnswered: pid) == 1) }
        for pid: pid_t in 1 ... 4 { #expect(registrations(whenAnswered: pid) == 0) }
    }

    // MARK: - News

    @Test func changeIsToldOncePerApp() async {
        let news = News()
        apps.onChange = { [apps] in news.seen.append(apps.all) }
        func told() async -> [Set<pid_t>] {
            await Task.startUnstructured { @MainActor in }.value // Behind the news on their way
            defer { news.seen = [] }
            return news.seen
        }

        apps.refused(1, now: start)
        #expect(await told() == [[1]])
        apps.refused(1, now: start + RefusedApps.firstWait)
        #expect(await told() == [])
        apps.refused(2, now: start)
        #expect(await told() == [[1, 2]])
        apps.answered(3)
        #expect(await told() == [])
        apps.answered(1)
        #expect(await told() == [[2]])
        apps.forgetQuit(running: [2])
        #expect(await told() == [])
        apps.forgetQuit(running: [])
        #expect(await told() == [[]])
        apps.startOver(registered: [4, 5])
        apps.answered(4)
        apps.forgetQuit(running: [])
        #expect(await told() == []) // None of them was refused
        apps.refused(6, now: start)
        apps.startOver(registered: [])
        #expect(await told() == [[], []])
    }
}

@MainActor private final class News {
    var seen: [Set<pid_t>] = []
}
