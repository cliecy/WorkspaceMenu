import AppKit

/// WorkspaceMenu: a window as the window server draws it. Coordinates are global, from the top left, as in Accessibility.
struct SeenWindow: Equatable, Sendable {
    let id: UInt32
    let pid: Int32
    let layer: Int
    let frame: CGRect
}

/// WorkspaceMenu: a window that may not be in the tree yet.
struct WindowGlance: Equatable, Sendable {
    let layer: Int
    let isOnScreen: Bool

    /// Above everything, on every workspace: overlays, menus of the status bar, screen savers. What its app calls it doesn't
    /// matter. Above the windows that stay on top (3) there are also dialogs that go with their workspace: file pickers and
    /// alerts (8), image viewers (101).
    var isAboveAll: Bool { layer > 3 && layer != 8 && layer != 101 }
}

/// WorkspaceMenu: what one look says about one window.
enum Sighting: Equatable, Sendable {
    case here(SeenWindow)
    /// It exists, but is minimized, on another Space or taken off the screen by its app.
    case offScreen
    /// The window server doesn't know it any more.
    case gone
    /// This look wasn't about that window. It says nothing.
    case notAsked
    /// It suddenly is smaller in proportion while the others are as ever. Nothing is known about it until its app has
    /// been asked (`WindowSight.sizesToAsk`). It isn't among `windows`.
    case unclear
}

/// WorkspaceMenu: one good look at the windows.
struct SeenWindows: Equatable, Sendable {
    /// When the look began. Only a look that began after an app's answer says anything about that answer.
    let at: ContinuousClock.Instant
    let took: Duration
    /// Read together with the windows. Compare with these, not with `NSScreen`, which changes later.
    let displays: [CGRect]
    /// The windows on screen, also covered ones. `lookAtAll` gives them front to back, `look` in the order asked.
    let windows: [SeenWindow]
    /// Known not to be scaled: at least one window had the size it is known to have, or the whole list was read and
    /// Mission Control's bar wasn't in it. Only then may a frame be remembered as a window's own place.
    let isProven: Bool
    private let others: [UInt32: Sighting]

    init(at: ContinuousClock.Instant, took: Duration, displays: [CGRect], windows: [SeenWindow], isProven: Bool, others: [UInt32: Sighting] = [:]) {
        self.at = at
        self.took = took
        self.displays = displays
        self.windows = windows
        self.isProven = isProven
        self.others = others
    }

    subscript(_ id: UInt32) -> Sighting {
        windows.first { $0.id == id }.map { .here($0) } ?? others[id] ?? .notAsked
    }
}

/// WorkspaceMenu: what a look gives. If it can't be used, nothing at all is known from it: keep what was known and look again.
enum SeenReading: Equatable, Sendable {
    case seen(SeenWindows)
    case unusable(Reason)

    enum Reason: Equatable, Sendable {
        /// The window server gave no list, or a broken one.
        case noAnswer
        /// The displays are being rearranged.
        case noDisplays
        /// Windows are drawn smaller and elsewhere, or were less than half a second ago.
        case missionControl
    }

    var seenOrNil: SeenWindows? { if case .seen(let seen) = self { seen } else { nil } }
}

/// WorkspaceMenu: the questions to the window server, replaceable in tests.
struct WindowListSource {
    var onScreen: @MainActor () -> [[String: Any]]?
    /// Also describes windows that aren't on screen. Closed ones are left out.
    var only: @MainActor ([UInt32]) -> [[String: Any]]?
    var displays: @MainActor () -> [CGRect]
    var now: @MainActor () -> ContinuousClock.Instant = { .now }

    static var live: WindowListSource {
        WindowListSource(
            onScreen: { CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] },
            only: { ids in
                var values: [UnsafeRawPointer?] = unsafe ids.map { unsafe UnsafeRawPointer(bitPattern: UInt($0)) }
                return values.withUnsafeMutableBufferPointer { unsafe CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }
                    .flatMap { CGWindowListCreateDescriptionFromArray($0) as? [[String: Any]] }
            },
            displays: {
                var ids = [CGDirectDisplayID](repeating: 0, count: 32)
                var count: UInt32 = 0
                guard unsafe CGGetActiveDisplayList(32, &ids, &count) == .success else { return [] }
                return ids.prefix(Int(count)).map(CGDisplayBounds)
            },
        )
    }
}

/// WorkspaceMenu: looks at where windows really are. An app's own answer only says what it intends. Never reads titles, so
/// it needs no permission.
///
/// On the main actor only, and each call is one look from beginning to end. A look from another thread can wait for our own
/// main thread's changes to the screen while that waits for the same lock (Defi, `RibbonProxyRenderer`).
///
/// **Mission Control** draws all windows smaller. That is recognized by each window's size: both sides are at least 2 pt
/// shorter than when it was last seen, by the same factor. A few parked windows are read along, so that there is nearly
/// always a window whose size is known. If no fewer windows are smaller than still have their size, it is Mission Control;
/// otherwise only the smaller ones are `unclear`. `lookAtAll` also sees Mission Control's own bar. Nothing is used until half
/// a second after the last sign, because the windows grow back in steps of a point.
@MainActor
final class WindowSight {
    /// How long a smaller window must rest before its app is asked, and until it is asked again if nobody answered.
    static let restsBeforeAsking: Duration = .milliseconds(300)
    static let asksAgain: Duration = .seconds(2)
    static let afterMissionControl: Duration = .milliseconds(500)
    static let shortestPause: Duration = .milliseconds(10)
    static let mostWitnesses = 3

    private struct Suspect {
        var size: CGSize
        var since: ContinuousClock.Instant
        var askedAt: ContinuousClock.Instant?
        /// Its app still names the old size. If the other windows are as ever, what is seen counts all the same.
        var isDenied = false
    }

    private let source: WindowListSource
    /// The size each window had when it was last seen in a usable look, and whether that look was proven.
    private var sizes: [UInt32: (size: CGSize, isProven: Bool)] = [:]
    private var suspects: [UInt32: Suspect] = [:]
    private var lastSign: ContinuousClock.Instant?
    /// Not before this. The pause grows with what a look costs while the window server is busy.
    private(set) var nextLook: ContinuousClock.Instant
    /// After each look: ask the apps for the sizes of these windows, off the main thread, and pass the answers to `appSays`.
    /// Each has been smaller in proportion for a while, and that may be real.
    private(set) var sizesToAsk: [UInt32] = []

    init(from source: WindowListSource = .live) {
        self.source = source
        nextLook = source.now()
    }

    /// Looks only at these windows and at up to three of `parked`, windows that nobody waits for. `resizing` are the
    /// windows that were asked for a size and haven't been seen at rest since: their size proves nothing.
    func look(at ids: [UInt32], witnesses parked: [UInt32] = [], resizing: Set<UInt32> = []) -> SeenReading {
        read(resizing, isWhole: false) {
            let known = parked.filter { sizes[$0] != nil && !resizing.contains($0) && !ids.contains($0) }
            let asked = ids + known.prefix(Self.mostWitnesses)
            if asked.isEmpty { return ([], []) }
            guard let rows = source.only(asked) else { return nil }
            // Nothing at all: either all of them have closed, or this went wrong
            if rows.isEmpty && source.onScreen()?.isEmpty != false { return nil }
            return (rows, asked)
        }
    }

    /// Looks at every window on screen, and says of `ids` whether they are elsewhere or gone.
    func lookAtAll(and ids: [UInt32] = [], resizing: Set<UInt32> = []) -> SeenReading {
        read(resizing, isWhole: true) {
            guard let onScreen = source.onScreen(), !onScreen.isEmpty else { return nil }
            let shown = Set(onScreen.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
            let missing = ids.filter { !shown.contains($0) }
            if missing.isEmpty { return (onScreen, ids) }
            guard let rows = source.only(missing) else { return nil }
            return (onScreen + rows, ids)
        }
    }

    /// Every window on screen, front to back, as it is drawn. Empty if there is no list, or a broken one.
    func onScreen() -> [SeenWindow] {
        let rows = source.onScreen() ?? [], windows = rows.compactMap(SeenWindow.init(row:))
        return windows.count == rows.count ? windows : []
    }

    /// Any window. It says nothing about places, so this also works in Mission Control. Nil if the window server doesn't know it.
    func glance(at id: UInt32) -> WindowGlance? {
        guard let row = source.only([id])?.first, let window = SeenWindow(row: row) else { return nil }
        return WindowGlance(layer: window.layer, isOnScreen: row[kCGWindowIsOnscreen as String] as? Bool == true)
    }

    /// Which of these are on screen. Nil if the window server says nothing.
    func onScreen(of ids: [UInt32]) -> Set<UInt32>? {
        source.only(ids).map { rows in Set(rows.filter { $0[kCGWindowIsOnscreen as String] as? Bool == true }.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }) }
    }

    /// The window server doesn't know it any more. False also if the window server says nothing.
    func isGone(_ id: UInt32) -> Bool { source.only([id])?.isEmpty == true }

    /// The windows of this app that are above everything now. Empty if the list can't be read.
    func overlays(of pid: Int32) -> Set<UInt32> {
        let windows = (source.onScreen() ?? []).compactMap(SeenWindow.init(row:))
        return Set(windows.filter { $0.pid == pid && WindowGlance(layer: $0.layer, isOnScreen: true).isAboveAll }.map(\.id))
    }

    var hasSuspects: Bool { !suspects.isEmpty }
    /// The others have closed. Nobody asks for them any more, so no look would say that they are gone.
    func keepSuspects(among ids: some Collection<UInt32>) { suspects = suspects.filter { ids.contains($0.key) } }
    /// It looks smaller, and nobody knows yet whether it is.
    func isSuspect(_ id: UInt32) -> Bool { suspects[id] != nil }

    /// The app's own word on a window from `sizesToAsk`. Nil if it doesn't answer: then the size that is seen counts.
    func appSays(_ id: UInt32, _ size: CGSize?) {
        guard let suspect = suspects[id] else { return }
        if let size, !size.isAbout(suspect.size) {
            suspects[id]?.isDenied = true
            return
        }
        suspects[id] = nil
        sizes[id] = (suspect.size, isProven: size != nil)
        // It really is that small, so it was no sign. Another window may still be one.
        if suspects.isEmpty { lastSign = nil }
    }

    private func read(_ resizing: Set<UInt32>, isWhole: Bool, _ rows: () -> (rows: [[String: Any]], asked: [UInt32])?) -> SeenReading {
        let at = source.now()
        let displays = source.displays()
        let answer = rows()
        let end = source.now()
        nextLook = end + max(Self.shortestPause, end - at)
        sizesToAsk = []
        if displays.isEmpty { return .unusable(.noDisplays) }
        guard let answer else { return .unusable(.noAnswer) }

        var windows: [SeenWindow] = [], others: [UInt32: Sighting] = [:]
        var isBarShown = false
        for id in answer.asked { others[id] = .gone }
        for row in answer.rows {
            // Every row has these values. Leaving out a broken one would say that its window is gone.
            guard let window = SeenWindow(row: row) else { return .unusable(.noAnswer) }
            if row[kCGWindowIsOnscreen as String] as? Bool == true {
                windows.append(window)
                isBarShown = isBarShown || window.isMissionControlBar(of: row[kCGWindowOwnerName as String] as? String, displays)
            } else {
                others[window.id] = .offScreen
                suspects[window.id] = nil // Nobody sees how large it is there, so nothing would ever answer that
            }
        }
        for (id, sighting) in others where sighting == .gone && !windows.contains(where: { $0.id == id }) {
            sizes[id] = nil
            suspects[id] = nil
        }

        for id in resizing {
            sizes[id] = nil
            suspects[id] = nil
        }
        let ordinary = windows.filter { $0.layer == 0 && !resizing.contains($0.id) }
        let isScaled = findSuspects(ordinary, end)
        sizesToAsk = whomToAsk(end)
        if isScaled || isBarShown { lastSign = end }
        if let lastSign, end - lastSign < Self.afterMissionControl { return .unusable(.missionControl) }
        let isProven = isWhole || ordinary.contains { window in
            sizes[window.id].map { $0.isProven && window.frame.size == $0.size } ?? false
        }
        for window in ordinary {
            if suspects[window.id]?.isDenied == true { suspects[window.id] = nil }
            if suspects[window.id] == nil { sizes[window.id] = (window.frame.size, isProven) } else { others[window.id] = .unclear }
        }
        windows.removeAll { suspects[$0.id] != nil }
        return .seen(SeenWindows(at: at, took: end - at, displays: displays, windows: windows, isProven: isProven, others: others))
    }

    /// True if this is Mission Control.
    private func findSuspects(_ windows: [SeenWindow], _ now: ContinuousClock.Instant) -> Bool {
        var smaller = 0, unchanged = 0
        for window in windows {
            guard let size = sizes[window.id]?.size else { continue }
            guard window.frame.size.isScaledDown(from: size) else {
                suspects[window.id] = nil
                if window.frame.size == size { unchanged += 1 }
                continue
            }
            smaller += 1
            if suspects[window.id]?.size.isAbout(window.frame.size) != true {
                suspects[window.id] = Suspect(size: window.frame.size, since: now)
            }
        }
        return smaller > 0 && smaller >= unchanged
    }

    private func whomToAsk(_ now: ContinuousClock.Instant) -> [UInt32] {
        let due = suspects.filter { _, suspect in
            now - suspect.since >= Self.restsBeforeAsking && suspect.askedAt.map { now - $0 >= Self.asksAgain } ?? true
        }.keys.sorted()
        for id in due { suspects[id]?.askedAt = now }
        return due
    }
}

extension SeenWindow {
    init?(row: [String: Any]) {
        guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        self.init(id: id, pid: pid, layer: layer, frame: frame)
    }

    /// The strip of Spaces along the top of a display. It is there before the first window shrinks and until the last one
    /// is back. From Defi (`missionControlIsShown`, MIT).
    fileprivate func isMissionControlBar(of owner: String?, _ displays: [CGRect]) -> Bool {
        layer > 0 && owner == "WindowManager" && displays.contains {
            abs(frame.minX - $0.minX) <= 2 && abs(frame.minY - $0.minY) <= 2 && abs(frame.width - $0.width) <= 2 && frame.height < $0.height / 2
        }
    }
}

extension CGSize {
    fileprivate func isAbout(_ other: CGSize) -> Bool { abs(width - other.width) <= 1 && abs(height - other.height) <= 1 }

    /// Both sides are at least 2 pt shorter, and one factor explains both. The window server gives whole points, and each
    /// side can be off by one. A window of a point or two would fit any factor.
    fileprivate func isScaledDown(from other: CGSize) -> Bool {
        guard width >= 4, height >= 4, other.width - width >= 2, other.height - height >= 2 else { return false }
        let slack: CGFloat = 1.2
        let least = max((width - slack) / other.width, (height - slack) / other.height)
        let most = min((width + slack) / other.width, (height + slack) / other.height)
        return least <= most
    }
}

// MARK: - Where a window counts as being

extension CGRect {
    /// Seen where it was wanted: 3 pt sideways and in width, 12 pt vertically and in height. Some apps snap their height
    /// to whole lines. `took` is the size the app named after it was asked, for apps that refuse a size. The wanted size
    /// always counts too: an app that is late first names its old one.
    func isInPlace(_ wanted: CGRect, orTook took: CGSize? = nil) -> Bool {
        func fits(_ size: CGSize) -> Bool { abs(width - size.width) <= 3 && abs(height - size.height) <= 12 }
        return abs(minX - wanted.minX) <= 3 && abs(minY - wanted.minY) <= 12 && (fits(wanted.size) || took.map(fits) == true)
    }

    /// Seen out of the way: on every display at most a strip of 2 pt is visible. This, not the place asked for, is what
    /// counts, because apps stop some way from it. Without displays nothing counts as parked.
    func isParked(on displays: [CGRect]) -> Bool {
        !displays.isEmpty && displays.allSatisfy { display in
            let visible = intersection(display)
            return visible.isNull || min(visible.width, visible.height) <= 2
        }
    }
}
