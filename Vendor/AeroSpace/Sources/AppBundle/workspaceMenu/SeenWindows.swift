import AppKit

/// WorkspaceMenu: a window as the window server draws it. Coordinates are global, from the top left, as in Accessibility.
struct SeenWindow: Equatable, Sendable {
    let id: UInt32
    let pid: Int32
    let layer: Int
    let frame: CGRect
}

/// WorkspaceMenu: where windows really are, from the window server. An app's own answer only says what it intends. Never
/// reads titles, so it needs no permission.
///
/// A reading takes a fraction of a millisecond, but it waits for the window server: several while that is busy. Both kinds
/// can be called on any thread.
struct SeenWindows: Equatable, Sendable {
    /// When the reading began. Only a reading that began after an app's answer says anything about that answer.
    let at: ContinuousClock.Instant
    let took: Duration
    /// Only windows on screen, also covered ones. `readAll` gives them front to back, `read(only:)` in the order asked.
    let windows: [SeenWindow]

    /// Nil means that the window wasn't on screen.
    subscript(_ id: UInt32) -> SeenWindow? { windows.first { $0.id == id } }
}

enum SeenReading: Equatable, Sendable {
    case seen(SeenWindows)
    /// Says nothing about any window, above all not that they are gone. Keep what was known and read again.
    case unknown(Reason)

    enum Reason: Equatable, Sendable {
        /// The window server gave no list, or an empty one.
        case noAnswer
        /// Mission Control or something like it shows the windows smaller and elsewhere.
        case missionControl
    }

    var seenOrNil: SeenWindows? { if case .seen(let seen) = self { seen } else { nil } }
}

/// WorkspaceMenu: the two questions to the window server, replaceable in tests.
struct WindowListSource {
    var onScreen: () -> [[String: Any]]?
    /// Also describes windows that aren't on screen. Closed ones are left out.
    var only: ([UInt32]) -> [[String: Any]]?

    static var live: WindowListSource {
        WindowListSource(
            onScreen: { CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] },
            only: { ids in
                var values: [UnsafeRawPointer?] = unsafe ids.map { unsafe UnsafeRawPointer(bitPattern: UInt($0)) }
                return values.withUnsafeMutableBufferPointer { unsafe CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }
                    .flatMap { CGWindowListCreateDescriptionFromArray($0) as? [[String: Any]] }
            },
        )
    }
}

/// WorkspaceMenu: how to recognize Mission Control.
///
/// 1. The Dock draws Mission Control. While it does, it has a window over a whole display, above the ordinary ones and not
///    on the level of the Dock's own bar. Only `readAll` sees that.
/// 2. Mission Control makes windows smaller and keeps their proportions. If at least two windows whose size is known are
///    seen like that, and they are at least half of the known ones, the reading is dropped. Normal resizing changes one
///    window at a time or changes the proportions.
///
/// One known window alone proves nothing, since its user may have resized it that way.
struct MissionControlSigns {
    var dock: Int32?
    var displays: [CGRect] = []
    /// The sizes the apps gave, for example in `WriteEnd.taken`.
    var knownSizes: [UInt32: CGSize] = [:]

    func isShown(in windows: [SeenWindow]) -> Bool {
        isDockOver(windows) || areScaled(windows)
    }

    private func isDockOver(_ windows: [SeenWindow]) -> Bool {
        guard let dock else { return false }
        let bar = Int(CGWindowLevelForKey(.dockWindow))
        return windows.contains { window in
            window.pid == dock && window.layer > 0 && window.layer != bar && displays.contains { window.frame.insetBy(dx: -2, dy: -2).contains($0) }
        }
    }

    private func areScaled(_ windows: [SeenWindow]) -> Bool {
        let known = windows.compactMap { window in
            knownSizes[window.id].flatMap { $0.width > 0 && $0.height > 0 ? (seen: window.frame.size, real: $0) : nil }
        }
        let scaled = known.count { seen, real in
            let scale = seen.width / real.width
            // Whole points: 1.5 pt of rounding in the height
            return scale < 0.95 && scale > 0 && abs(seen.height - real.height * scale) <= 1.5
        }
        return scaled >= 2 && scaled * 2 >= known.count
    }
}

extension SeenWindows {
    /// Every window on screen.
    static func readAll(_ signs: MissionControlSigns = MissionControlSigns(), from source: WindowListSource = .live) -> SeenReading {
        read(signs, isOnlyOnScreen: true) { source.onScreen() }
    }

    /// Only these windows. Costs less the fewer they are, and doesn't grow with the windows on screen.
    static func read(only ids: [UInt32], _ signs: MissionControlSigns = MissionControlSigns(), from source: WindowListSource = .live) -> SeenReading {
        read(signs, isOnlyOnScreen: false) { source.only(ids) }
    }

    private static func read(_ signs: MissionControlSigns, isOnlyOnScreen: Bool, _ rows: () -> [[String: Any]]?) -> SeenReading {
        let at = ContinuousClock.now
        guard let rows = rows(), !rows.isEmpty else { return .unknown(.noAnswer) }
        var windows: [SeenWindow] = []
        for row in rows {
            // Every row has these values. Leaving out a broken one would say that its window is gone.
            guard let window = SeenWindow(row: row) else { return .unknown(.noAnswer) }
            if isOnlyOnScreen || row[kCGWindowIsOnscreen as String] as? Bool == true { windows.append(window) }
        }
        if signs.isShown(in: windows) { return .unknown(.missionControl) }
        return .seen(SeenWindows(at: at, took: .now - at, windows: windows))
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
}

// MARK: - Where a window counts as being

extension CGRect {
    /// Seen where it was wanted: 3 pt sideways and in width, 12 pt vertically and in height. Some apps snap their height
    /// to whole lines. For a window that refused its size, pass the size it took.
    func isInPlace(_ wanted: CGRect) -> Bool {
        abs(minX - wanted.minX) <= 3 && abs(width - wanted.width) <= 3
            && abs(minY - wanted.minY) <= 12 && abs(height - wanted.height) <= 12
    }

    /// Seen out of the way: on every display at most a strip of 2 pt is visible. This, not the place asked for, is what
    /// counts, because apps stop some way from it.
    func isParked(on displays: [CGRect]) -> Bool {
        displays.allSatisfy { display in
            let visible = intersection(display)
            return visible.isNull || min(visible.width, visible.height) <= 2
        }
    }
}
