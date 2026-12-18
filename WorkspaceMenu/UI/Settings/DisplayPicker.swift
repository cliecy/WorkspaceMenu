import AppKit
import SwiftUI

/// "Keep on display" for one workspace (§4.6 Display section). Single-option picks go through
/// model.requestPin, so a pick that would drop or reorder an entry asks inline under the picker [R3].
/// With `rowTitle`, it lays out as a table row (the Displays page): title and order sentence on the left,
/// the picker on the right, the order list and any question below.
struct DisplayPicker: View {
    @ObservedObject var model: AppModel
    let workspace: String
    var rowTitle: String?
    @State private var severalChosen = false
    @State private var anchor = UUID().uuidString

    init(model: AppModel, workspace: String, rowTitle: String? = nil) {
        self.model = model
        self.workspace = workspace
        self.rowTitle = rowTitle
    }

    /// The width of the workspace column on the Displays page, so the picker takes the rest of the row.
    static let rowTitleWidth: CGFloat = 110

    private var patterns: [String] { model.pinnedPatterns(workspace) }
    private var showsOrder: Bool { severalChosen || patterns.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if let rowTitle {
                HStack(alignment: .center, spacing: DS.Space.l) {
                    Text(rowTitle).dsBody().lineLimit(1).truncationMode(.middle).help(L.workspace(workspace))
                        .frame(width: Self.rowTitleWidth, alignment: .leading)
                    menu.frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(model.orderSentence(workspace)).dsCaption().fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.rowTitleWidth + DS.Space.l)
            } else {
                menu
                Text(model.orderSentence(workspace)).dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            if let request = model.pinRequest, request.workspace == workspace, PinAnchors.shared.owns(anchor, request) {
                PinChoiceView(model: model, request: request)
            }
            if showsOrder { orderEditor.padding(.leading, rowTitle == nil ? 0 : DS.Space.l) }
            if Self.hasNumberedNames(model.displays) {
                Text(tr("macOS numbers identical displays. The numbers can swap after replugging; add a fallback below if that happens.",
                        "macOS 会为相同型号的显示器编号，重新插拔后编号可能互换；如有需要请在下方添加备选。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            if rowTitle == nil {
                Disclosure(id: "displayPicker.matchText") {
                    PatternFields(model: model, workspace: workspace)
                }
            }
        }
        .settingsDisabled(model.configLockReason)
        .onChange(of: patterns.count) { _, count in if count > 1 { severalChosen = false } }
    }

    // MARK: The picker

    private var summary: String {
        switch patterns.count {
        case 0: return L.anyDisplay
        case 1: return model.displayName(forPattern: patterns[0])
        default: return patterns.map(model.displayName(forPattern:)).joined(separator: " → ")
        }
    }

    private var menu: some View {
        Menu {
            ForEach(model.pinChoices) { choice in
                Button {
                    severalChosen = false
                    PinAnchors.shared.requestPin(model, workspace, choice, anchor: anchor)
                } label: {
                    if choice.patterns == patterns {
                        Image(systemName: "checkmark")
                    }
                    Text(choice.title)
                    if !choice.detail.isEmpty { Text(choice.detail) }
                }
            }
            Divider()
            Button(L.severalInOrder) { severalChosen = true }
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: patterns.isEmpty ? "display" : "lock.fill").font(.system(size: DS.Icon.caption))
                Text(summary).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: rowTitle == nil ? nil : .infinity, alignment: .leading)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: rowTitle == nil, vertical: false)
        .frame(maxWidth: rowTitle == nil ? nil : .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.m)
        .frame(height: DS.Height.button)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.card))
        .dsHairline(radius: DS.Radius.control, color: DS.input)
        .help(model.orderSentence(workspace))
        .accessibilityLabel(L.keepOnDisplay + ", " + summary)
    }

    // MARK: Try in order

    private var orderEditor: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(L.tryInOrder).dsSection()
            ForEach(Array(patterns.enumerated()), id: \.offset) { index, pattern in
                HStack(spacing: DS.Space.s) {
                    Text("\(index + 1)").font(DS.Font.number).foregroundStyle(DS.textMuted).frame(width: 16)
                    Text(model.displayName(forPattern: pattern)).dsBody().lineLimit(1).truncationMode(.middle)
                    if !model.isConnected(pattern) { Text(L.notConnectedLabel).dsCaption() }
                    Spacer(minLength: DS.Space.s)
                    DSIconButton(symbol: "chevron.up", help: tr("Move up", "上移")) { move(index, by: -1) }
                        .disabled(index == 0)
                    DSIconButton(symbol: "chevron.down", help: tr("Move down", "下移")) { move(index, by: 1) }
                        .disabled(index == patterns.count - 1)
                    DSIconButton(symbol: "minus.circle", help: tr("Remove", "移除")) {
                        var next = patterns
                        next.remove(at: index)
                        model.assign(workspace, patterns: next)
                    }
                }
                .frame(minHeight: DS.Height.row - 4)
            }
            Menu {
                ForEach(model.pinChoices.filter { $0.patterns.count == 1 && !patterns.contains($0.patterns[0]) }) { choice in
                    Button(choice.title) { model.assign(workspace, patterns: patterns + choice.patterns) }
                }
            } label: {
                Label(L.addDisplay, systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(DS.Font.body)
        }
        .padding(DS.Space.m)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
    }

    private func move(_ index: Int, by delta: Int) {
        var next = patterns
        let target = index + delta
        guard next.indices.contains(target) else { return }
        next.swapAt(index, target)
        model.assign(workspace, patterns: next)
    }

    /// True when macOS has numbered identical displays, such as "DELL U2723QE (1)".
    static func hasNumberedNames(_ displays: [DisplayInfo]) -> Bool {
        displays.contains { $0.connected && isNumbered($0.name) }
    }

    static func isNumbered(_ name: String) -> Bool {
        name.range(of: #" \(\d+\)$"#, options: .regularExpression) != nil
    }
}

/// The raw display patterns of a workspace as mono fields, committed on Return (More options › Match text).
/// An empty last field adds a pattern; clearing a field removes it.
struct PatternFields: View {
    @ObservedObject var model: AppModel
    let workspace: String
    var showsCaption = true
    @State private var texts: [String] = []
    @State private var problem: String?

    private var patterns: [String] { model.pinnedPatterns(workspace) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(texts.indices, id: \.self) { index in
                TextField(index < patterns.count ? "" : tr("Add match text", "添加匹配文字"), text: binding(index))
                    .textFieldStyle(.roundedBorder)
                    .font(DS.Font.mono)
                    .onSubmit(commit)
                    .accessibilityLabel(tr("Match text \(index + 1)", "匹配文字 \(index + 1)"))
            }
            if let problem { Text(problem).font(DS.Font.caption).foregroundStyle(DS.error) }
            if showsCaption {
                Text(tr("Display names are matched without regard to case; this is a regular expression.",
                        "按显示器名称匹配（不区分大小写），使用正则表达式。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear(perform: sync)
        .onChange(of: patterns) { _, _ in sync() }
    }

    private func binding(_ index: Int) -> Binding<String> {
        Binding(get: { texts.indices.contains(index) ? texts[index] : "" },
                set: { if texts.indices.contains(index) { texts[index] = $0 } })
    }

    private func sync() {
        texts = patterns + [""]
        problem = nil
    }

    private func commit() {
        let next = Self.patterns(from: texts)
        if let bad = next.first(where: { (try? NSRegularExpression(pattern: $0)) == nil }) {
            problem = tr("“\(bad)” is not a valid regular expression.", "“\(bad)”不是有效的正则表达式。")
            return
        }
        problem = nil
        guard next != patterns else { return sync() }
        model.assign(workspace, patterns: next)
    }

    /// Trimmed, non-empty patterns without duplicates, in order.
    static func patterns(from texts: [String]) -> [String] {
        var result: [String] = []
        for text in texts {
            let pattern = text.trimmingCharacters(in: .whitespaces)
            if !pattern.isEmpty, !result.contains(pattern) { result.append(pattern) }
        }
        return result
    }
}
