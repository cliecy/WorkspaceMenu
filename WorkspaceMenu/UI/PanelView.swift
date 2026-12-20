import AppKit
import SwiftUI

// The Panel's content (spec §3.2), kept to what is used every day: a problem row that shows only when
// something needs fixing, each display's workspaces as tiles with their app icons, one side-by-side/stacked
// toggle for the current workspace, a feedback row right after an action, and Pause, Settings and Quit.
// No menus, no scrolling. Everything else lives in the WorkspaceMenu window (see AGENTS.md, Menu bar budget).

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

/// The single row at the top of the Panel, shown only when something needs the user.
enum PanelProblem: Equatable {
    /// The engine cannot be reached or needs permission; the tiles have nothing to show.
    case body(PanelBody)
    case paused
    /// The first health check that needs attention, and how many more there are.
    case attention(String, more: Int)
    /// A newer stable release is out.
    case update(String)

    @MainActor
    static func of(_ model: AppModel) -> PanelProblem? {
        let body = PanelBody.of(connection: model.connection, problem: model.problem, integrated: model.integrated,
                                axTrusted: model.axTrusted)
        if body != .normal { return .body(body) }
        if model.connection == .paused { return .paused }
        let checks = model.attention.filter { $0.id != "engine" && $0.id != "accessibility" }
        if let first = checks.first { return .attention(first.id, more: checks.count - 1) }
        if let release = model.updates.availableRelease { return .update(release.version) }
        return nil
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    @State private var highlighted: String?
    @FocusState private var listFocused: Bool

    private var problem: PanelProblem? { PanelProblem.of(model) }
    private var showsTiles: Bool {
        if case .body = problem { return false }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem {
                ProblemRow(model: model, state: state, problem: problem)
                    .padding(DS.Space.m)
                DSDivider()
            }
            if model.showsFullscreenBar {
                FullscreenEscapeBar(model: model, perform: state.perform)
                    .id(state.showing)
                    .padding(DS.Space.m)
                DSDivider()
            }
            if showsTiles {
                tiles
                    .padding(DS.Space.l)
                DSDivider()
            }
            if model.feedback.current != nil {
                FeedbackRow(model: model)
                    .padding(.horizontal, DS.Space.l)
                    .padding(.vertical, DS.Space.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DSDivider()
            }
            PanelFooter(model: model, state: state)
                .padding(.horizontal, DS.Space.s)
                .frame(height: 40)
        }
        .frame(width: DS.Width.panel, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { state.resize(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, height in state.resize(height) }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if DS.reduceTransparency {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.raised)
            }
        }
        .dsHairline(radius: DS.Radius.card)
        .dsEnvironment(model)
        .environment(\.dsPerform, { [weak state] action in state?.perform(action) })
        .onChange(of: order) { _, newOrder in
            if let highlighted, !newOrder.contains(highlighted) { self.highlighted = model.focused?.name }
        }
        .onChange(of: state.showing) { _, _ in
            highlighted = model.focused?.name
            listFocused = showsTiles
        }
    }

    private var tiles: some View {
        DisplaysSection(model: model, state: state, highlighted: highlighted)
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.leftArrow) { move(-1) }
            .onKeyPress(.rightArrow) { move(1) }
            .onKeyPress(.return) {
                guard let highlighted else { return .ignored }
                state.perform(.select(highlighted))
                return .handled
            }
            .onKeyPress(characters: .alphanumerics, phases: .down) { press in
                guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                return jump(press.characters)
            }
    }

    static let aeroSpaceURL = URL(string: "https://github.com/nikitabobko/AeroSpace")!

    // MARK: Keyboard in Displays

    /// Typed targets in the order the tiles show them.
    var order: [String] {
        model.displays.filter(\.connected).flatMap { display in model.spaces(on: display).map(\.name) }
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
        let names = Dictionary(model.spaces.map { ($0.name, $0.name.lowercased()) }, uniquingKeysWith: { first, _ in first })
        let match = order.first { names[$0] == key } ?? order.first { names[$0]?.hasPrefix(key) == true }
        guard let match else { return .ignored }
        highlighted = match
        return .handled
    }
}

// MARK: - The problem row

private struct ProblemRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let problem: PanelProblem

    var body: some View {
        switch problem {
        case .paused:
            DSBanner(status: .warn, title: L.status(.paused, engine: model.engine, problem: .none),
                     primary: (L.resume(model.engine), { state.perform(.togglePause) }))
        case .attention(let id, let more):
            if let check = model.attention.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    DSBanner(status: check.status, title: check.title,
                             caption: check.detail.isEmpty ? nil : check.detail,
                             primary: fix(check),
                             details: { state.perform(.showWindow(.health, select: check.id)) })
                    if more > 0 {
                        PanelLink(L.moreInHealth(more)) { state.perform(.showWindow(.health)) }
                    }
                }
            }
        case .body(let body):
            bodyRow(body)
        case .update(let version):
            DSBanner(status: .info, title: tr("Update available · \(version)", "发现新版本 · \(version)"),
                     primary: (tr("View…", "查看…"), {
                         model.revealUpdates = true
                         state.perform(.showWindow(.general))
                     }))
        }
    }

    @ViewBuilder
    private func bodyRow(_ body: PanelBody) -> some View {
        switch body {
        case .normal:
            EmptyView()
        case .connecting:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                DSBanner(status: .idle, title: L.connecting,
                         caption: model.retryAt.map { L.retrying(in: max(0, Int(ceil($0.timeIntervalSince(context.date))))) },
                         primary: (L.tryAgainNow, { state.perform(.reconnect) }))
            }
        case .accessibility:
            DSBanner(status: .warn, title: L.allowToArrange, caption: L.allowMessage,
                     primary: (L.openAccessibilitySettings, { state.perform(.openAccessibilitySettings) }))
        case .notRunning:
            DSBanner(status: .error, title: L.problemSentence(.aeroSpaceNotRunning),
                     primary: (L.openAeroSpace, { state.perform(.launchAeroSpace) }),
                     details: { state.perform(.showWindow(.general)) })
        case .notInstalled:
            DSBanner(status: .error, title: L.problemSentence(.aeroSpaceNotInstalled),
                     primary: (L.getAeroSpace, { state.perform(.openURL(PanelView.aeroSpaceURL)) }),
                     details: { state.perform(.showWindow(.general)) })
        case .failed(let problem):
            DSBanner(status: .error, title: L.problemSentence(problem),
                     primary: (L.tryAgainNow, { state.perform(.reconnect) }),
                     details: { state.perform(.showWindow(.health, select: "engine")) })
        }
    }

    private func fix(_ check: HealthCheck) -> (String, () -> Void)? {
        guard let fix = check.fix, let action = model.action(for: fix) else { return nil }
        return (check.fixTitle ?? L.go, { state.perform(action) })
    }
}

// MARK: - Displays

private struct DisplaysSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let highlighted: String?

    var body: some View {
        let displays = model.displays
        let current = model.focused.flatMap { model.display(of: $0.name)?.id }
        VStack(alignment: .leading, spacing: DS.Space.l) {
            ForEach(displays.filter(\.connected)) { display in
                DisplayBlock(model: model, state: state, display: display, current: display.id == current,
                             highlighted: highlighted)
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
    /// The display of the focused workspace, which carries the direction toggle.
    let current: Bool
    let highlighted: String?

    var body: some View {
        let spaces = model.spaces(on: display)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: display.glyph).font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                    .accessibilityHidden(true)
                Text(display.name).dsSection().lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DS.Space.s)
                if current, model.showsDesktopControls, let focused = model.focused {
                    DirectionToggle(model: model, state: state, workspace: focused.name)
                }
            }
            .frame(height: DS.Height.cardHeader)
            if spaces.isEmpty {
                Text(L.noAppsOnDisplay).dsCaption()
            } else {
                FlowLayout(spacing: DS.Space.xs) {
                    ForEach(spaces, id: \.name) { space in
                        WorkspaceTile(model: model, state: state, space: space, highlighted: highlighted == space.name)
                    }
                }
            }
        }
    }
}

private func pillState(_ space: Workspace) -> WorkspacePill.State {
    space.focus ? .focused : space.visible ? .shown : space.apps.isEmpty ? .empty : .occupied
}

/// One workspace: its name and up to three app icons. Click to switch.
struct WorkspaceTile: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let space: Workspace
    let highlighted: Bool
    @State private var hovering = false

    static let width: CGFloat = 56
    static let emptyWidth: CGFloat = 34
    static let height: CGFloat = 46

    private var pill: WorkspacePill.State { pillState(space) }

    private var icons: [NSImage] {
        var seen: Set<Int32> = []
        return space.pids.filter { seen.insert($0).inserted }.compactMap { model.icons[$0] }
    }

    private var fill: Color {
        switch pill {
        case .focused: return DS.primary
        case .empty: return hovering ? DS.hover : .clear
        case .shown, .occupied: return hovering ? DS.selected : DS.muted
        }
    }

    private var ring: Color {
        if highlighted && pill != .focused { return DS.info }
        switch pill {
        case .shown: return DS.textMuted
        case .empty: return DS.input
        case .focused, .occupied: return .clear
        }
    }

    private var ringStyle: StrokeStyle {
        let keyboard = highlighted && pill != .focused
        return StrokeStyle(lineWidth: keyboard ? 2 : 1, dash: pill == .empty && !keyboard ? [3, 2] : [])
    }

    private var nameColor: Color {
        pill == .focused ? DS.onPrimary : pill == .empty ? DS.textFaint : DS.text
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xxs) {
                Text(L.stripName(space.name)).font(DS.Font.number).lineLimit(1).foregroundStyle(nameColor)
                Spacer(minLength: 0)
                if pill == .shown { Circle().fill(DS.textMuted).frame(width: 5, height: 5) }
            }
            HStack(spacing: 2) {
                ForEach(Array(icons.prefix(3).enumerated()), id: \.offset) { _, icon in
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 14, height: 14)
                }
            }
            .frame(height: 14)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
        let focused = pill == .focused
        Button { state.perform(.select(space.name)) } label: {
            label
                .padding(DS.Space.s)
                .frame(width: pill == .empty ? Self.emptyWidth : Self.width, height: Self.height, alignment: .topLeading)
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(ring, style: ringStyle))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
        .help(([L.workspace(space.name)] + (space.apps.isEmpty ? [] : [space.apps.joined(separator: ", ")]))
            .joined(separator: " · "))
        .accessibilityLabel(L.workspace(space.name) + (space.apps.isEmpty ? "" : ", " + space.apps.joined(separator: ", ")))
        .accessibilityAddTraits(focused || highlighted ? .isSelected : [])
        .id(space.name)
    }
}

/// "▯ Side by side ⇆": flips the focused workspace between side by side and stacked, like ⌥\\.
/// Auto-tile flips the root container; Arrange by layout swaps the workspace's layout for its other
/// direction (Columns ⇄ Rows, Main and stack ⇄ Main on top) and stores it like Next layout does. Layouts
/// without another direction show the button dimmed. Manual workspaces have no direction. With the separate
/// AeroSpace app it flips the focused window's container.
struct DirectionToggle: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let workspace: String

    /// What the toggle shows: hidden, or the current direction (nil when unknown) and whether it can flip.
    enum Look: Equatable {
        case hidden
        case shown(stacked: Bool?, enabled: Bool)
    }

    static func look(integrated: Bool, mode: WindowMode?, rootLayout: String?, layoutId: String?) -> Look {
        guard integrated else { return .shown(stacked: nil, enabled: true) }
        switch mode {
        case .automatic?:
            return .shown(stacked: rootLayout.map(LayoutSpec.isStacked), enabled: true)
        case .onDemand?:
            guard let layoutId else { return .hidden }
            let flips = LayoutSpec.counterpart(layoutId) != nil
            return .shown(stacked: flips ? LayoutSpec.isStackedLayout(layoutId) : nil, enabled: flips)
        case .native?, nil:
            return .hidden
        }
    }

    private var look: Look {
        let mode = model.integrated ? model.mode(of: workspace) : nil
        let layout = mode == .onDemand ? model.modes?.preferredLayout(workspace) : nil
        return Self.look(integrated: model.integrated, mode: mode, rootLayout: model.focusedRootLayout, layoutId: layout?.id)
    }

    var body: some View {
        if case .shown(let stacked, let enabled) = look {
            let paused = model.connection == .paused
            HStack(spacing: DS.Space.xs) {
                if let stacked {
                    Image(systemName: stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                        .font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted).accessibilityHidden(true)
                    Text(stacked ? L.stacked : L.sideBySide).dsCaption()
                }
                DSIconButton(symbol: ModeAction.flipOrientation.symbol, help: enabled ? L.flipDirectionHelp : disabledHelp) {
                    state.perform(.windowMode(.flipOrientation, workspace: model.integrated ? workspace : nil))
                }
                .disabled(paused || !enabled)
                .accessibilityLabel(ModeAction.flipOrientation.title)
            }
            .opacity(paused || !enabled ? 0.5 : 1)
        }
    }

    private var disabledHelp: String {
        L.noOtherDirection(model.modes?.preferredLayout(workspace).title ?? L.layout)
    }
}

// MARK: - Feedback row

private struct FeedbackRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let message = model.feedback.current {
            InlineNotice(message: message).frame(minHeight: 24, alignment: .leading)
        }
    }
}

// MARK: - Footer

private struct PanelFooter: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if model.connection == .online {
                DSButton(L.pause(model.engine), symbol: "pause.fill", kind: .plain) { state.perform(.togglePause) }
                    .help(L.pauseTooltip)
            }
            Spacer(minLength: DS.Space.xs)
            DSButton(L.settings, symbol: "gearshape", kind: .plain, shortcut: "⌘,") { state.perform(.showWindow(.general)) }
                .help(L.settings + " (⌘,)")
            DSButton(L.quit, kind: .plain, shortcut: "⌘Q") { state.perform(.quit) }
                .help(L.quitWorkspaceMenu + " (⌘Q)")
        }
    }
}
