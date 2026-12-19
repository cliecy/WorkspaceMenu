import AppKit
import SwiftUI

// The sidebar (spec §4.2): places only. Commands live in the header, the status bar and ⋯ menus (P2).

/// Sidebar search: which settings pages a query matches, by title or by synonym (§4.2).
enum SidebarSearch {
    /// Title and keywords of each settings page, in sidebar order.
    static var pages: [(page: Page, title: String, keywords: [String])] {
        [
            (.general, GeneralPage.title, GeneralPage.searchKeywords),
            (.menuBar, MenuBarPage.title, MenuBarPage.searchKeywords),
            (.behaviour, BehaviourPage.title, BehaviourPage.searchKeywords),
            (.displays, DisplaysPage.title, DisplaysPage.searchKeywords),
            (.layouts, LayoutsPage.title, LayoutsPage.searchKeywords),
            (.rules, RulesPage.title, RulesPage.searchKeywords),
            (.shortcuts, ShortcutsPage.title, ShortcutsPage.searchKeywords),
            (.health, HealthPage.title, HealthPage.searchKeywords),
            (.advanced, AdvancedPage.title, AdvancedPage.searchKeywords),
            (.guide, GuidePage.title, GuidePage.searchKeywords),
        ]
    }

    /// The §4.2 synonyms, so search finds the right page even if a page's own keywords change.
    static let synonyms: [Page: [String]] = [
        .behaviour: ["gap", "间距", "spacing", "accordion", "focus", "手风琴", "聚焦", "manual", "手动"],
        .displays: ["monitor", "display", "显示器"],
        .shortcuts: ["shortcut", "hotkey", "key", "快捷键"],
        .rules: ["float", "tile", "rule", "window", "title", "PiP", "浮动", "平铺", "规则", "画中画"],
        .guide: ["guide", "help", "manual", "tips", "snap", "指南", "帮助", "手册", "教程", "吸附"],
    ]

    /// True when every word of the query appears in the title or a keyword (case- and width-insensitive).
    static func matches(_ query: String, title: String, keywords: [String]) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = [title] + keywords
        return words.allSatisfy { word in
            haystack.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
        }
    }

    /// The settings pages a query matches, in sidebar order. An empty query matches all of them.
    static func settings(matching query: String) -> [Page] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return pages.filter { entry in
            matches(query, title: entry.title, keywords: entry.keywords + (synonyms[entry.page] ?? []))
        }.map(\.page)
    }
}

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let navigate: (Page) -> Void
    @FocusState private var searchFocused: Bool

    /// Every place the sidebar lists for a query, in order: All displays, connected displays, displays that
    /// are not connected but hold pins, then the matching settings pages.
    static func places(model: AppModel, query: String) -> [Page] {
        var places: [Page] = [.workspaces(display: nil)]
        for display in model.displays where display.connected || pinCount(model, display) > 0 {
            places.append(.workspaces(display: display.id))
        }
        return places + SidebarSearch.settings(matching: query)
    }

    /// How many workspaces prefer this display first (see `AppModel.kept(for:)`).
    static func pinCount(_ model: AppModel, _ display: DisplayInfo) -> Int {
        display.connected ? 0 : model.kept(for: display).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: DS.Height.windowHeader - DS.Space.xs).windowDragBackground()
            DSSearchField(text: $state.search, prompt: L.searchPrompt)
                .focused($searchFocused)
                .onSubmit(openFirstMatch)
                .help(L.searchPrompt + " (⌘F)")
                .padding(.horizontal, DS.Space.m)
                .padding(.bottom, DS.Space.m)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    workspaces
                    DSDivider().padding(.vertical, DS.Space.m).padding(.horizontal, DS.Space.xs)
                    settings
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.bottom, DS.Space.m)
            }
        }
        .background(DS.sidebar)
        .overlay(alignment: .trailing) { DSDivider(vertical: true) }
        .onChange(of: state.searchToken) { _, _ in searchFocused = true }
    }

    // MARK: Workspaces

    @ViewBuilder
    private var workspaces: some View {
        Text(tr("Workspaces", "工作区")).dsSection().padding(.horizontal, DS.Space.s).frame(height: DS.Height.cardHeader)
        let occupied = model.entries.filter { !$0.apps.isEmpty }.count
        DSRow(icon: Page.workspaces(display: nil).symbol, title: L.allDisplays, selected: model.page == .workspaces(display: nil)) {
            if occupied > 0 {
                Text("\(occupied)").font(DS.Font.caption.monospacedDigit()).foregroundStyle(DS.textMuted)
                    .help(tr("\(occupied) in use", "\(occupied) 个在用"))
            }
        } action: {
            navigate(.workspaces(display: nil))
        }
        .help(L.allDisplays + " (⌘0)")
        ForEach(model.displays.filter(\.connected)) { display in
            let group = model.entries(on: display)
            let shown = group.first(where: \.focus) ?? group.first(where: \.visible)
            DSRow(icon: display.glyph, title: display.label, selected: model.page == .workspaces(display: display.id)) {
                if case .fullscreen(let full) = shown?.kind {
                    Image(systemName: FullscreenSpace.symbol).help(full.label).accessibilityLabel(full.label)
                } else if let shown {
                    WorkspacePill(name: shown.name, state: shown.focus ? .focused : .shown, compact: true)
                }
            } action: {
                navigate(.workspaces(display: display.id))
            }
            .help(display.name)
        }
        ForEach(model.displays.filter { !$0.connected && Self.pinCount(model, $0) > 0 }) { display in
            DSRow(icon: "display.trianglebadge.exclamationmark", title: display.name, subtitle: L.notConnectedLabel,
                  selected: model.page == .workspaces(display: display.id)) {
                navigate(.workspaces(display: display.id))
            }
            .opacity(0.7)
            .help(L.notConnected(display.name))
        }
    }

    // MARK: Settings

    @ViewBuilder
    private var settings: some View {
        let pages = SidebarSearch.settings(matching: state.search)
        Text(L.settings).dsSection().padding(.horizontal, DS.Space.s).frame(height: DS.Height.cardHeader)
        if pages.isEmpty {
            Text(L.nothingMatches(state.search)).dsCaption().padding(.horizontal, DS.Space.s)
        }
        ForEach(pages, id: \.self) { page in
            DSRow(icon: page.symbol, title: page.title, selected: model.page == page) {
                if page == .general, let update = model.updates.availableRelease {
                    Text("v" + update.version).dsCaption().help(tr("Update available", "有可用更新"))
                }
                if page == .health, model.issueCount > 0 {
                    Text("\(model.issueCount)")
                        .font(DS.Font.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(DS.warn)
                        .padding(.horizontal, DS.Space.s)
                        .frame(height: 18)
                        .background(Capsule().fill(DS.statusTint(DS.warn)))
                        .help(L.needsAttentionCount(model.issueCount))
                }
            } action: {
                navigate(page)
            }
            .help(page.title + (page == .general ? " (⌘,)" : page == .guide ? " (⌘/)" : ""))
        }
    }

    /// Return in the search field opens the best match: the Workspaces page when a workspace matches,
    /// otherwise the first matching settings page.
    private func openFirstMatch() {
        let query = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if !model.filtered(query).isEmpty {
            if case .workspaces = model.page { return }
            navigate(.workspaces(display: nil))
        } else if let page = SidebarSearch.settings(matching: query).first {
            navigate(page)
        }
    }
}
