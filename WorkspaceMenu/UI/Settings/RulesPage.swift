import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › App rules (§4.12): [[on-window-detected]] rules as sentences, with add, edit, reorder and
/// remove (each with Undo), a warning for rules that never run, and suggestions from this session [R3].
struct RulesPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    @State private var form: RuleForm?

    static var title: String { Page.rules.title }
    static var symbol: String { Page.rules.symbol }
    static var searchKeywords: [String] {
        ["float", "tile", "rule", "window", "title", "PiP", "picture in picture", "on-window-detected", "app",
         "浮动", "平铺", "规则", "窗口", "标题", "画中画", "应用"]
    }

    var body: some View {
        SettingsPageScroll {
            Text(tr("Rules run when a window opens, from top to bottom. A rule that matches stops the ones below it unless it says to keep checking.",
                    "窗口打开时从上到下执行规则。匹配的规则会阻止下方规则，除非设置了继续检查。"))
                .dsCaption().fixedSize(horizontal: false, vertical: true)
            ConfigLockBanner(model: model)
            if let current = form {
                // Not `Binding($form)`: that force-unwraps, and closing the form crashed the app.
                RuleFormCard(model: model, form: .unwrapping($form, fallback: current)) { form = nil }
            }
            rulesCard
            if !model.floatedThisSession.isEmpty { suggestedCard }
        }
        .onAppear(perform: takeDraft)
        .onChange(of: model.ruleDraft) { _, _ in takeDraft() }
    }

    /// Opens the form with "Edit in App rules…"'s draft, then clears it so it is used once.
    private func takeDraft() {
        guard let draft = model.ruleDraft else { return }
        form = RuleForm(draft: draft)
        model.ruleDraft = nil
    }

    private var rules: [WindowRule] { model.config.config.rules }

    // MARK: Rules

    private var rulesCard: some View {
        DSCard(header: tr("Rules", "规则"), badge: .config) {
            DSButton(tr("Add rule", "添加规则"), symbol: "plus") { form = RuleForm() }
                .settingsDisabled(model.configLockReason)
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                if rules.isEmpty {
                    Text(tr("No rules yet. Add one to float, tile or place an app's windows when they open.",
                            "还没有规则。添加规则后，应用窗口打开时会浮动、平铺或移到指定工作区。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                    if index > 0 { DSDivider() }
                    row(rule, index: index)
                }
            }
            .settingsDisabled(model.configLockReason)
        }
    }

    private func sentence(_ rule: WindowRule) -> String {
        guard rule.editable else { return L.customRule }
        return L.ruleSentence(app: rule.appId.map(model.appName) ?? L.anyApp, title: rule.title, action: rule.action)
    }

    private func row(_ rule: WindowRule, index: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: Self.symbol(rule.action)).symbolRenderingMode(.hierarchical)
                    .font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted).frame(width: 18)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(sentence(rule)).dsBody().fixedSize(horizontal: false, vertical: true)
                    if !rule.editable {
                        Text(rule.summary).font(DS.Font.mono).foregroundStyle(DS.textMuted).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if rule.checkFurther {
                        Text(tr("Then keeps checking the rules below", "之后继续检查下方规则")).dsCaption()
                    }
                }
                Spacer(minLength: DS.Space.m)
                if rule.editable {
                    DSIconButton(symbol: "chevron.up", help: tr("Move up", "上移")) {
                        model.moveRule(rule, before: rules[index - 1])
                    }
                    .disabled(index == 0)
                    DSIconButton(symbol: "chevron.down", help: tr("Move down", "下移")) {
                        model.moveRule(rules[index + 1], before: rule)
                    }
                    .disabled(index == rules.count - 1)
                    DSIconButton(symbol: "pencil", help: tr("Edit", "编辑")) { form = RuleForm(editing: rule) }
                    InlineConfirm(tr("Remove", "移除"), confirmTitle: tr("Remove", "移除"),
                                  explanation: tr("Open windows stay as they are.", "已打开的窗口保持不变。")) {
                        model.removeRule(rule)
                    }
                }
            }
            if let blocker = Self.blocker(of: index, in: rules) {
                HStack(spacing: DS.Space.s) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: DS.Icon.caption)).foregroundStyle(DS.warn)
                    Text(tr("Never runs: “\(sentence(rules[blocker]))” above catches these windows first.",
                            "不会生效：上方的“\(sentence(rules[blocker]))”会先匹配这些窗口。"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DS.Space.s)
                    DSButton(tr("Move above it", "移到它上面"), kind: .secondary) {
                        model.moveRule(rule, before: rules[blocker])
                    }
                }
                .padding(DS.Space.s)
                .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.statusTint(DS.warn)))
            }
        }
        .padding(.vertical, DS.Space.xs)
    }

    static func symbol(_ action: WindowRule.Action?) -> String {
        switch action {
        case .float?: return "macwindow.on.rectangle"
        case .tile?: return "rectangle.split.2x1"
        case .workspace?: return "arrow.right.square"
        case nil: return "curlybraces"
        }
    }

    /// The first rule above `index` that catches every window the rule at `index` matches, if any.
    static func blocker(of index: Int, in rules: [WindowRule]) -> Int? {
        guard rules.indices.contains(index) else { return nil }
        return rules[..<index].indices.first { rules[index].shadowed(by: rules[$0]) }
    }

    // MARK: Suggested

    private var suggestedCard: some View {
        DSCard(header: tr("Suggested", "建议"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(tr("Windows you stopped arranging in this session.", "本次使用中你取消排列的窗口。")).dsCaption()
                ForEach(model.floatedThisSession.reversed()) { window in
                    HStack(spacing: DS.Space.m) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(window.name).dsBody()
                            if !window.title.isEmpty { Text(L.titleContains(window.title)).dsCaption().lineLimit(1) }
                        }
                        Spacer(minLength: DS.Space.m)
                        DSButton(L.windowsLikeThis) {
                            model.addRule(.make(.float, appId: window.bundleId, title: window.title), applyNow: true)
                        }
                        .disabled(window.title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help(window.title.isEmpty ? L.noTitleToMatch : L.titleContains(window.title))
                        DSButton(L.everyAppWindow(window.name)) {
                            model.addRule(.make(.float, appId: window.bundleId), applyNow: true)
                        }
                    }
                    .frame(minHeight: DS.Height.row)
                }
            }
            .settingsDisabled(model.configLockReason)
        }
    }
}

// MARK: - The add and edit form

/// What the inline rule form holds.
struct RuleForm: Equatable {
    enum Kind: Hashable { case float, tile, workspace }

    /// The rule being edited, or nil when adding.
    var editing: WindowRule?
    var appId = ""
    var appName = ""
    /// "Any app": the rule has no app condition and matches by title only.
    var anyApp = false
    /// "Only some windows": match by title.
    var some = false
    var title = ""
    var kind = Kind.float
    var workspace = ""
    var applyNow = true

    init() {}

    init(draft: RuleDraft) {
        appId = draft.appId
        appName = draft.appName
        if let title = draft.title, !title.isEmpty {
            some = true
            self.title = title
        }
        set(draft.action)
    }

    init(editing rule: WindowRule) {
        editing = rule
        appId = rule.appId ?? ""
        appName = rule.appName
        anyApp = rule.appId == nil
        if let title = rule.title {
            some = true
            self.title = title
        }
        if let action = rule.action { set(action) }
    }

    private mutating func set(_ action: WindowRule.Action) {
        switch action {
        case .float: kind = .float
        case .tile: kind = .tile
        case .workspace(let name):
            kind = .workspace
            workspace = name
        }
    }

    var action: WindowRule.Action? {
        switch kind {
        case .float: return .float
        case .tile: return .tile
        case .workspace:
            let name = workspace.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("-"), !name.contains("\"") else { return nil }
            return .workspace(name)
        }
    }

    /// The rule the form describes, or nil while something is missing. An edit keeps the rule's place and
    /// its other settings.
    var rule: WindowRule? {
        let app = appId.trimmingCharacters(in: .whitespaces)
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if anyApp {
            // A rule for every app needs a title, or it would catch every window.
            guard let action, !text.isEmpty else { return nil }
            var rule = WindowRule.make(action, appId: nil, title: text)
            if let editing {
                rule.id = editing.id
                rule.checkFurther = editing.checkFurther
            }
            return rule
        }
        guard !app.isEmpty, let action, !some || !text.isEmpty else { return nil }
        var rule = WindowRule.make(action, appId: app, title: some ? text : nil)
        if let editing {
            rule.id = editing.id
            rule.checkFurther = editing.checkFurther
        }
        return rule
    }
}

private struct RuleFormCard: View {
    @ObservedObject var model: AppModel
    @Binding var form: RuleForm
    let close: () -> Void
    @State private var titles: [String] = []

    var body: some View {
        DSCard(header: form.editing == nil ? tr("Add rule", "添加规则") : tr("Edit rule", "编辑规则"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                fields.settingsDisabled(model.configLockReason)
                HStack(spacing: DS.Space.s) {
                    Spacer()
                    DSButton(L.cancel, kind: .plain, action: close).keyboardShortcut(.cancelAction)
                    DSButton(form.editing == nil ? tr("Add", "添加") : tr("Save", "保存"), kind: .primary, action: submit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(form.rule == nil || model.configLockReason != nil)
                }
            }
        }
        .task(id: "\(form.appId)|\(form.some)") {
            guard form.some, !form.anyApp, !form.appId.isEmpty else { return titles = [] }
            titles = await model.openWindowTitles(appId: form.appId)
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            DSPickerRow(title: tr("App", "应用")) { appMenu }
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if !form.anyApp {
                    DSPickerRow(title: tr("Which windows", "哪些窗口")) {
                        DSSegmented(selection: $form.some, options: [(false, tr("All its windows", "所有窗口"), ""),
                                                                    (true, tr("Only some windows", "部分窗口"), "")])
                            .frame(width: 260)
                    }
                }
                if form.some || form.anyApp {
                    HStack(spacing: DS.Space.s) {
                        TextField(tr("Title contains", "标题包含"), text: $form.title)
                            .textFieldStyle(.roundedBorder)
                        Menu(tr("Pick from open windows", "从已打开的窗口中选择")) {
                            if titles.isEmpty {
                                Text(tr("No open windows", "没有已打开的窗口"))
                            }
                            ForEach(titles, id: \.self) { title in
                                Button(title) { form.title = title }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(form.appId.isEmpty || form.anyApp)
                    }
                    Text(Self.titleHint(anyApp: form.anyApp)).dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
            DSPickerRow(title: tr("Action", "操作")) {
                Picker(tr("Action", "操作"), selection: $form.kind) {
                    Text(tr("Always float (never arranged)", "总是浮动（不排列）")).tag(RuleForm.Kind.float)
                    Text(tr("Always tile", "总是平铺")).tag(RuleForm.Kind.tile)
                    Text(tr("Always open on workspace…", "总是在工作区…打开")).tag(RuleForm.Kind.workspace)
                }
                .labelsHidden()
                .fixedSize()
            }
            if form.kind == .workspace {
                DSPickerRow(title: tr("Workspace", "工作区")) {
                    HStack(spacing: DS.Space.s) {
                        TextField("3", text: $form.workspace).textFieldStyle(.roundedBorder).frame(width: 120)
                        Menu {
                            ForEach(model.config.workspaces, id: \.self) { name in
                                Button(L.workspace(name)) { form.workspace = name }
                            }
                        } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help(tr("Choose a workspace", "选择工作区"))
                            .accessibilityLabel(tr("Choose a workspace", "选择工作区"))
                    }
                }
            }
            DSToggleRow(title: tr("Apply to open windows now", "立即应用到已打开的窗口"), isOn: $form.applyNow)
            if form.editing == nil {
                Text(tr("New rules go first so they take effect. Move them if you want an existing rule to win.",
                        "新规则排在最前面以确保生效；如需让已有规则优先，可移动顺序。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            if let rule = form.rule {
                Disclosure(id: "rules.tomlLine") {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(tr("Written to the config file as:", "在配置文件中写作：")).dsCaption()
                        Text(rule.summary).font(DS.Font.mono).foregroundStyle(DS.textMuted).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// How title matching works, with an example that covers both spellings browsers use.
    static func titleHint(anyApp: Bool) -> String {
        let how = tr("Matches anywhere in the title, ignoring case. For example, “picture” matches both “Picture in Picture” and “Picture-in-Picture”.",
                     "不区分大小写，标题中任意位置包含即可匹配。例如“picture”可同时匹配“Picture in Picture”和“Picture-in-Picture”。")
        return anyApp
            ? how + tr(" With Any app, the rule applies to windows of every app with that title.", "选择“任意应用”时，规则作用于所有应用中标题匹配的窗口。")
            : how
    }

    private func submit() {
        guard let rule = form.rule else { return }
        if form.editing == nil {
            model.addRule(rule, applyNow: form.applyNow)
        } else {
            if let original = form.editing { model.updateRule(original: original, with: rule) }
            if form.applyNow { model.applyRuleNow(rule) }
        }
        close()
    }

    // MARK: App

    private var appMenu: some View {
        Menu {
            Button {
                form.anyApp = true
                form.appId = ""
                form.appName = ""
            } label: {
                Text(L.anyApp)
                Text(tr("Match windows of every app by title", "按标题匹配所有应用的窗口"))
            }
            Divider()
            ForEach(Self.runningApps(), id: \.id) { app in
                Button(app.name) {
                    form.anyApp = false
                    form.appId = app.id
                    form.appName = app.name
                }
            }
            Divider()
            Button(tr("Choose app…", "选择应用…"), action: chooseApp)
        } label: {
            Text(form.anyApp ? L.anyApp
                 : form.appId.isEmpty ? tr("Choose an app", "选择一个应用") : (form.appName.isEmpty ? form.appId : form.appName))
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(form.appId)
    }

    /// Running regular apps with a bundle id, by name.
    static func runningApps() -> [(id: String, name: String)] {
        var seen: Set<String> = []
        return NSWorkspace.shared.runningApplications.compactMap { app -> (id: String, name: String)? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  seen.insert(id).inserted else { return nil }
            return (id, app.localizedName ?? id)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        form.anyApp = false
        form.appId = id
        form.appName = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
