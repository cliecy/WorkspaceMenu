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

    enum Step: Int, CaseIterable { case behaviour = 1, accessibility, switching }

    static func of(integrated: Bool, axTrusted: Bool, picked: Bool, tried: Bool, current: WindowMode? = nil) -> SetupProgress {
        SetupProgress(accessibility: !integrated || axTrusted, pickedDefault: !integrated || picked || current == .native,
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
        SetupProgress.of(integrated: model.integrated, axTrusted: model.axTrusted, picked: picked, tried: tried, current: model.defaultMode)
    }

    var body: some View {
        let progress = progress
        DSCard(header: tr("Set up WorkspaceMenu", "设置 WorkspaceMenu")) {
            Text(tr("\(progress.done) of 3 done", "已完成 \(progress.done)/3")).dsCaption()
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                step(.behaviour, done: progress.pickedDefault, title: tr("Choose how windows start", "选择起步方式"),
                     caption: model.integrated ? nil : L.needsBuiltInTiling) {
                    if model.integrated {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            Text(tr("Start with Manual for familiar macOS windows, a menu bar overview and shortcuts to switch. Try layouts or auto-tiling on any workspace later.",
                                    "从手动摆放开始，保留熟悉的 macOS 窗口体验，菜单栏一眼看全，用快捷键切换。随时可以让某个工作区按布局排列或自动平铺。"))
                                .dsCaption().fixedSize(horizontal: false, vertical: true)
                            DSSegmented(selection: Binding(get: { model.defaultMode }, set: { mode in
                                picked = true
                                model.perform(.setDefaultMode(mode))
                            }), options: WindowMode.progressiveOrder.map { ($0, $0.shortTitle, $0.symbol) },
                                        onHover: { hoveredMode = $0 })
                            .frame(maxWidth: 360)
                            Text((hoveredMode ?? model.defaultMode).summary).dsCaption()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                step(.accessibility, done: progress.accessibility, title: tr("Allow Accessibility", "允许辅助功能"),
                     caption: model.integrated ? nil : tr("Not needed with the separate AeroSpace app", "使用独立 AeroSpace 应用时不需要")) {
                    if model.integrated && !model.axTrusted {
                        Text(tr("Accessibility lets you switch workspaces. In Manual, granting access leaves existing windows in place.",
                                "辅助功能权限用于切换工作区。选择手动摆放时，授权不会重新排列已有窗口。"))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                        DSButton(L.openAccessibilitySettings) { model.perform(.openAccessibilitySettings) }
                    }
                }
                step(.switching, done: progress.triedSwitching,
                     title: tr("Try switching workspaces", "试一试：切换工作区"), caption: nil) {
                    if let target = switching.target(current: model.focused?.name, available: model.spaces.map(\.name)) {
                        DSButton(target == switching.start
                                 ? tr("Return to Workspace \(target)", "返回工作区 \(target)")
                                 : tr("Try Workspace \(target)", "试用工作区 \(target)")) {
                            model.perform(.select(target))
                        }
                        .disabled(model.connection != .online)
                    } else {
                        Text(tr("Switch with your shortcuts (⌥1–9 in the starter config) when another workspace is available.",
                                "有其他工作区可用时，用快捷键切换（初始配置为 ⌥1–9）。")).dsCaption()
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

    private func step<Content: View>(_ step: SetupProgress.Step, done: Bool, title: String, caption: String?,
                                     @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            ZStack {
                Circle().strokeBorder(done ? DS.ok : DS.input, lineWidth: 1)
                    .background(Circle().fill(done ? DS.statusTint(DS.ok) : .clear))
                if done {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(DS.ok)
                } else {
                    Text("\(step.rawValue)").font(.system(size: 10, weight: .semibold).monospacedDigit())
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
