import AppKit
import SwiftUI

// The 24 pt status bar under the window (spec §4.4). Left to right: the feedback slot, the engine line, the
// usage line, the issue pill, the Stage Manager pill, Pause/Resume and the ⋯ menu.

struct StatusBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    @ObservedObject private var feedback: FeedbackCenter

    init(model: AppModel, state: WindowState) {
        self.model = model
        self.state = state
        _feedback = ObservedObject(wrappedValue: model.feedback)
    }

    /// The usage line is hidden when the window is narrower than this.
    static let usageMinWidth: CGFloat = 900

    /// A window-origin pin question that no card or picker shows: it goes in the status bar.
    private var unanchoredRequest: PinRequest? {
        guard let request = model.pinRequest, request.origin == .window, !PinAnchors.shared.isAnchored(request)
        else { return nil }
        return request
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let request = unanchoredRequest {
                PinChoiceView(model: model, request: request)
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.top, DS.Space.s)
                    .transition(.opacity)
            }
            HStack(spacing: DS.Space.m) {
                notice
                Spacer(minLength: DS.Space.m)
                engine
                if state.width >= Self.usageMinWidth {
                    Text("·").font(DS.Font.caption).foregroundStyle(DS.textMuted).accessibilityHidden(true)
                    Text(usage).font(DS.Font.caption).foregroundStyle(DS.textMuted).lineLimit(1)
                        .fixedSize()
                }
                if model.issueCount > 0 {
                    StatusPill(text: Self.issues(model.issueCount), symbol: "exclamationmark.triangle.fill",
                               status: .warn) {
                        model.perform(.showWindow(.health))
                    }
                    .help(Page.health.title)
                }
                if model.stageManagerReason != nil {
                    StatusPill(text: L.stageManagerOff, symbol: "rectangle.on.rectangle.slash", status: .info) {
                        model.perform(.showWindow(.general))
                    }
                    .help(model.stageManagerReason.map {
                        tr("Off while workspace \($0) tiles", "工作区 \($0) 平铺时已关闭")
                    } ?? L.stageManagerOff)
                }
                pause
                more
            }
            .padding(.leading, DS.Space.m)
            .padding(.trailing, DS.Space.xs)
            .frame(minHeight: DS.Height.statusBar)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.frame)
        .dsAnimation(DS.Motion.reveal, value: unanchoredRequest?.id)
    }

    // MARK: Parts

    @ViewBuilder
    private var notice: some View {
        if let message = feedback.current {
            // A long one gets a second line rather than the room of what stands beside it.
            InlineNotice(message: message)
                .frame(maxWidth: 640, alignment: .leading)
                .layoutPriority(1)
        }
    }

    private var engine: some View {
        HStack(spacing: DS.Space.s) {
            StatusDot(model.connection.status)
            // What the workspaces on screen do comes first; the engine line is the detail.
            Text(model.connection == .online && model.integrated ? model.liveStatus(stageManager: false)
                 : L.engineLine(model.engine, model.connection, keyMode: model.keyMode))
                .font(DS.Font.caption).foregroundStyle(DS.textMuted).lineLimit(1)
        }
        .fixedSize()
        .help(model.keyMode == "main" || model.keyMode.isEmpty
              ? L.engineLine(model.engine, model.connection, keyMode: model.keyMode)
              : L.keysExplanation(model.keyMode))
        .accessibilityElement(children: .combine)
    }

    var usage: String {
        let count = model.presentedFullscreen.count
        return L.usage(occupied: model.spaces.filter { !$0.apps.isEmpty }.count, total: model.spaces.count,
                displays: model.displays.filter(\.connected).count)
            + (count > 0 ? tr(" · \(count) in macOS Fullscreen", " · \(count) 个原生全屏") : "")
    }

    static func issues(_ count: Int) -> String { L.needsAttentionCount(count) }

    @ViewBuilder
    private var pause: some View {
        if model.connection == .online || model.connection == .paused {
            let paused = model.connection == .paused
            let title = paused ? L.resume(model.engine) : L.pause(model.engine)
            Button { model.perform(.togglePause) } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 9))
                    Text(title).font(DS.Font.caption)
                }
                .foregroundStyle(DS.textMuted)
                .padding(.horizontal, DS.Space.s)
                .frame(height: 20)
                .contentShape(Rectangle())
                .dsHoverFill(radius: DS.Radius.keyCap)
            }
            .buttonStyle(.plain)
            .help(paused ? title : L.pauseTooltip)
            .accessibilityLabel(title)
        }
    }

    private var more: some View {
        Menu {
            Button(L.reloadConfig) { model.perform(.reload) }
                .keyboardShortcut("r", modifiers: .command)
            Button(L.openConfigFile) { model.perform(.openConfigFile) }
            Button(L.showConfigInFinder) { model.perform(.revealConfigFile) }
            Button(tr("Quick guide & shortcuts…", "使用指南与快捷键…")) { model.perform(.showWindow(.guide)) }
            Button(L.shortcutsEllipsis) { model.perform(.showWindow(.shortcuts)) }
            Divider()
            UpdateMenuItems(model: model, perform: model.perform)
            Button(L.aboutWorkspaceMenu) { model.perform(.showWindow(.general)) }
            Button(L.quitWorkspaceMenu) { model.perform(.quit) }
                .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 24, height: 20)
        .help(tr("More", "更多"))
        .accessibilityLabel(tr("More", "更多"))
    }
}
