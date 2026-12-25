import AppKit
import SwiftUI

// The single main window (spec §4.1): sidebar | content card | Inspector, with the status bar below.
//
// The embedded engine never manages WorkspaceMenu's own windows: Vendor/AeroSpace/Sources/AppBundle/tree/
// MacApp.swift returns nil for `pid == myPid`. Opening this window therefore never re-tiles a workspace, and
// captureLayout never includes it. With the separate AeroSpace app, General offers a float rule (§4.7).

/// State the window's views share with its controller: the search, focus requests and drags.
@MainActor
final class WindowState: ObservableObject {
    enum Area: Hashable { case sidebar, content, inspector }

    @Published var search = ""
    /// Changes with every ⌘F, so the sidebar can focus its search field.
    @Published private(set) var searchToken = 0
    /// The area that should take keyboard focus; the token changes with every request.
    @Published private(set) var focusArea: Area?
    @Published private(set) var focusToken = 0
    /// The workspace being dragged, so the "Any display" zone can show.
    @Published var dragging: String?
    /// "Reset workspace…" was picked from a context menu and waits for its confirmation in the Inspector.
    @Published var resetRequest: String?
    /// The content width, for layout decisions the status bar also makes.
    @Published var width: CGFloat = DS.Window.defaultSize.width
    /// Where each workspace is on the page. Nothing is drawn from it.
    var places: [String: CGRect] = [:]

    func focusSearch() { searchToken += 1 }

    /// Moves to a place from the keyboard or the sidebar. Leaving a place cancels its pending question and
    /// drops a selection that is not a workspace.
    func navigate(_ model: AppModel, to page: Page) {
        guard page != model.page else { return }
        model.cancelPin(from: .window)
        resetRequest = nil
        let keep: Bool
        if case .workspaces = page, model.selection.map(model.knownWorkspaces.contains) == true {
            keep = true
        } else {
            keep = false
        }
        withDSAnimation(DS.Motion.reveal) {
            model.page = page
            if !keep { model.selection = nil }
        }
    }

    func focus(_ area: Area) {
        focusArea = area
        focusToken += 1
    }

    /// Starts a drag of a workspace. SwiftUI does not report the end of a drag, so this watches the mouse
    /// button and clears `dragging` once it is released.
    func beginDrag(_ name: String) {
        dragging = name
        Task { @MainActor [weak self] in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if self?.dragging == name { self?.dragging = nil }
        }
    }
}

/// What Esc does in the window, in order (§4.16).
enum WindowEscape: Equatable {
    case cancelChoice, cancelReset, closeInspector, clearSearch, hide

    /// Cancels a pending choice, then closes the Inspector, then clears the search, then hides the window.
    static func step(pendingChoice: Bool, pendingReset: Bool, inspectorOpen: Bool, searching: Bool) -> WindowEscape {
        if pendingChoice { return .cancelChoice }
        if pendingReset { return .cancelReset }
        if inspectorOpen { return .closeInspector }
        if searching { return .clearSearch }
        return .hide
    }
}

/// The window's command keys (§4.16). Returns nil for keys the window does not own.
enum WindowCommand: Equatable {
    case search, allDisplays, general, guide, toggleInspector, reload, undo, hide, quit

    static func of(key: String, command: Bool, option: Bool, shift: Bool, control: Bool) -> WindowCommand? {
        guard command, !control, !shift else { return nil }
        switch (key.lowercased(), option) {
        case ("f", false): return .search
        case ("0", false): return .allDisplays
        case (",", false): return .general
        case ("/", false): return .guide
        case ("i", true): return .toggleInspector
        case ("r", false): return .reload
        case ("z", false): return .undo
        case ("w", false): return .hide
        case ("q", false): return .quit
        default: return nil
        }
    }
}

/// The main window: titled, resizable, with a transparent title bar over full-size content.
final class MainWindow: NSWindow {
    /// Command keys; returns true when handled.
    var command: (WindowCommand) -> Bool = { _ in false }
    /// Esc, after an open confirmation or choice in the view had its chance.
    var escape: () -> Void = {}
    /// Return outside text fields; returns true when handled.
    var returnKey: () -> Bool = { false }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// True while a text field is being edited, so Return, Esc and ⌘Z keep their text meaning.
    var editingText: Bool { firstResponder is NSText }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if let key = event.charactersIgnoringModifiers,
           let command = WindowCommand.of(key: key, command: flags.contains(.command), option: flags.contains(.option),
                                          shift: flags.contains(.shift), control: flags.contains(.control)),
           !(command == .undo && editingText),
           self.command(command) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty, event.keyCode == 53 { // Esc
                // Confirmations and choices in the view cancel first (their Cancel buttons own Esc).
                if contentView?.performKeyEquivalent(with: event) == true { return }
                escape()
                return
            }
            if flags.isEmpty, event.keyCode == 36 || event.keyCode == 76, !editingText, returnKey() { return }
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        escape()
    }
}

/// Owns the main window. API (§4.1): show(page:select:record:), hide(), isKey, isVisible, onKeyChange.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let model: AppModel
    let state = WindowState()
    /// Called with true when the window becomes key and false when it resigns.
    var onKeyChange: (Bool) -> Void = { _ in }

    private lazy var window: MainWindow = makeWindow()
    /// The main menu exists once the window does.
    private var menuInstalled = false

    init(model: AppModel) {
        self.model = model
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged),
                                               name: AppModel.languageChanged, object: model)
    }

    /// The menu titles are AppKit's own copies, so they are rebuilt in the new language.
    @objc private func languageChanged() {
        if menuInstalled { installMainMenu() }
    }

    var isKey: Bool { window.isKeyWindow }
    var isVisible: Bool { window.isVisible }

    /// Shows the window at a place. `select` selects a workspace on Workspaces pages (opening the Inspector) or
    /// a row on Health; `record` starts the shortcut recorder for that key on Shortcuts.
    func show(page: Page? = nil, select: String? = nil, record: String? = nil) {
        if let page {
            if page != model.page {
                model.page = page
                model.selection = select
            } else if select != nil {
                model.selection = select
            }
        } else if let select {
            model.selection = select
        }
        if select != nil, case .workspaces = model.page {
            model.inspectorVisible = true
        }
        if let record {
            model.recordingKey = record
        }
        if model.page == .health {
            model.health.refresh(after: 0)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Opens the window at the place an action names: `.showWindow` and `.editRule` (whose draft is already
    /// in `model.ruleDraft`).
    func show(_ action: AppAction) {
        switch action {
        case .showWindow(let page, let select, let record):
            show(page: page, select: select, record: record)
        case .editRule(let draft):
            if model.ruleDraft == nil { model.ruleDraft = draft }
            show(page: .rules)
        default:
            break
        }
    }

    func hide() {
        guard window.isVisible else { return }
        model.cancelPin(from: .window)
        state.resetRequest = nil
        window.orderOut(nil)
    }

    // MARK: Window

    static let autosaveName = "WorkspaceMenu.Main"

    private func makeWindow() -> MainWindow {
        let size = DS.Window.defaultSize
        let window = MainWindow(contentRect: NSRect(origin: .zero, size: size),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: true)
        window.title = "WorkspaceMenu"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.minSize = DS.Window.minimumSize
        window.backgroundColor = DS.NS.frame
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        window.tabbingMode = .disallowed
        window.delegate = self
        let hosting = NSHostingView(rootView: FollowsLanguage(model: model, content: MainView(model: model, state: state)))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
        window.center()
        window.setFrameAutosaveName(Self.autosaveName)

        window.command = { [weak self] command in self?.run(command) ?? false }
        window.escape = { [weak self] in self?.escape() }
        window.returnKey = { [weak self] in self?.returnKey() ?? false }
        installMainMenu()
        return window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.config.reloadIfChangedOnDisk()
        onKeyChange(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        onKeyChange(false)
    }

    // MARK: Keyboard (§4.16)

    private var onWorkspacesPage: Bool {
        if case .workspaces = model.page { return true }
        return false
    }

    private var inspectorOpen: Bool {
        onWorkspacesPage && model.inspectorVisible && model.selection != nil
    }

    private func run(_ command: WindowCommand) -> Bool {
        switch command {
        case .search:
            state.focusSearch()
        case .allDisplays:
            navigate(to: .workspaces(display: nil))
        case .general:
            navigate(to: .general)
        case .guide:
            navigate(to: .guide)
        case .toggleInspector:
            guard onWorkspacesPage else { return false }
            withDSAnimation(DS.Motion.reveal) { model.inspectorVisible.toggle() }
        case .reload:
            model.perform(.reload)
        case .undo:
            _ = model.feedback.performUndo()
        case .hide:
            hide()
        case .quit:
            model.perform(.quit)
        }
        return true
    }

    func navigate(to page: Page) { state.navigate(model, to: page) }

    private func escape() {
        let pending = model.pinRequest?.origin == .window
        switch WindowEscape.step(pendingChoice: pending, pendingReset: state.resetRequest != nil,
                                 inspectorOpen: inspectorOpen, searching: !state.search.isEmpty) {
        case .cancelChoice: model.resolvePin(nil)
        case .cancelReset: state.resetRequest = nil
        case .closeInspector: withDSAnimation(DS.Motion.reveal) { model.inspectorVisible = false }
        case .clearSearch: state.search = ""
        case .hide: hide()
        }
    }

    /// Return goes to the selected workspace, unless a choice is pending (its default option takes Return).
    private func returnKey() -> Bool {
        guard model.pinRequest == nil, state.resetRequest == nil, onWorkspacesPage, let selection = model.selection
        else { return false }
        model.perform(.select(selection))
        return true
    }

    // MARK: Menu

    /// A hidden main menu, so the app menu and the Edit menu (text editing, Undo) work while the window is key.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "WorkspaceMenu")
        appMenu.addItem(item(L.aboutWorkspaceMenu, #selector(showAbout), ""))
        appMenu.addItem(.separator())
        appMenu.addItem(item(L.settingsEllipsis, #selector(showSettings), ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: tr("Hide WorkspaceMenu", "隐藏 WorkspaceMenu"),
                                   action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(item(L.quitWorkspaceMenu, #selector(quitApp), "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: tr("Edit", "编辑"))
        edit.addItem(item(L.undo, #selector(undoAction(_:)), "z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: tr("Cut", "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: tr("Copy", "拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: tr("Paste", "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: tr("Select All", "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: tr("Window", "窗口"))
        windowMenu.addItem(item(tr("Close", "关闭"), #selector(closeWindow), "w"))
        windowMenu.addItem(NSMenuItem(title: tr("Minimize", "最小化"), action: #selector(NSWindow.performMiniaturize(_:)),
                                      keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: tr("Help", "帮助"))
        helpMenu.addItem(item(tr("Quick guide & shortcuts", "使用指南与快捷键"), #selector(showGuide), "/"))
        helpItem.submenu = helpMenu
        main.addItem(helpItem)

        NSApp.mainMenu = main
        menuInstalled = true
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func showAbout() { show(page: .general) }
    @objc private func showSettings() { navigate(to: .general); show() }
    @objc private func showGuide() { navigate(to: .guide); show() }
    @objc private func quitApp() { model.perform(.quit) }
    @objc private func closeWindow() { hide() }

    /// Undo edits text while a field is being edited; otherwise it undoes the last change (FeedbackCenter).
    @objc func undoAction(_ sender: Any?) {
        if window.isKeyWindow, let text = window.firstResponder as? NSText, let manager = text.undoManager,
           manager.canUndo {
            manager.undo()
            return
        }
        _ = model.feedback.performUndo()
    }
}

// MARK: - The window's view

/// Lets the transparent title bar area drag the window, since content fills it.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

extension View {
    /// Makes empty space in the title bar area drag the window.
    func windowDragBackground() -> some View {
        background(WindowDragArea())
    }
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    @FocusState private var focus: WindowState.Area?

    private var onWorkspaces: Bool {
        if case .workspaces = model.page { return true }
        return false
    }

    private var inspectorShown: Bool {
        onWorkspaces && model.inspectorVisible && model.selection != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SidebarView(model: model, state: state) { state.navigate(model, to: $0) }
                    .frame(width: DS.Width.sidebar)
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focus, equals: .sidebar)
                    .onKeyPress(.upArrow) { moveSidebar(-1) }
                    .onKeyPress(.downArrow) { moveSidebar(1) }
                    .onKeyPress(.tab, phases: .down) { cycle(from: .sidebar, back: $0.modifiers.contains(.shift)) }
                HStack(spacing: DS.Space.gutter) {
                    contentCard
                    if inspectorShown {
                        Group {
                            if let selection = model.selection {
                                InspectorView(model: model, state: state, workspace: selection)
                            }
                        }
                            .frame(width: DS.Width.inspector)
                            .focusable()
                            .focusEffectDisabled()
                            .focused($focus, equals: .inspector)
                            .onKeyPress(.tab, phases: .down) { cycle(from: .inspector, back: $0.modifiers.contains(.shift)) }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.top, DS.Space.gutter)
                .padding(.trailing, DS.Space.gutter)
            }
            StatusBarView(model: model, state: state)
        }
        .background(DS.frame)
        .ignoresSafeArea()
        .dsEnvironment(model)
        .onChange(of: state.focusToken) { _, _ in focus = state.focusArea }
        // The keyboard goes back to the workspace that was inspected
        .onChange(of: inspectorShown) { _, shown in if !shown, onWorkspaces, focus == .inspector || focus == nil { focus = .content } }
        .background(GeometryReader { proxy in
            Color.clear.onAppear { state.width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in state.width = width }
        })
        .dsAnimation(DS.Motion.reveal, value: inspectorShown)
    }

    private var contentCard: some View {
        VStack(spacing: 0) {
            ContentHeader(model: model, state: state, inspectorShown: inspectorShown)
            DSDivider()
            if model.stripMayBeHidden && model.page != .menuBar {
                DSBanner(status: .info, title: tr("Can’t see WorkspaceMenu in the menu bar?", "菜单栏里找不到 WorkspaceMenu？"),
                         caption: model.stripTooWide ?? L.stripPositionHint,
                         primary: (Page.menuBar.title, { state.navigate(model, to: .menuBar) }))
                    .padding(DS.Space.s)
            }
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: .content)
                .onKeyPress(.leftArrow) { moveSelection(dx: -1) }
                .onKeyPress(.rightArrow) { moveSelection(dx: 1) }
                .onKeyPress(.upArrow) { moveSelection(dy: -1) }
                .onKeyPress(.downArrow) { moveSelection(dy: 1) }
                .onKeyPress(.tab, phases: .down) { cycle(from: .content, back: $0.modifiers.contains(.shift)) }
        }
        .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.card))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .dsHairline(radius: DS.Radius.card)
    }

    @ViewBuilder
    private var page: some View {
        switch model.page {
        case .workspaces(let display):
            WorkspacesPage(model: model, state: state, displayId: display)
        case .general: GeneralPage(model: model)
        case .menuBar: MenuBarPage(model: model)
        case .behaviour: BehaviourPage(model: model)
        case .displays: DisplaysPage(model: model)
        case .layouts: LayoutsPage(model: model)
        case .rules: RulesPage(model: model)
        case .shortcuts: ShortcutsPage(model: model)
        case .health: HealthPage(model: model)
        case .advanced: AdvancedPage(model: model)
        case .guide: GuidePage(model: model)
        }
    }

    /// ↑/↓ in the sidebar move between places.
    private func moveSidebar(_ delta: Int) -> KeyPress.Result {
        let places = SidebarView.places(model: model, query: state.search)
        guard !places.isEmpty else { return .ignored }
        let index = places.firstIndex(of: model.page) ?? (delta > 0 ? -1 : places.count)
        state.navigate(model, to: places[min(max(index + delta, 0), places.count - 1)])
        return .handled
    }

    /// Arrows on the Workspaces page move the selection.
    private func moveSelection(dx: Int = 0, dy: Int = 0) -> KeyPress.Result {
        guard onWorkspaces else { return .ignored }
        let order = WorkspacesPage.order(model: model, state: state)
        let beside = model.selection.flatMap { WorkspacesPage.neighbour(of: $0, dx: dx, dy: dy, frames: state.places, order: order) }
        // At the edge of the map ↑ and ↓ stay. Without a place on it, or a selection, the order decides
        let isPlaced = model.selection.map { state.places[$0] != nil } ?? false
        guard let next = beside ?? (isPlaced ? model.selection : WorkspacesPage.step(order, from: model.selection, by: dx + dy)) else { return .ignored }
        withDSAnimation(DS.Motion.reveal) {
            model.selection = next
            model.inspectorVisible = true
        }
        return .handled
    }

    /// Tab cycles sidebar → content → inspector (§4.16).
    private func cycle(from area: WindowState.Area, back: Bool) -> KeyPress.Result {
        let areas: [WindowState.Area] = inspectorShown ? [.sidebar, .content, .inspector] : [.sidebar, .content]
        guard let index = areas.firstIndex(of: area) else { return .ignored }
        focus = areas[(index + (back ? areas.count - 1 : 1)) % areas.count]
        return .handled
    }
}

/// The 36 pt content header: one title, and the page's commands on the right (§4.3).
private struct ContentHeader: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let inspectorShown: Bool
    @AppStorage(WorkspacesPage.showEmptyKey) private var showEmpty = false

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Text(MainView.title(of: model.page, displays: model.displays))
                .font(DS.Font.title).foregroundStyle(DS.text)
                .lineLimit(1).truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DS.Space.m)
            if case .workspaces = model.page {
                ChipToggle(title: L.showEmpty, isOn: Binding(get: { showEmpty }, set: {
                    model.setFlag(WorkspacesPage.showEmptyKey, $0, default: false, title: L.showEmpty)
                }))
                DSIconButton(symbol: "sidebar.right",
                             help: (inspectorShown ? tr("Hide inspector", "隐藏检查器") : tr("Show inspector", "显示检查器")) + " (⌥⌘I)") {
                    withDSAnimation(DS.Motion.reveal) {
                        if model.selection == nil {
                            model.selection = model.focused?.name
                            model.inspectorVisible = true
                        } else {
                            model.inspectorVisible.toggle()
                        }
                    }
                }
                .disabled(model.selection == nil && model.focused == nil)
            }
        }
        .padding(.horizontal, DS.Space.l)
        .frame(height: DS.Height.windowHeader)
        .windowDragBackground()
    }
}

extension MainView {
    /// The content header title: the page title, or the display's name on a display page.
    static func title(of page: Page, displays: [DisplayInfo]) -> String {
        if case .workspaces(let id?) = page {
            return displays.first { $0.id == id }?.name ?? L.allDisplays
        }
        return page.title
    }
}

/// A small on/off chip, for page options such as "Show empty".
struct ChipToggle: View {
    let title: String
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            withDSAnimation(DS.Motion.quick) { isOn.toggle() }
        } label: {
            HStack(spacing: DS.Space.xs) {
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                }
                Text(title).font(DS.Font.caption)
            }
            .foregroundStyle(isOn ? DS.text : DS.textMuted)
            .padding(.horizontal, DS.Space.m)
            .frame(height: 22)
            .background(Capsule().fill(isOn ? DS.selected : hovering ? DS.hover : .clear))
            .overlay(Capsule().strokeBorder(DS.input, lineWidth: DS.hairlineWidth))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
