import SwiftUI

// The selected workspace's windows in the Panel, as cards big enough to recognise and drag. A card does what a
// window row did: drag it onto a workspace to move the window. Float, return and the app rule are in its right-click
// menu and its accessibility actions, never on the card. Clicking it only selects its workspace.

/// How the cards of one workspace are laid out. It depends only on the windows' shapes and the space, never on
/// whether a picture has arrived, so nothing moves while they load.
struct WindowCardLayout: Equatable {
    struct Card: Equatable {
        var width: CGFloat
        /// The part for the picture or the large icon. Beside the name when `Row.beside`, else above it.
        var stage: CGSize
    }

    struct Row: Equatable {
        /// Index of its first window.
        var first: Int
        var cards: [Card]
        var height: CGFloat
        /// The name sits beside the picture instead of under it.
        var beside: Bool
    }

    static let gap: CGFloat = 8
    /// The line with the name under a picture.
    static let strip: CGFloat = 26
    /// Room for the name beside a picture.
    static let text: CGFloat = 84
    /// Without pictures the cards of a row share it evenly; none is narrower than this, so three fit in the
    /// narrowest Panel.
    static let minEqual: CGFloat = 132
    /// A tall window's card is still easy to grab and has room for its name, and four fit in the narrowest Panel.
    static let minCard: CGFloat = 102
    static let maxHeight: CGFloat = 440
    static let maxPicture: CGFloat = 210
    static let maxSinglePicture: CGFloat = 150
    /// From five windows on, smaller pictures than this scroll instead.
    static let minPicture: CGFloat = 56

    var rows: [Row]
    /// What shows at once; the rest scrolls.
    var height: CGFloat

    var contentHeight: CGFloat { Self.height(of: rows) }
    var scrolls: Bool { height < contentHeight }

    static func height(of rows: [Row]) -> CGFloat {
        rows.reduce(0) { $0 + $1.height } + gap * CGFloat(max(0, rows.count - 1))
    }

    /// The layouts to try, roomiest first; the Panel takes the first that fits its display. `shapes` holds each
    /// window's width divided by its height, or is nil without pictures.
    static func options(count: Int, shapes: [CGFloat]? = nil, width: CGFloat) -> [WindowCardLayout] {
        guard count > 0 else { return [] }
        guard let shapes, shapes.count == count else { return equal(count: count, width: width) }
        // One window gets the whole width, but a wide card with its name beside the picture, not a poster
        // (`maxSinglePicture`).
        return fitted(shapes.map { min(4, max(0.2, $0)) }, width: width)
    }

    // MARK: Without pictures

    private static func equal(count: Int, width: CGFloat) -> [WindowCardLayout] {
        // Even rows that each fill the width (`FillRows`): five as 3 and 2, four as 2 and 2.
        let split = FillRows.split(count, perRow: FillRows.perRow(width: width, minimum: minEqual, spacing: gap))
        func grid(height: CGFloat, beside: Bool, shown: CGFloat? = nil) -> WindowCardLayout {
            var first = 0
            let rows = split.map { items -> Row in
                defer { first += items }
                let cards = FillRows.widths(items, width: width, spacing: gap).map { card in
                    Card(width: card, stage: beside ? CGSize(width: min((card * 0.44).rounded(), card - text, 2 * height), height: height)
                                                    : CGSize(width: card, height: height - strip))
                }
                return Row(first: first, cards: cards, height: height, beside: beside)
            }
            return WindowCardLayout(rows: rows, height: shown.map { partly(rows, shown: $0) } ?? Self.height(of: rows))
        }
        if count == 1 { return [112, 80].map { grid(height: $0, beside: true) } }
        let rows = split.count
        var options: [WindowCardLayout] = []
        if rows <= 2 { options += [116, 100].map { grid(height: $0, beside: false) } }
        if rows <= 3 {
            options += [76, 60].map { grid(height: $0, beside: true) }
        } else {
            options.append(grid(height: 76, beside: true, shown: 2.5))
        }
        if rows > 2 { options.append(grid(height: 76, beside: true, shown: 1.5)) }
        return options
    }

    /// The height that shows `shown` rows; half a row says that there is more.
    private static func partly(_ rows: [Row], shown: CGFloat) -> CGFloat {
        let whole = Int(shown)
        guard whole < rows.count else { return height(of: rows) }
        return (height(of: Array(rows.prefix(whole))) + gap + rows[whole].height / 2).rounded()
    }

    // MARK: With pictures

    /// Each card is as wide as its window's shape asks for at the row's height, so the pictures fill their cards and
    /// the cards fill the row.
    private static func fitted(_ shapes: [CGFloat], width: CGFloat) -> [WindowCardLayout] {
        var options: [WindowCardLayout] = []
        func add(_ layout: WindowCardLayout) {
            if options.last.map({ layout.height < $0.height }) ?? true { options.append(layout) }
        }
        if shapes.count <= maxInOneView {
            for budget in stride(from: maxHeight, through: 80, by: -20) {
                guard let rows = best(shapes, width: width, height: budget) else { continue }
                if shapes.count <= 4 || rows.allSatisfy({ $0.cards[0].stage.height >= minPicture }) {
                    add(WindowCardLayout(rows: rows, height: height(of: rows)))
                }
            }
        }
        if shapes.count > 4 {
            let rows = scrolling(shapes, width: width)
            for shown in [2.5, 1.5] { add(WindowCardLayout(rows: rows, height: partly(rows, shown: shown))) }
        }
        return options
    }

    private static let maxInOneView = 8

    /// Prefers large pictures, and even more so cards that are mostly picture, `area` being the pictures' share.
    private static func score(area: CGFloat, width: CGFloat, height: CGFloat) -> CGFloat {
        area * pow(area / (width * height), 6)
    }

    /// The rows, in window order, that show the windows best within `height`.
    private static func best(_ shapes: [CGFloat], width: CGFloat, height: CGFloat) -> [Row]? {
        var best: (rows: [Row], score: CGFloat)?
        // Every way to break the windows into rows: bit i says that a row ends after window i.
        for breaks in 0..<(1 << (shapes.count - 1)) {
            var ranges: [Range<Int>] = []
            var first = 0
            for index in shapes.indices where index == shapes.count - 1 || breaks & (1 << index) != 0 {
                ranges.append(first..<(index + 1))
                first = index + 1
            }
            guard ranges.allSatisfy({ CGFloat($0.count) * (minCard + gap) - gap <= width }) else { continue }
            // Rows that need less than their share leave it to the others.
            var room = height - gap * CGFloat(ranges.count - 1)
            var rows: [Row] = [], area: CGFloat = 0
            let order = ranges.sorted { filling(shapes[$0], width: width) < filling(shapes[$1], width: width) }
            for (index, range) in order.enumerated() {
                guard let (row, shown) = row(range, shapes, width: width, height: room / CGFloat(order.count - index),
                                             alone: shapes.count == 1) else { break }
                rows.append(row)
                area += shown
                room -= row.height
            }
            guard rows.count == ranges.count else { continue }
            // Rows of similar height look calmer than one large and one small.
            let pictures = rows.map { $0.cards[0].stage.height }
            let even = (pictures.min() ?? 1) / (pictures.max() ?? 1)
            let score = score(area: area, width: width, height: Self.height(of: rows)) * even
            guard score > best?.score ?? 0 else { continue }
            best = (rows.sorted { $0.first < $1.first }, score)
        }
        return best?.rows
    }

    /// The picture height at which cards of these shapes, none narrower than `minCard`, fill the width.
    private static func filling(_ shapes: ArraySlice<CGFloat>, width: CGFloat) -> CGFloat {
        let room = width - gap * CGFloat(shapes.count - 1)
        // Narrow windows take the minimum; the others share the rest. Repeat until none falls below it.
        var free = Array(shapes), narrow: CGFloat = 0
        while !free.isEmpty {
            let height = (room - narrow * minCard) / free.reduce(0, +)
            let wide = free.filter { $0 * height >= minCard }
            if wide.count == free.count { return height }
            narrow += CGFloat(free.count - wide.count)
            free = wide
        }
        return (minCard / (shapes.max() ?? 1)).rounded(.down)
    }

    /// One row at most `height` tall, and the area its pictures cover. Among other windows, one gets a row of its own
    /// only when it is wide enough to fill it; `alone` allows it anyway.
    private static func row(_ range: Range<Int>, _ shapes: [CGFloat], width: CGFloat, height: CGFloat,
                            alone: Bool) -> (Row, CGFloat)? {
        let shapes = shapes[range], count = CGFloat(range.count)
        let room = width - gap * (count - 1), sum = shapes.reduce(0, +)
        let limit = alone && count == 1 ? maxSinglePicture : maxPicture
        var options: [(Row, CGFloat)] = []

        // The name under the picture. Shorter than `filling`, the cards share what is left as a margin.
        let full = filling(shapes, width: width)
        let under = min(full, height - strip, limit).rounded(.down)
        let lone = count == 1 && !alone
        if under >= 24, !lone || under + 1 > full {
            let wanted = shapes.map { max(minCard, $0 * under) }
            let left = max(0, room - wanted.reduce(0, +)) / count
            let widths = whole(wanted.map { $0 + left }, sum: room)
            options.append((Row(first: range.lowerBound, cards: widths.map { Card(width: $0, stage: CGSize(width: $0, height: under)) },
                                height: under + strip, beside: false),
                            shapes.reduce(0) { $0 + under * min($1 * under, room) }))
        }
        // The name beside the picture, which leaves no margin where the cards would be too short for the width.
        let beside = min((room - text * count) / sum, height, limit).rounded(.down)
        if beside >= minPicture, !lone, shapes.allSatisfy({ $0 * beside + text >= minCard }) {
            let stages = shapes.map { ($0 * beside).rounded() }
            let left = (room - stages.reduce(0, +)) / count
            let widths = whole(stages.map { $0 + left }, sum: room)
            options.append((Row(first: range.lowerBound,
                                cards: zip(widths, stages).map { Card(width: $0, stage: CGSize(width: $1, height: beside)) },
                                height: beside, beside: true), beside * beside * sum))
        }
        return options.max { one, other in
            score(area: one.1, width: width, height: one.0.height) < score(area: other.1, width: width, height: other.0.height)
        }
    }

    /// Whole points that still add up to the row's width.
    private static func whole(_ widths: [CGFloat], sum: CGFloat) -> [CGFloat] {
        var end: CGFloat = 0, last: CGFloat = 0
        return widths.map { width in
            end += width
            let edge = min(end, sum).rounded()
            defer { last = edge }
            return edge - last
        }
    }

    /// Rows of a comfortable size for more windows than fit at once.
    private static func scrolling(_ shapes: [CGFloat], width: CGFloat) -> [Row] {
        let target: CGFloat = 84
        var rows: [Row] = [], first = 0
        while first < shapes.count {
            var end = first + 1
            while end < shapes.count, filling(shapes[first..<end], width: width) > target,
                  CGFloat(end + 1 - first) * (minCard + gap) - gap <= width,
                  filling(shapes[first...end], width: width) >= minPicture { end += 1 }
            guard let (row, _) = row(first..<end, shapes, width: width, height: 110 + strip, alone: true) else { break }
            rows.append(row)
            first = end
        }
        return rows
    }
}

/// What a card says: the window's title, because the icon already names the app.
struct WindowCardLabel: Equatable {
    var title: String
    /// The app, only when a window of another app has the same title.
    var app: String?

    /// A card is marked Floating only for a window a person floated, in a workspace that keeps its layout: the
    /// windows the line under the layouts counts. Dialogs and rule floats float on purpose and get no mark.
    static func marksFloating(_ window: Workspace.WindowEntry, keepsLayout: Bool) -> Bool {
        keepsLayout && window.floating && window.handFloated
    }

    /// The card's float item in a workspace that keeps its layout: what choosing it does, and the command it runs.
    static func floatingItem(_ window: Workspace.WindowEntry) -> (title: String, command: [String]) {
        (window.floating ? L.returnToLayout : L.floatThisWindow, floatingCommand(window.id, floating: !window.floating))
    }

    /// A shortcut as macOS draws it in a menu ("⌥T"), or nil for keys a menu can't show (named keys such as Space).
    static func menuShortcut(_ display: String?) -> KeyboardShortcut? {
        guard let display else { return nil }
        var modifiers: EventModifiers = []
        var rest = Substring(display)
        let symbols: [Character: EventModifiers] = ["⌃": .control, "⌥": .option, "⇧": .shift, "⌘": .command]
        while let first = rest.first, let modifier = symbols[first] {
            modifiers.insert(modifier)
            rest = rest.dropFirst()
        }
        guard rest.count == 1, let key = rest.first, !modifiers.isEmpty else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character(key.lowercased())), modifiers: modifiers)
    }

    /// `layout floating` or `layout tiling` for one window, never the toggle.
    static func floatingCommand(_ id: UInt64, floating: Bool) -> [String] {
        ["layout", floating ? "floating" : "tiling", "--window-id", String(id)]
    }

    /// Windows of one app with the same title get a number.
    static func labels(_ windows: [Workspace.WindowEntry]) -> [UInt64: WindowCardLabel] {
        var result: [UInt64: WindowCardLabel] = [:]
        for window in windows {
            let title = window.title.isEmpty ? window.app : window.title
            let same = windows.filter { $0.app == window.app && ($0.title.isEmpty ? $0.app : $0.title) == title }
            let number = same.count > 1 ? (same.firstIndex { $0.id == window.id } ?? 0) + 1 : nil
            result[window.id] = WindowCardLabel(title: number.map { "\($0) · \(title)" } ?? title,
                                                app: windows.contains { $0.app != window.app && $0.title == title } ? window.app : nil)
        }
        return result
    }
}

/// Takes the height of the roomiest cards that fit the space the rest of the Panel leaves. Asked for its ideal
/// height it gives the smallest, so the Panel scrolls as a whole only when not even those fit. The heights are
/// known in advance; building the cards once per size to measure them made every click lag.
struct WindowCardSpace: Layout {
    let options: [WindowCardLayout]

    static func pick(_ options: [WindowCardLayout], in height: CGFloat?) -> WindowCardLayout? {
        guard let height else { return options.last }
        return options.first { $0.height <= height + 0.5 } ?? options.last
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let layout = Self.pick(options, in: proposal.height)
        return CGSize(width: proposal.width ?? 0, height: layout?.height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct WindowCards: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    @ObservedObject var pictures: WindowPictures
    let space: Workspace

    var body: some View {
        let options = WindowCardLayout.options(count: space.windows.count,
                                               shapes: pictures.status == .on ? pictures.shape(of: state.steady(space.windows).map(\.id)) : nil,
                                               width: state.width - 2 * DS.Space.l)
        if options.isEmpty {
            // One short line; the caption above the map already says how to drag windows here.
            Text(tr("No windows here", "这里没有窗口")).dsCaption().lineLimit(1)
        } else {
            let windows = state.steady(space.windows)
            VStack(alignment: .leading, spacing: DS.Space.m) {
                WindowCardSpace(options: options) {
                    GeometryReader { proxy in
                        if let layout = WindowCardSpace.pick(options, in: proxy.size.height) { cards(windows, layout) }
                    }
                }
                .id(space.name)
                offer
            }
        }
    }

    /// Only the cards scroll. Keep the workspace drop targets and the footer in place.
    private func cards(_ windows: [Workspace.WindowEntry], _ layout: WindowCardLayout) -> some View {
        let labels = WindowCardLabel.labels(windows)
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: WindowCardLayout.gap) {
                ForEach(layout.rows, id: \.first) { row in
                    HStack(spacing: WindowCardLayout.gap) {
                        ForEach(Array(zip(windows.dropFirst(row.first), row.cards)), id: \.0.id) { window, card in
                            WindowCard(model: model, state: state, pictures: pictures, window: window, workspace: space.name,
                                       label: labels[window.id] ?? WindowCardLabel(title: window.app), card: card, row: row)
                        }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDisabled(!layout.scrolls)
        .frame(height: layout.height)
    }

    /// One quiet line until pictures are on or declined. Only the button behind it can bring up the system prompt.
    @ViewBuilder
    private var offer: some View {
        let status = pictures.status
        if status == .needsPermission || (status == .off && !pictures.offerHidden) {
            if state.explainingPictures {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Text(L.windowPicturesWhy).font(DS.Font.caption).foregroundStyle(DS.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L.windowPicturesRestart).dsCaption().fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: DS.Space.s) {
                        DSButton(pictures.access() ? L.showWindowPictures : L.allowWindowPictures, kind: .primary) {
                            state.explainingPictures = false
                            // With the permission there is no prompt, so the Panel can stay.
                            if pictures.access() { pictures.setEnabled(true) } else { state.perform(.allowWindowPictures) }
                        }
                        DSButton(L.notNow, kind: .plain) {
                            state.explainingPictures = false
                            pictures.hideOffer()
                        }
                        .help(tr("You can turn it on later in Settings › Menu bar", "以后可以在设置 › 菜单栏里打开"))
                    }
                }
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
            } else {
                TextLink(status == .off ? L.offerWindowPictures : L.windowPicturesNeedPermission) {
                    state.explainingPictures = true
                }
            }
        }
    }
}

struct WindowCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    @ObservedObject var pictures: WindowPictures
    let window: Workspace.WindowEntry
    let workspace: String
    let label: WindowCardLabel
    let card: WindowCardLayout.Card
    let row: WindowCardLayout.Row
    @State private var hovering = false

    /// Whether pictures are expected: the small icon then sits by the name from the start, so nothing moves when they arrive.
    private var expecting: Bool { pictures.status == .on }

    private var canFloat: Bool { PanelWindowActions.canFloat(mode: model.mode(of: workspace)) }
    /// The workspace keeps its layout: a window floated there is marked, and its menu says Float or Return to layout.
    private var keepsLayout: Bool { model.mode(of: workspace) == .automatic }
    private var marked: Bool { WindowCardLabel.marksFloating(window, keepsLayout: keepsLayout) }
    private var hasMenu: Bool { canFloat || window.bundleId != nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
        content
            .frame(width: card.width, height: row.height)
            .background(shape.fill(DS.card))
            .clipShape(shape)
            .overlay(shape.strokeBorder(hovering ? DS.textMuted : DS.hairline, lineWidth: 1))
            .contentShape(shape)
            .onTapGesture(perform: pick)
            .onDrag {
                PinAnchors.shared.dragging = nil
                return NSItemProvider(object: PanelDrag.window(window.id).text as NSString)
            } preview: {
                WindowDragPicture(images: pictures.shown, window: window.id, icon: model.icons[window.pid], title: label.title)
            }
            .help(tooltip)
            .onHover { hovering = $0 }
            .contextMenu { menu }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((window.title.isEmpty ? window.app : window.app + ", " + window.title)
                + (marked ? ", " + L.floatingMark : ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, pick)
            .accessibilityActions { menuItems(shortcuts: false) }
    }

    @ViewBuilder
    private var content: some View {
        if row.beside {
            HStack(spacing: DS.Space.s) {
                stage
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if expecting { icon(16) }
                    if marked { FloatingMark() }
                    Text(name).lineLimit(row.height >= 100 ? 3 : row.height >= 70 ? 2 : 1)
                }
                .font(DS.Font.caption.weight(.medium)).foregroundStyle(DS.text)
                Spacer(minLength: 0)
            }
            .padding(.trailing, DS.Space.xs)
        } else {
            VStack(spacing: 0) {
                stage
                HStack(spacing: DS.Space.xs) {
                    if expecting { icon(14) }
                    Text(name).font(DS.Font.caption.weight(.medium)).foregroundStyle(DS.text).lineLimit(1)
                }
                .padding(.horizontal, DS.Space.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var name: String { label.app.map { label.title + " · " + $0 } ?? label.title }

    /// The picture, or a large app icon in the same place.
    private var stage: some View {
        Rectangle().fill(DS.muted)
            .overlay {
                WindowPictureView(images: pictures.shown, window: window.id) { icon(min(52, card.stage.height * 0.6, card.stage.width * 0.8)) }
            }
            // On a card with the name below, the mark sits on the picture's lower corner, so the name keeps its line
            // even on the smallest card.
            .overlay(alignment: .bottomLeading) { if marked && !row.beside { FloatingMark(opaque: true).padding(4) } }
            .frame(width: card.stage.width, height: card.stage.height)
            .clipped()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func icon(_ size: CGFloat) -> some View {
        Group {
            if let image = model.icons[window.pid] {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").resizable().aspectRatio(contentMode: .fit).foregroundStyle(DS.textMuted)
            }
        }
        .frame(width: size, height: size)
    }

    private var tooltip: String {
        (window.title.isEmpty || window.title == window.app ? window.app : window.app + " · " + window.title) + "\n"
            + (marked ? L.floatingMarkHelp + "\n" : "")
            + tr("Drag onto another workspace to move this window", "拖到别的工作区，把这个窗口移过去")
            + (hasMenu ? "\n" + L.cardMenuHint : "")
    }

    /// The right-click menu: one action per line, each saying in full what it does, with its shortcut when bound.
    @ViewBuilder
    private var menu: some View { menuItems(shortcuts: true) }

    /// The same actions for the menu and for VoiceOver and keyboard users (accessibility actions).
    @ViewBuilder
    private func menuItems(shortcuts: Bool) -> some View {
        if keepsLayout {
            let item = WindowCardLabel.floatingItem(window)
            let shortcut = shortcuts ? WindowCardLabel.menuShortcut(model.effectiveShortcutDisplay(for: .toggleFloating)) : nil
            Button(item.title, action: setFloating).keyboardShortcut(shortcut)
        } else if canFloat {
            // The separate AeroSpace app, and Manual with the hidden three-behaviour flag: this one toggles.
            Button(L.floatOrTileWindow, action: float)
        }
        if window.bundleId != nil {
            Button(L.alwaysOpenOn(window.app, workspace: workspace), action: keepHere)
        }
    }

    private func pick() { state.pick(workspace) }
    private func float() { state.perform(.toggleWindowFloating(window.id, workspace: workspace)) }
    /// Never a toggle: the label says what the press does.
    private func setFloating() { state.perform(.setWindowFloating(window.id, workspace: workspace, floating: !window.floating)) }
    private func keepHere() { model.ruleForWindow(window, workspace: workspace) }
}

/// "Floating" on a card whose window floats in a workspace that keeps its layout. It keeps its full width on the
/// smallest card, with pictures on or off.
struct FloatingMark: View {
    /// On a picture: a solid backing so it reads over any window content.
    var opaque = false

    /// Its width at the caption size, for the layout tests.
    static func width(_ text: String = L.floatingMark) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).size().width) + 10
    }

    var body: some View {
        Text(L.floatingMark)
            .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.info)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 5).frame(height: 16)
            .background {
                ZStack {
                    if opaque { Capsule().fill(DS.card) }
                    Capsule().fill(DS.statusTint(DS.info))
                }
            }
            .help(L.floatingMarkHelp)
    }
}

/// The only part of a card that changes when a picture arrives.
private struct WindowPictureView<Icon: View>: View {
    @ObservedObject var images: WindowImages
    let window: UInt64
    @ViewBuilder let icon: Icon

    var body: some View {
        if let image = images.byWindow[window] {
            Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            icon
        }
    }
}

/// What follows the pointer while a window is dragged: small enough to see the workspace under it.
struct WindowDragPicture: View {
    @ObservedObject var images: WindowImages
    let window: UInt64
    let icon: NSImage?
    let title: String

    var body: some View {
        let image = images.byWindow[window]
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 128, maxHeight: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            HStack(spacing: DS.Space.s) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: image == nil ? 24 : 16, height: image == nil ? 24 : 16)
                }
                Text(title).font(DS.Font.caption.weight(.medium)).foregroundStyle(DS.text).lineLimit(1)
            }
        }
        .frame(width: 150, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(DS.Space.s)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.raised))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.info, lineWidth: 1.5))
    }
}
