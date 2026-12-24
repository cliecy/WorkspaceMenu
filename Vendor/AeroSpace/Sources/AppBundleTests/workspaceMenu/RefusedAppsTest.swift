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

    @Test func changedPermissionLetsEveryAppBeTriedAtOnce() {
        for _ in 1 ... 5 { apps.refused(1, now: start) }
        apps.refused(2, now: start)
        apps.tryAllAgain(now: start)
        #expect(apps.mayTry(1, now: start) && apps.mayTry(2, now: start))
        #expect(apps.all == [1, 2]) // Still refused until they answer
        apps.refused(1, now: start) // The permission was not for this app
        #expect(!apps.mayTry(1, now: start))
        #expect(apps.mayTry(2, now: start))
    }

    @Test func appThatQuitIsForgotten() {
        apps.refused(1, now: start)
        apps.refused(2, now: start)
        apps.forgetQuit(running: [2, 3])
        #expect(apps.all == [2])
        #expect(apps.mayTry(1, now: start)) // A new app with the same number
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
    }
}

@MainActor private final class News {
    var seen: [Set<pid_t>] = []
}
