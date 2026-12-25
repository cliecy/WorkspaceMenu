import AppKit
import SwiftUI

/// Settings › Menu bar (§4.8): a live preview on light and dark samples, how many app icons each workspace
/// shows, which workspaces the strip shows, and which one a click selects in the panel.
struct MenuBarPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    /// The count to go back to when icons are turned on again.
    @State private var lastIcons = 2

    static var title: String { Page.menuBar.title }
    static var symbol: String { Page.menuBar.symbol }
    static var searchKeywords: [String] {
        ["strip", "numbers", "icons", "app icons", "notch", "empty", "current", "menu bar", "status", "编号", "图标", "应用图标", "刘海", "空工作区",
         "当前工作区", "状态栏", "click", "select", "点击", "选中", "window pictures", "screen recording", "窗口画面", "录屏"]
    }

    var body: some View {
        SettingsPageScroll {
            DSCard(header: tr("Preview", "预览")) {
                VStack(alignment: .leading, spacing: DS.Space.gutter) {
                    sample(dark: false)
                    sample(dark: true)
                    if let tooWide = model.stripTooWide {
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                            StatusDot(.warn)
                            Text(tooWide).dsCaption().fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(L.stripPositionHint).dsCaption().fixedSize(horizontal: false, vertical: true)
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
                    Text(tr("Show up to this many icons per workspace. +n counts the other apps. Turn icons off for numbers only.",
                            "每个工作区最多显示所选数量的图标，其余应用用 +n 表示。关闭图标后只显示编号。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
            .onChange(of: model.stripIcons) { _, value in if value > 0 { lastIcons = value } }
            WindowPicturesCard(model: model, pictures: model.pictures)
            DSCard(header: tr("Show", "显示")) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    DSToggleRow(title: tr("Show empty workspaces", "显示空工作区"),
                                isOn: Binding(get: { model.showEmpty }, set: { model.setShowEmpty($0) }))
                        .disabled(model.currentOnly)
                    DSToggleRow(title: L.currentWorkspaceOnly,
                                isOn: Binding(get: { model.currentOnly }, set: { model.setCurrentOnly($0) }))
                }
            }
            DSCard(header: tr("Clicks", "点击")) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    DSPickerRow(title: L.stripSelectsTitle) {
                        DSSegmented(selection: Binding(get: { model.stripSelects }, set: { model.setStripSelects($0) }),
                                    options: StripSelects.allCases.map { ($0, $0.title, "") })
                    }
                    Text(tr("A click opens the panel on that display and never switches workspaces. Switch with your shortcuts or mouse buttons.",
                            "单击会在那块屏上打开面板，不会切换工作区。切换请用快捷键或鼠标侧键。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Preview

    private func sample(dark: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Spacer(minLength: 0)
                StripPreview(model: model, dark: dark).fixedSize()
            }
            ScrollView(.horizontal) {
                StripPreview(model: model, dark: dark).fixedSize()
            }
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

/// The Panel's window pictures: the switch, what it is for, and the permission when it is missing.
private struct WindowPicturesCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var pictures: WindowPictures

    var body: some View {
        DSCard(header: tr("Panel", "面板")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSToggleRow(title: L.showWindowPictures, caption: L.windowPicturesWhy,
                            isOn: Binding(get: { pictures.enabled }, set: { on in
                                if on { model.perform(.allowWindowPictures) } else { pictures.setEnabled(false) }
                            }))
                if pictures.status == .needsPermission {
                    TextLink(L.openScreenRecording) { model.perform(.allowWindowPictures) }
                }
            }
        }
    }
}

/// The strip as the current options draw it, drawn by the menu bar's own code on fixed light or dark
/// appearances, with the same icons as the menu bar. It is display only: a workspace shows its name on hover and a
/// click does nothing (`StripPreview.action(for:)` is always nil).
struct StripPreview: View {
    @ObservedObject var model: AppModel
    let dark: Bool

    var body: some View {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let strip = MenuBarStrip(content: MenuBarStrip.content(model), appearance: appearance, icons: model.icons)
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
