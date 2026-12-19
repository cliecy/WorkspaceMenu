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

struct SetupCard: View {
    @ObservedObject var model: AppModel
    @AppStorage(SetupProgress.pickedKey) private var picked = false
    @AppStorage(SetupProgress.triedKey) private var tried = false
    @State private var hoveredMode: WindowMode?
    /// The focused workspace when the card appeared; a different one later means the user switched.
    @State private var startFocus: String??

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
                     title: tr("Try it: click a number in the menu bar", "试一试：点击菜单栏中的编号"), caption: nil) {
                    EmptyView()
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
        .onAppear { startFocus = .some(model.focused?.name) }
        .onChange(of: model.focused?.name) { _, name in
            if let start = startFocus, name != nil, name != start { tried = true }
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
