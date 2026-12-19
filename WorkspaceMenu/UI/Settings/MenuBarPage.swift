import AppKit
import SwiftUI

/// Settings › Menu bar (§4.8): a live preview on light and dark samples, what the strip shows, its maximum
/// width with the space actually used next to the notch, what clicking a workspace does, and how it works.
struct MenuBarPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    @State private var previewWidth: CGFloat = 0

    static var title: String { Page.menuBar.title }
    static var symbol: String { Page.menuBar.symbol }
    static var searchKeywords: [String] {
        ["fullscreen", "全屏", "strip", "icons", "numbers", "width", "notch", "empty",
         "click", "menu bar", "status", "图标", "编号", "宽度", "刘海", "空工作区",
         "点击", "状态栏", "space", "update", "空间", "更新"]
    }

    var body: some View {
        SettingsPageScroll {
            DSCard(header: tr("Preview", "预览")) {
                VStack(alignment: .leading, spacing: DS.Space.gutter) {
                    sample(dark: false)
                    sample(dark: true)
                }
            }
            DSCard(header: tr("Show", "显示")) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    DSSegmented(selection: Binding(get: { model.density }, set: { model.perform(.setDensity($0)) }),
                                options: Self.densities)
                    DSToggleRow(title: tr("Show empty workspaces", "显示空工作区"),
                                isOn: Binding(get: { model.showEmpty }, set: { model.setShowEmpty($0) }))
                    DSToggleRow(title: tr("Show macOS Fullscreen Spaces as workspaces", "将 macOS 原生全屏空间显示为工作区"),
                                caption: model.integrated
                                    ? tr("One entry per fullscreen window, including each side of Split View.", "每个全屏窗口单独显示，分屏浏览的两侧各占一项。")
                                    : tr("Separate AeroSpace keeps its own workspace list. Fullscreen entries require built-in tiling.", "独立 AeroSpace 保留原有工作区列表。全屏入口需要内置平铺。"),
                                isOn: $model.showFullscreenSpaces)
                        .settingsDisabled(model.builtInLockReason)
                    DSToggleRow(title: tr("Show window behaviour", "显示窗口行为标签"),
                                caption: model.integrated ? nil : tr("Only with built-in tiling", "仅适用于内置平铺"),
                                isOn: Binding(get: { model.showModeTag }, set: { model.setShowModeTag($0) }))
                        .settingsDisabled(model.builtInLockReason)
                }
            }
            DSCard(header: tr("Maximum width", "最大宽度")) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    DSSegmented(selection: Binding(get: { model.width }, set: { model.perform(.setWidth($0)) }),
                                options: Self.widths)
                        .frame(maxWidth: 360)
                    Text(tr("If space runs out, app icons go first, then empty workspaces; at the end each display shows its current workspace and a count of the rest. Names show up to 8 characters; the tooltip has the full name.",
                            "空间不足时依次隐藏应用图标和空工作区，最后每台显示器只显示当前工作区和其余数量。名称最多显示 8 个字符，完整名称见提示。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                    if let readout { Text(readout).font(DS.Font.caption.weight(.medium)).foregroundStyle(DS.text) }
                }
            }
            DSCard(header: tr("Clicking a workspace", "点击工作区时")) {
                DSSegmented(selection: Binding(get: { model.numberClick }, set: { model.setNumberClick($0) }),
                            options: [(.switchWorkspace, tr("Switches to it", "切换到该工作区"), ""),
                                      (.openPanel, tr("Opens the panel", "打开面板"), "")])
                    .frame(maxWidth: 420)
            }
            DSCard(header: tr("How it works", "用法")) {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    howTo("cursorarrow.click", tr("The click setting applies to workspace numbers and fullscreen icons.", "点击设置同时适用于工作区编号和全屏图标。"))
                    howTo("contextualmenu.and.cursorarrow", tr("Click the logo or right-click anywhere on the strip to open the panel.", "点击标志或右键点击菜单栏条目打开面板。"))
                    howTo("hand.draw", tr("Hold ⌘ and drag to move the item in the menu bar.", "按住 ⌘ 拖动可移动它在菜单栏中的位置。"))
                    howTo("computermouse", tr("In Shortcuts, choose whether side buttons also cycle fullscreen windows on the display under the pointer.",
                                              "在快捷键设置中，可选择让侧键循环切换指针所在屏幕的全屏窗口。"))
                }
            }
        }
    }

    static var densities: [(Density, String, String)] {
        [(.full, tr("Numbers and app icons", "编号和应用图标"), ""), (.numbers, tr("Numbers", "仅编号"), ""),
         (.current, tr("Current workspace only", "仅当前工作区"), "")]
    }

    static var widths: [(Int, String, String)] {
        [(240, tr("Narrow", "窄"), ""), (340, tr("Medium", "中"), ""), (460, tr("Wide", "宽"), "")]
    }

    private func howTo(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
            Image(systemName: symbol).font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted).frame(width: 18)
            Text(text).dsBody().fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Preview

    private func sample(dark: Bool) -> some View {
        HStack {
            Spacer(minLength: 0)
            StripPreview(model: model, dark: dark)
                .fixedSize()
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: StripWidthKey.self, value: proxy.size.width)
                })
        }
        .padding(.horizontal, DS.Space.m)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
            .fill(Color(nsColor: DS.NS.rgb(dark ? 0x1F1F23 : 0xF5F5F5))))
        .dsHairline(radius: DS.Radius.control)
        .clipped()
        .onPreferenceChange(StripWidthKey.self) { previewWidth = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(dark ? tr("Dark menu bar preview", "深色菜单栏预览") : tr("Light menu bar preview", "浅色菜单栏预览"))
    }

    /// "Using 312 pt next to the notch", on a Mac whose display has a notch.
    private var readout: String? {
        guard let notch = Self.notchSpace() else { return nil }
        let budget = min(CGFloat(model.width), notch)
        let used = Int(min(previewWidth, budget).rounded())
        return tr("Using \(used) pt next to the notch", "刘海旁可用 \(used) pt")
    }

    /// The width the menu bar leaves right of the notch, less room for other status items, or nil without
    /// a notch.
    static func notchSpace(_ screens: [NSScreen] = NSScreen.screens) -> CGFloat? {
        screens.lazy.compactMap { $0.auxiliaryTopRightArea?.width }.first.map { max(0, $0 - 160) }
    }
}

private struct StripWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The strip as the current options draw it, in fixed light or dark colours. The pills switch workspaces.
private struct StripPreview: View {
    @ObservedObject var model: AppModel
    let dark: Bool

    private var ink: Color { dark ? Color.white.opacity(0.88) : Color.black.opacity(0.85) }
    private var paper: Color { Color(nsColor: DS.NS.rgb(dark ? 0x1F1F23 : 0xF5F5F5)) }

    var body: some View {
        let groups = model.displays.filter(\.connected)
        HStack(spacing: 6) {
            Image(systemName: "paperplane.fill").font(.system(size: 13)).foregroundStyle(ink).frame(width: 22)
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, display in
                if index > 0 { Rectangle().fill(ink.opacity(0.25)).frame(width: 1, height: 12).padding(.horizontal, 6) }
                group(display)
            }
            if model.integrated, model.showModeTag, let focused = model.focused, let mode = model.mode(of: focused.name) {
                HStack(spacing: 3) {
                    Image(systemName: mode.symbol).font(.system(size: 10))
                    Text(mode.shortTitle).font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .overlay(Capsule().strokeBorder(ink.opacity(0.4), lineWidth: 1))
            }
        }
    }

    private func group(_ display: DisplayInfo) -> some View {
        let spaces = model.entries(on: display).filter { space in
            switch model.density {
            case .current: return space.visible || space.focus
            case .full, .numbers: return space.focus || space.visible || !space.apps.isEmpty || model.showEmpty
            }
        }
        return HStack(spacing: 4) {
            Image(systemName: display.glyph).font(.system(size: 11)).foregroundStyle(ink.opacity(0.55))
            ForEach(spaces, id: \.target) { space in
                Button { model.perform(.switchTo(space.target)) } label: { pill(space) }
                    .buttonStyle(.plain)
                    .help(space.entryLabel)
                    .accessibilityLabel(space.entryLabel)
            }
        }
    }

    private func pill(_ space: Workspace) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let empty = space.apps.isEmpty && !space.focus && !space.visible
        return HStack(spacing: 3) {
            if space.isFullscreenSpace {
                Image(systemName: FullscreenSpace.symbol).font(.system(size: 11))
            } else {
                Text(L.shortName(space.name)).font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
            if model.density == .full {
                let icons = space.pids.compactMap { model.icons[$0] }
                ForEach(Array(icons.prefix(3).enumerated()), id: \.offset) { _, icon in
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 14, height: 14)
                }
                if space.pids.count > 3 { Text("+\(space.pids.count - 3)").font(.system(size: 9, weight: .medium)) }
            }
        }
        .foregroundStyle(space.focus ? paper : ink)
        .padding(.horizontal, 5)
        .frame(minWidth: 18, minHeight: 18, maxHeight: 18)
        .background(shape.fill(space.focus ? ink : .clear))
        .overlay(shape.strokeBorder(space.visible && !space.focus ? ink : .clear, lineWidth: 1))
        .opacity(empty ? 0.45 : 1)
        .contentShape(shape)
    }
}
