import AppKit
import SwiftUI

/// Settings › Displays (§4.10): a map of the displays with drag-to-pin, the Any display tray, displays that
/// are not connected, arrangement warnings, and where each workspace opens.
struct DisplaysPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel

    static var title: String { Page.displays.title }
    static var symbol: String { Page.displays.symbol }
    static var searchKeywords: [String] {
        ["monitor", "display", "screen", "pin", "keep on", "fallback", "显示器", "屏幕", "固定", "备选"]
    }

    private static let mapAnchor = "displays.map"

    var body: some View {
        SettingsPageScroll {
            ForEach(model.health.arrangement, id: \.display) { warning in
                DSBanner(status: .warn, title: warning.message, caption: warning.advice,
                         primary: (L.openDisplaysSettings, { model.perform(.openDisplaysSettings) }))
            }
            ConfigLockBanner(model: model)
            if model.config.state == .missing {
                Text(tr("Your first change creates ~/.config/aerospace/aerospace.toml from the built-in defaults.",
                        "第一次更改时会以内置默认设置创建 ~/.config/aerospace/aerospace.toml。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            mapCard
            tableCard
        }
        .onAppear { model.health.checkDisplays() }
    }

    // MARK: Map

    private var connected: [DisplayInfo] { model.displays.filter(\.connected) }
    private var unplugged: [DisplayInfo] { model.displays.filter { !$0.connected } }

    private var mapCard: some View {
        DSCard(header: tr("Drag a workspace onto a display to keep it there", "把工作区拖到显示器上即可固定"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DisplayMap(displays: connected) { display in
                    displayCard(display)
                        .workspaceDropTarget(model: model, choice: display.choice, name: display.name, anchor: Self.mapAnchor)
                }
                .frame(height: 200)
                if !unplugged.isEmpty {
                    Text(L.notConnectedLabel).dsSection()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: DS.Space.gutter)],
                              alignment: .leading, spacing: DS.Space.gutter) {
                        ForEach(unplugged) { display in
                            displayCard(display)
                                .frame(height: 84)
                                .workspaceDropTarget(model: model, choice: display.choice, name: display.name,
                                                     anchor: Self.mapAnchor)
                        }
                    }
                }
                anyTray.anyDisplayDropTarget(model: model, anchor: Self.mapAnchor)
                if let request = model.pinRequest, PinAnchors.shared.owns(Self.mapAnchor, request) {
                    PinChoiceView(model: model, request: request)
                }
            }
            .settingsDisabled(model.configLockReason)
        }
    }

    private func displayCard(_ display: DisplayInfo) -> some View {
        let pinned = pinnedWorkspaces(display)
        let shape = RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: display.glyph).font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                Text(display.name).font(DS.Font.caption.weight(.medium)).foregroundStyle(DS.text)
                    .lineLimit(1).truncationMode(.middle)
            }
            .help(display.name)
            Text(display.connected ? (display.main ? L.mainDisplay : "") : L.notConnectedLabel).dsCaption().lineLimit(1)
            FlowPills(names: pinned, locked: true,
                      fallback: display.connected ? Dictionary(uniqueKeysWithValues: pinned.filter(model.isFallback)
                          .map { ($0, model.fallbackTooltip($0)) }) : [:])
            Spacer(minLength: 0)
        }
        .padding(DS.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shape.fill(display.connected ? DS.card : .clear))
        .overlay(shape.strokeBorder(DS.input, style: StrokeStyle(lineWidth: 1, dash: display.connected ? [] : [4, 3])))
        .contentShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(display.name)
    }

    private var anyTray: some View {
        let free = allWorkspaces.filter { model.pinnedPatterns($0).isEmpty }
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                Text(L.anyDisplay).font(DS.Font.caption.weight(.medium)).foregroundStyle(DS.text)
            }
            if free.isEmpty {
                Text(tr("Drop a workspace here to let it open on any display.", "把工作区拖到这里，即可让它在任意显示器上打开。"))
                    .dsCaption()
            } else {
                FlowPills(names: free, locked: false)
            }
        }
        .padding(DS.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.muted))
    }

    /// Every workspace the page can show: configured, pinned and running ones.
    private var allWorkspaces: [String] {
        var names = model.config.workspaces
        for name in model.spaces.map(\.name) where !names.contains(name) { names.append(name) }
        return names.sorted(by: WorkspaceConfig.workspaceOrder)
    }

    /// The workspaces kept on a display: for a connected display, those whose first connected entry points
    /// to it; for one that is not connected, those whose first choice it is (as on the Workspaces page).
    private func pinnedWorkspaces(_ display: DisplayInfo) -> [String] {
        if !display.connected { return model.kept(for: display) }
        return model.config.workspaces.filter { workspace in
            let patterns = model.pinnedPatterns(workspace)
            guard !patterns.isEmpty else { return false }
            return Self.effectiveDisplay(patterns, displays: connected)?.id == display.id
        }
    }

    /// The connected display a list of patterns resolves to: the first entry that matches one, as AeroSpace
    /// tries them in order. "secondary" picks the first display that is not the main one.
    static func effectiveDisplay(_ patterns: [String], displays: [DisplayInfo]) -> DisplayInfo? {
        for pattern in patterns {
            switch pattern {
            case "main":
                if let main = displays.first(where: \.main) { return main }
            case "secondary":
                if let other = displays.first(where: { !$0.main }) { return other }
            default:
                if let match = displays.first(where: { MonitorChoice.matches(pattern, $0.name) }) { return match }
            }
        }
        return nil
    }

    // MARK: Table

    private var tableCard: some View {
        DSCard(header: tr("Where each workspace opens", "各工作区的显示器"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if model.config.workspaces.isEmpty {
                    Text(tr("No workspaces yet.", "还没有工作区。")).dsCaption()
                }
                ForEach(Array(model.config.workspaces.enumerated()), id: \.element) { index, workspace in
                    if index > 0 { DSDivider() }
                    DisplayPicker(model: model, workspace: workspace, rowTitle: L.workspaceShort(workspace))
                }
                let pinned = model.config.workspaces.filter { !model.pinnedPatterns($0).isEmpty }
                Disclosure(id: "displays.matchRules", title: L.moreOptions) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        Text(tr("Match rules", "匹配规则")).dsSection()
                        if pinned.isEmpty { Text(L.none).dsCaption() }
                        ForEach(pinned, id: \.self) { workspace in
                            HStack(alignment: .top, spacing: DS.Space.l) {
                                Text(L.workspaceShort(workspace)).dsBody().frame(width: 110, alignment: .leading)
                                    .help(L.workspace(workspace))
                                PatternFields(model: model, workspace: workspace, showsCaption: false)
                            }
                        }
                        Text(tr("Display names are matched without regard to case; this is a regular expression.",
                                "按显示器名称匹配（不区分大小写），使用正则表达式。"))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, DS.Space.s)
            }
        }
    }
}

/// Connected displays drawn to scale in their physical arrangement.
private struct DisplayMap<Card: View>: View {
    let displays: [DisplayInfo]
    @ViewBuilder let card: (DisplayInfo) -> Card

    var body: some View {
        GeometryReader { proxy in
            let frames = displays.compactMap(\.frame)
            let union = frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }
            let scale = union.width > 0 && union.height > 0
                ? min(proxy.size.width / union.width, proxy.size.height / union.height) : 0
            let offsetX = (proxy.size.width - union.width * scale) / 2
            ZStack(alignment: .topLeading) {
                ForEach(displays) { display in
                    if let frame = display.frame {
                        let rect = CGRect(x: offsetX + (frame.minX - union.minX) * scale,
                                          y: (union.maxY - frame.maxY) * scale,
                                          width: frame.width * scale, height: frame.height * scale)
                            .insetBy(dx: DS.Space.gutter / 2, dy: DS.Space.gutter / 2)
                        card(display)
                            .frame(width: max(rect.width, 60), height: max(rect.height, 48))
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }
}

/// Compact workspace pills that wrap, each draggable to another display. Workspaces that are on a display
/// only because their first choice is not connected show an arrow instead of the lock.
private struct FlowPills: View {
    let names: [String]
    let locked: Bool
    /// Fallback workspaces with their tooltip.
    var fallback: [String: String] = [:]

    var body: some View {
        PillFlow(spacing: DS.Space.xs) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 2) {
                    if let note = fallback[name] {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 8)).foregroundStyle(DS.textMuted)
                            .accessibilityLabel(note)
                    } else if locked {
                        Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(DS.textMuted)
                    }
                    WorkspacePill(name: name, state: .occupied, compact: true)
                }
                .fixedSize()
                .workspaceDraggable(name)
                .help((fallback[name] ?? L.workspace(name)) + "\n" + L.dragToChange)
            }
        }
    }
}
