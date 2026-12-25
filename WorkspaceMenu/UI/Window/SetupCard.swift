import AppKit
import SwiftUI

// The first-run setup card on the Workspaces page (spec §4.5). Its three steps tick themselves off as the
// user does them. The Quick guide can reopen the checklist.

/// Which setup steps are done. Pure, so it can be tested.
struct SetupProgress: Equatable {
    var accessibility: Bool
    var pickedDefault: Bool
    var triedSwitching: Bool

    static let pickedKey = "workspaceMenu.setup.pickedDefault"
    static let triedKey = "workspaceMenu.setup.triedSwitching"

    enum Step: Int, CaseIterable { case behaviour = 1, accessibility, switching }

    /// The first step counts as done once the user picks, and also when they keep the preselected choice:
    /// Manual with the three behaviours, or the Keep layout switch with the unified mode, which always shows one.
    static func of(integrated: Bool, axTrusted: Bool, picked: Bool, tried: Bool, current: WindowMode? = nil,
                   unified: Bool = false) -> SetupProgress {
        SetupProgress(accessibility: !integrated || axTrusted,
                      pickedDefault: !integrated || picked || current == .native || unified,
                      triedSwitching: tried)
    }

    var done: Int { [accessibility, pickedDefault, triedSwitching].filter { $0 }.count }
    var complete: Bool { done == 3 }
    var dismissTitle: String { complete ? L.done : tr("Set up later", "稍后设置") }
}

struct SetupSwitch {
    private(set) var start: String?

    mutating func observe(_ name: String?) -> Bool {
        guard let name else { return false }
        if start == nil { start = name }
        return name != start
    }

    func target(current: String?, available: [String], keys: [String: String] = [:]) -> String? {
        guard let start, let current else { return nil }
        if current != start { return available.contains(start) ? start : nil }
        let alternatives = available.filter { $0 != start }
        let bound = alternatives.filter { keys[$0] != nil }
        let choices = bound.isEmpty ? alternatives : bound
        return choices.contains("2") ? "2" : choices.first
    }
}

struct SetupCard: View {
    @ObservedObject var model: AppModel
    @AppStorage(SetupProgress.pickedKey) private var picked = false
    @AppStorage(SetupProgress.triedKey) private var tried = false
    @State private var showModes = false
    @State private var hoveredMode: WindowMode?
    /// The focused workspace when the card appeared; a different one later means the user switched.
    @State private var switching = SetupSwitch()

    private var progress: SetupProgress {
        SetupProgress.of(integrated: model.integrated, axTrusted: model.axTrusted, picked: picked, tried: tried, current: model.defaultMode,
                         unified: model.unified)
    }

    var body: some View {
        let progress = progress
        DSCard(header: tr("Set up WorkspaceMenu", "设置 WorkspaceMenu")) {
            Text(tr("\(progress.done) of 3 done", "已完成 \(progress.done)/3")).dsCaption()
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                step(.behaviour, done: progress.pickedDefault, title: tr("Choose how windows start", "选择起步方式"),
                     caption: model.integrated ? nil : L.needsBuiltInTiling) {
                    if model.unified {
                        // The first-run question, as an action on all workspaces.
                        let keepAll = model.keepLayoutEverywhere != false
                        DSToggleRow(title: L.keepLayoutInAllWorkspaces,
                                    caption: keepAll
                                        ? tr("Once WorkspaceMenu may control windows, they tile into the layout right away. Turn this off to leave them where they are; you can turn it on for each workspace later.",
                                             "允许 WorkspaceMenu 控制窗口后，窗口会马上平铺进布局。关掉它，窗口就留在原处；之后可以按工作区单独打开。")
                                        : L.keepLayoutOffSummary,
                                    isOn: Binding(get: { keepAll }, set: {
                                        picked = true
                                        model.performForAll(.allKeepLayout($0))
                                    }))
                            .frame(maxWidth: 420)
                    } else if model.integrated {
                        if model.defaultMode == .native && !showModes {
                            Text(tr("Manual keeps your windows where you put them.",
                                    "已选手动摆放，窗口会留在你放的位置。")).dsCaption()
                            TextLink(tr("Change window behaviour", "更改窗口行为")) { showModes = true }
                        } else {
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
                step(.accessibility, done: progress.accessibility, title: tr("Allow \(L.permission)", "允许\(L.permission)"),
                     caption: model.integrated ? nil : tr("Not needed with the separate AeroSpace app", "使用独立 AeroSpace 应用时不需要")) {
                    if model.integrated && !model.axTrusted {
                        Text(model.accessProblem == .notAllowed
                             ? tr("Add WorkspaceMenu in System Settings to switch workspaces.",
                                  "在系统设置里添加 WorkspaceMenu，就能切换工作区。")
                             : L.accessSentence(model.accessProblem))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                        DSButton(model.accessFix.title, kind: .primary) { model.perform(model.accessFix.action) }
                    }
                }
                step(.switching, done: progress.triedSwitching,
                     title: tr("Try switching workspaces", "试一试：切换工作区"), caption: nil) {
                    let keys = WorkspaceKeys(app: model.availableShortcuts, bindings: model.config.config.bindings).go
                    if !progress.accessibility {
                        Text(tr("Try this after granting access.", "授权后就可以试了。")).dsCaption()
                    } else if model.connection != .online {
                        Text(tr("You can try this when connected and running.", "连接并恢复运行后就能练习切换。")).dsCaption()
                    } else if let target = switching.target(current: model.focused?.name, available: model.spaces.map(\.name), keys: keys) {
                        let returning = target == switching.start
                        if let key = keys[target] {
                            if !returning, let start = switching.start, let back = keys[start] {
                                Text(tr("Press \(key) for workspace \(target), then \(back) to come back.",
                                        "按 \(key) 切到工作区 \(target)，再按 \(back) 回来。")).dsBody()
                            } else {
                                Text(tr("Press \(key) to switch to workspace \(target).",
                                        "按 \(key) 切到工作区 \(target)。")).dsBody()
                            }
                        }
                        HStack(spacing: DS.Space.m) {
                            DSButton(returning
                                     ? tr("Return to Workspace \(target)", "返回工作区 \(target)")
                                     : tr("Try Workspace \(target)", "试用工作区 \(target)")) {
                                model.perform(.select(target))
                            }
                            if keys[target] == nil {
                                TextLink(tr("Set a shortcut", "设置快捷键")) { model.perform(.showWindow(.shortcuts)) }
                            }
                        }
                        if model.holdShortcutsWorks { Text(HoldShortcutsText.tip(model.holdModifier)).dsCaption() }
                    } else {
                        Text(tr("You can try switching when a second workspace is available.",
                                "有第二个工作区后，就可以练习切换。")).dsCaption()
                    }
                }
                if model.wallpaperClick.isOn {
                    DSToggleRow(title: L.wallpaperClick, caption: L.wallpaperClickCaption,
                                isOn: Binding(get: { model.wallpaperClick.isOn }, set: model.setWallpaperClick))
                        .frame(maxWidth: 420)
                }
                DSDivider()
                if !progress.complete {
                    Text(tr("You can resume setup from Quick guide → Open setup guide.",
                            "稍后可从「使用指南 → 打开新手引导」继续。")).dsCaption()
                }
                HStack(spacing: DS.Space.m) {
                    Text(model.engine.title).dsCaption()
                    TextLink(L.changeEllipsis) { model.perform(.showWindow(.general)) }
                    Spacer(minLength: DS.Space.m)
                    DSButton(Page.guide.title, kind: .plain) { model.perform(.showWindow(.guide)) }
                    DSButton(progress.dismissTitle, kind: progress.complete ? .primary : .secondary) {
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
