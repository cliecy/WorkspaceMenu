import AppKit
import SwiftUI

/// Settings › Layouts (§4.11): save the current arrangement, the built-in layouts, your layouts with rename
/// and delete, a new column layout, and the layouts file.
struct LayoutsPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    @StateObject private var watcher = LayoutsFileWatcher()
    @State private var naming = false
    @State private var arrangementName = ""
    @State private var hovered: String?

    static var title: String { Page.layouts.title }
    static var symbol: String { Page.layouts.symbol }
    static var searchKeywords: [String] {
        ["layout", "arrangement", "columns", "rows", "grid", "custom", "save", "layouts.json",
         "布局", "排列", "分列", "网格", "自定义", "保存"]
    }

    private var modes: WindowModeController? { model.modes }
    private var fileBroken: Bool { !(modes?.layoutErrors.isEmpty ?? true) }

    var body: some View {
        SettingsPageScroll {
            saveRow
            BuiltInOnlyBanner(model: model)
            if fileBroken {
                DSBanner(status: .error,
                         title: tr("Your layouts file has an error. Fix it to change layouts here.", "布局文件有错误，修复后才能在此修改。"),
                         caption: modes?.layoutErrors.joined(separator: "\n"),
                         primary: (tr("Edit layouts file…", "编辑布局文件…"), openLayoutsFile))
            }
            builtInCard
            customCard
            NewColumnLayoutCard(model: model)
                .settingsDisabled(model.builtInLockReason ?? (fileBroken ? Self.brokenReason : nil))
            Disclosure(id: "layouts.more") {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if let file = modes?.layoutsFile {
                        Text(HealthModel.abbreviated(file)).font(DS.Font.mono).foregroundStyle(DS.textMuted).textSelection(.enabled)
                    }
                    HStack(spacing: DS.Space.s) {
                        DSButton(tr("Edit layouts file…", "编辑布局文件…"), action: openLayoutsFile)
                        DSButton(tr("Reload", "重新载入"), symbol: "arrow.clockwise", action: reload)
                    }
                    Text(tr("Changes to the file are picked up while this page is open.", "此页面打开时会自动载入文件的更改。"))
                        .dsCaption()
                }
            }
        }
        .onAppear {
            if let file = modes?.layoutsFile { watcher.start(file) { reload() } }
        }
        .onDisappear { watcher.stop() }
    }

    private static var brokenReason: String {
        tr("Your layouts file has an error. Fix it to change layouts here.", "布局文件有错误，修复后才能在此修改。")
    }

    private func reload() {
        modes?.reloadLayouts()
        model.modeRevision += 1
    }

    private func openLayoutsFile() {
        guard let modes else { return }
        do {
            try modes.ensureLayoutsFile()
            NSWorkspace.shared.open(modes.layoutsFile)
        } catch {
            model.feedback.post(error.localizedDescription, kind: .error)
        }
    }

    // MARK: Save current arrangement

    /// The focused workspace when it can be captured: built-in tiling, Arrange by layout, at least one window.
    private var capturable: Workspace? {
        guard model.integrated, let focused = model.focused, model.mode(of: focused.name) == .onDemand,
              !focused.apps.isEmpty else { return nil }
        return focused
    }

    /// Why the current arrangement can't be saved, or nil when it can.
    var saveBlocker: String? {
        if model.focusedFullscreen != nil {
            return tr("Switch to a desktop workspace to save an arrangement.", "请切换到桌面工作区再保存排列。")
        }
        guard capturable == nil else { return nil }
        let first = model.unified ? L.turnOffKeepLayoutFirst : L.switchToByLayoutFirst
        guard model.integrated, let focused = model.focused else { return first }
        if model.mode(of: focused.name) == .onDemand {
            return tr("Workspace \(focused.name) has no windows to save yet.", "工作区 \(focused.name) 还没有可保存的窗口。")
        }
        return first
    }

    /// The focused workspace when switching it to Arrange by layout would make saving possible.
    private var switchable: Workspace? {
        guard model.integrated, let focused = model.focused, model.mode(of: focused.name) != .onDemand else { return nil }
        return focused
    }

    private var saveRow: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                Text(capturable.map {
                    tr("Captures the windows in workspace \($0.name). WorkspaceMenu's own windows are never included.",
                       "保存工作区 \($0.name) 中的窗口排列，不包括 WorkspaceMenu 自身的窗口。")
                } ?? saveBlocker ?? "")
                .dsCaption().fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Space.m)
                if let workspace = switchable {
                    DSButton(model.unified
                             ? tr("Turn off Keep layout for workspace \(L.shortName(workspace.name))",
                                  "关闭工作区 \(L.shortName(workspace.name)) 的保持布局")
                             : tr("Switch workspace \(L.shortName(workspace.name)) to Arrange by layout",
                                  "把工作区 \(L.shortName(workspace.name)) 切到按布局排列")) {
                        model.perform(.windowMode(.setMode(.onDemand), workspace: workspace.name))
                    }
                    .help(L.workspace(workspace.name))
                }
                DSButton(tr("Save current arrangement…", "保存当前排列…"), symbol: "square.and.arrow.down") {
                    arrangementName = Self.nextArrangementName(taken: Set(modes?.customLayouts.map(\.name) ?? []))
                    naming = true
                }
                .disabled(capturable == nil || fileBroken)
                .help(saveBlocker ?? tr("Save current arrangement…", "保存当前排列…"))
            }
            if naming, let workspace = capturable {
                HStack(spacing: DS.Space.s) {
                    TextField(tr("Name", "名称"), text: $arrangementName)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .onSubmit { save(workspace.name) }
                        .onExitCommand { naming = false }
                    DSButton(L.cancel, kind: .plain) { naming = false }
                    DSButton(tr("Save", "保存"), kind: .primary) { save(workspace.name) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func save(_ workspace: String) {
        let name = arrangementName
        naming = false
        Task { @MainActor in
            await model.captureLayout(name: name, workspace: workspace)
            model.modeRevision += 1
        }
    }

    /// "Arrangement 1", or the first number not taken yet.
    static func nextArrangementName(taken: Set<String>) -> String {
        var number = 1
        while taken.contains(tr("Arrangement \(number)", "排列 \(number)")) { number += 1 }
        return tr("Arrangement \(number)", "排列 \(number)")
    }

    // MARK: Built-in

    private var builtInCard: some View {
        let focused = model.focused
        // With the unified mode a layout applies in both states: kept when Keep layout is on, arranged once when off.
        let applies = model.integrated && focused.map { model.unified || model.mode(of: $0.name) == .onDemand } == true
        let chosen = focused.flatMap { space in
            applies ? (model.unified ? model.unifiedLayout(space.name) : modes?.preferredLayout(space.name).id) : nil
        }
        return DSCard(header: tr("Built-in", "内置")) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if model.unified, let focused {
                    // The same list as the panel, for the current workspace.
                    LayoutChoices(model: model, workspace: focused.name, onHover: { hovered = $0 })
                        .frame(maxWidth: 560, alignment: .leading)
                    Text(hovered ?? L.layoutChoicesCaption(focused.name)).dsCaption()
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    builtInCatalogue(applies: applies, chosen: chosen)
                }
            }
        }
    }

    private func builtInCatalogue(applies: Bool, chosen: String?) -> some View {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                // A catalogue at full contrast; clicking arranges only while the current workspace uses
                // Arrange by layout.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: DS.Space.m, alignment: .top)], alignment: .leading,
                          spacing: DS.Space.m) {
                    ForEach(LayoutSpec.builtIn, id: \.id) { layout in
                        LayoutThumb(kind: .spec(layout), chosen: layout.id == chosen, showsTitle: true,
                                    onHover: { hovered = $0 ? layout.title : nil }) {
                            if applies { model.perform(.windowMode(.applyLayout(layout.id), workspace: nil)) }
                        }
                    }
                }
                Text(applies ? (hovered ?? L.clickLayoutToArrange)
                     : model.unified ? tr("Every workspace can use any of these.", "每个工作区都可以使用这些布局。")
                     : tr("Workspaces that use Arrange by layout can use any of these.", "使用按布局排列的工作区都可以使用这些布局。"))
                    .dsCaption()
            }
    }

    // MARK: Your layouts

    private var customCard: some View {
        DSCard(header: tr("Your layouts", "我的布局"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                let custom = modes?.customLayouts ?? []
                if custom.isEmpty {
                    Text(tr("None yet. Save an arrangement or add a column layout below.", "还没有。可以保存当前排列，或在下方新建分栏布局。"))
                        .dsCaption()
                }
                ForEach(custom, id: \.id) { layout in
                    CustomLayoutRow(model: model, layout: layout, locked: model.builtInLockReason ?? (fileBroken ? Self.brokenReason : nil))
                }
            }
        }
    }
}

/// One of your layouts: thumb, inline rename, where it is used, and Delete.
private struct CustomLayoutRow: View {
    @ObservedObject var model: AppModel
    let layout: LayoutSpec
    let locked: String?
    @State private var name = ""

    var body: some View {
        let usage = model.modes?.usage(of: layout.id) ?? []
        let fallback = model.modes?.defaultLayoutTitle ?? LayoutSpec.followScreenShortTitle
        HStack(spacing: DS.Space.m) {
            LayoutThumb(kind: .spec(layout), enabled: true) {}
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                TextField(tr("Name", "名称"), text: $name)
                    .textFieldStyle(.plain)
                    .font(DS.Font.body)
                    .onSubmit(rename)
                    .accessibilityLabel(tr("Layout name", "布局名称"))
                Text((usage.isEmpty ? layout.id : tr("Used by \(usage.joined(separator: ", "))", "使用中：\(usage.joined(separator: "、"))"))
                     + (model.unified ? " · " + (layout.canBeKept ? L.canBeKept : L.onlyArrangedOnce) : ""))
                    .dsCaption().lineLimit(1)
            }
            Spacer(minLength: DS.Space.m)
            InlineConfirm(tr("Delete", "删除"), confirmTitle: tr("Delete", "删除"),
                          explanation: tr("Workspaces using it switch to \(fallback).", "使用它的工作区将改用\(fallback)。")) {
                model.removeLayout(layout.id)
                model.modeRevision += 1
            }
        }
        .frame(minHeight: DS.Height.row + 8)
        .settingsDisabled(locked)
        .onAppear { name = layout.title }
        .onChange(of: layout.title) { _, title in name = title }
    }

    private func rename() {
        let previous = layout.title
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let modes = model.modes, !trimmed.isEmpty, trimmed != previous else { return name = previous }
        let id = layout.id
        do {
            try modes.renameCustomLayout(id, to: trimmed)
            model.modeRevision += 1
            model.feedback.post(tr("Renamed to “\(trimmed)”", "已重命名为“\(trimmed)”"), symbol: "pencil", kind: .success,
                                undo: { [weak model] in
                                    try? model?.modes?.renameCustomLayout(id, to: previous)
                                    model?.modeRevision += 1
                                })
        } catch {
            name = previous
            model.feedback.post(error.localizedDescription, kind: .error)
        }
    }
}

/// "New column layout": a name and column widths such as 1:2:1, with a live preview.
private struct NewColumnLayoutCard: View {
    @ObservedObject var model: AppModel
    @State private var name = ""
    @State private var widths = ""

    private var ratios: [Double]? { CustomLayoutFile.ratios(widths) }

    var body: some View {
        DSCard(header: tr("New column layout", "新建分栏布局"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                HStack(alignment: .top, spacing: DS.Space.m) {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        TextField(tr("Name", "名称"), text: $name).textFieldStyle(.roundedBorder)
                        TextField(tr("Column widths, e.g. 1:2:1", "列宽比例，如 1:2:1"), text: $widths)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(add)
                    }
                    .frame(maxWidth: 300)
                    if let ratios {
                        LayoutThumb(kind: .spec(LayoutSpec(id: "preview", name: name, kind: .custom,
                                                           columns: ratios, slots: nil)), enabled: true) {}
                            .allowsHitTesting(false)
                    } else {
                        // Nothing to draw yet: a dashed placeholder, so it never looks like Rows.
                        RoundedRectangle(cornerRadius: DS.Radius.keyCap + 1, style: .continuous)
                            .strokeBorder(DS.input, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                            .frame(width: 44, height: 28)
                            .help(tr("Enter column widths to see a preview", "输入列宽比例即可预览"))
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                    DSButton(tr("Add", "添加"), symbol: "plus", action: add)
                        .disabled(ratios == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !widths.isEmpty, ratios == nil {
                    Text(tr("Use 1–12 numbers separated by colons.", "用冒号分隔 1–12 个数字。"))
                        .font(DS.Font.caption).foregroundStyle(DS.error)
                }
            }
        }
    }

    private func add() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let modes = model.modes, let ratios, !title.isEmpty else { return }
        do {
            let id = try modes.saveColumnLayout(name: title, ratios: ratios)
            model.modeRevision += 1
            name = ""
            widths = ""
            model.feedback.post(tr("Added “\(title)”", "已添加“\(title)”"), symbol: "rectangle.3.group", kind: .success,
                                undo: { [weak model] in
                                    try? model?.modes?.removeCustomLayout(id)
                                    model?.modeRevision += 1
                                })
        } catch {
            model.feedback.post(error.localizedDescription, kind: .error)
        }
    }
}

/// Watches the layouts file's folder while the page is visible and reloads 0.3 s after the last change.
@MainActor
final class LayoutsFileWatcher: ObservableObject {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    func start(_ file: URL, onChange: @escaping () -> Void) {
        stop()
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.pending?.cancel()
                let work = DispatchWorkItem { onChange() }
                self?.pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    func stop() {
        pending?.cancel()
        pending = nil
        source?.cancel()
        source = nil
    }
}
