import AppKit
import SwiftUI

/// Settings › Menu bar (§4.8): a live preview on light and dark samples, how many app icons each workspace
/// shows, and which workspaces the strip shows. There is no width setting: when the strip does not fit next to
/// the notch it falls back to numbers only and then to its compact form by itself.
struct MenuBarPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    /// The count to go back to when icons are turned on again.
    @State private var lastIcons = 2

    static var title: String { Page.menuBar.title }
    static var symbol: String { Page.menuBar.symbol }
    static var searchKeywords: [String] {
        ["strip", "numbers", "icons", "app icons", "notch", "empty", "current", "menu bar", "status", "编号", "图标", "应用图标", "刘海", "空工作区",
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
            DSCard(header: tr("App icons", "应用图标")) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    DSToggleRow(title: tr("Show app icons next to each number", "在编号旁显示应用图标"),
                                isOn: Binding(get: { model.stripIcons > 0 },
                                              set: { model.setStripIcons($0 ? max(1, lastIcons) : 0) }))
                    if model.stripIcons > 0 {
                        DSSegmented(selection: Binding(get: { model.stripIcons }, set: { model.setStripIcons($0) }),
                                    options: [1, 2, 3].map { ($0, "\($0)", "") })
                    }
                    Text(tr("Each workspace with windows shows this many app icons, then +n for the rest. When the menu bar runs out of room it falls back to numbers only by itself.",
                            "每个有窗口的工作区显示这么多个应用图标，其余用 +n 表示。菜单栏空间不够时会自动退回只显示编号。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
            .onChange(of: model.stripIcons) { _, value in if value > 0 { lastIcons = value } }
            DSCard(header: tr("Show", "显示")) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    DSToggleRow(title: tr("Show empty workspaces", "显示空工作区"),
                                isOn: Binding(get: { model.showEmpty }, set: { model.setShowEmpty($0) }))
                        .disabled(model.currentOnly)
                    DSToggleRow(title: L.currentWorkspaceOnly,
                                isOn: Binding(get: { model.currentOnly }, set: { model.setCurrentOnly($0) }))
                    Text(tr("Clicking anywhere in the strip opens the panel on that display; clicking a workspace selects it there. Switch with your shortcuts or mouse buttons. If the menu bar runs out of room even for numbers only, each display shows its current workspace and a dot for every other one with windows. The tooltip has the full name.",
                            "单击菜单栏条任意位置都在那块屏上打开面板，单击工作区会在面板里选中它。切换工作区请用快捷键或鼠标侧键。连只显示编号也放不下时，每块屏只显示当前工作区，其余有窗口的工作区各用一个圆点表示。完整名称见提示。"))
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

/// The strip as the current options draw it, drawn by the menu bar's own code on fixed light or dark
/// appearances, always in its widest form. It is display only: a workspace shows its name on hover and a
/// click does nothing (`StripPreview.action(for:)` is always nil).
struct StripPreview: View {
    @ObservedObject var model: AppModel
    let dark: Bool

    var body: some View {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let strip = MenuBarStrip(content: MenuBarStrip.content(model), appearance: appearance, form: .full,
                                 icons: model.icons)
        Image(nsImage: strip.image)
            .frame(width: strip.width, height: MenuBarStrip.height)
            .overlay(alignment: .topLeading) {
                ForEach(Array(strip.targets.enumerated()), id: \.offset) { _, entry in
                    if case .workspace(let name) = entry.1 {
                        Color.clear.frame(width: entry.0.width, height: entry.0.height)
                            .contentShape(Rectangle())
                            .onTapGesture { if let action = Self.action(for: entry.1) { model.perform(action) } }
                            .help(L.workspace(name))
                            .accessibilityElement()
                            .accessibilityLabel(L.workspace(name))
                            .accessibilityAddTraits(.isStaticText)
                            .offset(x: entry.0.minX)
                    }
                }
            }
    }

    /// What clicking a preview target does: nothing. Nothing in the menu bar or its preview switches workspaces.
    static func action(for target: StripTarget) -> AppAction? { nil }
}
