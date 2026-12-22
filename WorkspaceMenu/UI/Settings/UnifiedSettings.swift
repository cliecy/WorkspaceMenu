import SwiftUI

// MARK: - Unified window mode in Settings

// With the unified window mode (hidden flag, UnifiedMode.swift), Settings › Window behaviour shows the actions that
// change every workspace at once instead of the three behaviours, and Settings › Layouts says which layouts can be
// kept. Each workspace's own switch and layout are in the panel and the Inspector. With the flag off nothing here
// is used.

extension L {
    static var canBeKept: String { tr("Can be kept", "可以保持") }
    static var turnOffKeepLayoutFirst: String {
        tr("Turn off Keep layout for the current workspace first", "请先关闭当前工作区的保持布局")
    }
    static var keepLayoutInAllWorkspaces: String { tr("Keep layout in all workspaces", "所有工作区保持布局") }
}

/// Settings › Window behaviour with the unified mode: Keep layout in every workspace at once, Restore previous,
/// and snapping while dragging.
struct AllWorkspacesCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let everywhere = model.keepLayoutEverywhere
        DSCard(header: tr("All workspaces", "所有工作区"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(tr("Each workspace has its own Keep layout switch and layout, in the panel. These change every workspace at once and stay that way; new workspaces start the same way. You can still change a single workspace afterwards.",
                        "每个工作区在面板里都有自己的「保持布局」开关和布局。这里的操作会一次改动所有工作区，并一直维持；新工作区也照此开始。之后仍可单独调整某个工作区。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DS.Space.s) {
                    DSButton(L.keepAll) { model.performForAll(.allKeepLayout(true)) }
                        .disabled(everywhere == true).help(L.keepAllHelp)
                    DSButton(L.keepNone) { model.performForAll(.allKeepLayout(false)) }
                        .disabled(everywhere == false).help(L.keepNoneHelp)
                    DSButton(L.restorePrevious) { model.performForAll(.restorePrevious) }
                        .disabled(!model.canRestorePrevious).help(L.restorePreviousHelp)
                }
                DSDivider()
                DSToggleRow(title: tr("Snap windows while dragging", "拖动窗口时自动吸附"),
                            caption: tr("Drag a window to a screen edge to snap into the workspace's layout, or hold ⌥ while dragging to pick any slot. Where the layout is kept, dropping a window on another swaps them.",
                                        "将窗口拖到屏幕边缘即可吸附到本工作区的布局槽位，拖动时按住 ⌥ 可选任意槽位。保持布局时，把窗口拖到另一个窗口上会交换两者。"),
                            isOn: Binding(get: { model.modes?.settings.dragSnap ?? true }, set: { model.setDragSnap($0) }))
            }
            .settingsDisabled(model.builtInLockReason)
        }
    }
}
