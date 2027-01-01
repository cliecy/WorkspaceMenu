import AppKit
import SwiftUI

// The Workspaces page (spec §4.5): one card per display with a tile per workspace, an Empty row, dashed
// cards for displays that are not connected, and drag-to-pin. Every drop goes through model.requestPin, so a
// drop that would drop or reorder a pin asks first [R3].

struct WorkspacesPage: View {
    static let showEmptyKey = "workspaceMenu.window.showEmpty"
    /// The narrowest tile.
    static let tileWidth: CGFloat = 156

    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    /// nil for All displays, otherwise a DisplayInfo id.
    let displayId: String?
    @AppStorage(WorkspacesPage.showEmptyKey) private var showEmpty = false

    private var panelBody: PanelBody {
        PanelBody.of(connection: model.connection, problem: model.problem, integrated: model.integrated,
                     axTrusted: model.axTrusted)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroll in ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    if model.showsFullscreenBar {
                        FullscreenEscapeBar(model: model, preferredScreen: displayId == nil ? nil : shownDisplays.first?.screen,
                                            perform: model.perform)
                    }
                    if !model.onboarded {
                        SetupCard(model: model)
                    }
                    switch panelBody {
                    case .normal:
                        if model.connection == .paused {
                            DSBanner(status: .info, title: L.status(.paused, engine: model.engine, problem: .none),
                                     primary: (L.resume(model.engine), { model.perform(.togglePause) }))
                        }
                        Group {
                            if state.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                cards(width: proxy.size.width - 2 * DS.Space.xl)
                            } else {
                                results
                            }
                        }
                        .opacity(model.connection == .paused ? 0.6 : 1)
                    case .accessibility where !model.onboarded && model.integrated && !model.axTrusted:
                        // The setup card already presents the permission request.
                        EmptyView()
                    default:
                        WindowEmptyState(model: model, body: panelBody)
                    }
                }
                .padding(DS.Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .coordinateSpace(name: Self.map)
            }
            // The rows break elsewhere when the Inspector opens or closes. The selected workspace stays in view
            .onChange(of: proxy.size.width) { reveal(scroll) }
            .onChange(of: model.selection) { reveal(scroll) }
            }
        }
    }

    private func reveal(_ scroll: ScrollViewProxy) {
        guard let selection = model.selection else { return }
        DispatchQueue.main.async { withDSAnimation(DS.Motion.reveal) { scroll.scrollTo(selection) } }
    }

    // MARK: Display cards

    private var shownDisplays: [DisplayInfo] {
        let displays = model.displays
        guard let displayId else { return displays.filter(\.connected) }
        return displays.filter { $0.id == displayId }
    }

    /// Displays that are not connected but keep pins, shown as dashed cards on All displays.
    private var unplugged: [DisplayInfo] {
        guard displayId == nil else { return [] }
        return model.displays.filter { !$0.connected && SidebarView.pinCount(model, $0) > 0 }
    }

    /// What filled and outlined pills mean, and how to go to a workspace.
    private var legend: some View {
        HStack(spacing: DS.Space.m) {
            HStack(spacing: DS.Space.xs) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(DS.primary).frame(width: 12, height: 12)
                Text(L.focusedTag).dsCaption()
            }
            HStack(spacing: DS.Space.xs) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(DS.text, lineWidth: 1)
                    .frame(width: 12, height: 12)
                Text(tr("Showing on its display", "在其显示器上显示中")).dsCaption()
            }
            Text("·").dsCaption()
            Text(tr("Double-click to go", "双击前往")).dsCaption()
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func cards(width: CGFloat) -> some View {
        let displays = shownDisplays
        let connected = displays.filter(\.connected)
        legend
        if Self.sideBySide(displays: connected.count, width: width, inspector: model.inspectorVisible && model.selection != nil) {
            HStack(alignment: .top, spacing: DS.Space.l) {
                ForEach(connected) { display in
                    DisplayCard(model: model, state: state, display: display, showEmpty: showEmpty)
                        .frame(maxWidth: .infinity, alignment: .top)
                }
            }
        } else {
            ForEach(connected) { display in
                DisplayCard(model: model, state: state, display: display, showEmpty: showEmpty)
            }
        }
        ForEach(displays.filter { !$0.connected } + unplugged) { display in
            UnpluggedCard(model: model, state: state, display: display)
        }
        if displayId == nil {
            let names = Self.notRunning(known: model.knownWorkspaces, running: model.spaces.map(\.name),
                                        shownElsewhere: unplugged.flatMap { model.kept(for: $0) })
            if !names.isEmpty { NotRunningCard(model: model, state: state, names: names) }
        }
        if state.dragging != nil {
            AnyDisplayZone()
                .anyDisplayDropTarget(model: model)
                .transition(.opacity)
        }
    }

    // MARK: Search

    @ViewBuilder
    private var results: some View {
        let query = state.search
        let screen = shownDisplays.first?.screen
        let matches = model.filtered(query, screen: displayId == nil ? nil : screen ?? -1)
        if matches.isEmpty {
            DSEmptyState(symbol: "magnifyingglass", title: L.nothingMatches(query),
                         primary: (L.clearSearch, { state.search = "" }))
        } else {
            LazyVGrid(columns: Self.grid, alignment: .leading, spacing: DS.Space.gutter) {
                ForEach(matches, id: \.name) { space in
                    WorkspaceTileView(model: model, state: state, space: space, display: model.display(of: space.name))
                }
            }
        }
    }

    /// Workspaces with saved settings or config entries that are not running and no unplugged card shows,
    /// so their Inspector stays reachable.
    static func notRunning(known: [String], running: [String], shownElsewhere: [String]) -> [String] {
        let hidden = Set(running).union(shownElsewhere)
        return known.filter { !hidden.contains($0) }
    }

    static var grid: [GridItem] {
        [GridItem(.adaptive(minimum: tileWidth), spacing: DS.Space.gutter, alignment: .top)]
    }

    // MARK: Layout and keyboard helpers

    static let map = "workspaces"

    /// Cards sit side by side with 2 or more displays when the content is at least 600 pt wide beside the Inspector. That is asked
    /// also while it is closed, so no display changes its place when it opens.
    static func sideBySide(displays: Int, width: CGFloat, inspector: Bool) -> Bool {
        displays >= 2 && width - (inspector ? 0 : DS.Width.inspector + DS.Space.gutter) >= 600
    }

    /// The workspace that the eye finds in this direction. Left and right go on in the page's order at the end of a row.
    static func neighbour(of current: String, dx: Int, dy: Int, frames: [String: CGRect], order: [String]) -> String? {
        guard let from = frames[current] else { return nil }
        let others = frames.filter { $0.key != current && order.contains($0.key) }
        func isBeside(_ frame: CGRect) -> Bool { min(frame.maxY, from.maxY) - max(frame.minY, from.minY) > min(frame.height, from.height) / 2 }
        if dx != 0 {
            let row = others.filter { isBeside($0.value) && ($0.value.midX - from.midX) * CGFloat(dx) > 0 }
            return row.min { abs($0.value.midX - from.midX) < abs($1.value.midX - from.midX) }?.key ?? step(order, from: current, by: dx)
        }
        let beyond = others.filter { !isBeside($0.value) && ($0.value.midY - from.midY) * CGFloat(dy) > 0 }
        func distance(_ frame: CGRect) -> CGFloat { dy > 0 ? frame.minY - from.maxY : from.minY - frame.maxY }
        // Tiles under each other go before a nearer one at the side, such as the card of the other display
        func aside(_ frame: CGRect) -> CGFloat { max(0, max(frame.minX - from.maxX, from.minX - frame.maxX)) }
        let under = beyond.filter { aside($0.value) == 0 }
        return (under.isEmpty ? beyond : under).min { a, b in
            let (near, far) = (distance(a.value), distance(b.value))
            return abs(near - far) > 1 ? near < far : abs(a.value.midX - from.midX) < abs(b.value.midX - from.midX)
        }?.key
    }

    /// Which workspaces show as tiles on a display, and which go in its Empty row. Focused and shown
    /// workspaces are always tiles; empty ones are tiles only with Show empty on.
    static func split(_ spaces: [Workspace], showEmpty: Bool) -> (tiles: [Workspace], empty: [Workspace]) {
        let tiles = spaces.filter { !$0.apps.isEmpty || $0.visible || $0.focus || showEmpty }
        let empty = spaces.filter { $0.apps.isEmpty && !$0.visible && !$0.focus && !showEmpty }
        return (tiles, empty)
    }

    /// Desktop names in the order the page shows them, for the arrow keys.
    static func order(model: AppModel, state: WindowState) -> [String] {
        let query = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .workspaces(let displayId) = model.page else { return [] }
        let displays = model.displays.filter { $0.connected && (displayId == nil || $0.id == displayId) }
        if !query.isEmpty {
            let screens = Set(displays.compactMap(\.screen))
            return model.filtered(query).filter { displayId == nil || screens.contains($0.screen) }.map(\.name)
        }
        let showEmpty = UserDefaults.standard.bool(forKey: showEmptyKey)
        return displays.flatMap { display -> [String] in
            let split = split(model.spaces(on: display), showEmpty: showEmpty)
            return split.tiles.map(\.name) + split.empty.map(\.name)
        }
    }

    /// The next selection when moving by `delta` through `order`. With nothing selected, it starts at an end.
    static func step<T: Equatable>(_ order: [T], from current: T?, by delta: Int) -> T? {
        guard !order.isEmpty, delta != 0 else { return nil }
        guard let current, let index = order.firstIndex(of: current) else {
            return delta > 0 ? order.first : order.last
        }
        return order[min(max(index + delta, 0), order.count - 1)]
    }
}

// MARK: - A display card

private struct DisplayCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let display: DisplayInfo
    let showEmpty: Bool

    var body: some View {
        let spaces = model.spaces(on: display)
        let split = WorkspacesPage.split(spaces, showEmpty: showEmpty)
        let inUse = spaces.filter { !$0.apps.isEmpty }.count
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: display.glyph).font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                    .accessibilityHidden(true)
                Text(display.name + (display.builtIn ? L.builtInSuffix : display.portrait ? L.portraitSuffix : "")
                     + (inUse > 0 ? L.inUse(inUse) : ""))
                    .dsSection().lineLimit(1).truncationMode(.middle)
                    .help(display.name)
                Spacer(minLength: DS.Space.s)
                if display.main && model.displays.filter(\.connected).count > 1 {
                    Text(L.mainDisplay).dsCaption()
                }
            }
            .frame(height: DS.Height.cardHeader)
            if split.tiles.isEmpty && split.empty.isEmpty {
                Text(L.noAppsOnDisplay).dsCaption()
            }
            if !split.tiles.isEmpty {
                LazyVGrid(columns: WorkspacesPage.grid, alignment: .leading, spacing: DS.Space.gutter) {
                    ForEach(split.tiles, id: \.name) { space in
                        WorkspaceTileView(model: model, state: state, space: space, display: display)
                    }
                }
            }
            if !split.empty.isEmpty {
                if split.tiles.isEmpty {
                    Text(L.noAppsOnDisplay).dsCaption()
                }
                HStack(alignment: .top, spacing: DS.Space.m) {
                    Text(L.empty).dsCaption().frame(minWidth: 32, alignment: .leading)
                        .frame(height: DS.Height.compactPill)
                    PillFlow(spacing: DS.Space.xs) {
                        ForEach(split.empty, id: \.name) { space in
                            EmptyPill(model: model, state: state, name: space.name, fallback: model.isFallback(space.name))
                        }
                    }
                }
            }
        }
        .padding(DS.Space.l)
        .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.card))
        .dsHairline(radius: DS.Radius.card)
        .workspaceDropTarget(model: model, choice: display.choice, name: display.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(display.name)
    }
}

/// A dashed card for a display that is not connected: the workspaces kept for it, and a drop target.
private struct UnpluggedCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let display: DisplayInfo

    var body: some View {
        let kept = model.kept(for: display)
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "display.trianglebadge.exclamationmark").font(.system(size: DS.Icon.caption))
                    .foregroundStyle(DS.textMuted).accessibilityHidden(true)
                Text(L.notConnected(display.name)).dsSection().lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DS.Space.s)
            }
            .frame(height: DS.Height.cardHeader)
            if kept.isEmpty {
                Text(L.noAppsOnDisplay).dsCaption()
            } else {
                Text(L.goBackWhenConnected).dsCaption().fixedSize(horizontal: false, vertical: true)
                    .help(model.unpluggedNote(for: display))
                PillFlow(spacing: DS.Space.xs) {
                    ForEach(kept, id: \.self) { name in
                        EmptyPill(model: model, state: state, name: name)
                    }
                }
            }
        }
        .padding(DS.Space.l)
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
            .strokeBorder(DS.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .workspaceDropTarget(model: model, choice: display.choice, name: display.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.notConnected(display.name))
    }
}

/// Workspaces that are not running but have saved settings. Selecting one opens its Inspector.
private struct NotRunningCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let names: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text(L.notRunning).dsSection().frame(height: DS.Height.cardHeader)
            Text(L.notRunningCardCaption).dsCaption().fixedSize(horizontal: false, vertical: true)
            PillFlow(spacing: DS.Space.xs) {
                ForEach(names, id: \.self) { name in
                    EmptyPill(model: model, state: state, name: name)
                }
            }
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
            .strokeBorder(DS.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.notRunning)
    }
}

/// The "Any display" zone, shown while a workspace is dragged.
private struct AnyDisplayZone: View {
    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "rectangle.on.rectangle.angled").font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(L.anyDisplay).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
                Text(tr("Drop here to let a workspace open on any display.", "拖到这里，让工作区可在任意显示器上打开。"))
                    .dsCaption()
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
            .strokeBorder(DS.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tiles and pills

private func pillState(_ space: Workspace) -> WorkspacePill.State {
    space.focus ? .focused : space.visible ? .shown : space.apps.isEmpty ? .empty : .occupied
}

extension View {
    /// Drags a workspace by name (like `workspaceDraggable`), and tells the page a drag is under way so the
    /// "Any display" zone shows.
    fileprivate func windowWorkspaceDrag(_ name: String, state: WindowState) -> some View {
        onDrag {
            PinAnchors.shared.dragging = name
            state.beginDrag(name)
            return NSItemProvider(object: name as NSString)
        }
    }

    /// Where it is, for the arrow keys and for scrolling to it.
    fileprivate func onTheMap(_ name: String, _ state: WindowState) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspacesPage.map)) } action: { state.places[name] = $0 }
            .onDisappear { state.places[name] = nil }
            .id(name)
    }

    /// Click selects (opening the Inspector); double-click goes to the workspace.
    fileprivate func workspaceClicks(_ name: String, model: AppModel) -> some View {
        onTapGesture(count: 2) { model.perform(.select(name)) }
            .simultaneousGesture(TapGesture().onEnded {
                withDSAnimation(DS.Motion.reveal) {
                    model.selection = name
                    model.inspectorVisible = true
                }
            })
    }
}

/// One workspace: pill, Focused/Showing, a pin when it is kept on this display (an arrow when it waits for another
/// display), app icons and names, and the layout it keeps after a lock, as in the Panel, or "Free placement".
private struct WorkspaceTileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let space: Workspace
    let display: DisplayInfo?
    @State private var hovering = false

    private var selected: Bool { model.selection == space.name }

    private var keptHere: Bool {
        guard let display else { return false }
        let patterns = model.pinnedPatterns(space.name)
        return !patterns.isEmpty
            && DisplaysPage.effectiveDisplay(patterns, displays: model.displays.filter(\.connected))?.id == display.id
    }

    private var behaviour: String? {
        if model.unified {
            let line = model.workspaceCardLine(space.name)
            return model.keepLayout(space.name) ? L.keepLayout + " · " + line : line
        }
        guard model.integrated, let modes = model.modes, let mode = model.mode(of: space.name) else { return nil }
        let layout: String?
        switch mode {
        case .automatic: layout = modes.settings.tiling(for: space.name).map(LayoutSpec.tilingTitle)
        case .onDemand: layout = modes.preferredLayout(space.name).title
        case .native: layout = nil
        }
        return L.behaviourCaption(mode, layout: layout, following: model.followsDefault(space.name))
    }

    private var tooltip: String {
        ([L.workspace(space.name)] + (space.apps.isEmpty ? [] : [space.apps.joined(separator: ", ")]))
            .joined(separator: " · ")
    }

    private var accessibilityText: String {
        var text = L.workspace(space.name)
        if !space.apps.isEmpty { text += ", " + space.apps.joined(separator: ", ") }
        if let behaviour { text += ", " + behaviour }
        return text
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
        let fill: Color = selected ? DS.selected : hovering ? DS.hover : .clear
        let border: Color = selected ? DS.input : DS.hairline
        let traits: AccessibilityTraits = selected ? [.isButton, .isSelected] : .isButton
        tileContent
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(border, lineWidth: selected ? 1 : DS.hairlineWidth))
            .contentShape(shape)
            .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
            .workspaceClicks(space.name, model: model)
            .windowWorkspaceDrag(space.name, state: state)
            .contextMenu { WorkspaceContextMenu(model: model, state: state, workspace: space.name) }
            .help(tooltip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(traits)
            .accessibilityAction { model.perform(.select(space.name)) }
            .onTheMap(space.name, state)
    }

    private var tileContent: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            topRow
            apps
            Spacer(minLength: 0)
            if model.unified {
                HStack(spacing: DS.Space.xs) {
                    if model.keepLayout(space.name) {
                        Image(systemName: "lock.fill").font(.system(size: 8, weight: .semibold)).foregroundStyle(DS.textMuted)
                    }
                    Text(model.workspaceCardLine(space.name)).dsCaption().lineLimit(1).truncationMode(.tail)
                }
                .help(behaviour ?? "")
            } else if let behaviour {
                Text(behaviour).dsCaption().lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private var topRow: some View {
        HStack(spacing: DS.Space.s) {
            WorkspacePill(name: space.name, state: pillState(space))
            if space.focus {
                Text(L.focusedTag).dsCaption()
            } else if space.visible {
                Text(L.showingTag).dsCaption()
            }
            Spacer(minLength: 0)
            if hovering && !space.focus {
                DSButton(L.go, kind: .plain) { model.perform(.select(space.name)) }
                    .help(L.goToWorkspace(space.name))
                    .transition(.opacity)
            }
            if model.isFallback(space.name) {
                let sentence = model.fallbackTooltip(space.name)
                Image(systemName: "arrow.turn.down.right").font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                    .help(sentence + " " + L.dragToChange)
                    .accessibilityLabel(sentence)
            } else if keptHere {
                let sentence = model.orderSentence(space.name)
                Image(systemName: "pin.fill").font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
                    .help(sentence + " " + L.dragToChange)
                    .accessibilityLabel(sentence)
            }
        }
    }

    @ViewBuilder
    private var apps: some View {
        if space.apps.isEmpty {
            Text(L.empty).dsCaption()
        } else {
            let icons: [NSImage] = space.pids.compactMap { model.icons[$0] }
            HStack(alignment: .top, spacing: DS.Space.s) {
                AppIconStack(icons: icons, max: 5, size: 18)
                Text(space.apps.joined(separator: ", ")).dsCaption().lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A compact pill for an empty workspace (or one kept for a display that is not connected).
private struct EmptyPill: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let name: String
    /// On a connected display only because its first choice is not connected: shows an arrow and the order.
    var fallback = false

    var body: some View {
        let selected = model.selection == name
        HStack(spacing: 2) {
            WorkspacePill(name: name, state: .empty, compact: true)
            if fallback {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DS.textMuted).padding(.trailing, DS.Space.xs)
            }
        }
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
                .strokeBorder(selected ? DS.text : .clear, lineWidth: 1))
            .help(fallback ? model.fallbackTooltip(name) : L.workspace(name))
            .contentShape(Rectangle())
            .workspaceClicks(name, model: model)
            .windowWorkspaceDrag(name, state: state)
            .contextMenu { WorkspaceContextMenu(model: model, state: state, workspace: name) }
            .onTheMap(name, state)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.perform(.select(name)) }
    }
}

/// The right-click menu of a workspace: the Panel's items, plus "Reset workspace…" (§4.5).
private struct WorkspaceContextMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: WindowState
    let workspace: String

    var body: some View {
        Button(L.goToWorkspace(workspace)) { model.perform(.select(workspace)) }
        if model.unified {
            Toggle(L.keepLayout, isOn: Binding(get: { model.keepLayout(workspace) }, set: { model.setKeepLayout($0, workspace) }))
        } else if model.integrated {
            let effective = model.mode(of: workspace)
            let stored = model.storedMode(workspace)
            Menu(L.windowBehaviour) {
                ForEach(WindowMode.progressiveOrder, id: \.self) { mode in
                    Toggle(mode.title, isOn: Binding(get: { effective == mode }, set: { _ in
                        InspectorView.setMode(mode, workspace, model: model)
                    }))
                }
                Divider()
                Toggle(L.useDefaultItem(model.defaultMode), isOn: Binding(get: { stored == nil }, set: { _ in
                    model.useDefault(workspace)
                }))
                .disabled(stored == nil)
            }
        }
        let pinned = model.pinnedPatterns(workspace)
        Menu(L.keepOnDisplay) {
            ForEach(model.pinChoices) { choice in
                Toggle(choice.title, isOn: Binding(get: { pinned == choice.patterns }, set: { _ in
                    model.requestPin(workspace, choice, origin: .window)
                }))
            }
            Divider()
            Button(L.severalInOrder) { select() }
        }
        .disabled(model.configLockReason != nil)
        Divider()
        Button(L.resetWorkspaceEllipsis) {
            select()
            state.resetRequest = workspace
        }
    }

    private func select() {
        withDSAnimation(DS.Motion.reveal) {
            model.selection = workspace
            model.inspectorVisible = true
        }
    }
}

// MARK: - States

/// The window's version of the Panel's empty states (§5): connecting, no Accessibility, AeroSpace not
/// running or not installed, and the command-line problems.
struct WindowEmptyState: View {
    @ObservedObject var model: AppModel
    let body_: PanelBody

    init(model: AppModel, body: PanelBody) {
        self.model = model
        self.body_ = body
    }

    var body: some View {
        switch body_ {
        case .normal:
            EmptyView()
        case .connecting:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                DSEmptyState(symbol: "hourglass", title: L.connecting,
                             caption: model.retryAt.map { L.retrying(in: max(0, Int(ceil($0.timeIntervalSince(context.date))))) },
                             primary: (L.tryAgainNow, { model.perform(.reconnect) }))
            }
        case .accessibility:
            let isReplaced = model.accessProblem == .replaced
            DSEmptyState(symbol: isReplaced ? "arrow.clockwise" : "hand.raised", title: L.accessTitle(model.accessProblem),
                         message: L.accessMessage(model.accessProblem, offersRestart: model.accessOffersRestart),
                         caption: isReplaced ? nil : L.waitingForPermission,
                         primary: (model.accessFix.title, { model.perform(model.accessFix.action) }),
                         secondary: isReplaced || !model.accessOffersRestart ? nil
                             : (GuidedPermission.restartButton, { model.perform(.relaunch) }))
        case .notRunning:
            DSEmptyState(symbol: "power", title: L.problemSentence(.aeroSpaceNotRunning),
                         primary: (L.openAeroSpace, { model.perform(.launchAeroSpace) }),
                         secondary: (L.useBuiltInInstead, { model.perform(.showWindow(.general)) }))
        case .notInstalled:
            DSEmptyState(symbol: "shippingbox", title: L.problemSentence(.aeroSpaceNotInstalled),
                         primary: (L.getAeroSpace, { model.perform(.openURL(PanelView.aeroSpaceURL)) }),
                         secondary: (L.useBuiltInInstead, { model.perform(.showWindow(.general)) }))
        case .failed(let problem):
            DSEmptyState(symbol: "exclamationmark.triangle", title: L.problemSentence(problem),
                         primary: (L.tryAgainNow, { model.perform(.reconnect) }),
                         secondary: (L.details, { model.perform(.showWindow(.health, select: "engine")) }))
        }
    }
}

/// Lays out pills left to right, wrapping to new lines.
struct PillFlow: Layout {
    var spacing: CGFloat = DS.Space.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + spacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + spacing
                x = bounds.minX
                line = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
