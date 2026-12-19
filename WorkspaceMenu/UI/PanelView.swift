import AppKit
import SwiftUI

// The Panel's content (spec §3.2): A header, B needs attention, C displays, D this workspace, E the
// feedback row and F the footer. When WorkspaceMenu cannot reach the engine, C and D give way to one
// empty state with the single action that helps.

/// What the middle of the Panel shows.
enum PanelBody: Equatable {
    case normal
    case connecting
    case accessibility
    /// The separate AeroSpace app is installed but not running.
    case notRunning
    case notInstalled
    /// cliMissing, cliFailed or unreadable.
    case failed(Problem)

    static func of(connection: AppModel.Connection, problem: Problem, integrated: Bool, axTrusted: Bool) -> PanelBody {
        if problem == .accessibility || (integrated && !axTrusted) { return .accessibility }
        switch connection {
        case .online, .paused: return .normal
        case .connecting: return problem == .none ? .connecting : of(problem)
        case .offline: return of(problem == .none ? .unreadable : problem)
        }
    }

    private static func of(_ problem: Problem) -> PanelBody {
        switch problem {
        case .none: return .connecting
        case .accessibility: return .accessibility
        case .aeroSpaceNotRunning: return .notRunning
        case .aeroSpaceNotInstalled: return .notInstalled
        case .cliMissing, .cliFailed, .unreadable: return .failed(problem)
        }
    }
}

/// The status dot colour for a connection.
extension AppModel.Connection {
    var status: HealthStatus {
        switch self {
        case .online: return .ok
        case .paused: return .warn
        case .connecting: return .idle
        case .offline: return .error
        }
    }
}

private struct PanelHeights: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func measured(_ key: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: PanelHeights.self, value: [key: proxy.size.height])
        })
    }
}

/// A quiet text link, for follow lines and "N more in Health".
private struct PanelLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(DS.Font.caption).foregroundStyle(DS.text).underline(hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// Lays out views left to right, wrapping to new lines.
private struct FlowLayout: Layout {
    var spacing: CGFloat = DS.Space.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + spacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + spacing
                x = bounds.minX
                line = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - The Panel

struct PanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    @State private var heights: [String: CGFloat] = [:]
    @State private var highlighted: SwitchTarget?
    @FocusState private var listFocused: Bool

    private var body_: PanelBody {
        PanelBody.of(connection: model.connection, problem: model.problem, integrated: model.integrated,
                     axTrusted: model.axTrusted)
    }

    /// The fixed parts: header, feedback row, footer and the two dividers.
    private var chrome: CGFloat {
        (heights["header"] ?? 64) + (heights["feedback"] ?? 36) + (heights["footer"] ?? 32) + 2
    }

    private var scrollHeight: CGFloat {
        max(80, min(heights["content"] ?? 300, state.maxHeight - chrome))
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(model: model, state: state)
                .padding(DS.Space.l)
                .measured("header")
            DSDivider()
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        middle
                    }
                    .padding(DS.Space.l)
                    .frame(width: DS.Width.panel, alignment: .leading)
                    .measured("content")
                }
                .frame(height: scrollHeight)
                .onChange(of: highlighted) { _, target in
                    if let target { proxy.scrollTo(target) }
                }
                .onChange(of: state.scrollToken) { _, _ in
                    guard let target = state.scrollTarget else { return }
                    withDSAnimation(DS.Motion.reveal) {
                        proxy.scrollTo(target == .attention ? "attention" : "thisWorkspace", anchor: .top)
                    }
                }
            }
            FeedbackRow(model: model, state: state)
                .padding(.horizontal, DS.Space.l)
                .padding(.vertical, DS.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .measured("feedback")
            DSDivider()
            PanelFooter(model: model, state: state)
                .padding(.horizontal, DS.Space.s)
                .frame(height: 32)
                .measured("footer")
        }
        .frame(width: DS.Width.panel)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if DS.reduceTransparency {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.raised)
            }
        }
        .dsHairline(radius: DS.Radius.card)
        .dsEnvironment(model)
        .environment(\.dsPerform, { [weak state] action in state?.perform(action) })
        .onPreferenceChange(PanelHeights.self) { value in
            heights = value
            let content = value["content"] ?? 300
            state.resize(chrome + max(80, min(content, state.maxHeight - chrome)))
        }
        .onChange(of: order) { _, newOrder in
            if let highlighted, !newOrder.contains(highlighted) { self.highlighted = model.focusedEntry?.target }
        }
        .onChange(of: state.showing) { _, _ in
            highlighted = model.focusedEntry?.target
            listFocused = body_ == .normal
        }
    }

    @ViewBuilder
    private var middle: some View {
        let body = body_
        AttentionSection(model: model, state: state, hideEngineRows: body != .normal)
        if model.connection == .paused && body == .normal {
            DSBanner(status: .info, title: L.status(.paused, engine: model.engine, problem: .none),
                     primary: (L.resume(model.engine), { state.perform(.togglePause) }))
        }
        switch body {
        case .normal:
            DisplaysSection(model: model, state: state, highlighted: $highlighted)
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.leftArrow) { move(-1) }
                .onKeyPress(.rightArrow) { move(1) }
                .onKeyPress(.return) {
                    guard let highlighted else { return .ignored }
                    state.perform(.switchTo(highlighted))
                    return .handled
                }
                .onKeyPress(characters: .alphanumerics, phases: .down) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                    return jump(press.characters)
                }
            ThisWorkspaceCard(model: model, state: state)
                .id("thisWorkspace")
        case .connecting:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                DSEmptyState(symbol: "hourglass", title: L.connecting,
                             caption: model.retryAt.map { L.retrying(in: max(0, Int(ceil($0.timeIntervalSince(context.date))))) },
                             primary: (L.tryAgainNow, { state.perform(.reconnect) }))
            }
        case .accessibility:
            DSEmptyState(symbol: "hand.raised", title: L.allowToArrange, message: L.allowMessage,
                         caption: L.waitingForPermission,
                         primary: (L.openAccessibilitySettings, { state.perform(.openAccessibilitySettings) }))
        case .notRunning:
            DSEmptyState(symbol: "power", title: L.problemSentence(.aeroSpaceNotRunning),
                         primary: (L.openAeroSpace, { state.perform(.launchAeroSpace) }),
                         secondary: (L.useBuiltInInstead, { state.perform(.showWindow(.general)) }))
        case .notInstalled:
            DSEmptyState(symbol: "shippingbox", title: L.problemSentence(.aeroSpaceNotInstalled),
                         primary: (L.getAeroSpace, { state.perform(.openURL(PanelView.aeroSpaceURL)) }),
                         secondary: (L.useBuiltInInstead, { state.perform(.showWindow(.general)) }))
        case .failed(let problem):
            DSEmptyState(symbol: "exclamationmark.triangle", title: L.problemSentence(problem),
                         primary: (L.tryAgainNow, { state.perform(.reconnect) }),
                         secondary: (L.details, { state.perform(.showWindow(.health, select: "engine")) }))
        }
    }

    static let aeroSpaceURL = URL(string: "https://github.com/nikitabobko/AeroSpace")!

    // MARK: Keyboard in Displays

    /// Typed targets in the order the Displays section shows them.
    var order: [SwitchTarget] {
        model.displays.filter(\.connected).flatMap { display -> [SwitchTarget] in
            let spaces = model.entries(on: display)
            return spaces.filter { !$0.apps.isEmpty }.map(\.target) + spaces.filter { $0.apps.isEmpty }.map(\.target)
        }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        let order = order
        guard !order.isEmpty else { return .ignored }
        let index = highlighted.flatMap(order.firstIndex(of:)) ?? (delta > 0 ? -1 : order.count)
        highlighted = order[min(max(index + delta, 0), order.count - 1)]
        return .handled
    }

    /// Digits jump to the workspace with that name; a letter to the first name starting with it.
    private func jump(_ characters: String) -> KeyPress.Result {
        guard let first = characters.first else { return .ignored }
        let order = order
        let key = String(first).lowercased()
        let names = Dictionary(uniqueKeysWithValues: model.entries.map { ($0.target, $0.name.lowercased()) })
        let match = order.first { names[$0] == key } ?? order.first { names[$0]?.hasPrefix(key) == true }
        guard let match else { return .ignored }
        highlighted = match
        return .handled
    }
}

// MARK: - A. Header

private struct PanelHeader: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .center, spacing: DS.Space.m) {
                StatusDot(model.connection.status)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.liveStatus)
                        .font(DS.Font.bodyStrong).foregroundStyle(DS.text)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(model.engine.title).dsCaption()
                }
                Spacer(minLength: DS.Space.s)
                if model.connection == .online {
                    DSButton(L.pause(model.engine)) { state.perform(.togglePause) }
                        .help(L.pauseTooltip)
                } else if model.connection == .paused {
                    DSButton(L.resume(model.engine)) { state.perform(.togglePause) }
                }
            }
            .frame(minHeight: 40 - 2 * DS.Space.l + DS.Space.l)
            if model.keyMode != "main" && !model.keyMode.isEmpty {
                StatusPill(text: L.keys(model.keyMode), symbol: "keyboard", status: .info)
                    .help(L.keysExplanation(model.keyMode))
            }
        }
    }
}

// MARK: - B. Needs attention

private struct AttentionSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    /// The empty state already explains engine and permission problems.
    var hideEngineRows: Bool

    var body: some View {
        let checks = model.attention.filter { !hideEngineRows || ($0.id != "engine" && $0.id != "accessibility") }
        if !checks.isEmpty {
            DSSection(L.needsAttention(checks.count)) {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(checks.prefix(2)) { check in
                        DSBanner(status: check.status, title: check.title,
                                 caption: check.detail.isEmpty ? nil : check.detail,
                                 primary: fix(check),
                                 details: { state.perform(.showWindow(.health, select: check.id)) })
                    }
                    if checks.count > 2 {
                        PanelLink(L.moreInHealth(checks.count - 2)) { state.perform(.showWindow(.health)) }
                    }
                }
            }
            .id("attention")
        }
    }

    private func fix(_ check: HealthCheck) -> (String, () -> Void)? {
        guard let fix = check.fix, let action = model.action(for: fix) else { return nil }
        return (check.fixTitle ?? L.go, { state.perform(action) })
    }
}

// MARK: - C. Displays

private struct DisplaysSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    @Binding var highlighted: SwitchTarget?

    var body: some View {
        let displays = model.displays
        VStack(alignment: .leading, spacing: DS.Space.m) {
            ForEach(displays.filter(\.connected)) { display in
                DisplayBlock(model: model, state: state, display: display, highlighted: $highlighted)
            }
            ForEach(displays.filter { !$0.connected }) { display in
                if !model.kept(for: display).isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Image(systemName: "display.trianglebadge.exclamationmark").font(.system(size: DS.Icon.caption))
                            .foregroundStyle(DS.textMuted).accessibilityHidden(true)
                        Text(model.unpluggedNote(for: display)).dsCaption().fixedSize(horizontal: false, vertical: true)
                    }
                    .help(L.notConnected(display.name))
                }
            }
        }
    }
}

private struct DisplayBlock: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let display: DisplayInfo
    @Binding var highlighted: SwitchTarget?

    var body: some View {
        let spaces = model.entries(on: display)
        let occupied = spaces.filter { !$0.apps.isEmpty }
        let empty = spaces.filter { $0.apps.isEmpty }
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: display.glyph).font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                    .accessibilityHidden(true)
                Text(display.name + (display.builtIn ? L.builtInSuffix : display.portrait ? L.portraitSuffix : ""))
                    .dsSection().lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DS.Space.s)
                if let shown = spaces.first(where: \.focus) ?? spaces.first(where: \.visible) {
                    if case .fullscreen(let full) = shown.kind {
                        Text(full.label).dsCaption().lineLimit(1)
                    } else {
                    Text(L.showing(L.mediumName(shown.name))).dsCaption().help(L.workspace(shown.name))
                    }
                }
            }
            .frame(height: DS.Height.cardHeader)
            ForEach(occupied, id: \.target) { space in
                if case .fullscreen(let full) = space.kind {
                    Button { state.perform(.switchTo(space.target)) } label: {
                        FullscreenLabel(model: model, space: full)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(DS.Space.s)
                            .background(highlighted == space.target ? DS.selected : .clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(space.target)
                    .accessibilityAddTraits(highlighted == space.target ? .isSelected : [])
                } else {
                    WorkspaceRow(model: model, state: state, space: space, highlighted: highlighted == space.target)
                }
            }
            if !empty.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                    Text(L.empty).dsCaption().frame(minWidth: 32, alignment: .leading)
                    FlowLayout(spacing: DS.Space.xs) {
                        ForEach(empty, id: \.name) { space in
                            WorkspacePill(name: space.name, state: pillState(space), compact: true) {
                                state.perform(.select(space.name))
                            }
                            .id(space.target)
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
                                .strokeBorder(highlighted == space.target ? DS.textMuted : .clear, lineWidth: 1))
                            .contextMenu { WorkspaceMenuItems(model: model, state: state, workspace: space.name) }
                        }
                    }
                }
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, DS.Space.xs)
            }
            if occupied.isEmpty && empty.isEmpty {
                Text(L.noAppsOnDisplay).dsCaption().padding(.horizontal, DS.Space.s)
            }
        }
    }
}

private func pillState(_ space: Workspace) -> WorkspacePill.State {
    space.focus ? .focused : space.visible ? .shown : space.apps.isEmpty ? .empty : .occupied
}

private struct WorkspaceRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let space: Workspace
    let highlighted: Bool
    @State private var hovering = false

    var body: some View {
        let stored = model.integrated ? model.storedMode(space.name) : nil
        var seen: Set<Int32> = []
        let icons = space.pids.filter { seen.insert($0).inserted }.compactMap { model.icons[$0] }
        Button { state.perform(.select(space.name)) } label: {
            HStack(spacing: DS.Space.m) {
                WorkspacePill(name: space.name, state: pillState(space))
                AppIconStack(icons: icons, max: 4, size: 16)
                Text(space.apps.joined(separator: ", ")).dsCaption().lineLimit(1).truncationMode(.tail)
                Spacer(minLength: DS.Space.xs)
                if let stored {
                    Image(systemName: stored.symbol).symbolRenderingMode(.hierarchical)
                        .font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                        .help(stored.title)
                        .accessibilityLabel(stored.title)
                }
            }
            .padding(.horizontal, DS.Space.s)
            .frame(height: DS.Height.panelRow)
            .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(highlighted ? DS.selected : hovering ? DS.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
        .help(([L.workspace(space.name)] + (space.apps.isEmpty ? [] : [space.apps.joined(separator: ", ")]))
            .joined(separator: " · "))
        .accessibilityLabel(L.workspace(space.name) + (space.apps.isEmpty ? "" : ", " + space.apps.joined(separator: ", ")))
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .contextMenu { WorkspaceMenuItems(model: model, state: state, workspace: space.name) }
        .id(space.target)
    }
}

/// The right-click menu of a workspace in the Panel.
private struct WorkspaceMenuItems: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let workspace: String

    var body: some View {
        Button(L.goToWorkspace(workspace)) { state.perform(.select(workspace)) }
        if model.integrated {
            let effective = model.mode(of: workspace)
            Menu(L.windowBehaviour) {
                ForEach(WindowMode.allCases, id: \.self) { mode in
                    Toggle(mode.title, isOn: Binding(get: { effective == mode }, set: { _ in
                        if mode == .native && workspace == model.focused?.name { state.manualFrom = workspace }
                        state.perform(.windowMode(.setMode(mode), workspace: workspace))
                    }))
                }
                Divider()
                Button(L.useDefaultItem(model.defaultMode)) { model.useDefault(workspace) }
            }
        }
        let pinned = model.pinnedPatterns(workspace)
        Menu(L.keepOnDisplay) {
            ForEach(model.pinChoices) { choice in
                Toggle(choice.title, isOn: Binding(get: { pinned == choice.patterns }, set: { _ in
                    model.requestPin(workspace, choice, origin: .panel)
                }))
            }
            Divider()
            Button(L.severalInOrder) { state.perform(.showWindow(.workspaces(display: nil), select: workspace)) }
        }
        Divider()
        Button(L.showInWorkspaceMenu) { state.perform(.showWindow(.workspaces(display: nil), select: workspace)) }
    }
}

// MARK: - D. This workspace

private struct ThisWorkspaceCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    @State private var hoveredMode: WindowMode?
    @State private var hoveredLayout: String?
    @State private var actionsHovered = false
    @State private var windowRowHovered = false

    var body: some View {
        if let full = model.focusedFullscreen {
            FullscreenCard(model: model, space: full, perform: state.perform)
        } else if let space = model.focused {
            let display = model.display(of: space.name)?.name ?? space.display
            DSCard(header: L.workspaceOnDisplay(space.name, display)) {
                PanelLink(L.detailsEllipsis) {
                    state.perform(.showWindow(.workspaces(display: nil), select: space.name))
                }
            } content: {
                content(space.name)
            }
        } else {
            DSCard {
                Text(L.pickWorkspaceAbove).dsCaption()
            }
        }
    }

    @ViewBuilder
    private func content(_ workspace: String) -> some View {
        if !model.integrated {
            HStack(spacing: DS.Space.m) {
                Text(L.needsBuiltInTiling).dsCaption().fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Space.s)
                DSButton(L.switchEllipsis) { state.perform(.showWindow(.general)) }
            }
        } else {
            let paused = model.connection == .paused
            VStack(alignment: .leading, spacing: DS.Space.l) {
                if paused {
                    Text(L.resumeToChange).dsCaption().fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    behaviour(workspace)
                    layout(workspace)
                    if model.mode(of: workspace) != .native { actions(workspace) }
                    DSDivider()
                    windowRow(workspace)
                }
                .opacity(paused ? 0.5 : 1)
                .disabled(paused)
            }
        }
    }

    private func setMode(_ mode: WindowMode, _ workspace: String) {
        state.manualFrom = mode == .native ? workspace : nil
        state.perform(.windowMode(.setMode(mode), workspace: workspace))
    }

    // a) Behaviour
    @ViewBuilder
    private func behaviour(_ workspace: String) -> some View {
        let mode = model.mode(of: workspace) ?? model.defaultMode
        VStack(alignment: .leading, spacing: DS.Space.s) {
            DSSegmented(selection: Binding(get: { mode }, set: { setMode($0, workspace) }),
                        options: WindowMode.allCases.map { ($0, $0.shortTitle, $0.symbol) },
                        onHover: { hoveredMode = $0 })
            Text((hoveredMode ?? mode).summary).dsCaption().fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DS.Space.s) {
                Text(model.followLine(workspace)).dsCaption()
                if model.storedMode(workspace) == nil {
                    PanelLink(L.changeDefault) { state.perform(.showWindow(.behaviour)) }
                } else {
                    PanelLink(L.useDefault) { model.useDefault(workspace) }
                }
            }
        }
    }

    // b) Layout
    @ViewBuilder
    private func layout(_ workspace: String) -> some View {
        let mode = model.mode(of: workspace) ?? model.defaultMode
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(mode == .automatic ? L.shape : L.layout).dsSection()
            switch mode {
            case .automatic:
                let tiling = model.modes?.settings.tiling(for: workspace)
                PillFlow(spacing: DS.Space.s) {
                    ForEach(LayoutSpec.tiling, id: \.self) { id in
                        LayoutThumb(kind: .tiling(id), chosen: tiling == id,
                                    onHover: { hoveredLayout = $0 ? LayoutSpec.tilingTitle(id) : nil }) {
                            state.perform(.windowMode(.applyLayout(id), workspace: workspace))
                        }
                    }
                    Chip(title: L.configDefault, chosen: tiling == nil) { model.setPreferredTiling(nil, workspace) }
                }
                Text(hoveredLayout ?? (tiling == nil ? L.usingConfigShape : L.clickLayoutToArrange)).dsCaption()
            case .onDemand:
                let chosen = model.modes?.preferredLayout(workspace).id
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        ForEach(model.modes?.layouts ?? [], id: \.id) { spec in
                            LayoutThumb(kind: .spec(spec), chosen: chosen == spec.id,
                                        onHover: { hoveredLayout = $0 ? spec.title : nil }) {
                                state.perform(.windowMode(.applyLayout(spec.id), workspace: workspace))
                            }
                        }
                        DSIconButton(symbol: "plus", help: tr("Add a layout…", "添加布局…")) {
                            state.perform(.showWindow(.layouts))
                        }
                    }
                    .padding(.vertical, 5)
                    .padding(.trailing, DS.Space.xs)
                }
                Text(hoveredLayout ?? L.clickLayoutToArrange).dsCaption()
                DSToggleRow(title: tr("Auto-snap new windows", "新窗口自动按布局吸附"),
                            isOn: Binding(get: { model.modes?.settings.autoSnap(for: workspace) ?? true },
                                          set: { model.setAutoSnap($0, for: workspace) }))
                Text(tr("Tip: Drag a window to an edge to snap · Hold ⌥ for all slots · ⌥F maximizes & restores.",
                        "提示：拖到屏幕边缘吸附 · 拖动时按住 ⌥ 选任意槽位 · ⌥F 自由最大化与还原。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            case .native:
                Text(L.manualNeverArranged).dsCaption()
            }
        }
    }

    // c) Action row
    private func actions(_ workspace: String) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            actionButton(L.previousLayout, symbol: "chevron.left", .previousLayout, workspace)
            actionButton(L.nextLayout, symbol: "chevron.right", .nextLayout, workspace)
            if model.mode(of: workspace) == .onDemand {
                actionButton(L.arrangeNow, symbol: "wand.and.rays", .applyLayout(nil), workspace)
            }
            Spacer(minLength: 0)
        }
        .onHover { actionsHovered = $0 }
    }

    private func actionButton(_ title: String, symbol: String, _ action: ModeAction, _ workspace: String) -> some View {
        let display = model.effectiveShortcutDisplay(for: action)
        return VStack(spacing: DS.Space.xxs) {
            DSButton(title, symbol: symbol, shortcut: display) {
                state.perform(.windowMode(action, workspace: workspace))
            }
            if display == nil {
                SetShortcutLink(key: action.key).environment(\.dsRowHovered, actionsHovered)
            }
        }
    }

    // d) Window row
    @ViewBuilder
    private func windowRow(_ workspace: String) -> some View {
        let info = model.focusedWindowState
        let mode = model.mode(of: workspace)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(L.windowStateLine(info, mode: mode)).dsCaption().lineLimit(1).truncationMode(.middle)
            HStack(spacing: DS.Space.s) {
                DSButton(L.windowToggle(info?.state ?? .none)) {
                    state.perform(.windowMode(.toggleFloating, workspace: nil))
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        await model.refreshFocusedWindowState()
                    }
                }
                .disabled(!L.windowToggleEnabled(info, mode: mode))
                ShortcutHint(key: ModeAction.toggleFloating.key,
                             fallback: model.effectiveShortcutDisplay(for: .toggleFloating))
                    .environment(\.dsRowHovered, windowRowHovered)
                Spacer(minLength: DS.Space.xs)
                if mode != .native, let info, info.state == .floating || info.state == .excluded,
                   let bundleId = info.bundleId, !bundleId.isEmpty {
                    alwaysMenu(info, bundleId: bundleId)
                }
            }
            if state.manualFrom == workspace && mode == .native {
                Text(L.wantTilingBack).dsCaption()
            }
        }
        .onHover { windowRowHovered = $0 }
    }

    private func alwaysMenu(_ info: FocusedWindowInfo, bundleId: String) -> some View {
        let title = info.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = info.app?.isEmpty == false ? info.app! : model.appName(bundleId)
        return Menu {
            Button(L.windowsLikeThis) {
                model.addRule(.make(.float, appId: bundleId, title: title), applyNow: true)
            }
            .disabled(title.isEmpty)
            Text(title.isEmpty ? L.noTitleToMatch : L.titleContains(title))
            Divider()
            Button(L.everyAppWindow(name)) {
                model.addRule(.make(.float, appId: bundleId), applyNow: true)
            }
            Divider()
            Button(L.editInAppRules) {
                state.perform(.editRule(RuleDraft(appId: bundleId, appName: name, title: title.isEmpty ? nil : title,
                                                  action: .float)))
            }
        } label: {
            Text(L.alwaysDoThis).font(DS.Font.bodyStrong)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L.alwaysDoThis)
    }
}

// MARK: - E. Feedback row

private struct FeedbackRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState

    var body: some View {
        Group {
            if let request = model.pinRequest, request.origin == .panel {
                let choice = model.choice(for: request)
                InlineChoice(title: choice.title, caption: choice.caption, options: choice.options,
                             defaultIndex: choice.defaultIndex, cancel: { model.resolvePin(nil) })
            } else if state.confirmingQuitAeroSpace {
                HStack(spacing: DS.Space.s) {
                    Text(L.quitAeroSpaceExplanation).dsCaption().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DS.Space.xs)
                    DSButton(L.cancel, kind: .plain) { state.confirmingQuitAeroSpace = false }
                    DSButton(L.quitAeroSpace, kind: .destructive) {
                        state.confirmingQuitAeroSpace = false
                        state.perform(.quitAeroSpace)
                    }
                }
                .task {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    state.confirmingQuitAeroSpace = false
                }
            } else if let message = model.feedback.current {
                InlineNotice(message: message)
            } else if let workspace = model.focused?.name, model.integrated, model.modes?.canUndo(workspace) == true {
                PanelLink(L.undoLastArrangement) {
                    state.perform(.windowMode(.undoLayout, workspace: workspace))
                }
            } else if let hint = state.hint {
                Text(hint.text).dsCaption().lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 24, alignment: .leading)
    }
}

// MARK: - F. Footer

private struct PanelFooter: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState

    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            DSButton(L.openWorkspaceMenu, kind: .plain) { state.perform(.showWindow(nil)) }
                .help(L.openWorkspaceMenu + " (⌘O)")
            DSButton(L.settings, kind: .plain) { state.perform(.showWindow(.general)) }
                .help(L.settings + " (⌘,)")
            Spacer(minLength: DS.Space.xs)
            DSButton(L.quit, kind: .plain) { state.perform(.quit) }
                .help(L.quitWorkspaceMenu + " (⌘Q)")
            Menu {
                Button(tr("Quick guide & shortcuts…", "使用指南与快捷键…")) { state.perform(.showWindow(.guide)) }
                Button(L.shortcutsEllipsis) { state.perform(.showWindow(.shortcuts)) }
                Button(L.reloadConfig) { state.perform(.reload) }
                    .keyboardShortcut("r", modifiers: .command)
                Button(L.openConfigFile) { state.perform(.openConfigFile) }
                Divider()
                UpdateMenuItems(model: model, perform: state.perform)
                Button(L.aboutWorkspaceMenu) { state.perform(.showWindow(.general)) }
                if !model.integrated {
                    Divider()
                    Button(L.quitAeroSpaceEllipsis) { state.confirmingQuitAeroSpace = true }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: DS.Height.button, height: DS.Height.button)
            .help(tr("More", "更多"))
            .accessibilityLabel(tr("More", "更多"))
        }
    }
}
