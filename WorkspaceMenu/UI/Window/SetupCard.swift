import AppKit
import SwiftUI

// The first-run setup card on the Workspaces page (spec §4.5). Its three steps tick themselves off as the
// user does them; Done hides it for good.

/// Which setup steps are done. Pure, so it can be tested.
struct SetupProgress: Equatable {
    var accessibility: Bool
    var pickedDefault: Bool
    var triedSwitching: Bool

    static let pickedKey = "workspaceMenu.setup.pickedDefault"
    static let triedKey = "workspaceMenu.setup.triedSwitching"

    /// Step 1 is done once permission is granted; the separate AeroSpace app does not need it. Step 2 is done
    /// once a default is picked; the separate app has no window behaviour, so there is nothing to pick.
    static func of(integrated: Bool, axTrusted: Bool, picked: Bool, tried: Bool) -> SetupProgress {
        SetupProgress(accessibility: !integrated || axTrusted, pickedDefault: !integrated || picked,
                      triedSwitching: tried)
    }

    var done: Int { [accessibility, pickedDefault, triedSwitching].filter { $0 }.count }
    var complete: Bool { done == 3 }
}

struct SetupSwitch {
    private(set) var start: String?

    mutating func observe(_ name: String?) -> Bool {
        guard let name else { return false }
        if start == nil { start = name }
        return name != start
    }

    func target(current: String?, available: [String]) -> String? {
        guard let start, let current else { return nil }
        if current != start { return available.contains(start) ? start : nil }
        if start != "2", available.contains("2") { return "2" }
        return available.first { $0 != start }
    }
}

struct SetupCard: View {
    @ObservedObject var model: AppModel
    @AppStorage(SetupProgress.pickedKey) private var picked = false
    @AppStorage(SetupProgress.triedKey) private var tried = false
    @State private var hoveredMode: WindowMode?
    /// The focused workspace when the card appeared; a different one later means the user switched.
    @State private var switching = SetupSwitch()

    private var progress: SetupProgress {
        SetupProgress.of(integrated: model.integrated, axTrusted: model.axTrusted, picked: picked, tried: tried)
    }

    var body: some View {
        let progress = progress
        DSCard(header: tr("Set up WorkspaceMenu", "设置 WorkspaceMenu")) {
            Text(tr("\(progress.done) of 3 done", "已完成 \(progress.done)/3")).dsCaption()
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                step(1, done: progress.accessibility, title: tr("Allow Accessibility", "允许辅助功能"),
                     caption: model.integrated ? nil : tr("Not needed with the separate AeroSpace app", "使用独立 AeroSpace 应用时不需要")) {
                    if model.integrated && !model.axTrusted {
                        Text(tr("Before granting access, you can choose Manual below to leave windows in place, or Arrange by layout to snap new windows without tiling existing ones.",
                                "授权前可在下方选择「手动摆放」保留窗口位置，或选择「按布局排列」吸附新窗口，已有窗口不会被强制平铺。"))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                        DSButton(L.openAccessibilitySettings) { model.perform(.openAccessibilitySettings) }
                    }
                }
                step(2, done: progress.pickedDefault, title: tr("Pick how windows behave by default", "选择默认的窗口行为"),
                     caption: model.integrated ? nil : L.needsBuiltInTiling) {
                    if model.integrated {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            DSSegmented(selection: Binding(get: { model.defaultMode }, set: { mode in
                                picked = true
                                model.perform(.setDefaultMode(mode))
                            }), options: WindowMode.allCases.map { ($0, $0.shortTitle, $0.symbol) },
                                        onHover: { hoveredMode = $0 })
                            .frame(maxWidth: 360)
                            Text((hoveredMode ?? model.defaultMode).summary).dsCaption()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                step(3, done: progress.triedSwitching,
                     title: tr("Try switching workspaces", "试一试：切换工作区"), caption: nil) {
                    if let target = switching.target(current: model.focused?.name, available: model.spaces.map(\.name)) {
                        DSButton(target == switching.start
                                 ? tr("Return to Workspace \(target)", "返回工作区 \(target)")
                                 : tr("Try Workspace \(target)", "试用工作区 \(target)")) {
                            model.perform(.select(target))
                        }
                        .disabled(model.connection != .online)
                    } else {
                        Text(tr("Switch from the menu bar when another workspace is available.",
                                "有其他工作区可用时，可从菜单栏切换。")).dsCaption()
                    }
                }
                DSDivider()
                HStack(spacing: DS.Space.m) {
                    Text(model.engine.title).dsCaption()
                    TextLink(L.changeEllipsis) { model.perform(.showWindow(.general)) }
                    Spacer(minLength: DS.Space.m)
                    DSButton(Page.guide.title, kind: .plain) { model.perform(.showWindow(.guide)) }
                    DSButton(L.done, kind: progress.complete ? .primary : .secondary) {
                        withDSAnimation(DS.Motion.reveal) { model.setOnboarded(true) }
                    }
                }
            }
        }
        .onChange(of: model.focused?.name, initial: true) { _, name in
            if switching.observe(name) { tried = true }
        }
    }

    private func step<Content: View>(_ number: Int, done: Bool, title: String, caption: String?,
                                     @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            ZStack {
                Circle().strokeBorder(done ? DS.ok : DS.input, lineWidth: 1)
                    .background(Circle().fill(done ? DS.statusTint(DS.ok) : .clear))
                if done {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(DS.ok)
                } else {
                    Text("\(number)").font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(DS.textMuted)
                }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(title).font(done ? DS.Font.body : DS.Font.bodyStrong)
                    .foregroundStyle(done ? DS.textMuted : DS.text)
                if let caption { Text(caption).dsCaption().fixedSize(horizontal: false, vertical: true) }
                content()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title + (done ? tr(", done", "，已完成") : ""))
    }
}
