import AppKit
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

func tr(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

enum Density: String, CaseIterable {
    case full, numbers, current
    var label: String {
        switch self {
        case .full: return tr("App icons", "应用图标")
        case .numbers: return tr("Numbers", "仅编号")
        case .current: return tr("Visible only", "仅可见")
        }
    }
}

enum MenuAction {
    case select(String), toggle, reload, edit, launch, reconnect, about, quit, quitAeroSpace, configure
    case style(Density), width(Int), engine(EngineMode), grab(InputDevice), open(URL)
    case windowMode(ModeAction, workspace: String?), defaultMode(WindowMode), modeSettings
}

@MainActor
final class OverviewModel: ObservableObject {
    enum Connection { case connecting, online, paused, offline }
    @Published var engine = EngineMode.companion
    @Published var nextEngine = EngineMode.companion
    @Published var spaces: [Workspace] = []
    @Published var connection: Connection = .connecting
    @Published var detail = ""
    @Published var mode = "main"
    @Published var notice = ""
    @Published var density = Density(rawValue: UserDefaults.standard.string(forKey: "density") ?? "") ?? .full
    @Published var width = [240, 340, 460].first { $0 == UserDefaults.standard.integer(forKey: "width") } ?? 340
    @Published var settings = false
    @Published var modesPage = false
    /// Changes whenever window mode settings change, so views reading `modes` refresh.
    @Published var modeRevision = 0
    /// The focused workspace's window mode. nil when modes are unavailable, as in companion mode.
    @Published var focusMode: WindowMode?
    var modes: WindowModeController?
    var stageManager: StageManagerGuard?
    @Published var strip: NSImage?
    var perform: (MenuAction) -> Void = { _ in }
    var logo: NSImage = NSApp?.applicationIconImage ?? NSImage(size: NSSize(width: 22, height: 22))
    var icons: [Int32: NSImage] = [:]

    var connected: Bool { connection == .online }
    /// True while the window lists workspaces rather than a settings page.
    var browsing: Bool { !settings && !modesPage }

    func mode(of workspace: String) -> WindowMode? {
        guard engine == .integrated, let modes else { return nil }
        return modes.settings.mode(for: workspace)
    }
    var status: String {
        switch connection {
        case .online: return mode == "main" ? tr("Running", "运行中") : mode
        case .paused: return tr("Paused", "已暂停")
        case .connecting: return tr("Connecting", "正在连接")
        case .offline: return tr("Offline", "未连接")
        }
    }
    var screens: [Workspace] {
        var seen: Set<Int> = []
        return spaces.filter { seen.insert($0.screen).inserted }
    }

    func filtered(_ query: String, screen: Int?, occupiedOnly: Bool) -> [Workspace] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return spaces.filter { space in
            (screen == nil || screen == space.screen) && (!occupiedOnly || !space.apps.isEmpty)
                && (term.isEmpty || ([space.name, space.display] + space.apps).contains {
                    $0.localizedCaseInsensitiveContains(term)
                })
        }
    }
}

final class OverviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func performClose(_ sender: Any?) { orderOut(sender) }
    override func cancelOperation(_ sender: Any?) { orderOut(sender) }

    @MainActor init(_ model: OverviewModel) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 902, height: 630),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "WorkspaceMenu for AeroSpace"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        minSize = NSSize(width: 754, height: 500)
        contentView = NSHostingView(rootView: Overview(model: model).ignoresSafeArea())
        center()
        setFrameAutosaveName("WorkspaceMenu.Overview")
    }
}

private extension Color {
    static let air = Color(red: 0.285, green: 0.373, blue: 0.972)
    static let sea = Color(red: 0.035, green: 0.68, blue: 0.59)
    static let ink = Color(red: 0.105, green: 0.13, blue: 0.215)
}

private struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct NavButton: View {
    let name: String
    let symbol: String
    var selected = false
    var trailing = ""
    var action: () -> Void
    @ViewState private var hover = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 18)
                    .foregroundStyle(selected ? .primary : .secondary)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 1)
                if !trailing.isEmpty {
                    Text(trailing).monospacedDigit().font(.system(size: 11, weight: .medium))
                        .opacity(0.7)
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? (scheme == .dark ? Color(red: 0.68, green: 0.75, blue: 1) : .air) : .primary)
            .padding(.horizontal, 11).frame(height: 34)
            .background(selected ? Color.air.opacity(scheme == .dark ? 0.24 : 0.11) :
                Color.primary.opacity(hover ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { hover = $0 }.opacity(enabled ? 1 : 0.4)
        .help(name)
    }
}

struct Overview: View {
    @ObservedObject var model: OverviewModel
    @Environment(\.colorScheme) private var scheme
    @ViewState private var selected: Int?
    @ViewState private var query = ""
    @ViewState private var occupiedOnly = false
    @FocusState private var searching: Bool

    private var dark: Bool { scheme == .dark }
    private var results: [Workspace] { model.filtered(query, screen: selected, occupiedOnly: occupiedOnly) }
    private var title: String {
        if model.settings { return tr("Menu bar", "菜单栏") }
        if model.modesPage { return tr("Window modes", "窗口管理模式") }
        if let selected, let screen = model.screens.first(where: { $0.screen == selected }) {
            return screen.display
        }
        return tr("Workspaces", "工作区")
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 211)
            Rectangle().fill(Color.primary.opacity(0.065)).frame(width: 1)
            VStack(spacing: 0) {
                header
                if model.settings {
                    preferences
                } else if model.modesPage {
                    ModesView(model: model)
                } else if !model.connected {
                    placeholder
                } else if results.isEmpty {
                    noResults
                } else {
                    boards
                }
                footer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(dark ? Color(red: 0.085, green: 0.094, blue: 0.12)
                             : Color(red: 0.975, green: 0.979, blue: 0.992))
        }
        .foregroundStyle(dark ? Color.white.opacity(0.94) : .ink)
        .onChange(of: model.screens.map(\.screen)) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
        }
    }

    private func navigate(to screen: Int?) {
        selected = screen
        query = ""
        model.settings = false
        model.modesPage = false
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                Image(nsImage: model.logo).resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("WorkspaceMenu").font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("for AeroSpace").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 6).padding(.top, 40).padding(.bottom, 23)
            NavButton(name: tr("All displays", "所有显示器"), symbol: "square.grid.2x2.fill",
                      selected: selected == nil && model.browsing, trailing: "\(model.spaces.count)") {
                navigate(to: nil)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 3) {
                    ForEach(model.screens, id: \.screen) { screen in
                        NavButton(name: screen.display, symbol: screen.symbol,
                                  selected: selected == screen.screen && model.browsing,
                                  trailing: model.spaces.first { $0.screen == screen.screen && $0.visible }?.name ?? "") {
                            navigate(to: screen.screen)
                        }
                    }
                }
            }
            NavButton(name: tr("Menu bar", "菜单栏外观"), symbol: "menubar.rectangle",
                      selected: model.settings) { model.settings = true; model.modesPage = false }
            NavButton(name: tr("Window modes", "窗口管理模式"), symbol: model.focusMode?.symbol ?? WindowMode.automatic.symbol,
                      selected: model.modesPage) { model.modesPage = true; model.settings = false }
            NavButton(name: tr("Workspace settings", "工作区设置"), symbol: "slider.horizontal.3") {
                model.perform(.configure)
            }
            NavButton(name: tr("Open config", "打开配置文件"), symbol: "doc.text") { model.perform(.edit) }
            NavButton(name: tr("Reload config", "重新载入配置"), symbol: "arrow.clockwise") {
                model.perform(.reload)
            }.disabled(!model.connected).keyboardShortcut("r", modifiers: .command)
            Divider().padding(.horizontal, 7).padding(.vertical, 11)
            HStack(spacing: 10) {
                Circle().fill(model.connected ? Color.sea : .orange).frame(width: 8, height: 8)
                    .padding(4).background((model.connected ? Color.sea : .orange).opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.engine == .integrated ? tr("Built-in tiling", "内置平铺") : "AeroSpace").font(.system(size: 13, weight: .semibold))
                    Text(model.status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                    model.perform(model.connected || model.connection == .paused ? .toggle : .reconnect)
                } label: {
                    Image(systemName: model.connected ? "pause.fill" :
                            model.connection == .paused ? "play.fill" : "arrow.clockwise")
                        .font(.system(size: 12)).frame(width: 29, height: 29)
                        .background(Color.primary.opacity(0.065), in: Circle())
                }
                .buttonStyle(Press())
                .help(model.connected ? tr("Pause AeroSpace", "暂停 AeroSpace") :
                      model.connection == .paused ? tr("Resume AeroSpace", "恢复 AeroSpace") : tr("Reconnect", "重新连接"))
            }
            .padding(.horizontal, 10).padding(.bottom, 20)
        }
        .padding(.horizontal, 13)
        .background(LinearGradient(colors: dark ? [Color(red: 0.127, green: 0.14, blue: 0.20),
                                                  Color(red: 0.118, green: 0.125, blue: 0.154)]
                                      : [Color(red: 0.915, green: 0.928, blue: 0.98),
                                         Color(red: 0.934, green: 0.945, blue: 0.973)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 25, weight: .bold, design: .rounded)).lineLimit(1)
            Spacer()
            if model.connected && model.browsing {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Find an app or workspace", "搜索应用或工作区"), text: $query)
                        .textFieldStyle(.plain).focused($searching)
                        .onSubmit { if let space = results.first { model.perform(.select(space.name)) } }
                    if query.isEmpty {
                        Button("⌘F") { searching = true }
                            .buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }
                }
                .font(.system(size: 12)).padding(.horizontal, 11).frame(width: 220, height: 32)
                .background(Color.primary.opacity(0.053), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.air.opacity(searching ? 0.65 : 0)))
                Button { occupiedOnly.toggle() } label: {
                    Image(systemName: occupiedOnly ? "line.3.horizontal.decrease.circle.fill" :
                            "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19)).foregroundStyle(occupiedOnly ? Color.air : .secondary)
                        .frame(width: 28, height: 30)
                }
                .buttonStyle(Press())
                .help(occupiedOnly ? tr("Show empty workspaces", "显示空工作区") : tr("Hide empty workspaces", "隐藏空工作区"))
            }
        }
        .padding(.horizontal, 26).padding(.top, 29).padding(.bottom, 21)
    }

    private var boards: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                ForEach(model.screens, id: \.screen) { screen in
                    let matches = results.filter { $0.screen == screen.screen }
                    if !matches.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 7) {
                                Image(systemName: screen.symbol).foregroundStyle(.secondary)
                                Text(screen.display).fontWeight(.semibold).lineLimit(1)
                                Spacer()
                                Text(tr("Display \(screen.screen)", "显示器 \(screen.screen)"))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }.font(.system(size: 13))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 11)], spacing: 11) {
                                ForEach(matches, id: \.name) { space in
                                    WorkspaceTile(space: space, icons: model.icons, mode: model.mode(of: space.name)) {
                                        model.perform(.select(space.name))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 26).padding(.top, 3).padding(.bottom, 18)
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.52)
            HStack(spacing: 14) {
                if !model.notice.isEmpty {
                    Text(model.notice).lineLimit(1).help(model.notice)
                } else if model.connected && model.browsing {
                    legend(.air, tr("Focused", "当前焦点"))
                    legend(.sea, tr("Visible", "其他屏幕可见"))
                    Spacer()
                    Text(tr("\(results.count) workspaces", "\(results.count) 个工作区")).monospacedDigit()
                } else {
                    Text("WorkspaceMenu")
                }
                Menu {
                    Button(tr("About WorkspaceMenu", "关于 WorkspaceMenu")) { model.perform(.about) }
                    Button(tr("Quit WorkspaceMenu", "退出 WorkspaceMenu")) { model.perform(.quit) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 18)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).padding(.horizontal, 26)
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); Text(text) }
    }

    private var preferences: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let strip = model.strip {
                    Image(nsImage: strip).resizable().scaledToFit().frame(maxWidth: strip.size.width)
                        .frame(maxWidth: .infinity, minHeight: 92)
                        .background(LinearGradient(colors: [.air.opacity(0.32), .sea.opacity(0.22)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 15))
                }
                Picker(tr("Show", "显示内容"), selection: Binding(get: { model.density }, set: { model.perform(.style($0)) })) {
                    ForEach(Density.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Picker(tr("Maximum width", "最大宽度"), selection: Binding(get: { model.width }, set: { model.perform(.width($0)) })) {
                    ForEach([240, 340, 460], id: \.self) { Text("\($0) pt").tag($0) }
                }.pickerStyle(.segmented)
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    Picker(tr("Next launch", "下次启动"), selection: Binding(get: {
                        model.nextEngine
                    }, set: { model.perform(.engine($0)) })) {
                        ForEach(EngineMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    Text(tr("Current mode · ", "当前模式 · ") + model.engine.title)
                        .fontWeight(.medium)
                    Text(tr("Quit and reopen WorkspaceMenu to change modes. If AeroSpace is running, WorkspaceMenu uses companion mode.",
                            "退出并重新打开 WorkspaceMenu 后生效。若独立版 AeroSpace 正在运行，将自动使用仅菜单栏模式。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Label(tr("Click the plane to open this window. Right-click anywhere on the strip for controls.",
                         "点纸飞机打开主窗口。右键点击工作区栏可快速暂停、恢复或重新载入配置。"),
                      systemImage: "cursorarrow.click")
                Label(tr("Hold Command and drag the strip to change its position.",
                         "按住 ⌘ 拖动工作区栏，即可调整位置。"), systemImage: "hand.draw")
            }
            .font(.system(size: 13)).padding(.horizontal, 26).padding(.vertical, 10)
        }
    }

    private var noResults: some View {
        ContentUnavailableView {
            Label(tr("No matches", "没有匹配的工作区"), systemImage: "magnifyingglass")
        } actions: {
            Button(tr("Clear filters", "清除筛选")) { query = ""; occupiedOnly = false }
        }
    }

    private var placeholder: some View {
        ContentUnavailableView {
            Label(model.status, systemImage: model.connection == .paused ? "pause.circle" : "display")
        } description: {
            Text(model.detail)
        } actions: {
            if model.connection == .paused {
                Button(tr("Resume AeroSpace", "恢复 AeroSpace")) { model.perform(.toggle) }
            } else {
                if model.engine == .companion {
                    Button(tr("Launch AeroSpace", "启动 AeroSpace")) { model.perform(.launch) }
                } else if !AXIsProcessTrusted() {
                    Button(tr("Accessibility settings", "辅助功能设置")) { model.perform(.launch) }
                }
                Button(tr("Reconnect", "重新连接")) { model.perform(.reconnect) }
            }
        }
    }
}

private extension Workspace {
    var symbol: String {
        display.localizedCaseInsensitiveContains("built-in") || display.contains("内建") || display.contains("内置")
            ? "laptopcomputer" : "display"
    }
}

private struct WorkspaceTile: View {
    let space: Workspace
    let icons: [Int32: NSImage]
    var mode: WindowMode?
    let select: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var hover = false

    private var empty: Bool { space.apps.isEmpty }
    private var dark: Bool { scheme == .dark }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 15, style: .continuous) }
    private var label: String {
        empty ? tr("Empty", "空闲") : space.apps.joined(separator: " · ")
    }
    private var fill: [Color] {
        if space.focus {
            return [Color(red: 0.31, green: 0.44, blue: 1), Color(red: 0.245, green: 0.24, blue: 0.85)]
        }
        if space.visible { return [Color.sea.opacity(dark ? 0.20 : 0.115), Color.sea.opacity(0.055)] }
        return [dark ? Color.white.opacity(empty ? 0.018 : 0.065) : Color.white.opacity(empty ? 0.22 : 1)]
    }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(space.name).font(.system(size: 19, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 3)
                    if let mode {
                        Image(systemName: mode.symbol).font(.system(size: 11))
                            .foregroundStyle(space.focus ? Color.white.opacity(0.85) : Color.secondary)
                            .help(mode.title).accessibilityLabel(mode.title)
                    }
                    if space.focus {
                        Image(systemName: "scope").font(.system(size: 13, weight: .semibold))
                    } else if space.visible {
                        Image(systemName: "eye.fill").foregroundStyle(Color.sea)
                    } else if hover {
                        Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 5)
                if !empty {
                    HStack(spacing: 3) {
                        ForEach(Array(space.pids.prefix(3)), id: \.self) { pid in
                            if let icon = icons[pid] {
                                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                                    .frame(width: 25, height: 25)
                            } else {
                                Image(systemName: "macwindow").frame(width: 25, height: 25)
                            }
                        }
                        if space.apps.count > 3 { Text("+\(space.apps.count - 3)").font(.caption) }
                    }.padding(.leading, -2).padding(.bottom, 5)
                }
                Text(space.apps.count > 2 ? space.apps.prefix(2).joined(separator: " · ") : label)
                    .font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .foregroundStyle(space.focus ? Color.white.opacity(0.92) : Color.secondary)
            }
            .foregroundStyle(space.focus ? Color.white :
                                empty && !space.visible ? Color.secondary : dark ? Color.white : Color.ink)
            .padding(.horizontal, 13).padding(.vertical, 11).frame(maxWidth: .infinity).frame(height: 103)
            .background(LinearGradient(colors: fill, startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
            .overlay(shape.strokeBorder(hover ? Color.air : space.visible && !space.focus ? Color.sea.opacity(0.63) :
                                          Color.primary.opacity(space.focus ? 0 : 0.12),
                                        style: StrokeStyle(lineWidth: hover ? 1.6 : 1, dash: empty && !space.visible ? [4, 4] : [])))
            .shadow(color: space.focus ? Color.air.opacity(dark ? 0.16 : 0.22) : Color.black.opacity(hover ? 0.06 : 0),
                    radius: 7, y: 3)
            .contentShape(shape)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: hover)
        }
        .buttonStyle(Press()).onHover { hover = $0 }
        .help("\(space.name)   \(label)" + (mode.map { "\n" + $0.title } ?? ""))
        .accessibilityLabel("\(space.name), \(label)" + (mode.map { ", " + $0.title } ?? ""))
    }
}
