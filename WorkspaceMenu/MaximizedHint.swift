import Darwin
import Foundation

// A maximized window (`fullscreen`, ⌥F in the starter config) that covers other tiled windows. People come back to
// such a workspace and don't know why everything else is gone, so the app says it once per return, and the panel
// says it for as long as it lasts. Nothing here restores a window by itself.

struct MaximizedWindow: Equatable, Sendable {
    let id: UInt64
    let app: String
    /// How many tiled windows it covers.
    let covered: Int
    /// The focused window: only then does the key act on it.
    var focused = false
    /// The panel's button works on it now (not for a floating window of a hidden workspace).
    var restorable = true

    /// Never a toggle: the button says what the press does.
    static func restoreCommand(_ id: UInt64) -> [String] { ["fullscreen", "off", "--window-id", String(id)] }

    /// The first key of the main mode that maximizes and restores, as "⌥F". Keys that only turn it on or off, or
    /// name a window, don't restore the one on screen.
    static func key(in bindings: [String: [String]]) -> String? {
        bindings.filter { _, commands in
            commands.contains {
                let words = ConfigActionMap.tokens($0)
                return words.first == "fullscreen" && words.allSatisfy { !["on", "off", "--window-id"].contains($0) }
            }
        }
        .keys.sorted().first.map { Shortcut(aerospace: $0)?.display ?? $0 }
    }
}

/// Decides when the user comes back to a workspace: it was away for more than a minute, or the screen was asleep or
/// locked while it showed. It looks only at snapshots and screen events the app gets anyway, and takes the time as an
/// argument, so there is no timer.
struct ReturnWatch {
    static let away: TimeInterval = 60
    /// After an unlock the engine can take a while to find the windows again; until then a return stays open.
    static let settle: TimeInterval = 12

    /// Since when each hidden workspace is away; nil before the first snapshot.
    private var hiddenSince: [String: TimeInterval]?
    private var screenAway = false
    /// When the screen came back, and the workspaces it came back with that still show.
    private var screenBack: TimeInterval?
    private var showing: Set<String>?

    mutating func screenLeft() {
        screenAway = true
        settled()
    }

    /// The screen woke or was unlocked. Waking to the lock screen is not a return yet. True once per absence.
    mutating func screenReturned(locked: Bool, paused: Bool, now: TimeInterval) -> Bool {
        guard screenAway, !locked else { return false }
        screenAway = false
        guard !paused else { return false }
        screenBack = now
        return true
    }

    /// The return was announced, tiling was paused, or the user maximized a window meanwhile: nothing more to say.
    mutating func settled() {
        screenBack = nil
        showing = nil
    }

    /// Takes a snapshot: the names of the workspaces, and those the user can see. Returns the ones they came back to.
    mutating func observe(all: Set<String>, visible: Set<String>, now: TimeInterval) -> Set<String> {
        let launch = hiddenSince == nil
        var hidden = hiddenSince ?? [:]
        var back: Set<String> = []
        if let since = screenBack, !launch, now - since <= Self.settle {
            let still = visible.intersection(showing ?? visible)
            showing = still
            back = still
        } else {
            settled()
        }
        for name in visible {
            if let since = hidden.removeValue(forKey: name), now - since > Self.away { back.insert(name) }
        }
        for name in all.subtracting(visible) where hidden[name] == nil { hidden[name] = now }
        hiddenSince = hidden
        return back
    }

    /// Seconds that go on while the Mac sleeps and don't jump when the clock is set.
    static func now() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
}

extension Workspace {
    static func markingMaximized(_ spaces: [Workspace], _ windows: [String: MaximizedWindow]) -> [Workspace] {
        guard !windows.isEmpty else { return spaces }
        return spaces.map { space in
            var space = space
            space.maximized = windows[space.name]
            return space
        }
    }
}
