import AppKit
import SwiftUI

/// Settings › Health (§4.14): every check with a status, a detail, at most one fix, a quieter link and a
/// Details disclosure. Refreshes on appear and with "Check again". A row selected from elsewhere, for
/// example the Panel's Details, is highlighted and scrolled to.
struct HealthPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel

    static var title: String { Page.health.title }
    static var symbol: String { Page.health.symbol }
    static var searchKeywords: [String] {
        ["diagnostics", "problem", "accessibility", "permission", "mouse", "side buttons", "trackpad", "gestures", "触控板", "手势", "config",
         "arrangement", "status", "诊断", "问题", "辅助功能", "权限", "鼠标", "侧键", "配置", "排列", "状态"]
    }

    /// The row selected from elsewhere, by its id or id prefix ("config", "arrangement", "device.").
    private var selectedCheck: String? {
        guard model.page == .health, let selection = model.selection, !selection.isEmpty else { return nil }
        return selection
    }

    private func isSelected(_ check: HealthCheck) -> Bool {
        guard let selected = selectedCheck else { return false }
        return check.id == selected || check.id.hasPrefix(selected + ".")
    }

    var body: some View {
        let checks = model.health.checks(model.healthContext())
        SettingsPageScroll { proxy in
            HStack(spacing: DS.Space.m) {
                let issues = checks.filter(\.status.isIssue).count
                Text(issues == 0 ? tr("Everything looks good.", "一切正常。")
                     : issues == 1 ? tr("1 thing needs attention.", "有 1 项需要处理。")
                     : tr("\(issues) things need attention.", "有 \(issues) 项需要处理。"))
                    .dsBody()
                Spacer(minLength: DS.Space.m)
                if model.health.refreshing {
                    ProgressView().controlSize(.small).accessibilityLabel(tr("Checking…", "正在检查…"))
                }
                DSButton(tr("Copy diagnostic report", "复制诊断报告"), symbol: "doc.on.doc", action: copyReport)
                    .help(tr("Includes display geometry and health status. Omits names, paths and config contents.",
                             "包含显示器布局和健康状态，省略名称、路径和配置内容。"))
                DSButton(tr("Check again", "重新检查"), symbol: "arrow.clockwise", action: refresh)
                    .disabled(model.health.refreshing)
            }
            DSCard(padding: DS.Space.m) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                        if index > 0 { DSDivider().padding(.vertical, DS.Space.xs) }
                        HealthRow(model: model, check: check, selected: isSelected(check)).id(check.id)
                    }
                }
            }
            .onAppear {
                refresh()
                if let id = checks.first(where: isSelected)?.id {
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func copyReport() {
        #if arch(arm64)
        let architecture = "arm64"
        #elseif arch(x86_64)
        let architecture = "x86_64"
        #else
        let architecture = "unknown"
        #endif
        let context = model.healthContext()
        let bundle = Bundle.main
        let text = HealthModel.diagnosticReport(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            macOS: ProcessInfo.processInfo.operatingSystemVersionString, architecture: architecture,
            context: context, connection: model.connection, settings: model.modes?.settings ?? WindowModeSettings(),
            displays: model.screens().map(\.frame), checks: model.health.checks(context))
        if RealMac.isLeftAlone { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) {
            model.feedback.post(tr("Diagnostic report copied", "已复制诊断报告"), kind: .success)
        } else {
            model.feedback.post(tr("Couldn’t copy diagnostic report", "无法复制诊断报告"), kind: .error)
        }
    }

    private func refresh() {
        model.noteAccess()
        model.config.reloadIfChangedOnDisk()
        model.health.refresh()
    }
}

private struct HealthRow: View {
    @ObservedObject var model: AppModel
    let check: HealthCheck
    let selected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            StatusDot(check.status).padding(.top, 6)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(check.title).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
                Text(check.detail).dsCaption().fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let details = check.details {
                    Disclosure(id: "health.\(Self.disclosureKey(check.id))", title: L.details) {
                        Text(details).font(DS.Font.mono).foregroundStyle(DS.textMuted).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, DS.Space.xxs)
                }
            }
            Spacer(minLength: DS.Space.m)
            if let link = check.link, let title = check.linkTitle {
                DSButton(title, kind: .plain) { run(link) }
            }
            if let fix = check.fix, let title = check.fixTitle {
                DSButton(title) { run(fix) }
            }
        }
        .padding(DS.Space.s)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
            .fill(selected ? DS.selected : .clear))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(check.title + ", " + check.detail)
    }

    /// Device rows carry ids with dots and colons; keep the disclosure key simple.
    static func disclosureKey(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    private func run(_ fix: HealthFix) {
        switch fix {
        case .revealConfigs(let urls):
            revealInFinder(urls)
        case .loadConfigChanges:
            model.config.load()
            model.perform(.reload)
        case .bringWindowsBack:
            EngineSession.relaunch(StuckWindows.argument)
        default:
            if let action = model.action(for: fix) { model.perform(action) }
        }
    }
}
