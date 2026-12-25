import Foundation

/// The shared vocabulary (spec §1, §3, §4): one name per concept, with the same meaning in English and
/// Chinese. Mode, layout and engine titles live on their own types (WindowMode, LayoutSpec, EngineMode).
/// Page-specific sentences stay with their page; everything two surfaces share is here.
enum L {
    // MARK: Names

    /// A workspace name as every surface shows it: the whole name up to 8 characters, otherwise the first 7
    /// followed by "…". The full name always goes in the tooltip and the accessibility label.
    static func shortName(_ name: String) -> String {
        name.count <= 8 ? name : String(name.prefix(7)) + "…"
    }

    /// A longer form for non-compact pills in Panel rows, tiles and the Displays map (P10): up to 16
    /// characters, otherwise the first 15 followed by "…".
    static func mediumName(_ name: String) -> String {
        name.count <= 16 ? name : String(name.prefix(15)) + "…"
    }

    /// The Strip's form of a name: at most 2 characters, so every number takes the same width. The full
    /// name is in the tooltip and the accessibility label.
    static func stripName(_ name: String) -> String { String(name.prefix(2)) }

    /// "Workspace 6" / "工作区 6", with the full name.
    static func workspace(_ name: String) -> String { tr("Workspace \(name)", "工作区 \(name)") }

    /// "Workspace 6" for a row title, shortened the same way as everywhere else.
    static func workspaceShort(_ name: String) -> String { workspace(shortName(name)) }

    // MARK: Window behaviour

    static var windowBehaviour: String { tr("Window behaviour", "窗口行为") }
    static var layout: String { tr("Layout", "布局") }
    /// The Auto-tile shape (§1): "Layout" stays with Arrange by layout.
    static var shape: String { tr("Shape", "形状") }

    /// Follow line when nothing is stored: "Follows the default (Auto-tile)".
    static func followsDefault(_ mode: WindowMode) -> String {
        tr("Follows the default (\(mode.title))", "跟随默认（\(mode.title)）")
    }

    static var changeDefault: String { tr("Change default…", "更改默认…") }
    /// Follow line when a value is stored, even one equal to the default.
    static var setForWorkspace: String { tr("Set for this workspace", "本工作区单独设置") }
    static var useDefault: String { tr("Use default", "改为跟随默认") }

    /// The menu item that returns a workspace to the default: "Use default (Auto-tile)".
    static func useDefaultItem(_ mode: WindowMode) -> String {
        tr("Use default (\(mode.title))", "跟随默认（\(mode.title)）")
    }

    /// The follow line for a workspace: what it follows, or that it has its own setting.
    static func followLine(stored: WindowMode?, default mode: WindowMode) -> String {
        stored == nil ? followsDefault(mode) : setForWorkspace
    }

    /// "Auto-tile · Side by side", with "(default)" when the workspace follows the default.
    static func behaviourCaption(_ mode: WindowMode, layout: String?, following: Bool) -> String {
        var text = mode.title
        if following { text += tr(" (default)", "（默认）") }
        if let layout { text += " · " + layout }
        return text
    }

    // MARK: The focused window

    static var dontArrangeWindow: String { tr("Float this window", "浮动此窗口") }
    static var arrangeWindow: String { tr("Return this window to the layout", "把此窗口放回布局") }

    /// The state-aware toggle label.
    static func windowToggle(_ state: FocusedWindowState) -> String {
        state.isArranged ? dontArrangeWindow : arrangeWindow
    }

    static var manualArrangesNothing: String {
        tr("Manual workspaces don't arrange any window.", "手动摆放的工作区不会排列任何窗口。")
    }
    static var noWindowFocused: String { tr("No window is focused", "没有聚焦的窗口") }
    static var windowCantBeArranged: String { tr("This window can't be arranged", "无法排列此窗口") }

    /// The line above the toggle: "Safari · this window floats", or the reason the toggle is disabled.
    static func windowStateLine(_ info: FocusedWindowInfo?, mode: WindowMode?) -> String {
        if mode == .native { return manualArrangesNothing }
        guard let info, info.state != .none else { return noWindowFocused }
        guard let phrase = info.state.phrase else { return windowCantBeArranged }
        let app = info.app?.isEmpty == false ? info.app! : tr("This app", "此应用")
        return app + " · " + phrase
    }

    /// True when the toggle can act on the focused window.
    static func windowToggleEnabled(_ info: FocusedWindowInfo?, mode: WindowMode?) -> Bool {
        mode != .native && info?.state.phrase != nil
    }

    static var alwaysDoThis: String { tr("Always do this…", "以后总是这样…") }
    static var windowsLikeThis: String { tr("Windows like this one", "类似的窗口") }
    /// Caption under "Windows like this one": "Title contains “Picture in Picture”".
    static func titleContains(_ title: String) -> String { tr("Title contains “\(title)”", "标题包含“\(title)”") }
    static var noTitleToMatch: String { tr("This window has no title to match", "此窗口没有可匹配的标题") }
    static func everyAppWindow(_ app: String) -> String { tr("Every \(app) window", "所有 \(app) 窗口") }
    static var editInAppRules: String { tr("Edit in App rules…", "在应用规则中编辑…") }
    static var doThisEveryTime: String {
        tr("Window is floating. Do this every time?", "窗口已浮动。以后都这样？")
    }
    static var toggledWindowNotFocused: String {
        tr("Focus that window again to undo", "请先重新聚焦那个窗口再撤销")
    }

    // MARK: Layouts

    static var usingConfigShape: String { tr("Using your config's default shape", "使用配置中的默认形状") }
    static var clickLayoutToArrange: String { tr("Click a layout to arrange windows now.", "点击布局即可立即排列窗口。") }
    static var manualNeverArranged: String { tr("Place windows anywhere. Your shortcuts still work.", "自由摆放窗口，快捷键照常可用。") }
    static var previousLayout: String { tr("Previous", "上一个") }
    static var nextLayout: String { tr("Next", "下一个") }
    static var arrangeNow: String { tr("Arrange now", "立即排列") }
    static var undoLastArrangement: String { tr("↶ Undo last arrangement", "↶ 撤销上次排列") }
    static var configDefault: String { tr("Config default", "配置默认") }
    /// The By layout chip that returns a workspace to the default layout: "Default (Columns)".
    static func defaultLayoutChip(_ title: String) -> String { tr("Default (\(title))", "默认（\(title)）") }
    static var switchToByLayoutFirst: String {
        tr("Switch the current workspace to Arrange by layout first", "请先把当前工作区切到按布局排列")
    }
    static var usedWhenYouGo: String { tr("Used when you go to this workspace.", "前往该工作区时使用。") }

    // MARK: Displays

    static var display: String { tr("Display", "显示器") }
    static var keepOnDisplay: String { tr("Keep on display", "固定到显示器") }
    static var anyDisplay: String { tr("Any display", "任意显示器") }
    static var mainDisplay: String { tr("Main display", "主显示器") }
    static var secondaryDisplay: String { tr("Secondary display", "副显示器") }
    static var secondaryCaption: String { tr("Any display except the main one", "除主显示器外的任一显示器") }
    static var builtInDisplay: String { tr("Built-in display", "内建显示器") }
    /// "LG (not connected)"; a name that already ends in a bracket gets "· not connected" instead, so two
    /// bracket pairs never sit side by side.
    static func notConnected(_ name: String) -> String {
        name.hasSuffix(")") || name.hasSuffix("）")
            ? tr("\(name) · not connected", "\(name) · 未连接")
            : tr("\(name) (not connected)", "\(name)（未连接）")
    }
    static var notRunning: String { tr("Not running", "未运行") }
    static var notRunningCardCaption: String {
        tr("These workspaces aren't open now. Select one to see or reset it.",
           "这些工作区目前没有打开。选中一个即可查看或重置。")
    }
    /// Under a display that is not connected, above the workspaces whose first choice it is.
    static var goBackWhenConnected: String {
        tr("These workspaces go back to it when it is connected.", "接上这台显示器后，下面的工作区会回到它上面。")
    }
    static var notConnectedLabel: String { tr("Not connected", "未连接") }
    static var severalInOrder: String { tr("Several, in order…", "按顺序尝试多个…") }
    static var tryInOrder: String { tr("Try in order", "依次尝试") }
    static var addDisplay: String { tr("Add display", "添加显示器") }
    static var allDisplays: String { tr("All displays", "所有显示器") }
    static var builtInSuffix: String { tr(" · built-in", " · 内建") }
    static var portraitSuffix: String { tr(" · portrait", " · 竖屏") }
    static func showing(_ name: String) -> String { tr("Showing \(name)", "正在显示 \(name)") }
    static func inUse(_ count: Int) -> String { tr(" · \(count) in use", " · \(count) 个在用") }
    static var focusedTag: String { tr("Focused", "当前") }
    static var showingTag: String { tr("Showing", "显示中") }
    static var noAppsOnDisplay: String { tr("No apps open on this display yet.", "这台显示器上还没有打开的应用。") }

    /// Workspace names as a short list, with runs of 3 or more consecutive numbers joined: "1–5, web".
    static func nameList(_ names: [String]) -> String {
        var parts: [String] = []
        var index = 0
        while index < names.count {
            var end = index
            if let start = Int(names[index]) {
                while end + 1 < names.count, Int(names[end + 1]) == start + (end + 1 - index) { end += 1 }
            }
            if end - index >= 2 {
                parts.append("\(names[index])–\(names[end])")
            } else {
                parts.append(contentsOf: names[index...end])
            }
            index = end + 1
        }
        return parts.joined(separator: tr(", ", "、"))
    }

    /// A display name inside a Chinese sentence: a name that ends in a Latin letter, digit or bracket gets a
    /// space before the next Chinese character ("在 LG ULTRAFINE 上"), others do not ("在 主显示器上").
    static func zhName(_ name: String) -> String {
        guard let last = name.unicodeScalars.last, last.isASCII, !CharacterSet.whitespaces.contains(last) else { return name }
        return name + " "
    }

    /// The pin order of workspaces whose first choice is not connected, and where they are now [R3]:
    /// "Workspaces 1–5 prefer EV3895, then LG ULTRAFINE (2); now on Built-in Retina Display."
    static func preferenceSentence(_ names: String, first: String, then: [String], now: String?, running: Bool) -> String {
        let plural = names.contains("–") || names.contains(",") || names.contains("、")
        let subject = plural ? tr("Workspaces \(names) prefer", "工作区 \(names) 首选") : tr("Workspace \(names) prefers", "工作区 \(names) 首选")
        let order = then.isEmpty ? "" : tr(", then \(then.joined(separator: ", then "))", "，其次 \(then.joined(separator: "、"))")
        let place: String
        switch (now, running) {
        case (let now?, true): place = tr("now on \(now).", "现在在 \(zhName(now))上。")
        case (let now?, false): place = tr("for now it opens on \(now).", "目前会在 \(zhName(now))上打开。")
        case (nil, true): place = tr("now on another display.", "现在在其他显示器上。")
        case (nil, false): place = tr("until then it can open on any display.", "在此之前可在任意显示器上打开。")
        }
        return tr("\(subject) \(first)\(order); \(place)", "\(subject) \(first)\(order)；\(place)")
    }

    /// "Keep workspace 3 on DELL U2723QE", shown on a drop target.
    static func keepOn(_ workspace: String, _ display: String) -> String {
        tr("Keep workspace \(workspace) on \(display)", "将工作区 \(workspace) 固定到 \(display)")
    }

    static var dragToChange: String { tr("Drag it to another display to change that.", "拖到其他显示器即可更改。") }

    /// The display order sentence: "Workspace chat opens on LG ULTRAFINE, then DELL U2723QE, then Main display."
    /// With no names, the workspace can open anywhere.
    static func orderSentence(_ workspace: String, names: [String]) -> String {
        switch names.count {
        case 0:
            return tr("Workspace \(workspace) can open on any display.", "工作区 \(workspace) 可在任意显示器上打开。")
        case 1:
            return tr("Workspace \(workspace) opens on \(names[0]).", "工作区 \(workspace) 在 \(zhName(names[0]))上打开。")
        default:
            return tr("Workspace \(workspace) opens on \(names.joined(separator: ", then ")).",
                      "工作区 \(workspace) 依次在 \(zhName(names.joined(separator: "、")))上打开。")
        }
    }

    static var alreadyKeptThere: String { tr("Already kept there", "已固定在此") }

    // MARK: Pin choices [R3]

    /// The question above a pin choice.
    static func pinQuestion(_ workspace: String, target: String?) -> String {
        guard let target else {
            return tr("Let workspace \(workspace) open on any display?", "让工作区 \(workspace) 可在任意显示器上打开？")
        }
        return keepOn(workspace, target)
    }

    static func pinTitle(_ option: PinOption, target: String) -> String {
        switch option {
        case .addFallback: return tr("Add as a fallback", "添加为备选")
        case .makeFirst: return tr("Make \(target) the first choice", "将 \(target) 设为首选")
        case .only: return tr("Only \(target)", "仅使用 \(target)")
        case .removeAll: return tr("Remove all display pins", "移除所有显示器固定")
        case .replace: return tr("Replace", "替换")
        }
    }

    /// The detail under a pin choice. `current` are the display names in the current order.
    static func pinDetail(_ option: PinOption, target: String, current: [String]) -> String? {
        let others = current.filter { $0 != target }
        switch option {
        case .addFallback:
            guard let first = current.first else { return nil }
            return tr("Keep \(first) first, then \(target)", "仍优先 \(first)，其次 \(target)")
        case .makeFirst:
            guard !others.isEmpty else { return nil }
            return tr("Then \(others.joined(separator: ", "))", "其次 \(others.joined(separator: "、"))")
        case .replace:
            guard !others.isEmpty else { return nil }
            return tr("Keep it only on \(target), instead of \(others.joined(separator: ", "))",
                      "只固定在 \(target)，不再使用 \(others.joined(separator: "、"))")
        case .only:
            guard !others.isEmpty else { return nil }
            return others.count == 1
                ? tr("\(others[0]) will no longer be used", "将不再使用 \(others[0])")
                : tr("\(others.joined(separator: ", ")) will no longer be used", "将不再使用 \(others.joined(separator: "、"))")
        case .removeAll:
            return nil
        }
    }

    // MARK: Engine and status

    static func pause(_ engine: EngineMode) -> String {
        engine == .integrated ? tr("Pause tiling", "暂停平铺") : tr("Pause AeroSpace", "暂停 AeroSpace")
    }

    static func resume(_ engine: EngineMode) -> String {
        engine == .integrated ? tr("Resume tiling", "恢复平铺") : tr("Resume AeroSpace", "恢复 AeroSpace")
    }

    static var pauseTooltip: String {
        tr("Pause tiling and leave windows in place.", "暂停平铺，窗口保持原位。")
    }

    /// The one-line status sentence for the Panel header, the logo tooltip and Health.
    static func status(_ connection: AppModel.Connection, engine: EngineMode, problem: Problem,
                       access: AccessProblem = .notAllowed) -> String {
        switch connection {
        case .online:
            return engine == .integrated ? tr("WorkspaceMenu is on", "WorkspaceMenu 已开启") : tr("AeroSpace is on", "AeroSpace 已开启")
        case .paused:
            return engine == .integrated
                ? tr("Tiling is paused. Windows stay where they are.", "平铺已暂停，窗口保持原位。")
                : tr("AeroSpace is paused. Windows stay where they are.", "AeroSpace 已暂停，窗口保持原位。")
        case .connecting:
            return problem == .none ? connecting : problemSentence(problem, access: access)
        case .offline:
            return problem == .none ? problemSentence(.unreadable) : problemSentence(problem, access: access)
        }
    }

    static var connecting: String { tr("Connecting…", "正在连接…") }

    /// "Workspace 1 · Manual" or "Workspace 1 · Manual, 11 · Auto-tile", plus the Stage Manager state when it was turned off.
    static func liveStatus(_ visible: [(name: String, mode: WindowMode)], stageManagerOff: Bool) -> String {
        liveStatus(titles: visible.map { ($0.name, $0.mode.title) }, stageManagerOff: stageManagerOff)
    }

    /// The same with each workspace's behaviour already as a title (the unified mode says Keep layout).
    static func liveStatus(titles visible: [(name: String, title: String)], stageManagerOff: Bool) -> String {
        let parts = visible.enumerated().map { index, item in
            (index == 0 ? tr("Workspace \(shortName(item.name))", "工作区 \(shortName(item.name))") : shortName(item.name))
                + " · " + item.title
        }
        let line = parts.joined(separator: tr(", ", "，"))
        return stageManagerOff ? line + tr(" · Stage Manager off", " · 台前调度已关闭") : line
    }

    static func problemSentence(_ problem: Problem, access: AccessProblem = .notAllowed) -> String {
        switch problem {
        case .none: return ""
        case .accessibility: return accessSentence(access)
        case .aeroSpaceNotRunning: return tr("AeroSpace isn't running.", "AeroSpace 未运行。")
        case .aeroSpaceNotInstalled: return tr("AeroSpace isn't installed.", "未安装 AeroSpace。")
        case .cliMissing:
            return tr("The aerospace command-line tool wasn't found. Install AeroSpace or set AEROSPACE_CLI to its full path.",
                      "找不到 aerospace 命令行工具。请安装 AeroSpace，或将 AEROSPACE_CLI 设为其完整路径。")
        case .cliFailed:
            return tr("The aerospace command-line tool couldn't start. Check its path and permissions.",
                      "aerospace 命令行工具无法启动，请检查路径和权限。")
        case .unreadable: return tr("Can't read workspaces right now.", "暂时无法读取工作区。")
        }
    }

    /// Why WorkspaceMenu can't move windows, wherever one sentence has to say it.
    static func accessSentence(_ problem: AccessProblem) -> String {
        switch problem {
        case .notAllowed:
            return tr("WorkspaceMenu needs \(permission) permission to move windows.", "WorkspaceMenu 需要\(permission)权限才能移动窗口。")
        case .chosenApps:
            return tr("Only the apps you chose are allowed. Tiling needs all of them.", "只允许了你选取的 App。平铺需要控制所有 App。")
        case .replaced:
            return tr("WorkspaceMenu was updated while it was running. Restart it to go on tiling.",
                      "WorkspaceMenu 在运行时被更新了。重新启动后，平铺会继续。")
        }
    }

    /// "Retrying in 8 s".
    static func retrying(in seconds: Int) -> String { tr("Retrying in \(seconds) s", "\(seconds) 秒后重试") }

    /// The status bar's engine line: "Built-in tiling · running".
    static func engineLine(_ engine: EngineMode, _ connection: AppModel.Connection, keyMode: String) -> String {
        let state: String
        switch connection {
        case .online: state = tr("running", "运行中")
        case .paused: state = tr("paused", "已暂停")
        case .connecting: state = tr("connecting", "正在连接")
        case .offline: state = tr("not connected", "未连接")
        }
        return engine.title + " · " + state + (keyMode == "main" ? "" : " · " + keys(keyMode))
    }

    /// "3 of 12 workspaces in use · 2 displays".
    static func usage(occupied: Int, total: Int, displays: Int) -> String {
        let screens = displays == 1 ? tr("1 display", "1 台显示器") : tr("\(displays) displays", "\(displays) 台显示器")
        return tr("\(occupied) of \(total) workspaces in use · ", "\(total) 个工作区中 \(occupied) 个在用 · ") + screens
    }

    static var stageManagerOff: String { tr("Stage Manager off", "台前调度已关闭") }

    // MARK: Keys (the AeroSpace binding mode)

    static func keys(_ mode: String) -> String { tr("Keys: \(mode)", "按键：\(mode)") }

    static func keysExplanation(_ mode: String) -> String {
        tr("Your config's “\(mode)” key mode is active. Shortcuts behave differently until you leave it.",
           "配置中的“\(mode)”按键模式已启用，退出前快捷键行为不同。")
    }

    // MARK: Storage badges

    static var savedByApp: String { tr("Saved by WorkspaceMenu", "由 WorkspaceMenu 保存") }
    static var savedInConfig: String { tr("Saved in aerospace.toml", "保存在 aerospace.toml") }

    // MARK: Common

    static var undo: String { tr("Undo", "撤销") }
    static var cancel: String { tr("Cancel", "取消") }
    static var go: String { tr("Go", "前往") }
    static var done: String { tr("Done", "完成") }
    static var details: String { tr("Details", "详细信息") }
    static var detailsEllipsis: String { tr("Details…", "详细设置…") }
    static var learnWhy: String { tr("Learn why", "了解原因") }
    static var openInEditor: String { tr("Open in editor", "在编辑器中打开") }
    static var showInFinder: String { tr("Show in Finder", "在 Finder 中显示") }
    static var reloadConfig: String { tr("Reload config", "重新载入配置") }
    static var openConfigFile: String { tr("Open config file…", "打开配置文件…") }
    static var showConfigInFinder: String { tr("Show config in Finder", "在 Finder 中显示配置") }
    static var createConfigFile: String { tr("Create config file", "创建配置文件") }
    static var settings: String { tr("Settings", "设置") }
    static var settingsEllipsis: String { tr("Settings…", "设置…") }
    static var shortcutsEllipsis: String { tr("Shortcuts…", "快捷键…") }
    static var setShortcut: String { tr("Set shortcut…", "设置快捷键…") }
    static var openWorkspaceMenu: String { tr("Open WorkspaceMenu", "打开 WorkspaceMenu") }
    static var pointerStays: String { tr("Leave the pointer where it is when switching workspaces", "切换工作区时鼠标留在原处") }
    static var pointerStaysCaption: String {
        tr("Your configuration moves the pointer to the window that gets the focus (move-mouse in on-focus-changed). It still follows to another display and between windows.",
           "你的配置会让鼠标跟到获得焦点的窗口上（on-focus-changed 里的 move-mouse）。换到另一台显示器，或在窗口之间移动焦点时，鼠标仍会跟过去。")
    }
    static var wallpaperClick: String { tr("Click the wallpaper to show the desktop", "点按墙纸时显示桌面") }
    static var wallpaperClickCaption: String {
        tr("A setting of macOS. While it is on, one click on an empty workspace moves the windows on every display aside.",
           "这是 macOS 的设置。打开时，在空的工作区里点一下，所有显示器上的窗口都会被移开。")
    }

    static var quitWorkspaceMenu: String { tr("Quit WorkspaceMenu", "退出 WorkspaceMenu") }
    static var quit: String { tr("Quit", "退出") }
    static var aboutWorkspaceMenu: String { tr("About WorkspaceMenu", "关于 WorkspaceMenu") }
    static var needsAttentionTitle: String { tr("Needs attention", "需要处理") }
    static func needsAttention(_ count: Int) -> String { tr("Needs attention · \(count)", "需要处理 · \(count)") }
    /// "Needs attention: 2" / "需要处理 2 项", for the status bar and the sidebar badge.
    static func needsAttentionCount(_ count: Int) -> String {
        tr("Needs attention: \(count)", "需要处理 \(count) 项")
    }
    static func moreInHealth(_ count: Int) -> String { tr("\(count) more in Health", "状态检查中还有 \(count) 项") }
    static var empty: String { tr("Empty", "空闲") }
    static var moreOptions: String { tr("More options", "更多选项") }
    static var tryAgainNow: String { tr("Try again now", "立即重试") }
    static var reconnect: String { tr("Reconnect", "重新连接") }
    static var switchEllipsis: String { tr("Switch…", "切换…") }
    static var changeEllipsis: String { tr("Change…", "更改…") }
    static var showEmpty: String { tr("Show empty", "显示空工作区") }
    static var none: String { tr("None", "无") }
    static var search: String { tr("Search", "搜索") }
    static var searchPrompt: String { tr("Search workspaces, apps, settings", "搜索工作区、应用和设置") }
    static func nothingMatches(_ query: String) -> String { tr("Nothing matches “\(query)”", "没有匹配“\(query)”的内容") }
    static var clearSearch: String { tr("Clear search", "清除搜索") }
    static var quitAeroSpace: String { tr("Quit AeroSpace", "退出 AeroSpace") }
    static var quitAeroSpaceEllipsis: String { tr("Quit AeroSpace…", "退出 AeroSpace…") }
    static var quitAeroSpaceExplanation: String { tr("Tiling stops; WorkspaceMenu stays open.", "平铺将停止，WorkspaceMenu 继续运行。") }
    /// What System Settings calls the permission on this macOS.
    static var permission: String { Permission.Pane.current.name }
    static var permissionTitle: String { tr("\(permission) permission", "\(permission)权限") }
    static var openAccessibilitySettings: String {
        Permission.Pane.current == .accessibility ? tr("Open Accessibility Settings", "打开辅助功能设置") : tr("Open Privacy Settings", "打开隐私设置")
    }
    static var openDisplaysSettings: String { tr("Open Displays Settings", "打开显示器设置") }

    // MARK: Workspace menus

    static func goToWorkspace(_ name: String) -> String { tr("Go to workspace \(name)", "前往工作区 \(name)") }
    static var showInWorkspaceMenu: String { tr("Show in WorkspaceMenu", "在 WorkspaceMenu 中查看") }
    static var resetWorkspaceEllipsis: String { tr("Reset workspace…", "重置工作区…") }
    static func resetWorkspace(_ name: String) -> String { tr("Reset workspace \(name)", "重置工作区 \(name)") }
    static var resetExplanation: String {
        tr("Clears its window behaviour, layout and display. It will follow the defaults.",
           "清除其窗口行为、布局和显示器设置，之后跟随默认。")
    }
    /// With Keep layout: a workspace without state starts like the last change to all workspaces.
    static var resetExplanationUnified: String {
        tr("Clears its Keep layout, layout and display. It starts again like a workspace you haven't used yet.",
           "清除其保持布局、布局和显示器设置，之后像还没用过的工作区一样开始。")
    }

    /// The header of the This workspace card: "Workspace 6 · Built-in Retina Display".
    static func workspaceOnDisplay(_ name: String, _ display: String) -> String {
        tr("Workspace \(name) · \(display)", "工作区 \(name) · \(display)")
    }

    static var needsBuiltInTiling: String { tr("Window behaviour needs built-in tiling.", "窗口行为需要内置平铺。") }
    static var pickWorkspaceAbove: String { tr("Pick a workspace above to manage it.", "在上方选择一个工作区进行管理。") }
    static var resumeToChange: String { tr("Resume tiling to change how windows behave.", "恢复平铺后才能更改窗口行为。") }
    static var noAppsYet: String { tr("No apps yet. Go to this workspace and open one.", "还没有应用。前往该工作区并打开应用。") }
    static var notRunningCaption: String { tr("Not running · used when you go to it", "未运行 · 前往时生效") }

    /// Inspector caption: "On Built-in Retina Display · focused".
    static func onDisplay(_ display: String, focused: Bool) -> String {
        focused ? tr("On \(display) · focused", "在 \(zhName(display))上 · 当前")
            : tr("On \(display) · showing", "在 \(zhName(display))上 · 显示中")
    }

    // MARK: Panel and window states

    static func accessTitle(_ problem: AccessProblem) -> String {
        problem == .replaced ? tr("Restart WorkspaceMenu to arrange windows", "重新启动 WorkspaceMenu 才能排列窗口")
            : tr("Allow WorkspaceMenu to arrange windows", "允许 WorkspaceMenu 排列窗口")
    }
    /// `offersRestart`: macOS has said no for a while, which can be an old answer.
    static func accessMessage(_ problem: AccessProblem, offersRestart: Bool) -> String {
        switch problem {
        case .notAllowed:
            return offersRestart
                ? tr("macOS needs your permission first. If you have already allowed it, restart WorkspaceMenu.",
                     "macOS 需要你先授权。如果已经授权，请重新启动 WorkspaceMenu。")
                : tr("macOS needs your permission first. This updates by itself once you allow it.", "macOS 需要你先授权。授权后这里会自动更新。")
        case .chosenApps: return accessSentence(.chosenApps)
        case .replaced:
            return tr("It was updated while it was running. Until it restarts, macOS doesn't let it move windows.",
                      "它在运行时被更新了。重新启动之前，macOS 不让它移动窗口。")
        }
    }
    static var waitingForPermission: String { tr("Waiting for permission…", "等待授权…") }
    static var openAeroSpace: String { tr("Open AeroSpace", "打开 AeroSpace") }
    static var useBuiltInInstead: String { tr("Use built-in tiling instead…", "改用内置平铺…") }
    static var getAeroSpace: String { tr("Get AeroSpace", "获取 AeroSpace") }
    static var paused: String { tr("Paused", "已暂停") }
    static var sideBySide: String { tr("Side by side", "左右排") }
    static var stacked: String { tr("Stacked", "上下排") }
    /// "Grid has no stacked or side-by-side version".
    static var layoutHasNoDirection: String { tr("This layout has no direction", "这个布局没有方向") }
    static var flipDirectionHelp: String {
        tr("Switch between side by side and stacked (⌥\\)", "在左右排和上下排之间切换（⌥\\）")
    }
    static var currentWorkspaceOnly: String { tr("Show only the current workspace", "只显示当前工作区") }

    // MARK: Feedback templates (§6, §9)

    /// "Workspace 6 now uses Manual".
    static func modeChanged(_ workspace: String, _ mode: WindowMode) -> String {
        tr("Workspace \(workspace) now uses \(mode.title)", "工作区 \(workspace) 已改为\(mode.title)")
    }

    /// For a workspace that is not running: "Workspace 9 will use Manual".
    static func willUse(_ workspace: String, _ mode: WindowMode) -> String {
        tr("Workspace \(workspace) will use \(mode.title)", "工作区 \(workspace) 将使用\(mode.title)")
    }

    /// "Workspace 6 now follows the default (Auto-tile)".
    static func nowFollowsDefault(_ workspace: String, _ mode: WindowMode) -> String {
        tr("Workspace \(workspace) now follows the default (\(mode.title))", "工作区 \(workspace) 已改为跟随默认（\(mode.title)）")
    }

    /// "Default is now Arrange by layout · affects 8 workspaces · 3 keep their own setting".
    static func defaultChanged(_ mode: WindowMode, following: Int, own: Int) -> String {
        var text = tr("Default is now \(mode.title)", "默认已改为\(mode.title)")
        text += following == 1 ? tr(" · affects 1 workspace", " · 影响 1 个工作区")
            : tr(" · affects \(following) workspaces", " · 影响 \(following) 个工作区")
        if own > 0 {
            text += own == 1 ? tr(" · 1 keeps its own setting", " · 1 个保留单独设置")
                : tr(" · \(own) keep their own setting", " · \(own) 个保留单独设置")
        }
        return text
    }

    static func layoutChosen(_ workspace: String, _ title: String) -> String {
        tr("Workspace \(workspace) will use \(title)", "工作区 \(workspace) 将使用\(title)")
    }

    static func defaultLayoutChanged(_ title: String) -> String {
        tr("Default layout is now \(title)", "默认布局已改为\(title)")
    }

    static func workspaceReset(_ workspace: String) -> String {
        tr("Workspace \(workspace) now follows the defaults", "工作区 \(workspace) 已改为跟随默认设置")
    }

    static func workspaceResetUnified(_ workspace: String) -> String {
        tr("Workspace \(workspace) is reset", "工作区 \(workspace) 已重置")
    }

    /// The short action a rule performs, for feedback: "float", "tile", "open on workspace 3".
    static func ruleAction(_ action: WindowRule.Action?) -> String {
        switch action {
        case .float?: return tr("float", "浮动")
        case .tile?: return tr("tile", "平铺")
        case .workspace(let name)?: return tr("open on workspace \(name)", "在工作区 \(name) 打开")
        case nil: return tr("custom", "自定义")
        }
    }

    /// The row form of a rule action: "float (never arranged)".
    static func ruleRowAction(_ action: WindowRule.Action?) -> String {
        action == .float ? tr("float (never arranged)", "浮动（不排列）") : ruleAction(action)
    }

    /// A rule as one feedback phrase: "When Safari opens, title contains “Picture in Picture” → float".
    static func ruleSummary(app: String, title: String?, action: WindowRule.Action?) -> String {
        if let title {
            return tr("When \(app) opens, title contains “\(title)” → \(ruleAction(action))",
                      "打开 \(app) 且标题包含“\(title)”时 → \(ruleAction(action))")
        }
        return tr("When \(app) opens → \(ruleAction(action))", "打开 \(app) 时 → \(ruleAction(action))")
    }

    /// A rule as a row sentence on the App rules page: "When Steam opens → float (never arranged)".
    static func ruleSentence(app: String, title: String?, action: WindowRule.Action?) -> String {
        let condition = title.map { tr(", title contains “\($0)”", "，标题包含“\($0)”") } ?? ""
        return tr("When \(app) opens\(condition) → \(ruleRowAction(action))",
                  "打开 \(app) 时\(condition) → \(ruleRowAction(action))")
    }

    /// The app of a rule that matches windows of every app by title.
    static var anyApp: String { tr("Any app", "任意应用") }

    static var customRule: String { tr("Custom rule (edit in config file)", "自定义规则（请在配置文件中编辑）") }

    /// "Added: … · applied to 1 open window". With applied nil, nothing was applied to open windows.
    static func ruleAdded(_ summary: String, applied: Int?) -> String {
        var text = tr("Added: \(summary)", "已添加：\(summary)")
        if let applied {
            switch applied {
            case 0: text += tr(" · no open window matched", " · 没有匹配的已打开窗口")
            case 1: text += tr(" · applied to 1 open window", " · 已应用到 1 个打开的窗口")
            default: text += tr(" · applied to \(applied) open windows", " · 已应用到 \(applied) 个打开的窗口")
            }
        }
        return text
    }

    static var ruleRemovedNote: String { tr("Rule removed; open windows stay as they are", "已移除规则，已打开的窗口保持不变") }
    static var ruleUpdated: String { tr("Rule updated", "已更新规则") }
    static var ruleChangedMeanwhile: String {
        tr("This rule changed or was removed meanwhile, so the edit was not saved",
           "此规则已被修改或移除，未保存这次编辑")
    }
    static var ruleMoved: String { tr("Rule moved", "已移动规则") }
    static var ruleRemoved: String { tr("Rule removed", "已移除规则") }

    static var windowGone: String { tr("That window is gone", "那个窗口已经关闭") }
    static var toggledFloating: String { tr("Window floating changed", "已切换窗口浮动") }

    // Floating windows in a workspace that keeps its layout
    static var floatingMark: String { tr("Floating", "浮动中") }
    static var floatingMarkHelp: String {
        tr("You floated this window, so it stays out of the layout. Right-click the card to return it.",
           "你让这个窗口浮动了，它不参与布局。在卡片上点右键可以放回。")
    }
    // The card's right-click menu: one action per line, saying in full what it does.
    static var floatThisWindow: String { tr("Float this window", "浮动这个窗口") }
    static var returnToLayout: String { tr("Return to layout", "放回布局") }
    static var floatOrTileWindow: String { tr("Float or tile this window", "让这个窗口浮动或回到平铺") }
    static func alwaysOpenOn(_ app: String, workspace: String) -> String {
        tr("Always open \(app) on workspace \(workspace)", "以后 \(app) 都在工作区 \(workspace) 打开")
    }
    static var cardMenuHint: String { tr("Right-click for more", "右键有更多操作") }
    /// The line under the layouts: one window by name, several by number.
    static func floatingOne(_ name: String) -> String { tr("\(name) is floating", "\(name) 在浮动") }
    static func floatingCount(_ count: Int) -> String { tr("\(count) windows are floating", "\(count) 个窗口在浮动") }
    static var returnOne: String { tr("Return", "放回") }
    static var returnAll: String { tr("Return all", "全部放回") }
    static var returnAllHelp: String {
        tr("Put the windows you floated back into the layout. Dialogs and windows a rule floats stay floating.",
           "把你让它浮动的窗口放回布局。对话框和规则让它浮动的窗口保持浮动。")
    }
    /// The message after a window floats or returns; the key that undoes it follows as a key cap.
    static func windowFloated(_ app: String) -> String { tr("\(app) is floating", "\(app) 已浮动") }
    static func windowReturned(_ app: String) -> String { tr("\(app) is back in the layout", "\(app) 已放回布局") }
    static var keyReturns: String { tr("Return", "放回") }
    static var keyFloats: String { tr("Float", "浮动") }
    static func returnedAll(_ count: Int) -> String {
        count == 1 ? tr("1 window is back in the layout", "已把 1 个窗口放回布局")
            : tr("\(count) windows are back in the layout", "已把 \(count) 个窗口放回布局")
    }
    /// Windows of a scrolling workspace that are out of view.
    static func windowsAside(_ aside: WindowsAside) -> String {
        func more(_ count: Int) -> String { count == 1 ? "1 more window" : "\(count) more windows" }
        if aside.right == 0 { return tr("\(more(aside.left)) on the left", "左边还有 \(aside.left) 个窗口") }
        if aside.left == 0 { return tr("\(more(aside.right)) on the right", "右边还有 \(aside.right) 个窗口") }
        return tr("\(more(aside.left)) on the left, \(aside.right) on the right", "左边还有 \(aside.left) 个窗口，右边还有 \(aside.right) 个")
    }
    // A maximized window (`fullscreen`) that covers the others
    static func windowMaximized(_ app: String) -> String { tr("\(app) is maximized", "\(app) 已最大化") }
    static func maximizedCovers(_ app: String, _ count: Int) -> String {
        tr("\(app) is maximized and covers \(count) \(count == 1 ? "window" : "windows")", "\(app) 已最大化，盖住了 \(count) 个窗口")
    }
    static var restoreWindow: String { tr("Restore", "还原") }
    static var restoreWindowHelp: String {
        tr("Put it back to its size before, so the windows behind it show again", "让它回到最大化之前的大小，后面的窗口就会露出来")
    }
    static var doThisEveryTimeShort: String { tr("Do this every time?", "以后都这样？") }
    static func noBundleForRule(_ app: String) -> String {
        tr("\(app) has no bundle ID, so no rule was made", "\(app) 没有 bundle ID，无法建立规则")
    }
    static func dropMoves(to workspace: String) -> String { tr("Move this window to workspace \(workspace)", "把这个窗口移到工作区 \(workspace)") }
    static func dropKeeps(_ workspace: String, on display: String) -> String {
        tr("Keep workspace \(workspace) on \(display)", "把工作区 \(workspace) 固定到「\(display)」")
    }
    /// Beside a notch the strip can't show, whatever app is in front. Elsewhere it depends on that app's menus.
    static func stripTooWide(_ width: Int, room: Int, besideNotch: [String], elsewhere: [String]) -> String {
        func names(_ displays: [String]) -> String { tr(displays.joined(separator: ", "), displays.map { "「\($0)」" }.joined(separator: "、")) }
        var text = tr("The strip is \(width) points wide.", "菜单栏条宽 \(width) 点。")
        if !besideNotch.isEmpty {
            text += tr(" The menu bar of \(names(besideNotch)) has room for \(room) at most beside the notch, so macOS hides it there.",
                       "\(names(besideNotch))的刘海旁最多只放得下 \(room) 点，macOS 会在那里隐藏它。")
        }
        if !elsewhere.isEmpty {
            text += tr(" On \(names(elsewhere)) it may not fit when the app in front has many menus.", "在\(names(elsewhere))上，最前面的应用菜单较多时可能放不下。")
        }
        return text + tr(" Show fewer app icons, or only the current workspace.", "可以减少应用图标，或只显示当前工作区。")
    }
    static var stripPositionHint: String {
        tr("Try switching to Finder to free up space. When WorkspaceMenu appears, hold ⌘ Command and drag it to the right, near the clock.",
           "试试切到访达，给菜单栏腾出空间。看到 WorkspaceMenu 后，按住 ⌘ Command，把它向右拖到时钟旁。")
    }
    static var openSetup: String { tr("Open setup guide", "打开新手引导") }
    // "Previous" and "last" are easily confused, so the names say how each finds its workspace.
    static var previousWorkspace: String { tr("Previous workspace (by number)", "上一个工作区（按编号）") }
    static var nextWorkspace: String { tr("Next workspace (by number)", "下一个工作区（按编号）") }
    static var mouseDirections: String { tr("Hold and move", "按住并移动") }
    static var lastWorkspace: String { tr("Last used workspace", "回到刚才的工作区") }
    static var stripSelectsTitle: String { tr("Clicking the menu bar selects", "点菜单栏时选中") }
    static var stripIconsTitle: String { tr("Menu bar app icons", "菜单栏应用图标") }
    /// The language picker's label carries both languages, so it can be found in either.
    static var languagePicker: String { tr("Language · 语言", "语言 · Language") }
    static var languageTitle: String { tr("Language", "语言") }
    static func stripIconsValue(_ count: Int) -> String {
        count == 0 ? tr("off", "关闭") : tr("\(count) per workspace", "每个工作区 \(count) 个")
    }

    /// "Moved window to workspace 3".
    static func movedWindow(_ workspace: String) -> String {
        tr("Moved window to workspace \(workspace)", "已把窗口移到工作区 \(workspace)")
    }

    /// " · created ~/.config/aerospace/aerospace.toml".
    static func createdSuffix(_ path: String) -> String { tr(" · created \(path)", " · 已创建 \(path)") }
    /// " · created your settings file", where the path would be too long.
    static var createdSettingsFileSuffix: String { tr(" · created your settings file", " · 已创建配置文件") }

    static var stageManagerTurnedOffSuffix: String { tr(" · Stage Manager turned off", " · 已关闭台前调度") }
    static var stageManagerRestoredSuffix: String { tr(" · Stage Manager restored", " · 已恢复台前调度") }

    /// The Stage Manager suffix for a change that turned Stage Manager off or gave it back.
    static func stageManagerSuffix(before: Bool, after: Bool) -> String {
        if !before && after { return stageManagerTurnedOffSuffix }
        if before && !after { return stageManagerRestoredSuffix }
        return ""
    }

    static var configReloaded: String { tr("Config reloaded", "已重新载入配置") }
    static var configReloadFailed: String { tr("Couldn't reload the config", "无法重新载入配置") }
    static func saveFailed(_ reason: String) -> String { tr("Couldn't save the config: \(reason)", "无法保存配置：\(reason)") }
    static func switchFailed(_ workspace: String) -> String {
        tr("Couldn't switch to workspace \(workspace)", "无法切换到工作区 \(workspace)")
    }
    static var tilingPaused: String { tr("Tiling paused", "平铺已暂停") }
    static var tilingResumed: String { tr("Tiling resumed", "平铺已恢复") }
    static func noResponse(_ engine: EngineMode) -> String {
        engine == .integrated ? tr("The tiling engine didn't respond", "平铺引擎没有响应")
            : tr("AeroSpace didn't respond", "AeroSpace 没有响应")
    }
    static var undone: String { tr("Undone", "已撤销") }
    /// "Show empty workspaces: On".
    static func settingNow(_ setting: String, _ value: String) -> String { tr("\(setting): \(value)", "\(setting)：\(value)") }
    static func onOff(_ on: Bool) -> String { on ? tr("On", "开") : tr("Off", "关") }
    static var savedButNotReloaded: String {
        tr("Saved, but the tiling engine didn't load the change", "已保存，但平铺引擎未载入此更改")
    }
    static var mixedGapsReplaced: String {
        tr(" · replaced the different values per side (a backup has them)", " · 已替换各边不同的数值（备份中保留原值）")
    }
    static var connected: String { tr("Connected", "已连接") }
    static var permissionGranted: String { tr("Permission granted. Workspace switching is ready.", "已授权，可以切换工作区。") }
    /// Quitting can't bring the windows of other workspaces back then. The next start with the permission does.
    static func permissionLost(_ problem: AccessProblem) -> String {
        switch problem {
        case .notAllowed:
            return tr("macOS no longer lets WorkspaceMenu move windows. Allow it again before you quit: the windows of other workspaces wait at the edge of the screen.",
                      "macOS 不再允许 WorkspaceMenu 移动窗口。请先重新授权再退出：其他工作区的窗口还停在屏幕边缘。")
        case .chosenApps:
            return tr("Tiling needs all apps, not only those you chose. Allow them before you quit: the windows of other workspaces wait at the edge of the screen.",
                      "平铺需要控制所有 App，而不只是你选取的。请先允许所有 App 再退出：其他工作区的窗口还停在屏幕边缘。")
        case .replaced: return accessSentence(.replaced)
        }
    }
    /// "Notes, Slack" / 「备忘录、Slack」.
    static func names(_ names: [String]) -> String { names.joined(separator: tr(", ", "、")) }
    static var shortcutSaved: String { tr("Shortcut saved", "已保存快捷键") }
    static var shortcutRemoved: String { tr("Shortcut removed", "已移除快捷键") }
    static func shortcutsFilled(_ count: Int) -> String {
        count == 1 ? tr("Set 1 shortcut", "已设置 1 个快捷键") : tr("Set \(count) shortcuts", "已设置 \(count) 个快捷键")
    }
    static var noFreeShortcuts: String { tr("⌥1–⌥9 are already in use", "⌥1–⌥9 均已被占用") }
    static func spacingChanged(_ points: Int) -> String { tr("Spacing is now \(points) pt", "间距已改为 \(points) pt") }
    static var autoTileChanged: String { tr("New workspaces will tile this way", "新工作区将按此方式平铺") }

    // MARK: Hints (Panel feedback row; each retires after 3 showings, key "workspaceMenu.hints")

    static var hints: [String] {
        [
            tr("Right-click a workspace in the main window for more options.", "在主窗口右键点击工作区可查看更多选项。"),
            tr("Drag a workspace onto another display to keep it there.", "把工作区拖到另一块显示器上，就固定在那里。"),
            tr("Assign desktop workspace keys in Settings › Shortcuts.", "可在“设置 › 快捷键”中为桌面工作区设置快捷键。"),
        ]
    }

    static let hintsKey = "workspaceMenu.hints"

    /// The next hint that has been shown fewer than 3 times, or nil when all are retired. Counting a showing
    /// is up to the caller, through `hintShown(_:)`.
    static func nextHint(_ defaults: UserDefaults = .standard) -> (index: Int, text: String)? {
        let counts = defaults.array(forKey: hintsKey) as? [Int] ?? []
        for (index, text) in hints.enumerated() where (counts.indices.contains(index) ? counts[index] : 0) < 3 {
            return (index, text)
        }
        return nil
    }

    static func hintShown(_ index: Int, _ defaults: UserDefaults = .standard) {
        var counts = defaults.array(forKey: hintsKey) as? [Int] ?? []
        while counts.count <= index { counts.append(0) }
        counts[index] += 1
        defaults.set(counts, forKey: hintsKey)
    }
}

// MARK: - Places

extension Page {
    var title: String {
        switch self {
        case .workspaces(nil): return L.allDisplays
        case .workspaces(let display?): return display
        case .general: return tr("General", "通用")
        case .menuBar: return tr("Menu bar", "菜单栏")
        case .behaviour: return L.windowBehaviour
        case .displays: return tr("Displays", "显示器")
        case .layouts: return tr("Layouts", "布局")
        case .rules: return tr("App rules", "应用规则")
        case .shortcuts: return tr("Shortcuts", "快捷键")
        case .health: return tr("Health", "状态检查")
        case .advanced: return tr("Advanced", "高级")
        case .guide: return tr("Quick guide", "使用指南")
        }
    }

    var symbol: String {
        switch self {
        case .workspaces: return "square.grid.2x2"
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .behaviour: return "macwindow.on.rectangle"
        case .displays: return "display.2"
        case .layouts: return "rectangle.3.group"
        case .rules: return "list.bullet.rectangle"
        case .shortcuts: return "keyboard"
        case .health: return "heart.text.square"
        case .advanced: return "wrench.and.screwdriver"
        case .guide: return "book.pages"
        }
    }

    /// The settings pages in sidebar order.
    static let settings: [Page] = [.general, .menuBar, .behaviour, .displays, .layouts, .rules, .shortcuts, .health, .advanced, .guide]
}
