import AppKit
import SwiftUI

// The Inspector (spec §4.6): everything about one workspace, running or not. Window behaviour and Layout are
// saved by WorkspaceMenu; Display is saved in aerospace.toml and works with both engines. An explicit pick is
// stored explicitly, even when it equals the default [R3].

struct InspectorView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let workspace: String
    @State private var hoveredMode: WindowMode?
    @State private var hoveredLayout: String?
    @State private var actionsHovered = false

    private var space: Workspace? { model.spaces.first { $0.name == workspace } }

    /// True when a change can act on the workspace's windows now: it is running and the engine is online.
    private var live: Bool { space != nil && model.connection == .online }

    // MARK: Edits shared with the context menu

    /// Picks a window behaviour for a workspace and stores it explicitly. A running workspace changes now; one
    /// that is not running uses it when the user goes to it.
    static func setMode(_ mode: WindowMode, _ workspace: String, model: AppModel) {
        if model.isRunning(workspace) && model.connection == .online {
            model.perform(.windowMode(.setMode(mode), workspace: workspace))
        } else {
            model.setOverride(mode, workspace)
        }
    }

    /// The Inspector's header caption (§4.6).
    static func caption(_ space: Workspace?, display: String?) -> String {
        guard let space else { return L.notRunningCaption }
        let name = display ?? space.display
        if space.focus || space.visible { return L.onDisplay(name, focused: space.focus) }
        return tr("On \(name)", "在 \(L.zhName(name))上")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            DSDivider()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    apps
                    if model.integrated {
                        behaviour
                        layout
                    } else {
                        companion
                    }
                    display
                    DSDivider()
                    reset
                }
                .padding(DS.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.card))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .dsHairline(radius: DS.Radius.card)
        .onChange(of: workspace) { _, _ in
            hoveredMode = nil
            hoveredLayout = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.workspace(workspace))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L.workspace(workspace)).font(DS.Font.title).foregroundStyle(DS.text)
                    .lineLimit(1).truncationMode(.middle)
                    .help(L.workspace(workspace))
                    .accessibilityAddTraits(.isHeader)
                let shownOn = model.display(of: workspace)
                Text(Self.caption(space, display: shownOn?.label)).dsCaption()
                    .lineLimit(1).truncationMode(.middle)
                    .help(Self.caption(space, display: shownOn?.name))
            }
            Spacer(minLength: DS.Space.s)
            DSButton(L.go, kind: .primary, shortcut: "↩") { model.perform(.select(workspace)) }
                .help(L.goToWorkspace(workspace))
            DSIconButton(symbol: "xmark", help: tr("Close inspector", "关闭检查器")) {
                withDSAnimation(DS.Motion.reveal) { model.selection = nil }
            }
        }
        .padding(.horizontal, DS.Space.l)
        .frame(minHeight: 52)
    }

    // MARK: Apps

    private var apps: some View {
        DSSection(tr("Apps", "应用")) {
            if let space, !space.apps.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(Array(zip(space.apps, space.pids).enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: DS.Space.m) {
                            if let icon = model.icons[entry.1] {
                                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                            } else {
                                Image(systemName: "app").font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted)
                                    .frame(width: 16, height: 16).accessibilityHidden(true)
                            }
                            Text(entry.0).dsBody().lineLimit(1).truncationMode(.tail)
                        }
                        .frame(height: 24)
                    }
                }
            } else {
                Text(L.noAppsYet).dsCaption().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Window behaviour

    private var behaviour: some View {
        let mode = model.mode(of: workspace) ?? model.defaultMode
        let stored = model.storedMode(workspace)
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                Text(L.windowBehaviour).dsSection()
                Spacer(minLength: DS.Space.s)
                StorageBadge.app
            }
            DSSegmented(selection: Binding(get: { mode }, set: { Self.setMode($0, workspace, model: model) }),
                        options: WindowMode.allCases.map { ($0, $0.shortTitle, $0.symbol) },
                        onHover: { hoveredMode = $0 })
            Text((hoveredMode ?? mode).summary).dsCaption().fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DS.Space.s) {
                Text(model.followLine(workspace)).dsCaption()
                if stored == nil {
                    TextLink(L.changeDefault) { state.navigate(model, to: .behaviour) }
                } else {
                    TextLink(L.useDefault) { model.useDefault(workspace) }
                }
            }
        }
    }

    // MARK: Layout

    @ViewBuilder
    private var layout: some View {
        let mode = model.mode(of: workspace) ?? model.defaultMode
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                Text(mode == .automatic ? L.shape : L.layout).dsSection()
                Spacer(minLength: DS.Space.s)
                StorageBadge.app
            }
            switch mode {
            case .automatic:
                let tiling = model.modes?.settings.tiling(for: workspace)
                PillFlow(spacing: DS.Space.s) {
                    ForEach(LayoutSpec.tiling, id: \.self) { id in
                        LayoutThumb(kind: .tiling(id), chosen: tiling == id,
                                    onHover: { hoveredLayout = $0 ? LayoutSpec.tilingTitle(id) : nil }) {
                            if live {
                                model.perform(.windowMode(.applyLayout(id), workspace: workspace))
                            } else {
                                model.setPreferredTiling(id, workspace)
                            }
                        }
                    }
                    Chip(title: L.configDefault, chosen: tiling == nil) { model.setPreferredTiling(nil, workspace) }
                }
                Text(hoveredLayout ?? (live ? (tiling == nil ? L.usingConfigShape : L.clickLayoutToArrange) : L.usedWhenYouGo))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            case .onDemand:
                let modes = model.modes
                let stored = modes?.settings.workspaces[workspace]?.layout
                let chosen = stored ?? modes?.settings.defaultLayout
                let defaultTitle = modes.flatMap { $0.layout($0.settings.defaultLayout)?.title } ?? LayoutSpec.builtIn[0].title
                PillFlow(spacing: DS.Space.s) {
                    ForEach(modes?.layouts ?? [], id: \.id) { spec in
                        LayoutThumb(kind: .spec(spec), chosen: stored != nil && chosen == spec.id,
                                    onHover: { hoveredLayout = $0 ? spec.title : nil }) {
                            if live {
                                model.perform(.windowMode(.applyLayout(spec.id), workspace: workspace))
                            } else {
                                model.setPreferredLayout(spec.id, workspace)
                            }
                        }
                    }
                    Chip(title: L.defaultLayoutChip(defaultTitle), chosen: stored == nil) {
                        model.setPreferredLayout(nil, workspace)
                    }
                }
                Text(hoveredLayout ?? (live ? L.clickLayoutToArrange : L.usedWhenYouGo))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                DSToggleRow(title: tr("Auto-snap new windows", "新窗口自动按布局吸附"),
                            isOn: Binding(get: { modes?.settings.autoSnap(for: workspace) ?? true },
                                          set: { model.setAutoSnap($0, for: workspace) }))
            case .native:
                Text(L.manualNeverArranged).dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            if live && mode != .native {
                actions(mode)
            }
        }
    }

    /// Previous, Next and (Arrange by layout only) Arrange now, as in the Panel.
    private func actions(_ mode: WindowMode) -> some View {
        PillFlow(spacing: DS.Space.s) {
            actionButton(L.previousLayout, symbol: "chevron.left", .previousLayout)
            actionButton(L.nextLayout, symbol: "chevron.right", .nextLayout)
            if mode == .onDemand {
                actionButton(L.arrangeNow, symbol: "wand.and.rays", .applyLayout(nil))
            }
        }
        .padding(.top, DS.Space.xs)
        .onHover { actionsHovered = $0 }
    }

    private func actionButton(_ title: String, symbol: String, _ action: ModeAction) -> some View {
        let display = model.effectiveShortcutDisplay(for: action)
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            DSButton(title, symbol: symbol, shortcut: display) {
                model.perform(.windowMode(action, workspace: workspace))
            }
            if display == nil {
                SetShortcutLink(key: action.key).environment(\.dsRowHovered, actionsHovered)
            }
        }
    }

    // MARK: Separate AeroSpace app

    private var companion: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(L.windowBehaviour).dsSection()
            HStack(alignment: .top, spacing: DS.Space.m) {
                Text(L.needsBuiltInTiling).dsCaption().fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Space.s)
                DSButton(L.switchEllipsis) { state.navigate(model, to: .general) }
            }
        }
    }

    // MARK: Display

    private var display: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                Text(L.keepOnDisplay).dsSection()
                Spacer(minLength: DS.Space.s)
                StorageBadge.config
            }
            DisplayPicker(model: model, workspace: workspace)
        }
    }

    // MARK: Reset

    @ViewBuilder
    private var reset: some View {
        if state.resetRequest == workspace {
            // Asked from a context menu: the confirmation is already open. Nothing is the default.
            InlineChoice(title: L.resetWorkspace(workspace), caption: L.resetExplanation,
                         options: [ChoiceOption(title: L.resetWorkspace(workspace), role: .destructive) {
                             state.resetRequest = nil
                             model.reset(workspace)
                         }],
                         defaultIndex: -1) { state.resetRequest = nil }
        } else {
            InlineConfirm(L.resetWorkspace(workspace), confirmTitle: L.resetWorkspace(workspace),
                          explanation: L.resetExplanation) {
                model.reset(workspace)
            }
        }
    }
}

// MARK: - Small controls

/// A quiet text link, for follow lines.
struct TextLink: View {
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
        .help(title)
        .accessibilityLabel(title)
    }
}


extension FullscreenSpace {
    static var symbol: String { "arrow.up.left.and.arrow.down.right" }
    static var exitTitle: String { tr("Exit fullscreen", "退出全屏") }
    var label: String { tr("\(appName) · Fullscreen Space", "\(appName) · 原生全屏空间") }
    var originLabel: String {
        tr("Returns to Workspace \(originWorkspace) on exit", "退出后返回工作区 \(originWorkspace)")
    }
}

struct FullscreenLabel: View {
    @ObservedObject var model: AppModel
    let space: FullscreenSpace
    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: FullscreenSpace.symbol).foregroundStyle(space.focused ? DS.text : DS.textMuted)
            if let icon = model.icons[space.pid] {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            }
            Text(verbatim: space.appName).dsBody().lineLimit(1)
            if space.focused { Text(L.focusedTag).dsCaption() }
            else if space.visible { Image(systemName: "eye").foregroundStyle(DS.textMuted) }
        }
        .help(space.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(space.label + (space.focused ? ", " + L.focusedTag : ""))
    }
}

/// Both the Inspector and Panel resolve the title only while the card is mounted.
struct FullscreenCard: View {
    @ObservedObject var model: AppModel
    let space: FullscreenSpace
    var inspector = false
    let perform: (AppAction) -> Void
    @State private var title = ""

    var body: some View {
        DSCard(header: tr("macOS Fullscreen Space", "macOS 原生全屏空间")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                FullscreenLabel(model: model, space: space)
                if !title.isEmpty { Text(verbatim: title).dsCaption().lineLimit(3).textSelection(.enabled) }
                if inspector, let display = model.displays.first(where: { $0.screen == space.screen }) {
                    Label(display.name, systemImage: display.glyph).font(DS.Font.caption)
                }
                Text(space.originLabel).dsCaption()
                HStack {
                    if inspector {
                        DSButton(L.go, kind: .primary) { perform(.switchTo(.fullscreen(space.windowId))) }
                    }
                    DSButton(FullscreenSpace.exitTitle) { perform(.exitFullscreen(space.windowId)) }
                }
                .disabled(!model.connected)
            }
        }
        .task(id: space.windowId) {
            title = space.title
            let loaded = await model.fullscreenTitle(space.windowId)
            if !Task.isCancelled && !loaded.isEmpty { title = loaded }
        }
    }
}

extension Workspace {
    var entryLabel: String {
        if case .fullscreen(let full) = kind { return full.label }
        return L.workspace(name)
    }
}
