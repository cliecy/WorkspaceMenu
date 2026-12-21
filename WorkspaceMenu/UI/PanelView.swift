import AppKit
import SwiftUI

// The Panel's content (spec §3.2), "overview + adjust": a problem row that shows only when something needs
// fixing; the overview, every display drawn where it really is with its workspaces as chips (number, app
// icons, window behaviour); then the selected workspace: its window behaviour and layout, the
// side-by-side/stacked flip and its windows. A feedback row with Undo after an action, then Pause, Settings
// and Quit. No menus. See AGENTS.md, Menu bar budget.
//
// Nothing in the menu bar switches workspaces or moves focus: switching is for shortcuts and mouse buttons.
// Browsing changes only the panel selection. Explicit drags can pin a workspace or move a window.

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
    @FocusState private var listFocused: Bool

    private var problem: PanelProblem? { PanelProblem.of(model) }
    private var showsTiles: Bool {
        if case .body = problem { return false }
        return true
    }

    /// The workspace the detail shows: the one picked in this showing, or the focused one.
    private var selected: Workspace? {
        if let name = state.selected, let space = model.spaces.first(where: { $0.name == name }) { return space }
        return model.focused
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem {
                ProblemRow(model: model, state: state, problem: problem)
                    .padding(DS.Space.m)
                DSDivider()
            }
            if model.showsFullscreenBar {
                FullscreenEscapeBar(model: model, inPanel: true, perform: state.perform)
                    .id(state.showing)
                    .padding(DS.Space.m)
                DSDivider()
            }
            if showsTiles {
                overview
                    .padding(DS.Space.l)
                DSDivider()
                if let selected {
                    WorkspaceDetail(model: model, state: state, space: selected)
                        .padding(DS.Space.l)
                    DSDivider()
                }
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
        .frame(maxHeight: state.availableHeight, alignment: .top)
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
            if let name = state.selected, !newOrder.contains(name) { state.selected = nil }
        }
        .onChange(of: state.showing) { _, _ in
            listFocused = showsTiles
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Overview(model: model, state: state, selected: selected?.name,
                     width: DS.Width.panel - 2 * DS.Space.l)
            if let request = model.pinRequest, request.origin == .panel {
                PinChoiceView(model: model, request: request).transition(.opacity)
            }
            unplugged
            Text(tr("Click for details · drag a window row onto another workspace to move its window · drag a workspace onto another display to keep it there",
                    "单击查看详情 · 拖窗口行到别的工作区＝移动窗口 · 拖工作区到另一块屏＝长期放在那块屏"))
                .font(DS.Font.caption).foregroundStyle(DS.textFaint).fixedSize(horizontal: false, vertical: true)
        }
        .focusable()
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .onKeyPress(.return) {
            // Return never switches; like Esc it closes the Panel.
            state.hide()
            return .handled
        }
        .onKeyPress(characters: .alphanumerics, phases: .down) { press in
            guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
            return jump(press.characters)
        }
    }

    /// Displays that are not connected but still keep workspaces, one caption each.
    private var unplugged: some View {
        ForEach(model.displays.filter { !$0.connected && !model.kept(for: $0).isEmpty }) { display in
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Image(systemName: "display.trianglebadge.exclamationmark").font(.system(size: DS.Icon.caption))
                    .foregroundStyle(DS.textMuted).accessibilityHidden(true)
                Text(model.unpluggedNote(for: display)).dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            .help(L.notConnected(display.name))
        }
    }

    static let aeroSpaceURL = URL(string: "https://github.com/nikitabobko/AeroSpace")!

    // MARK: Keyboard in the overview

    /// Workspaces in the order the overview shows them.
    var order: [String] {
        model.displays.filter(\.connected).flatMap { display in model.spaces(on: display).map(\.name) }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        let order = order
        guard !order.isEmpty else { return .ignored }
        let index = selected.flatMap { order.firstIndex(of: $0.name) } ?? (delta > 0 ? -1 : order.count)
        state.pick(order[min(max(index + delta, 0), order.count - 1)])
        return .handled
    }

    /// Digits pick the workspace with that name; a letter the first name starting with it.
    private func jump(_ characters: String) -> KeyPress.Result {
        guard let first = characters.first else { return .ignored }
        let order = order
        let key = String(first).lowercased()
        let names = Dictionary(model.spaces.map { ($0.name, $0.name.lowercased()) }, uniquingKeysWith: { first, _ in first })
        let match = order.first { names[$0] == key } ?? order.first { names[$0]?.hasPrefix(key) == true }
        guard let match else { return .ignored }
        state.pick(match)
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

// MARK: - Overview

/// What can be dragged inside the Panel: a workspace by name (onto a display) or a window by id (onto a
/// workspace). Window payloads carry a prefix so a workspace named like a number never reads as a window.
enum PanelDrag: Equatable {
    case workspace(String)
    case window(UInt64)

    static let windowPrefix = "window:"

    var text: String {
        switch self {
        case .workspace(let name): return name
        case .window(let id): return Self.windowPrefix + String(id)
        }
    }

    init?(text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix(Self.windowPrefix) {
            guard let id = UInt64(text.dropFirst(Self.windowPrefix.count)) else { return nil }
            self = .window(id)
        } else {
            self = .workspace(text)
        }
    }
}

/// Every connected display where it really is, scaled to the Panel's width, with its workspaces as chips.
/// Boxes keep their real places and widths; when a box is too short for its chips, every box grows taller by
/// the same factor so the arrangement still reads. Displays without a frame stack below.
struct Overview: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let selected: String?
    let width: CGFloat

    static let gap: CGFloat = 6
    static let header: CGFloat = 18
    static let padding: CGFloat = 7

    struct Box: Equatable {
        var display: String
        var rect: CGRect
        var columns: Int
    }

    /// Box rectangles in Panel coordinates (top-left origin) for display frames in AppKit coordinates
    /// (bottom-left origin), and the overview's height. `chips` is each display's workspace count.
    static func boxes(frames: [(String, CGRect)], chips: [String: Int], width: CGFloat) -> (boxes: [Box], height: CGFloat) {
        let union = frames.map(\.1).reduce(CGRect.null) { $0.union($1) }
        guard !frames.isEmpty, union.width > 0, union.height > 0 else { return ([], 0) }
        let scale = width / union.width
        var stretch: CGFloat = 1
        var boxes: [Box] = frames.map { name, frame in
            let rect = CGRect(x: (frame.minX - union.minX) * scale, y: (union.maxY - frame.maxY) * scale,
                              width: frame.width * scale - gap, height: frame.height * scale - gap)
            let columns = max(1, Int((rect.width - 2 * padding + gap) / (SpaceChip.minWidth + gap)))
            let rows = CGFloat((chips[name, default: 0] + columns - 1) / columns)
            let needed = 2 * padding + header + rows * (SpaceChip.height + gap)
            stretch = max(stretch, needed / max(rect.height, 1))
            return Box(display: name, rect: rect, columns: columns)
        }
        for index in boxes.indices {
            boxes[index].rect.origin.y *= stretch
            boxes[index].rect.size.height = (boxes[index].rect.height + gap) * stretch - gap
        }
        return (boxes, union.height * scale * stretch)
    }

    var body: some View {
        let displays = model.displays.filter(\.connected)
        let framed = displays.filter { $0.frame != nil }
        let layout = Self.boxes(frames: framed.map { ($0.id, $0.frame!) },
                                chips: Dictionary(displays.map { ($0.id, model.spaces(on: $0).count) },
                                                  uniquingKeysWith: { first, _ in first }),
                                width: width)
        VStack(alignment: .leading, spacing: Self.gap) {
            if !layout.boxes.isEmpty {
                ZStack(alignment: .topLeading) {
                    ForEach(layout.boxes, id: \.display) { box in
                        if let display = displays.first(where: { $0.id == box.display }) {
                            DisplayBox(model: model, state: state, display: display, columns: box.columns,
                                       selected: selected)
                                .frame(width: box.rect.width, height: box.rect.height, alignment: .topLeading)
                                .offset(x: box.rect.minX, y: box.rect.minY)
                        }
                    }
                }
                .frame(width: width, height: layout.height, alignment: .topLeading)
            }
            ForEach(displays.filter { $0.frame == nil }) { display in
                DisplayBox(model: model, state: state, display: display,
                           columns: max(1, Int((width - 2 * Self.padding + Self.gap) / (SpaceChip.minWidth + Self.gap))),
                           selected: selected)
            }
        }
    }
}

/// One display in the overview: its name and its workspaces. Dropping a workspace here keeps it on this
/// display (this display first, the others stay as fallbacks).
private struct DisplayBox: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let display: DisplayInfo
    let columns: Int
    let selected: String?
    @State private var targeted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let spaces = model.spaces(on: display)
        VStack(alignment: .leading, spacing: Overview.gap) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: display.glyph).font(.system(size: 10)).accessibilityHidden(true)
                Text(display.label).font(DS.Font.section).lineLimit(1).truncationMode(.middle)
                if display.main { Text(tr("· main", "· 主屏")).font(DS.Font.caption).lineLimit(1) }
            }
            .foregroundStyle(DS.textMuted)
            .frame(height: Overview.header - Overview.gap, alignment: .leading)
            if spaces.isEmpty {
                Text(L.noAppsOnDisplay).dsCaption()
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Overview.gap), count: columns),
                          alignment: .leading, spacing: Overview.gap) {
                    ForEach(spaces, id: \.name) { space in
                        SpaceChip(model: model, state: state, space: space, display: display, selected: selected == space.name,
                                  boxTargeted: $targeted)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Overview.padding)
        .background(shape.fill(DS.muted))
        .overlay(shape.strokeBorder(targeted ? DS.text : DS.hairline, lineWidth: targeted ? 1.5 : 1))
        .onDrop(of: [.text], delegate: PanelDropDelegate(targeted: $targeted) { drag in
            PanelDrop.perform(drag, onChip: nil, display: display, model: model, state: state)
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(display.label)
        .accessibilityHint(L.keepOnDisplay)
    }
}

/// One workspace in the overview: number, up to two app icons and "+n", and its window behaviour. Click to
/// inspect its details; drag it onto another display to keep it there; drop an app icon on it to move that window here.
private struct SpaceChip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let space: Workspace
    let display: DisplayInfo
    let selected: Bool
    /// The display box's highlight, shown while a workspace is dragged over this chip.
    @Binding var boxTargeted: Bool
    @State private var hovering = false
    @State private var targeted = false

    static let height: CGFloat = 26
    static let minWidth: CGFloat = 78

    private var icons: [NSImage] {
        var seen: Set<Int32> = []
        return space.pids.filter { seen.insert($0).inserted }.compactMap { model.icons[$0] }
    }

    private var fill: Color {
        if space.focus { return DS.primary }
        return hovering || targeted ? DS.hover : DS.card
    }

    private var ring: Color {
        if selected || targeted { return DS.info }
        return space.visible && !space.focus ? DS.textMuted : DS.hairline
    }

    private var tooltip: String {
        ([L.workspace(space.name)] + (space.apps.isEmpty ? [] : [space.apps.joined(separator: ", ")])).joined(separator: " · ")
    }

    private var accessibilityText: String {
        var parts = [L.workspace(space.name)]
        if space.focus { parts.append(tr("Current workspace", "当前工作区")) }
        else if space.visible { parts.append(tr("Visible", "正在显示")) }
        return (parts + space.apps).joined(separator: ", ")
    }

    var body: some View {
        // Not a Button: a macOS Button keeps the mouse for itself, so a drag starting on it never begins.
        // A tap gesture leaves the drag to `workspaceDraggable`, as on the Workspaces page.
        let traits: AccessibilityTraits = selected ? [.isButton, .isSelected] : .isButton
        return label
        .onTapGesture(perform: pick)
        .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
        .workspaceDraggable(space.name)
        .onDrop(of: [.text], delegate: ChipDropDelegate(chip: space.name, targeted: $targeted, boxTargeted: $boxTargeted) { drag in
            PanelDrop.perform(drag, onChip: space.name, display: display, model: model, state: state)
        })
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(traits)
        .accessibilityAction(.default, pick)
        .id(space.name)
    }

    private var label: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let icons = icons
        let ink: Color = space.focus ? DS.onPrimary : space.apps.isEmpty ? DS.textFaint : DS.text
        let width: CGFloat = selected || targeted ? 2 : 1
        return HStack(spacing: 3) {
            Text(L.stripName(space.name)).font(DS.Font.number).foregroundStyle(ink).lineLimit(1)
            ForEach(Array(icons.prefix(2).enumerated()), id: \.offset) { _, icon in
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 14, height: 14)
            }
            if icons.count > 2 {
                Text("+\(icons.count - 2)").font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(space.focus ? DS.onPrimary : DS.textMuted)
            }
            Spacer(minLength: 0)
            ModeBadge(model: model, workspace: space.name, onPrimary: space.focus)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(ring, lineWidth: width))
        .contentShape(shape)
    }

    private func pick() {
        state.pick(space.name)
    }
}

/// A chip's drop target. A window dragged over it highlights the chip; a workspace highlights the display box,
/// because dropping it here keeps it on that display, as dropping it on the box would.
private struct ChipDropDelegate: DropDelegate {
    let chip: String
    @Binding var targeted: Bool
    @Binding var boxTargeted: Bool
    let perform: (PanelDrag?) -> Void

    private var workspaceDrag: Bool { PinAnchors.shared.dragging != nil }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text]) && PinAnchors.shared.dragging != chip
    }
    func dropEntered(info: DropInfo) {
        withDSAnimation(DS.Motion.quick) { if workspaceDrag { boxTargeted = true } else { targeted = true } }
    }
    func dropExited(info: DropInfo) {
        withDSAnimation(DS.Motion.quick) { targeted = false; boxTargeted = false }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        boxTargeted = false
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let perform = perform
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let drag = (object as? NSString).flatMap { PanelDrag(text: String($0)) }
            DispatchQueue.main.async { perform(drag) }
        }
        return true
    }
}

/// The window behaviour as one letter (自/布/手 or A/L/M). Filled when the workspace has its own behaviour
/// that differs from the default. Hidden with the separate AeroSpace app.
private struct ModeBadge: View {
    @ObservedObject var model: AppModel
    let workspace: String
    let onPrimary: Bool

    static func letter(_ mode: WindowMode) -> String {
        switch mode {
        case .automatic: return tr("A", "自")
        case .onDemand: return tr("L", "布")
        case .native: return tr("M", "手")
        }
    }

    var body: some View {
        if model.unified {
            // Keep layout shows a lock; a workspace whose windows stay where they are shows nothing.
            let keep = model.keepLayout(workspace)
            let own = model.storedKeepLayout(workspace).map { $0 != model.defaultKeepLayout } ?? false
            if keep || own {
                Image(systemName: keep ? "lock.fill" : "lock.open").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(own ? Color.white : onPrimary ? DS.onPrimary : DS.textMuted)
                    .frame(width: 17, height: 16)
                    .background(RoundedRectangle(cornerRadius: 3)
                        .fill(own ? DS.info : onPrimary ? Color.white.opacity(0.18) : DS.selected))
                    .help(L.keepLayoutTitle(keep) + (own ? tr(" · set for this workspace", " · 本工作区单独设置") : ""))
                    .accessibilityLabel(L.keepLayoutTitle(keep) + (own ? tr(", set for this workspace", "，本工作区单独设置") : ""))
            }
        } else if let mode = model.mode(of: workspace) {
            let own = model.storedMode(workspace).map { $0 != model.defaultMode } ?? false
            Text(Self.letter(mode)).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(own ? Color.white : onPrimary ? DS.onPrimary : DS.textMuted)
                .frame(width: 17, height: 16)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(own ? DS.info : onPrimary ? Color.white.opacity(0.18) : DS.selected))
                .help(mode.title + (own ? tr(" · set for this workspace", " · 本工作区单独设置") : ""))
                .accessibilityLabel(mode.title)
        }
    }
}

/// What a drop in the overview does. A display box and every chip on it are drop targets; the innermost one
/// gets the drop, so a chip must also take a workspace dropped on it, or a workspace let go over a chip would
/// be lost (the boxes are sized to their chips, so most of a box is chips).
enum PanelDrop: Equatable {
    /// Keep the workspace on the display the drop landed on (that display first).
    case keepOnDisplay(String)
    case moveWindow(UInt64, to: String)
    case ignore

    /// `chip` is the workspace chip the drop landed on, or nil for the display box around the chips.
    static func action(_ drag: PanelDrag?, onChip chip: String?) -> PanelDrop {
        switch (drag, chip) {
        case (.workspace(let name)?, let chip):
            return name == chip ? .ignore : .keepOnDisplay(name)
        case (.window(let id)?, let chip?):
            return .moveWindow(id, to: chip)
        case (.window?, nil), (nil, _):
            return .ignore
        }
    }

    /// Runs a drop on `display`: keeps a workspace there (asking first when a pin points to a display that is
    /// not connected) or moves a window to the chip's workspace.
    @MainActor
    static func perform(_ drag: PanelDrag?, onChip chip: String?, display: DisplayInfo, model: AppModel,
                        state: PanelState) {
        PinAnchors.shared.dragging = nil
        switch action(drag, onChip: chip) {
        case .keepOnDisplay(let name): model.requestPanelPin(name, display)
        case .moveWindow(let id, let workspace): state.perform(.moveWindowById(id, to: workspace))
        case .ignore: break
        }
    }
}

/// Accepts a dragged workspace name or window.
private struct PanelDropDelegate: DropDelegate {
    @Binding var targeted: Bool
    let perform: (PanelDrag?) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }
    func dropEntered(info: DropInfo) { withDSAnimation(DS.Motion.quick) { targeted = true } }
    func dropExited(info: DropInfo) { withDSAnimation(DS.Motion.quick) { targeted = false } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let perform = perform
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let drag = (object as? NSString).flatMap { PanelDrag(text: String($0)) }
            DispatchQueue.main.async { perform(drag) }
        }
        return true
    }
}

// MARK: - The selected workspace

/// The selected workspace: where it is, its window behaviour and layout, ⇆, and its windows.
private struct WorkspaceDetail: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let space: Workspace

    private var displayName: String { model.display(of: space.name)?.label ?? space.display }

    private var caption: String {
        if space.focus { return tr("This is the current workspace", "这是当前工作区") }
        if space.visible { return tr("Visible on this display", "正在这块屏上显示") }
        return tr("Not currently visible", "当前未显示")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L.workspace(space.name) + " · " + displayName).font(DS.Font.title).foregroundStyle(DS.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text(caption).dsCaption().lineLimit(2)
                }
                Spacer(minLength: DS.Space.s)
            }
            if model.unified {
                KeepLayoutSection(model: model, state: state, workspace: space.name)
            } else if model.integrated, let mode = model.mode(of: space.name) {
                ModeSection(model: model, state: state, workspace: space.name, mode: mode)
            }
            if space.focus, model.showsDesktopControls {
                DirectionToggle(model: model, state: state, workspace: space.name)
            }
            DSDivider()
            WindowList(model: model, state: state, space: space)
        }
    }
}

/// The three window behaviours, applied to this workspace at once; the follow line; and, for Arrange by
/// layout, the layouts (built-in, then custom, at most two rows, the last cell opens Layouts).
private struct ModeSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let workspace: String
    let mode: WindowMode

    static let columns = 5
    static let maxCells = 2 * columns

    /// The layouts the grid shows: built-in first, then custom ones, leaving the last cell for "Custom…".
    static func shown(_ layouts: [LayoutSpec]) -> [LayoutSpec] { Array(layouts.prefix(maxCells - 1)) }

    var body: some View {
        let stored = model.storedMode(workspace)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            DSSegmented(selection: Binding(get: { mode }, set: { InspectorView.setMode($0, workspace, model: model) }),
                        options: WindowMode.progressiveOrder.map { ($0, $0.title, "") })
            HStack(spacing: DS.Space.s) {
                Text(model.followLine(workspace)).font(DS.Font.caption)
                    .foregroundStyle(stored == nil ? DS.textMuted : DS.info).lineLimit(1)
                if stored != nil {
                    TextLink(L.useDefault) { model.useDefault(workspace) }
                }
                Spacer(minLength: DS.Space.xs)
                if mode != model.defaultMode {
                    TextLink(tr("Make it the default for all workspaces", "设为所有工作区的默认")) {
                        state.perform(.setDefaultMode(mode))
                    }
                }
            }
            if mode == .onDemand { layouts }
        }
    }

    private var layouts: some View {
        let modes = model.modes
        let preferred = modes?.preferredLayout(workspace)
        let chosen = preferred?.id
        let live = model.isRunning(workspace) && model.connection == .online
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: DS.Space.xs), count: Self.columns),
                         alignment: .leading, spacing: DS.Space.s) {
            ForEach(Self.shown(modes?.layouts ?? []), id: \.id) { spec in
                // Grid and Centered main are drawn in the workspace's direction, so ⇆ redraws them.
                LayoutThumb(kind: .spec(spec.with(stacked: modes?.layoutStacked(workspace) ?? false)),
                            chosen: chosen == spec.id,
                            showsTitle: true) {
                    if live {
                        state.perform(.windowMode(.applyLayout(spec.id), workspace: workspace))
                    } else {
                        model.setPreferredLayout(spec.id, workspace)
                    }
                }
            }
            Button { state.perform(.showWindow(.layouts)) } label: {
                VStack(spacing: DS.Space.xxs) {
                    Image(systemName: "plus.square.dashed").font(.system(size: 18)).foregroundStyle(DS.textMuted)
                        .frame(width: 44, height: 28)
                    Text(tr("Custom…", "自定义…")).font(DS.Font.caption).foregroundStyle(DS.textMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Make your own layouts in Settings › Layouts", "在设置 › 布局里自定义布局"))
        }
    }
}

/// Hover for Float and "Always put it here" (an app rule).
/// Drag a window row onto another workspace in the overview to move that window.
private struct WindowList: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let space: Workspace

    static let rowHeight: CGFloat = 36

    var body: some View {
        if space.windows.isEmpty {
            Text(tr("No windows. Select another workspace and drag a window row onto this workspace’s chip.",
                    "没有窗口。选中其他工作区，再把窗口行拖到上方这个工作区的格子上。"))
                .dsCaption().fixedSize(horizontal: false, vertical: true).padding(.vertical, DS.Space.xs)
        } else {
            // Only the rows scroll. Keep the workspace drop targets and the footer in place.
            let height = Self.rowHeight * min(CGFloat(space.windows.count), 5.5)
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(space.windows) { window in
                        WindowRow(model: model, state: state, window: window, workspace: space.name)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: Self.rowHeight, idealHeight: height, maxHeight: height)
            .layoutPriority(-1)
            .id(space.name)
        }
    }
}

/// Which window-list actions the Panel offers.
enum PanelWindowActions {
    /// Float works by window id in Auto-tile and Manual (and the separate app). Arrange by layout keeps its
    /// "left out" state per focused window, so floating there would focus the window first, and an
    /// on-focus-changed callback can then move the pointer. Nothing in the menu bar moves focus, so the Panel
    /// never offers it there, not even on the focused workspace; ⌥T floats the focused window instead.
    static func canFloat(mode: WindowMode?) -> Bool {
        switch mode {
        case .onDemand?: return false
        case .automatic?, .native?, nil: return true
        }
    }
}

private struct WindowRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let window: Workspace.WindowEntry
    let workspace: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: DS.Space.s) {
            rowLabel
                .contentShape(Rectangle())
                .onTapGesture(perform: pick)
                .onDrag {
                    PinAnchors.shared.dragging = nil
                    return NSItemProvider(object: PanelDrag.window(window.id).text as NSString)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, pick)
                .help(tr("Drag onto another workspace to move this window", "拖到别的工作区，把这个窗口移过去"))
            if hovering {
                if PanelWindowActions.canFloat(mode: model.mode(of: workspace)) {
                    small(tr("Float", "浮动"), help: tr("Float or tile this window", "让这个窗口浮动或回到平铺")) {
                        state.perform(.toggleWindowFloating(window.id, workspace: workspace))
                    }
                }
                if window.bundleId != nil {
                    small(tr("Always here", "以后都放这里"),
                          help: tr("Add an app rule: new \(window.app) windows open on workspace \(workspace)",
                                   "加一条应用规则：\(window.app) 的新窗口都放到工作区 \(workspace)")) {
                        model.ruleForWindow(window, workspace: workspace)
                    }
                }
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: WindowList.rowHeight)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control).fill(hovering ? DS.hover : .clear))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(window.title.isEmpty ? window.app : window.app + ", " + window.title)
    }

    private var rowLabel: some View {
        HStack(spacing: DS.Space.s) {
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(window.app).font(DS.Font.bodyStrong).foregroundStyle(DS.text).lineLimit(1)
                if !window.title.isEmpty && window.title != window.app {
                    Text(window.title).font(DS.Font.caption).foregroundStyle(DS.textMuted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: DS.Space.xs)
        }
    }

    private func pick() {
        state.pick(workspace)
    }

    @ViewBuilder
    private var icon: some View {
        Group {
            if let image = model.icons[window.pid] {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").foregroundStyle(DS.textMuted)
            }
        }
        .frame(width: 18, height: 18)

    }

    private func small(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(DS.Font.caption).foregroundStyle(DS.text)
                .padding(.horizontal, 6).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(DS.muted))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// "▯ Side by side ⇆": flips the focused workspace between side by side and stacked, like ⌥\\.
/// Auto-tile flips the root container; Arrange by layout swaps the workspace's layout for its other
/// direction (Columns ⇄ Rows, Main and stack ⇄ Main on top) and stores it like Next layout does, or flips
/// Grid and Centered main in place (stored as the workspace's layoutStacked). Maximize all, Cascade and
/// custom layouts have no direction and show the button dimmed. Manual workspaces have no direction. With the separate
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

    static func look(integrated: Bool, mode: WindowMode?, rootLayout: String?, layout: LayoutSpec?) -> Look {
        guard integrated else { return .shown(stacked: nil, enabled: true) }
        switch mode {
        case .automatic?:
            return .shown(stacked: rootLayout.map(LayoutSpec.isStacked), enabled: true)
        case .onDemand?:
            guard let layout else { return .hidden }
            return .shown(stacked: layout.isStackedVersion, enabled: layout.hasDirection)
        case .native?, nil:
            return .hidden
        }
    }

    private var look: Look {
        if model.unified { return unifiedLook }
        let mode = model.integrated ? model.mode(of: workspace) : nil
        let layout = mode == .onDemand ? model.modes?.preferredLayout(workspace) : nil
        return Self.look(integrated: model.integrated, mode: mode, rootLayout: model.focusedRootLayout, layout: layout)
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

    private var disabledHelp: String { L.layoutHasNoDirection }

    /// With the unified mode, the direction comes from the workspace's layout in both states; a free tree flips its
    /// root container, and Follow screen flips to the other direction of the display's main window layout.
    private var unifiedLook: Look {
        guard let modes = model.modes, let id = model.unifiedLayout(workspace) else { return .hidden }
        if id == WindowModeSettings.freeLayout {
            return model.keepLayout(workspace)
                ? .shown(stacked: model.focusedRootLayout.map(LayoutSpec.isStacked), enabled: true) : .hidden
        }
        if id == LayoutSpec.followScreen { return .shown(stacked: nil, enabled: true) }
        guard let layout = modes.layout(id)?.with(stacked: modes.layoutStacked(workspace)) else { return .hidden }
        return .shown(stacked: layout.isStackedVersion, enabled: layout.hasDirection)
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
