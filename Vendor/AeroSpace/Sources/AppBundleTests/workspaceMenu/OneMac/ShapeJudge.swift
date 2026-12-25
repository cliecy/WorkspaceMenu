import AppKit
import Common
@testable import AppBundle

/// The sizes that a person has given the tiles of a workspace are theirs. They stay until somebody changes something in that workspace, or one
/// of its windows goes for good or another one comes. A window that was in the Dock, hidden or in native fullscreen comes back to its place.
/// On another display the sizes may be others, but back on the old one they are as before.
struct ShapeJudge {
    struct Shape {
        /// Where each tile is, from the corner of its display. In a row that scrolls only the sizes count.
        var frames: [UInt32: CGRect]
        let display: CGRect
        let scrolls: Bool

        fileprivate func isLike(_ other: Shape) -> Bool { display.size == other.display.size && scrolls == other.scrolls && Set(frames.keys) == Set(other.frames.keys) }
        fileprivate func size(_ window: UInt32) -> CGRect { scrolls ? CGRect(origin: .zero, size: frames[window]!.size) : frames[window]!.offsetBy(dx: -display.minX, dy: -display.minY) }
    }

    /// What each workspace looked like since somebody last touched it: one for each display, and for each set of windows that were there.
    private var known: [String: [Shape]] = [:]
    /// Two of its tiles have changed places, and nobody can say which.
    private var isMixed: Set<String> = []

    mutating func touches(_ workspace: String?) {
        guard let workspace else { return }
        known[workspace] = nil
        isMixed.remove(workspace)
    }

    mutating func touchesAll() { (known, isMixed) = ([:], []) }

    /// Another tab is in front in the same place.
    mutating func shows(_ new: UInt32, insteadOf old: UInt32) { rename { $0 == old ? new : $0 } }

    /// They have changed places, and each has the size of the other one now.
    mutating func swaps(_ a: UInt32, _ b: UInt32) { rename { $0 == a ? b : $0 == b ? a : $0 } }

    /// Two of these have.
    mutating func swaps(in workspace: String) { if known[workspace] != nil { isMixed.insert(workspace) } }

    private mutating func rename(_ name: (UInt32) -> UInt32) {
        known = known.mapValues { $0.map { shape in
            var shape = shape
            shape.frames = Dictionary(shape.frames.map { (name($0.key), $0.value) }) { $1 }
            return shape
        } }
    }

    /// The workspace is shown and at rest. What is wrong with it, if anything. `isAway`: this window is somewhere from where it comes back.
    mutating func rests(_ workspace: String, _ now: Shape, isAway: (UInt32) -> Bool) -> String? {
        let before = known[workspace] ?? [], all = Set(before.flatMap(\.frames.keys)), here = Set(now.frames.keys)
        if !here.isSubset(of: all) || !all.subtracting(here).allSatisfy(isAway) {
            // Another one is there, or one has gone for good
            touches(workspace)
            if !here.isEmpty { known[workspace] = [now] }
            return nil
        }
        guard let same = before.first(where: { $0.isLike(now) }) else {
            if !here.isEmpty { known[workspace, default: []].append(now) }
            return nil
        }
        if isMixed.contains(workspace) {
            let was = same.frames.keys.map(same.size).sorted(by: Self.isBefore), is_ = now.frames.keys.map(now.size).sorted(by: Self.isBefore)
            touches(workspace)
            known[workspace] = [now]
            return zip(was, is_).allSatisfy(Self.isAbout) ? nil : "the tiles are \(is_.map(FakeMac.text)) after a swap, and were \(was.map(FakeMac.text))"
        }
        guard let window = here.sorted().first(where: { !Self.isAbout(same.size($0), now.size($0)) }) else { return nil }
        touches(workspace)
        known[workspace] = [now]
        return "window \(window) is \(FakeMac.text(now.size(window))), and was \(FakeMac.text(same.size(window))) before, and nobody has touched its workspace since"
    }

    private static func isBefore(_ a: CGRect, _ b: CGRect) -> Bool { (a.minX, a.minY, a.width, a.height) < (b.minX, b.minY, b.width, b.height) }
    private static func isAbout(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2 }
}
