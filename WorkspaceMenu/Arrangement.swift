import CoreGraphics
import Foundation

// AeroSpace hides a window by moving it just outside the bottom-left or bottom-right corner
// of its monitor, leaving 1 px on screen. If another monitor sits outside both corners, the
// hidden windows peek out onto that neighbour. This mirrors AeroSpace's own corner probes
// (layout/refresh.swift) in AppKit coordinates, where y grows upwards.
struct Display: Equatable {
    let name: String
    let frame: CGRect
}

struct ArrangementWarning: Equatable {
    let display: String
    let left: [String]   // monitors outside the bottom-left corner
    let right: [String]  // monitors outside the bottom-right corner
    let suggestion: Suggestion?

    // The smallest change that frees one corner: raise the neighbour by this many points.
    struct Suggestion: Equatable {
        let neighbour: String
        let raise: Int
    }

    static let guide = URL(string: "https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement")!

    var message: String {
        let l = left.joined(separator: ", "), r = right.joined(separator: ", ")
        return tr(
            "\(display): both bottom corners touch another monitor (bottom-left: \(l); bottom-right: \(r)). Hidden windows will peek out.",
            "\(display) 的两个底角都挨着其他显示器（左下：\(l)；右下：\(r)），被隐藏的窗口会露到邻屏。")
    }

    var advice: String {
        guard let suggestion else {
            return tr("In System Settings → Displays → Arrange, move a monitor so that nothing sits below-left or below-right of \(display).",
                      "在系统设置 → 显示器 → 排列中移动显示器，让 \(display) 的左下或右下外侧不再有其他显示器。")
        }
        return tr("In System Settings → Displays → Arrange, move \(suggestion.neighbour) up by at least \(suggestion.raise) pt, or move \(display) so one bottom corner is free.",
           "在系统设置 → 显示器 → 排列中，把 \(suggestion.neighbour) 至少上移 \(suggestion.raise) pt，或移动 \(display) 让一个底角空出来。")
    }
}

enum Arrangement {
    // AeroSpace probes 2 pt outside the corner, and 10% of the monitor along each edge.
    static func probes(_ frame: CGRect, left: Bool) -> [CGPoint] {
        let x = left ? frame.minX - 2 : frame.maxX + 2
        let inward = left ? frame.minX + frame.width * 0.1 : frame.maxX - frame.width * 0.1
        return [
            CGPoint(x: x, y: frame.minY + frame.height * 0.1),  // beside the bottom edge
            CGPoint(x: inward, y: frame.minY - 2),               // below the bottom edge
            CGPoint(x: x, y: frame.minY - 2),                    // diagonally outside
        ]
    }

    static func neighbours(of display: Display, in displays: [Display], left: Bool) -> [Display] {
        let points = probes(display.frame, left: left)
        return displays.filter { other in
            other != display && points.contains { other.frame.contains($0) }
        }
    }

    // How far a neighbour must move up so that no probe of this corner lands on it.
    static func raise(_ neighbour: CGRect, clearing frame: CGRect, left: Bool) -> Int {
        let highest = probes(frame, left: left).filter { neighbour.contains($0) }.map(\.y).max() ?? neighbour.minY
        return Int((highest - neighbour.minY).rounded(.down)) + 1
    }

    static func check(_ displays: [Display]) -> [ArrangementWarning] {
        displays.compactMap { display in
            let left = neighbours(of: display, in: displays, left: true)
            let right = neighbours(of: display, in: displays, left: false)
            guard !left.isEmpty, !right.isEmpty else { return nil }
            var options: [ArrangementWarning.Suggestion] = []
            // Raising only helps a neighbour that sits beside the monitor, not under it.
            for (side, isLeft) in [(left, true), (right, false)] where side.count == 1 {
                let n = side[0]
                guard isLeft ? n.frame.maxX <= display.frame.minX : n.frame.minX >= display.frame.maxX
                else { continue }
                options.append(.init(neighbour: n.name, raise: raise(n.frame, clearing: display.frame, left: isLeft)))
            }
            let best = options.min { $0.raise < $1.raise }
            return ArrangementWarning(display: display.name, left: left.map(\.name), right: right.map(\.name),
                                      suggestion: best)
        }
    }
}
