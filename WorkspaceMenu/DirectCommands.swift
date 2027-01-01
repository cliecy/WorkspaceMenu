import Foundation

/// A command of the engine for a button or a gesture that needs no key in the config. A fixed list: what is stored is the name,
/// so nothing but these can ever run.
struct DirectCommand: Sendable {
    let id: String
    /// As in the config.
    let command: String
    let title: String
    let kind: ShortcutSheet.Kind
    /// About the columns of the scrolling layout.
    var scrolls = false

    static let ids = Set(all.map(\.id))
    static subscript(id: String) -> DirectCommand? { ids.contains(id) ? all.first { $0.id == id } : nil }

    /// In the language in use now.
    static var all: [DirectCommand] {
        var result: [DirectCommand] = []
        for (verb, id) in [("focus", "focus"), ("move", "move"), ("join-with", "join")] {
            result += BindingText.directions.map {
                DirectCommand(id: "\(id)-\($0)", command: "\(verb) \($0)", title: BindingText.directional(verb, [$0]) ?? "", kind: .windows)
            }
        }
        func add(_ kind: ShortcutSheet.Kind, _ id: String, _ command: String, _ title: String? = nil, scrolls: Bool = false) {
            result.append(DirectCommand(id: id, command: command, title: title ?? BindingText.describe(command: command), kind: kind, scrolls: scrolls))
        }
        add(.windows, "wider", "resize width +50", tr("Make the window wider", "加宽窗口"))
        add(.windows, "narrower", "resize width -50", tr("Make the window narrower", "收窄窗口"))
        add(.windows, "taller", "resize height +50", tr("Make the window taller", "加高窗口"))
        add(.windows, "shorter", "resize height -50", tr("Make the window shorter", "降低窗口高度"))
        add(.windows, "next-display", "focus-monitor --wrap-around next", tr("Go to the next display", "到下一块屏幕"))
        add(.windows, "move-to-next-display", "move-node-to-monitor --focus-follows-window --wrap-around next",
            tr("Move window to the next display", "把窗口移到下一块屏幕"))
        add(.windows, "close", "close")
        add(.workspaces, "move-to-next", "move-node-to-workspace --focus-follows-window --wrap-around next")
        add(.workspaces, "move-to-previous", "move-node-to-workspace --focus-follows-window --wrap-around prev")
        add(.workspaces, "workspace-to-next-display", "move-workspace-to-monitor --wrap-around next",
            tr("Move workspace to the next display", "把工作区移到下一块屏幕"))
        add(.layout, "fullscreen", "fullscreen")
        add(.layout, "balance", "balance-sizes")
        add(.layout, "flatten", "flatten-workspace-tree")
        // The same commands under what they mean there
        add(.layout, "scroll-left", "focus left", tr("Scroll one column left", "向左滚动一列"), scrolls: true)
        add(.layout, "scroll-right", "focus right", tr("Scroll one column right", "向右滚动一列"), scrolls: true)
        add(.layout, "stack-left", "join-with left", tr("Stack onto the column on the left", "叠到左边那一列"), scrolls: true)
        add(.layout, "stack-right", "join-with right", tr("Stack onto the column on the right", "叠到右边那一列"), scrolls: true)
        add(.layout, "unstack-left", "move left", tr("Take out of the stack, to the left", "从叠放中移出，放到左边"), scrolls: true)
        add(.layout, "unstack-right", "move right", tr("Take out of the stack, to the right", "从叠放中移出，放到右边"), scrolls: true)
        return result
    }
}
