import AppKit
import SwiftUI

/// Settings › Menu bar (§4.8): a live preview on light and dark samples and what the strip shows. The strip
/// draws numbers only, and every number is the same width, so there is no width setting: when it does not fit
/// next to the notch it switches to its compact form by itself.
struct MenuBarPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel

    static var title: String { Page.menuBar.title }
    static var symbol: String { Page.menuBar.symbol }
    static var searchKeywords: [String] {
        ["strip", "numbers", "notch", "empty", "current", "menu bar", "status", "编号", "刘海", "空工作区",
         "当前工作区", "状态栏"]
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
                    DSToggleRow(title: tr("Show empty workspaces", "显示空工作区"),
                                isOn: Binding(get: { model.showEmpty }, set: { model.setShowEmpty($0) }))
                        .disabled(model.currentOnly)
                    DSToggleRow(title: L.currentWorkspaceOnly,
                                isOn: Binding(get: { model.currentOnly }, set: { model.setCurrentOnly($0) }))
                    Text(tr("Click a number to switch to it; click the logo for the panel. If the menu bar runs out of room, each display shows its current workspace and a dot for every other one with windows. The tooltip has the full name.",
                            "点数字切换到该工作区，点标志打开面板。菜单栏空间不够时，每块屏只显示当前工作区，其余有窗口的工作区各用一个圆点表示。完整名称见提示。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Preview

    private func sample(dark: Bool) -> some View {
        HStack {
            Spacer(minLength: 0)
            StripPreview(model: model, dark: dark)
                .fixedSize()
        }
        .padding(.horizontal, DS.Space.m)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
            .fill(Color(nsColor: DS.NS.rgb(dark ? 0x1F1F23 : 0xF5F5F5))))
        .dsHairline(radius: DS.Radius.control)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(dark ? tr("Dark menu bar preview", "深色菜单栏预览") : tr("Light menu bar preview", "浅色菜单栏预览"))
    }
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
        }
    }

    private func group(_ display: DisplayInfo) -> some View {
        let spaces = model.spaces(on: display).filter { space in
            if model.currentOnly { return space.visible || space.focus }
            return space.focus || space.visible || !space.apps.isEmpty || model.showEmpty
        }
        return HStack(spacing: 4) {
            Image(systemName: display.glyph).font(.system(size: 11)).foregroundStyle(ink.opacity(0.55))
            ForEach(spaces, id: \.name) { space in
                Button { model.perform(.switchTo(space.target)) } label: { pill(space) }
                    .buttonStyle(.plain)
                    .help(L.workspace(space.name))
                    .accessibilityLabel(L.workspace(space.name))
            }
        }
    }

    private func pill(_ space: Workspace) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let empty = space.apps.isEmpty && !space.focus && !space.visible
        return Text(L.stripName(space.name)).font(.system(size: 11, weight: .semibold).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.7)
        .foregroundStyle(space.focus ? paper : ink)
        .frame(width: MenuBarStrip.pillWidth, height: MenuBarStrip.pillHeight)
        .background(shape.fill(space.focus ? ink : .clear))
        .overlay(shape.strokeBorder(space.visible && !space.focus ? ink : .clear, lineWidth: 1))
        .opacity(empty ? 0.45 : 1)
        .contentShape(shape)
    }
}
