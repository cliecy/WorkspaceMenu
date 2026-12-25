import CoreGraphics

// WorkspaceMenu: which of the windows that are there now is which saved one.
//
// - The same window: the same number, the same process and the same app. Certain. Numbers start over when the Mac
//   starts, so this only works in the same session. Process 0 is one that nobody knows any more: that window's number
//   is either of this session or larger than any real one (`fromAnotherSession`).
// - Another tab of the same window: the app shows another tab since, which has its own number. The same process, the
//   same frame, and the saved tab is on no Space any more.
// - The app was started again: only hints are left. The same app and the same kind (dialog or not), then the best pair
//   first: the same title, then the nearest size, then the nearest place. Windows that look the same take the places
//   in the order of their numbers, so the same start always gives the same result. The worst case is that two
//   windows of one app swap places.

/// A window the engine has just found.
public struct FoundWindow: Equatable, Sendable {
    public var id: UInt64
    public var pid: Int32
    public var bundleId: String?
    public var frame: CGRect?
    public var title: UInt32?
    public var isDialog: Bool

    public init(id: UInt64, pid: Int32, bundleId: String? = nil, frame: CGRect? = nil, title: UInt32? = nil, isDialog: Bool = false) {
        self.id = id
        self.pid = pid
        self.bundleId = bundleId
        self.frame = frame
        self.title = title
        self.isDialog = isDialog
    }

    /// Whether only hints can say which saved window this is.
    public func couldBe(_ saved: SavedWindow) -> Bool { bundleId != nil && bundleId == saved.bundleId && isDialog == saved.isDialog }
}

extension SavedArrangement {
    /// Which saved window each found one is, by the found one's number.
    /// - Parameters:
    ///   - waiting: the saved windows that have not been found yet.
    ///   - shown: the numbers of all windows on any Space, or nil if nobody knows.
    ///   - screens: the frames of the displays.
    ///   - isRunning: whether a saved window's process still runs. Its other windows are then not those of a new start.
    public static func recognise(_ found: [FoundWindow], among waiting: [SavedWindow], shown: Set<UInt64>?, screens: [CGRect],
                                 isRunning: (SavedWindow) -> Bool) -> [UInt64: SavedWindow] {
        var result: [UInt64: SavedWindow] = [:]
        var saved = Dictionary(waiting.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func take(_ window: SavedWindow, by id: UInt64) {
            result[id] = window
            saved[window.id] = nil
        }
        for window in found {
            guard let same = saved[window.id], same.pid == window.pid || same.pid == 0,
                  same.bundleId == nil || window.bundleId == nil || same.bundleId == window.bundleId else { continue }
            take(same, by: window.id)
        }

        typealias Pair = (window: FoundWindow, saved: SavedWindow, cost: [Double])
        /// The best pair first; each window and each place once.
        func pair(_ pairs: [Pair]) {
            for pair in pairs.sorted(by: { ($0.cost + [Double($0.saved.id), Double($0.window.id)]).lexicographicallyPrecedes($1.cost + [Double($1.saved.id), Double($1.window.id)]) })
                where result[pair.window.id] == nil && saved[pair.saved.id] != nil { take(pair.saved, by: pair.window.id) }
        }
        if let shown {
            pair(found.filter { result[$0.id] == nil }.flatMap { window in
                saved.values.filter { $0.pid == window.pid && $0.pid != 0 && window.couldBe($0) && !shown.contains($0.id) }.compactMap { saved -> Pair? in
                    guard let now = window.frame, let before = saved.frame else { return nil }
                    // A crash left it in its corner, which says nothing about its place
                    let distances = now.distances(to: before)
                    guard distances.size <= 8, distances.place <= 8 || WindowPlaces.isStuck(now, screens: screens) else { return nil }
                    return (window, saved, [distances.place])
                }
            })
        }
        let pids = Set(waiting.map(\.pid))
        let gone = saved.values.filter { !isRunning($0) }
        pair(found.filter { result[$0.id] == nil && !pids.contains($0.pid) }.flatMap { window in
            gone.filter(window.couldBe).map { saved in
                let distances = saved.frame.flatMap { window.frame?.distances(to: $0) } ?? (.greatestFiniteMagnitude, .greatestFiniteMagnitude)
                let isSameTitle = window.title != nil && window.title == saved.title
                return (window, saved, [isSameTitle ? 0 : 1, distances.size, distances.place])
            }
        })
        return result
    }

    /// The same arrangement for a session in which its window numbers and processes mean nothing any more: the Mac was
    /// started again, or the user logged out and in. The new numbers are larger than any the system gives, so they
    /// are never mistaken for a window of today, and no process has the number 0.
    public var fromAnotherSession: SavedArrangement {
        var next = UInt64(1) << 40
        let numbers = Dictionary(windows.map { window in next += 1; return (window.id, next) }, uniquingKeysWith: { first, _ in first })
        var result = renumbered(numbers)
        for index in result.windows.indices { result.windows[index].pid = 0 }
        return result
    }

    /// The same arrangement with other numbers for some windows. No two may end up with the same one.
    public func renumbered(_ numbers: [UInt64: UInt64]) -> SavedArrangement {
        func number(_ id: UInt64) -> UInt64 { numbers[id] ?? id }
        var result = self
        result.focus?.window = focus?.window.map(number)
        for index in result.windows.indices { result.windows[index].id = number(windows[index].id) }
        for index in result.workspaces.indices {
            let workspace = workspaces[index]
            result.workspaces[index].tree = workspace.tree?.renamed { Int(number(UInt64($0))) }
            result.workspaces[index].whole = workspace.whole?.renamed { Int(number(UInt64($0))) }
            result.workspaces[index].order = workspace.order.map(number)
            result.workspaces[index].recent = workspace.recent.map(number)
            for column in (workspace.scroll?.columns ?? []).indices {
                result.workspaces[index].scroll?.columns[column].windows = workspace.scroll!.columns[column].windows.map(number)
            }
        }
        return result
    }

    // MARK: Displays

    /// Which display is which saved one, by their indices: the same UUID. Without one, or behind another port, the same
    /// name in the same place, or the only one of its name. Another display takes the part of one that was there last:
    /// the one in the same place, or the next in order, the main display first. It never takes the part of one that had
    /// been away: a projector must not show what was on the display at home.
    public static func recognise(_ now: [(uuid: String?, name: String, frame: CGRect)], among saved: [SavedDisplay]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        func isFirst(_ a: Int, _ b: Int) -> Bool {
            let (a, b) = (saved[a].frame, saved[b].frame)
            return (a.origin == .zero ? 0 : 1, a.minX, a.minY) < (b.origin == .zero ? 0 : 1, b.minX, b.minY)
        }
        var left = saved.indices.sorted(by: isFirst)
        func pair(_ isSame: (_ now: (uuid: String?, name: String, frame: CGRect), _ saved: SavedDisplay) -> Bool) {
            for index in now.indices where result[index] == nil {
                guard let match = left.firstIndex(where: { isSame(now[index], saved[$0]) }) else { continue }
                result[index] = left.remove(at: match)
            }
        }
        pair { $0.uuid != nil && $0.uuid == $1.uuid }
        pair { $0.name == $1.name && $0.frame == $1.frame }
        pair { now, display in now.name == display.name && saved.count { $0.name == now.name } == 1 }
        pair { $0.frame == $1.frame && !$1.isAway }
        pair { !$1.isAway }
        return result
    }
}

extension CGRect {
    fileprivate func distances(to other: CGRect) -> (size: Double, place: Double) {
        (Double(max(abs(width - other.width), abs(height - other.height))), Double(max(abs(minX - other.minX), abs(minY - other.minY))))
    }
}
