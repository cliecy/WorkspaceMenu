import SwiftUI

extension AppModel {
    var showsFullscreenBar: Bool { !presentedFullscreen.isEmpty }
    var showsDesktopControls: Bool { focusedFullscreen == nil }

    /// A display-specific page must never silently collect onto another display.
    func collectionTargets(preferredScreen: Int?) -> [Workspace] {
        spaces.filter { desktop in
            (preferredScreen == nil || preferredScreen == desktop.screen) &&
                desktop.visible && desktopTarget(screen: desktop.screen) == desktop.name
        }
    }

    var fullscreenTip: String {
        let hints = GuidePage.KeyHints(bindings: config.config.bindings, shortcuts: hotkeys.shortcuts)
        let maximize = hints.label("fullscreen", tr("Maximize", "最大化"))
        return tr("macOS fullscreen uses a separate Space. For instant switching, use \(maximize) within a workspace.",
                  "系统原生全屏会占用独立空间。在工作区内使用「\(maximize)」即可无动画切换。")
    }
}

/// Only the expanded list requests window titles. Keep disclosure local to
/// each surface so opening the panel never exposes a previously expanded list.
struct FullscreenEscapeBar: View {
    @ObservedObject var model: AppModel
    var preferredScreen: Int?
    /// In the menu bar Panel there is no Go: it would switch to the fullscreen window's Space, and nothing in
    /// the menu bar switches. ⌘Tab, Mission Control or a trackpad swipe get there.
    var inPanel = false
    let perform: (AppAction) -> Void
    @State private var expanded = false

    private var heading: String {
        let count = model.presentedFullscreen.count
        return tr("\(count) in macOS Fullscreen", "\(count) 个系统原生全屏窗口")
    }

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                ViewThatFits(in: .horizontal) {
                    HStack { header; Spacer(minLength: DS.Space.m); destination }.fixedSize()
                    VStack(alignment: .leading, spacing: DS.Space.s) { header; destination }
                }
                if !inPanel || expanded { Text(model.fullscreenTip).dsCaption().fixedSize(horizontal: false, vertical: true) }
                if expanded {
                    ForEach(model.presentedFullscreen, id: \.windowId) { space in
                        DSDivider()
                        FullscreenWindowRow(model: model, space: space, buttons: Self.rowButtons(inPanel: inPanel), perform: perform)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(heading)
    }

    private var header: some View {
        HStack(spacing: DS.Space.s) {
            Text(heading)
                .font(DS.Font.bodyStrong)
            Spacer(minLength: 0)
            Button {
                withDSAnimation(DS.Motion.reveal) { expanded.toggle() }
            } label: {
                Label(expanded ? tr("Hide windows", "收起窗口") : tr("Show windows", "查看窗口"),
                      systemImage: expanded ? "chevron.up" : "chevron.down")
                    .font(DS.Font.caption)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var destination: some View {
        let targets = model.collectionTargets(preferredScreen: preferredScreen)
        if model.exitingAllFullscreen {
            HStack {
                ProgressView().controlSize(.small)
                Text(tr("Exiting fullscreen…", "正在退出全屏…")).dsCaption()
            }
        } else if let only = targets.first, targets.count == 1 {
            let title = tr("Exit all & bring to Workspace \(only.name)", "全部退出全屏并移至工作区 \(only.name)")
            DSButton(title, kind: .primary) {
                perform(.exitAllFullscreen(targetWorkspace: only.name))
            }.disabled(!model.connected).help(title)
        } else if targets.isEmpty {
            Text(tr("Select a visible desktop first.", "请先选择一个可见桌面。")).dsCaption()
        } else {
            // One button per visible desktop, never a menu.
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(tr("Exit all & bring to:", "全部退出全屏并移至：")).dsCaption()
                HStack(spacing: DS.Space.xs) {
                    ForEach(targets, id: \.name) { desktop in
                        DSButton(L.workspace(desktop.name)) {
                            perform(.exitAllFullscreen(targetWorkspace: desktop.name))
                        }
                        .help(L.workspace(desktop.name) + " · " + desktop.display)
                    }
                }
            }.disabled(!model.connected)
        }
    }
}

extension FullscreenEscapeBar {
    enum RowButton: Equatable { case go, exit }

    /// The buttons on one fullscreen window row. Exit fullscreen is an adjustment and stays everywhere; Go
    /// switches Spaces, so only the main window offers it.
    static func rowButtons(inPanel: Bool) -> [RowButton] { inPanel ? [.exit] : [.go, .exit] }
}

private struct FullscreenWindowRow: View {
    @ObservedObject var model: AppModel
    let space: FullscreenSpace
    let buttons: [FullscreenEscapeBar.RowButton]
    let perform: (AppAction) -> Void
    @State private var title = ""

    var body: some View {
        HStack(spacing: DS.Space.s) {
            if let icon = model.icons[space.pid] {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            }
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(verbatim: space.appName).dsBody().lineLimit(1)
                if !title.isEmpty { Text(verbatim: title).dsCaption().lineLimit(1).help(title) }
                Text(tr("From Workspace \(space.originWorkspace)", "来自工作区 \(space.originWorkspace)"))
                    .dsCaption().lineLimit(1)
            }
            Spacer(minLength: 0)
            if buttons.contains(.go) {
                DSButton(L.go, kind: .plain) { perform(.switchTo(.fullscreen(space.windowId))) }
            }
            if buttons.contains(.exit) {
                DSButton(tr("Exit fullscreen", "退出全屏")) { perform(.exitFullscreen(space.windowId)) }
                    .help(tr("macOS may bring the app to the front when it leaves fullscreen.",
                             "macOS 让窗口退出全屏时，可能会把那个应用带到前台。"))
            }
        }
        .disabled(!model.connected || model.exitingAllFullscreen)
        .task(id: space.windowId) {
            let loaded = await model.fullscreenTitle(space.windowId)
            if !Task.isCancelled { title = loaded.isEmpty ? space.title : loaded }
        }
    }
}
