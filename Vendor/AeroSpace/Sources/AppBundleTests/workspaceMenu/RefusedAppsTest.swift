@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct RefusedAppsTest {
    private let apps = RefusedApps()

    init() {
        setUpWorkspacesForTests()
        apps.onChange = {}
    }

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
        defer { RefusedApps.shared.reset() }
        $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: asked, idForDebug: "test")) {
            _ = AxResult<Int>(.cannotComplete)
            #expect(!RefusedApps.shared.all.contains(asked))
            _ = AxResult<Int>(.apiDisabled)
        }
        #expect(RefusedApps.shared.all == [asked])
        _ = AxResult<Int>(.apiDisabled) // Not on an app's thread
        #expect(RefusedApps.shared.all == [asked])
    }

    @Test func windowWithoutAnAnswerIsInNoKnownState() {
        typealias State = MacosWindowNativeState
        for nothing in [AxResult<Bool>(.apiDisabled), .init(.cannotComplete)] {
            #expect(State(isFullscreen: nothing, isMinimized: nothing) == nil)
            #expect(State(isFullscreen: .succ(true), isMinimized: nothing) == .nativeFullscreen)
            #expect(State(isFullscreen: nothing, isMinimized: .succ(true)) == .nativeMinimized)
            #expect(State(isFullscreen: .succ(false), isMinimized: nothing) == nil)
            #expect(State(isFullscreen: nothing, isMinimized: .succ(false)) == nil)
        }
        #expect(State(isFullscreen: .succ(false), isMinimized: .succ(false)) == .normal)
        // Not every window has both, but on a locked screen none has any
        let unsupported = AxResult<Bool>(.attributeUnsupported)
        #expect(State(isFullscreen: unsupported, isMinimized: .succ(false)) == .normal)
        #expect(State(isFullscreen: .succ(false), isMinimized: unsupported) == .normal)
        #expect(State(isFullscreen: unsupported, isMinimized: .succ(true)) == .nativeMinimized)
        #expect(State(isFullscreen: unsupported, isMinimized: unsupported) == nil)
    }

    // MARK: - Whether nobody lets us move a window

    @Test func everyAppHasToRefuse() {
        #expect(!apps.isRefused(byAll: [1, 2]))
        apps.refused(1)
        #expect(!apps.isRefused(byAll: [1, 2]))
        apps.refused(2)
        #expect(apps.isRefused(byAll: [1, 2]))
        #expect(!apps.isRefused(byAll: [1, 2, 3]))
        apps.answered(1)
        #expect(!apps.isRefused(byAll: [1, 2]))
    }

    /// An app that hangs says nothing about the permission, neither way.
    @Test func appThatHangsDoesNotCount() {
        apps.silent(3)
        #expect(!apps.isRefused(byAll: [1, 2, 3])) // Only slow
        apps.refused(1)
        #expect(!apps.isRefused(byAll: [1, 2, 3]))
        apps.refused(2)
        #expect(apps.isRefused(byAll: [1, 2, 3]))
        apps.answered(3)
        #expect(!apps.isRefused(byAll: [1, 2, 3]))
        apps.silent(3)
        #expect(apps.isRefused(byAll: [1, 2, 3]))
        apps.silent(1) // It refused before
        #expect(apps.isRefused(byAll: [1, 2, 3]))
        apps.refused(3)
        #expect(apps.isRefused(byAll: [1, 2, 3]))
    }

    @Test func oneRefusalSaysNothingWhileTheOthersHang() {
        apps.silent(1)
        apps.silent(2)
        apps.refused(3) // Not registered
        #expect(!apps.isRefused(byAll: [1, 2]))
        #expect(apps.isRefused(byAll: [])) // We could register with nobody
    }

    // MARK: - What has to be registered for anew

    @Test func onlyAnAppThatWasRefusedIsRegisteredWithAnew() {
        apps.answered(1)
        apps.silent(2)
        apps.answered(2)
        apps.refused(3)
        #expect(!apps.takeLapsed(3)) // It would refuse
        apps.answered(3)
        #expect(!apps.takeLapsed(1) && !apps.takeLapsed(2) && apps.takeLapsed(3))
        #expect(!apps.takeLapsed(3))
    }

    @Test func everyAppIsRegisteredWithAnewWhenThePermissionIsBack() {
        apps.refused(3) // Never registered: it refused from the start
        apps.startOver(registered: [1, 2])
        #expect(apps.all.isEmpty)
        for pid: pid_t in 1 ... 3 { #expect(apps.takeLapsed(pid)) }
        for pid: pid_t in 1 ... 4 { #expect(!apps.takeLapsed(pid)) }
    }

    @Test func appThatQuitIsForgotten() {
        apps.startOver(registered: [1, 2])
        apps.refused(1)
        apps.silent(2)
        for pid: pid_t in 1 ... 2 { apps.forget(pid) }
        #expect(apps.all.isEmpty)
        // New apps with the same numbers
        #expect(!apps.takeLapsed(1) && !apps.takeLapsed(2))
        apps.refused(3)
        #expect(!apps.isRefused(byAll: [2, 3]))
    }

    /// One after the other, and what isn't answered comes again after the app's next answer.
    @Test func registrationsAreRenewedOneByOneUntilEachHasWorked() {
        var lapsed = LapsedRegistrations(), hangs: Set<UInt32> = []
        /// As `MacApp.renewRegistrations`, after one answer of the app.
        func round() -> [LapsedRegistrations.Item] {
            var asked: [LapsedRegistrations.Item] = []
            while lapsed.renewNext({ item in
                asked.append(item)
                if case .window(let id) = item, hangs.contains(id) { return .timeout }
                return .succ(())
            }) {}
            return asked
        }
        #expect(round() == [])

        lapsed.add(windows: [2, 1, 3])
        hangs = [1]
        #expect(round() == [.app, .window(1)])
        #expect(round() == [.window(2), .window(3), .window(1)]) // One that never answers doesn't keep the others from it
        #expect(!lapsed.isEmpty)
        #expect(round() == [.window(1)])
        hangs = []
        #expect(round() == [.window(1)])
        #expect(lapsed.isEmpty)
        #expect(round() == [])

        // The permission goes and returns once more in the middle
        lapsed.add(windows: [1, 2])
        let isMore = lapsed.renewNext { _ in .succ(()) }
        #expect(isMore)
        lapsed.add(windows: [1, 2])
        #expect(round() == [.app, .window(1), .window(2)])
    }

    /// An app that was too late to say whether it tells of its tabs is asked again after its next answer, until it has said so.
    @Test func theNoticeAboutTabsIsAskedForAgain() {
        var lapsed = LapsedRegistrations(), asked = 0
        lapsed.addTabs()
        lapsed.addTabs()
        for isLate in [true, true, false] {
            let isMore = lapsed.renewNext { item in
                #expect(item == .tabs)
                asked += 1
                return isLate ? .timeout : .succ(())
            }
            #expect(!isMore && lapsed.isEmpty == !isLate)
        }
        #expect(asked == 3)
    }

    // MARK: - News

    @Test func changeIsToldOncePerApp() async {
        let news = News()
        apps.onChange = { [apps] in news.seen.append(apps.all) }
        func told() async -> [Set<pid_t>] {
            await newsHasArrived()
            defer { news.seen = [] }
            return news.seen
        }

        apps.silent(9)
        apps.answered(9)
        #expect(await told() == []) // Only slow
        apps.refused(1)
        apps.refused(1)
        #expect(await told() == [[1]])
        apps.refused(2)
        #expect(await told() == [[1, 2]])
        apps.silent(1)
        apps.answered(3)
        #expect(await told() == [])
        apps.silent(3) // That can make the difference while others refuse
        #expect(await told() == [[1, 2]])
        apps.answered(3)
        #expect(await told() == [[1, 2]])
        apps.answered(1)
        #expect(await told() == [[2]])
        apps.answered(1)
        apps.forget(1)
        #expect(await told() == [])
        apps.forget(2)
        #expect(await told() == [[]])
    }
}

@MainActor private final class News {
    var seen: [Set<pid_t>] = []
}

/// News about apps, and what follows from it, come in tasks of their own.
@MainActor func newsHasArrived() async {
    for _ in 0 ..< 5 { await Task.detached(priority: .userInitiated) { @MainActor in }.value }
}
