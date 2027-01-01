import AppKit
import SwiftUI

// The shared components (spec §2.5). Views use only these plus Text and Image, so both surfaces look the
// same. Icon-only controls always carry a tooltip that doubles as their accessibility label.

// MARK: - Environment

private struct PerformKey: EnvironmentKey {
    static let defaultValue: (AppAction) -> Void = { _ in }
}

private struct FeedbackKey: EnvironmentKey {
    static let defaultValue: FeedbackCenter? = nil
}

private struct RowHoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Performs an app action; set by `.dsEnvironment(_:)` at the root of each surface.
    var dsPerform: (AppAction) -> Void {
        get { self[PerformKey.self] }
        set { self[PerformKey.self] = newValue }
    }

    /// The feedback channel, for InlineNotice's Undo and hover.
    var dsFeedback: FeedbackCenter? {
        get { self[FeedbackKey.self] }
        set { self[FeedbackKey.self] = newValue }
    }

    /// True while the pointer is over the enclosing DSRow, so quiet links inside it can show.
    var dsRowHovered: Bool {
        get { self[RowHoverKey.self] }
        set { self[RowHoverKey.self] = newValue }
    }
}

extension View {
    /// Gives the components what they need from the app. Call once at the root of the Panel and the window.
    func dsEnvironment(_ model: AppModel) -> some View {
        environment(\.dsPerform, { [weak model] action in model?.perform(action) })
            .environment(\.dsFeedback, model.feedback)
    }

    /// A hover fill, as rows and icon buttons use.
    func dsHoverFill(radius: CGFloat = DS.Radius.control) -> some View { modifier(HoverFill(radius: radius)) }

    /// A one-pixel hairline border around a rounded rectangle.
    func dsHairline(radius: CGFloat, color: Color = DS.hairline) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(color, lineWidth: DS.hairlineWidth))
    }
}

private struct HoverFill: ViewModifier {
    let radius: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(hovering ? DS.hover : .clear))
            .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
    }
}

/// A hairline divider.
struct DSDivider: View {
    var vertical = false

    var body: some View {
        Rectangle().fill(DS.divider)
            .frame(width: vertical ? DS.hairlineWidth : nil, height: vertical ? nil : DS.hairlineWidth)
    }
}

// MARK: - Cards and sections

/// Where a setting is stored: by WorkspaceMenu, or in aerospace.toml.
enum StorageBadge: View {
    case app, config

    var title: String { self == .app ? L.savedByApp : L.savedInConfig }
    var symbol: String { self == .app ? "internaldrive" : "doc.text" }

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: symbol).font(.system(size: DS.Icon.caption))
            Text(title)
        }
        .dsCaption()
        .help(title)
        .accessibilityElement(children: .combine)
    }

    /// Icon only, with the text in the tooltip and the accessibility label (§2.5): what card headers show.
    /// The Inspector, where both stores sit side by side, keeps the full badge.
    var iconOnly: some View {
        Image(systemName: symbol).font(.system(size: DS.Icon.caption)).foregroundStyle(DS.textMuted)
            .help(title)
            .accessibilityLabel(title)
    }
}

/// A card: the card fill, radius 10, a hairline border and an optional 24 pt header.
struct DSCard<Trailing: View, Content: View>: View {
    var header: String?
    var badge: StorageBadge?
    var padding: CGFloat
    let trailing: Trailing
    let content: Content

    init(header: String? = nil, badge: StorageBadge? = nil, padding: CGFloat = DS.Space.l,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.header = header
        self.badge = badge
        self.padding = padding
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if header != nil || badge != nil {
                HStack(spacing: DS.Space.m) {
                    if let header { Text(header).dsSection().lineLimit(1).truncationMode(.middle) }
                    if let badge { badge.iconOnly }
                    Spacer(minLength: DS.Space.m)
                    trailing
                }
                .frame(height: DS.Height.cardHeader)
                .padding(.horizontal, DS.Space.l)
                .padding(.top, DS.Space.xs)
            }
            content
                .padding(.horizontal, padding)
                .padding(.top, header != nil || badge != nil ? DS.Space.xs : padding)
                .padding(.bottom, padding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.card))
        .dsHairline(radius: DS.Radius.card)
    }
}

extension DSCard where Trailing == EmptyView {
    init(header: String? = nil, badge: StorageBadge? = nil, padding: CGFloat = DS.Space.l,
         @ViewBuilder content: () -> Content) {
        self.init(header: header, badge: badge, padding: padding, trailing: { EmptyView() }, content: content)
    }
}

/// A titled group inside a card or page.
struct DSSection<Trailing: View, Content: View>: View {
    let title: String
    let trailing: Trailing
    let content: Content

    init(_ title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                Text(title).dsSection()
                Spacer(minLength: DS.Space.m)
                trailing
            }
            content
        }
    }
}

extension DSSection where Trailing == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - Rows

/// A 32 pt row with an icon, title, optional subtitle and trailing content. Hover and selection fill it.
struct DSRow<Trailing: View>: View {
    var icon: String?
    let title: String
    var subtitle: String?
    var selected = false
    let trailing: Trailing
    let action: () -> Void
    @State private var hovering = false

    init(icon: String? = nil, title: String, subtitle: String? = nil, selected: Bool = false,
         @ViewBuilder trailing: () -> Trailing, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.selected = selected
        self.trailing = trailing()
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.m) {
                if let icon {
                    Image(systemName: icon)
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: DS.Icon.row))
                        .foregroundStyle(selected ? DS.text : DS.textMuted)
                        .frame(width: 18)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(selected ? DS.Font.bodyStrong : DS.Font.body).foregroundStyle(DS.text)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                    if let subtitle { Text(subtitle).dsCaption().lineLimit(1) }
                }
                Spacer(minLength: DS.Space.s)
                trailing.environment(\.dsRowHovered, hovering)
            }
            .padding(.horizontal, DS.Space.s)
            .frame(minHeight: DS.Height.row)
            .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(selected ? DS.selected : hovering ? DS.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension DSRow where Trailing == EmptyView {
    init(icon: String? = nil, title: String, subtitle: String? = nil, selected: Bool = false,
         action: @escaping () -> Void) {
        self.init(icon: icon, title: title, subtitle: subtitle, selected: selected, trailing: { EmptyView() }, action: action)
    }
}

/// A row with a title, a caption and a switch.
struct DSToggleRow: View {
    let title: String
    var caption: String?
    @Binding var isOn: Bool

    init(title: String, caption: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.caption = caption
        _isOn = isOn
    }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).dsBody()
                if let caption { Text(caption).dsCaption().fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: DS.Space.m)
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .frame(minHeight: DS.Height.row)
    }
}

/// A row with a title, a caption and a control such as a picker.
struct DSPickerRow<Content: View>: View {
    let title: String
    var caption: String?
    let content: Content

    init(title: String, caption: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.caption = caption
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).dsBody()
                if let caption { Text(caption).dsCaption().fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: DS.Space.m)
            content.controlSize(.small)
        }
        .frame(minHeight: DS.Height.row)
    }
}

// MARK: - Buttons

/// A 26 pt button. Primary is the one main action of a place; secondary is the default; plain has no fill;
/// destructive uses the error colour.
struct DSButton: View {
    enum Kind { case primary, secondary, plain, destructive }

    let title: String
    var symbol: String?
    var kind: Kind = .secondary
    /// A global shortcut or a local key equivalent to show as a KeyHint, such as "⌘R".
    var shortcut: String?
    let action: () -> Void

    init(_ title: String, symbol: String? = nil, kind: Kind = .secondary, shortcut: String? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.s) {
                if let symbol { Image(systemName: symbol).font(.system(size: DS.Icon.caption + 1, weight: .medium)) }
                Text(title).lineLimit(1)
                if let shortcut { KeyHint(shortcut) }
            }
        }
        .buttonStyle(DSButtonStyle(kind: kind))
        .accessibilityLabel(title)
    }
}

struct DSButtonStyle: ButtonStyle {
    var kind: DSButton.Kind = .secondary
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
        return configuration.label
            .font(DS.Font.bodyStrong)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .plain ? DS.Space.s : DS.Space.l - 2)
            .frame(height: DS.Height.button)
            .background(shape.fill(background(pressed: configuration.isPressed)))
            .overlay(shape.strokeBorder(kind == .secondary ? DS.input : .clear, lineWidth: DS.hairlineWidth))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
    }

    private var foreground: Color {
        guard enabled else { return DS.textFaint }
        switch kind {
        case .primary: return DS.onPrimary
        case .secondary, .plain: return DS.text
        case .destructive: return DS.error
        }
    }

    private func background(pressed: Bool) -> Color {
        switch kind {
        case .primary: return enabled ? DS.primary.opacity(hovering || pressed ? 0.88 : 1) : DS.muted
        case .secondary: return hovering || pressed ? DS.hover : DS.card
        case .plain: return hovering || pressed ? DS.hover : .clear
        case .destructive: return DS.statusTint(DS.error).opacity(hovering || pressed ? 1.6 : 1)
        }
    }
}

/// A 26×26 icon-only button. Its help text is also its accessibility label.
struct DSIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    init(symbol: String, help: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: DS.Icon.row))
                .foregroundStyle(DS.textMuted)
                .frame(width: DS.Height.button, height: DS.Height.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dsHoverFill()
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Segmented control

/// A segmented control on a muted track. The selected segment uses the card colour with an input stroke.
/// ←/→ move the selection while it has focus. `onHover` reports the hovered value, or nil.
struct DSSegmented<T: Hashable>: View {
    @Binding var selection: T
    /// (value, title, SF Symbol name or "").
    let options: [(T, String, String)]
    var onHover: ((T?) -> Void)?
    /// Options that can't be chosen right now, with the reason shown as their tooltip.
    var disabled: [T: String] = [:]
    @FocusState private var focused: Bool

    init(selection: Binding<T>, options: [(T, String, String)], onHover: ((T?) -> Void)? = nil,
         disabled: [T: String] = [:]) {
        _selection = selection
        self.options = options
        self.onHover = onHover
        self.disabled = disabled
    }

    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            ForEach(options.indices, id: \.self) { index in
                let (value, title, symbol) = options[index]
                let chosen = value == selection
                Button {
                    selection = value
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: DS.Icon.caption)) }
                        Text(title).lineLimit(1)
                    }
                    .font(chosen ? DS.Font.bodyStrong : DS.Font.body)
                    .foregroundStyle(chosen ? DS.text : DS.textMuted)
                    .frame(maxWidth: .infinity)
                    .frame(height: DS.Height.segmented - 4)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
                        .fill(chosen ? DS.card : .clear))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
                        .strokeBorder(chosen ? DS.input : .clear, lineWidth: DS.hairlineWidth))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled[value] != nil)
                .opacity(disabled[value] != nil && !chosen ? 0.5 : 1)
                .onHover { inside in onHover?(inside ? value : nil) }
                .help(disabled[value] ?? title)
                .accessibilityLabel(title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(DS.Space.xxs)
        .frame(height: DS.Height.segmented)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
            .strokeBorder(focused ? DS.textMuted : .clear, lineWidth: 1))
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        guard let index = options.firstIndex(where: { $0.0 == selection }) else { return .ignored }
        let next = index + delta
        guard options.indices.contains(next), disabled[options[next].0] == nil else { return .handled }
        selection = options[next].0
        return .handled
    }
}

// MARK: - Workspaces and apps

/// A workspace number or name. Focused is knocked out, shown is outlined, occupied is plain and empty is
/// muted but still clickable.
struct WorkspacePill: View {
    enum State: Equatable { case focused, shown, occupied, empty }

    let name: String
    let state: State
    var compact = false
    var action: (() -> Void)?
    @SwiftUI.State private var hovering = false

    init(name: String, state: State, compact: Bool = false, action: (() -> Void)? = nil) {
        self.name = name
        self.state = state
        self.compact = compact
        self.action = action
    }

    var body: some View {
        let height = compact ? DS.Height.compactPill : DS.Height.pill
        let shape = RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
        let label = Text(compact ? L.shortName(name) : L.mediumName(name))
            .font(compact ? .system(size: 11, weight: .semibold).monospacedDigit() : DS.Font.number)
            .lineLimit(1)
            .foregroundStyle(state == .focused ? DS.onPrimary : state == .empty ? DS.textMuted : DS.text)
            .padding(.horizontal, compact ? DS.Space.s : DS.Space.m)
            .frame(minWidth: height, minHeight: height, maxHeight: height)
            .background(shape.fill(state == .focused ? DS.primary : hovering ? DS.hover : .clear))
            .overlay(shape.strokeBorder(state == .shown ? DS.text : .clear, lineWidth: 1))
            .contentShape(shape)
        Group {
            if let action {
                Button(action: action) { label }.buttonStyle(.plain)
                    .onHover { inside in withDSAnimation(DS.Motion.quick) { hovering = inside } }
            } else {
                label
            }
        }
        .help(L.workspace(name))
        .accessibilityLabel(L.workspace(name))
        .accessibilityAddTraits(state == .focused ? .isSelected : [])
    }
}

/// App icons that overlap by 3 pt, then "+N".
struct AppIconStack: View {
    let icons: [NSImage]
    var max = 4
    var size: CGFloat = 16

    init(icons: [NSImage], max: Int = 4, size: CGFloat = 16) {
        self.icons = icons
        self.max = max
        self.size = size
    }

    var body: some View {
        HStack(spacing: -3) {
            ForEach(Array(icons.prefix(max).enumerated()), id: \.offset) { _, icon in
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size)
            }
            if icons.count > max {
                Text("+\(icons.count - max)").font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(DS.textMuted).padding(.leading, DS.Space.xs + 3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A 44×28 drawing of a layout. Chosen layouts get a ring in the text colour and a check.
struct LayoutThumb: View {
    enum Kind: Equatable {
        /// An Auto-tile shape such as "h_tiles".
        case tiling(String)
        case spec(LayoutSpec)
        /// Free tiling in the unified window mode: a tree split wherever windows open.
        case free
        /// Columns in a row that is wider than the display.
        case scrolling
        /// Follow screen in the unified window mode, drawn as the layout it uses on the workspace's display.
        case followScreen(LayoutSpec)
        /// A cell that isn't a layout (More, Custom…), drawn as a symbol.
        case symbol(String)
    }

    let kind: Kind
    var chosen = false
    var enabled = true
    /// Shows the title in a caption under the drawing (galleries where every layout should be named).
    var showsTitle = false
    /// Drawn faded but still clickable, so the click can say why the layout can't be used here; `reason` is the
    /// tooltip and the VoiceOver hint.
    var dimmed = false
    var reason: String?
    /// Replaces the layout's own name, such as a family name.
    var titleOverride: String?
    /// Shown under an elastic drawing when the title doesn't fit.
    var narrowTitle: String?
    /// Grows with the width it is offered (up to `maxElastic`), with a one-line title, instead of 44×28.
    var elastic = false
    /// A small symbol in the drawing's lower corner, such as the chevron that says More opens.
    var badge: String?
    var onHover: ((Bool) -> Void)?
    let action: () -> Void
    @State private var hovering = false

    static let maxElastic: CGFloat = 112

    init(kind: Kind, chosen: Bool = false, enabled: Bool = true, showsTitle: Bool = false, dimmed: Bool = false,
         reason: String? = nil, title: String? = nil, narrowTitle: String? = nil, elastic: Bool = false, badge: String? = nil,
         onHover: ((Bool) -> Void)? = nil, action: @escaping () -> Void) {
        self.kind = kind
        self.chosen = chosen
        self.enabled = enabled
        self.showsTitle = showsTitle
        self.dimmed = dimmed
        self.reason = reason
        self.titleOverride = title
        self.narrowTitle = narrowTitle
        self.elastic = elastic
        self.badge = badge
        self.onHover = onHover
        self.action = action
    }

    /// Cascade windows overlap, so its drawing is offset rectangles with outlines.
    var overlapping: Bool {
        if case .spec(let spec) = kind { return spec.kind == .cascade }
        return false
    }

    var title: String {
        if let titleOverride { return titleOverride }
        switch kind {
        case .symbol: return ""
        case .tiling(let id): return LayoutSpec.tilingTitle(id)
        case .spec(let spec): return spec.title
        case .free: return L.freeTiling
        case .scrolling: return LayoutFamily.scrolling.title
        case .followScreen: return LayoutSpec.followScreenShortTitle
        }
    }

    /// Slots in unit coordinates with a top-left origin.
    var slots: [CGRect] {
        switch kind {
        case .spec(let spec) where spec.kind == .cascade:
            return (0..<3).map { CGRect(x: 0.15 * CGFloat($0), y: 0.18 * CGFloat($0), width: 0.7, height: 0.64) }
        case .spec(let spec), .followScreen(let spec): return LayoutMath.slots(spec, count: 3)
        case .symbol: return []
        case .free:
            return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                    CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.5), CGRect(x: 0.75, y: 0.5, width: 0.25, height: 0.5)]
        case .scrolling: // The outer columns go on beyond the edges
            return [CGRect(x: -0.5, y: 0, width: 0.7, height: 1), CGRect(x: 0.2, y: 0, width: 0.6, height: 1),
                    CGRect(x: 0.8, y: 0, width: 0.7, height: 1)]
        case .tiling(let id):
            switch id {
            case "h_tiles": return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
            case "v_tiles": return [CGRect(x: 0, y: 0, width: 1, height: 0.5), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
            case "h_accordion":
                return [CGRect(x: 0, y: 0, width: 0.12, height: 1), CGRect(x: 0.12, y: 0, width: 0.76, height: 1),
                        CGRect(x: 0.88, y: 0, width: 0.12, height: 1)]
            case "v_accordion":
                return [CGRect(x: 0, y: 0, width: 1, height: 0.16), CGRect(x: 0, y: 0.16, width: 1, height: 0.68),
                        CGRect(x: 0, y: 0.84, width: 1, height: 0.16)]
            default: return [CGRect(x: 0, y: 0, width: 1, height: 1)]
            }
        }
    }

    var body: some View {
        if elastic {
            VStack(spacing: DS.Space.xxs) {
                thumb
                ViewThatFits(in: .horizontal) {
                    Text(title).lineLimit(1)
                    Text(narrowTitle ?? title).lineLimit(1).minimumScaleFactor(0.8)
                }
                    .font(DS.Font.caption).foregroundStyle(chosen ? DS.text : DS.textMuted).frame(maxWidth: .infinity)
                    .opacity(dimmed ? 0.6 : 1)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
        } else if showsTitle {
            VStack(spacing: DS.Space.xxs) {
                thumb
                // Two lines tall for every title, so a title that wraps doesn't make its cell taller than the rest.
                Text("M\nM").font(DS.Font.caption).frame(width: 64).hidden()
                    .overlay(alignment: .top) {
                        Text(title).font(DS.Font.caption).foregroundStyle(chosen ? DS.text : DS.textMuted)
                            .lineLimit(2).multilineTextAlignment(.center).frame(width: 64)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(dimmed ? 0.6 : 1)
                    .accessibilityHidden(true)
            }
        } else {
            thumb
        }
    }

    private var thumb: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                GeometryReader { proxy in
                    let inset: CGFloat = 3
                    let area = CGRect(x: inset, y: inset, width: proxy.size.width - 2 * inset,
                                      height: proxy.size.height - 2 * inset)
                    ForEach(Array(slots.enumerated()), id: \.offset) { _, slot in
                        let rect = CGRect(x: area.minX + slot.minX * area.width, y: area.minY + slot.minY * area.height,
                                          width: slot.width * area.width, height: slot.height * area.height)
                            .insetBy(dx: 0.75, dy: 0.75)
                        let shape = RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        ZStack {
                            if overlapping { shape.fill(DS.muted) }
                            shape.fill(chosen ? DS.text.opacity(0.55) : DS.textMuted.opacity(hovering ? 0.5 : 0.35))
                            if overlapping { shape.strokeBorder(DS.card, lineWidth: 0.75) }
                        }
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.keyCap + 1, style: .continuous))
                if case .symbol(let name) = kind {
                    Image(systemName: name).font(.system(size: elastic ? 15 : 13, weight: .medium))
                        .foregroundStyle(DS.textMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let badge {
                    Image(systemName: badge).font(.system(size: 8, weight: .bold)).foregroundStyle(DS.textMuted)
                        .frame(width: 14, height: 14).background(Circle().fill(DS.card))
                        .padding(3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                if chosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DS.onPrimary, DS.text)
                        .offset(x: 4, y: -4)
                }
            }
            .modifier(ThumbSize(elastic: elastic))
            .background(RoundedRectangle(cornerRadius: DS.Radius.keyCap + 1, style: .continuous)
                .fill(hovering && enabled ? DS.hover : DS.muted))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.keyCap + 1, style: .continuous)
                .strokeBorder(chosen ? DS.text : DS.hairline, lineWidth: chosen ? 1.5 : DS.hairlineWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled && !dimmed ? 1 : 0.45)
        .onHover { inside in
            withDSAnimation(DS.Motion.quick) { hovering = inside }
            onHover?(inside)
        }
        .help(reason.map { title.isEmpty ? $0 : "\(title) · \($0)" } ?? title)
        .accessibilityLabel(title)
        .accessibilityHint(reason ?? "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// 44×28, or for elastic thumbs as wide as offered up to `LayoutThumb.maxElastic`, in the same 11:7 shape.
private struct ThumbSize: ViewModifier {
    let elastic: Bool

    func body(content: Content) -> some View {
        if elastic {
            content.aspectRatio(44.0 / 28.0, contentMode: .fit).frame(maxWidth: LayoutThumb.maxElastic)
        } else {
            content.frame(width: 44, height: 28)
        }
    }
}

/// A chip that sits next to layout thumbs: "Config default", "Default (Columns)". Chosen when the workspace
/// follows that default.
struct Chip: View {
    let title: String
    let chosen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.xs) {
                if chosen { Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)) }
                Text(title).font(DS.Font.caption).lineLimit(1)
            }
            .foregroundStyle(chosen ? DS.text : DS.textMuted)
            .padding(.horizontal, DS.Space.m)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: DS.Radius.keyCap + 1, style: .continuous)
                .fill(chosen ? DS.selected : hovering ? DS.hover : DS.muted))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.keyCap + 1, style: .continuous)
                .strokeBorder(chosen ? DS.text : DS.hairline, lineWidth: chosen ? 1.5 : DS.hairlineWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - Shortcuts

/// A key combination as a key cap: mono 11 on muted, radius 4.
struct KeyHint: View {
    let text: String
    /// Larger caps, for reading at a glance, use the text colour.
    let size: CGFloat

    init(_ text: String, size: CGFloat = 11) {
        self.text = text
        self.size = size
    }

    var body: some View {
        Text(text)
            .font(.system(size: size, design: .monospaced))
            .foregroundStyle(size > 11 ? DS.text : DS.textMuted)
            .lineLimit(size > 11 ? 1 : nil)
            .padding(.horizontal, size > 11 ? DS.Space.s : DS.Space.xs)
            .frame(height: size > 11 ? size * 1.55 : 16)
            .background(RoundedRectangle(cornerRadius: DS.Radius.keyCap, style: .continuous)
                .fill(size > 11 ? DS.selected : DS.muted))
            .accessibilityLabel(text)
    }
}

/// A faint "Set shortcut…" link for an action without a global shortcut. It shows while hovered or
/// focused, or while the enclosing row is hovered, and opens Settings › Shortcuts recording that key.
struct SetShortcutLink: View {
    let key: String
    @Environment(\.dsPerform) private var perform
    @Environment(\.dsRowHovered) private var rowHovered
    @State private var hovering = false
    @FocusState private var focused: Bool

    init(key: String) { self.key = key }

    var body: some View {
        Button(L.setShortcut) { perform(.showWindow(.shortcuts, record: key)) }
            .buttonStyle(.plain)
            .font(DS.Font.caption)
            .foregroundStyle(DS.textFaint)
            .focused($focused)
            .opacity(hovering || focused || rowHovered ? 1 : 0)
            .onHover { hovering = $0 }
            .help(L.setShortcut)
            .accessibilityLabel(L.setShortcut)
    }
}

/// The P8 rule in one view: a KeyHint when the action has a global or config shortcut, otherwise "Set shortcut…".
struct ShortcutHint: View {
    let key: String
    var fallback: String? = nil

    init(key: String, fallback: String? = nil) {
        self.key = key
        self.fallback = fallback
    }

    var body: some View {
        if let display = HotkeyCenter.shared.shortcuts[key]?.display ?? fallback {
            KeyHint(display)
        } else {
            SetShortcutLink(key: key)
        }
    }
}

// MARK: - Status

/// A 6 pt status dot.
struct StatusDot: View {
    let status: HealthStatus

    init(_ status: HealthStatus) { self.status = status }

    var body: some View {
        Circle().fill(status.color).frame(width: 6, height: 6).accessibilityHidden(true)
    }
}

/// A 20 pt pill on a status tint, optionally clickable.
struct StatusPill: View {
    let text: String
    var symbol: String?
    var status: HealthStatus = .info
    var action: (() -> Void)?

    init(text: String, symbol: String? = nil, status: HealthStatus = .info, action: (() -> Void)? = nil) {
        self.text = text
        self.symbol = symbol
        self.status = status
        self.action = action
    }

    var body: some View {
        let label = HStack(spacing: DS.Space.xs) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(status.color) }
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(DS.text).lineLimit(1)
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: DS.Height.statusPill)
        .background(Capsule().fill(DS.statusTint(status.color)))
        .contentShape(Capsule())
        if let action {
            Button(action: action) { label }.buttonStyle(.plain).help(text).accessibilityLabel(text)
        } else {
            label.accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Feedback

extension FeedbackCenter.Kind {
    var status: HealthStatus {
        switch self {
        case .info: return .idle
        case .success: return .ok
        case .warning: return .warn
        case .error: return .error
        }
    }
}

/// One feedback line: icon, text, Undo, Details and up to two follow-up buttons. Hovering it pauses its
/// timer.
struct InlineNotice: View {
    let message: FeedbackCenter.Message
    @Environment(\.dsPerform) private var perform
    @Environment(\.dsFeedback) private var feedback

    init(message: FeedbackCenter.Message) { self.message = message }

    var body: some View {
        HStack(spacing: DS.Space.s) {
            if let icon = message.icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: message.symbol)
                    .font(.system(size: DS.Icon.caption + 1))
                    .foregroundStyle(message.kind == .info ? DS.textMuted : message.kind.status.color)
            }
            Text(message.text).font(DS.Font.caption).foregroundStyle(DS.text).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let key = message.keyAction {
                HStack(spacing: DS.Space.xs) {
                    KeyHint(key.key)
                    Text(key.label).font(DS.Font.caption).foregroundStyle(DS.textMuted).lineLimit(1)
                }
                .fixedSize()
                .padding(.leading, DS.Space.xs)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: DS.Space.xs)
            ForEach(message.followUps.indices, id: \.self) { index in
                DSButton(message.followUps[index].0, kind: .secondary) {
                    if let feedback { feedback.performFollowUp(index) } else { message.followUps[index].1() }
                }
            }
            if let details = message.details {
                DSButton(L.details, kind: .plain) { perform(details) }
            }
            if message.undo != nil {
                DSButton(L.undo, kind: .plain) {
                    if let feedback, feedback.current?.id == message.id {
                        feedback.performUndo()
                    } else {
                        message.undo?()
                    }
                }
            }
        }
        .onHover { feedback?.hovering = $0 }
        .accessibilityElement(children: .contain)
    }
}

/// A two-step button for changes that need a second look (P5). The first click shows the explanation with
/// Cancel and the confirm button; it reverts after 6 s, on Esc or on Cancel.
struct InlineConfirm<Label: View>: View {
    let confirmTitle: String
    let explanation: String
    var role: ChoiceOption.Role = .destructive
    let action: () -> Void
    let label: Label
    @State private var armed = false

    init(confirmTitle: String, explanation: String, role: ChoiceOption.Role = .destructive,
         action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.confirmTitle = confirmTitle
        self.explanation = explanation
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        Group {
            if armed {
                HStack(spacing: DS.Space.s) {
                    Text(explanation).dsCaption().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DS.Space.xs)
                    DSButton(L.cancel, kind: .plain) { armed = false }
                        .keyboardShortcut(.cancelAction)
                    DSButton(confirmTitle, kind: role == .destructive ? .destructive : .primary) {
                        armed = false
                        action()
                    }
                }
                .onExitCommand { armed = false }
                .task {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    armed = false
                }
            } else {
                Button { withDSAnimation(DS.Motion.quick) { armed = true } } label: { label }
                    .buttonStyle(DSButtonStyle(kind: role == .destructive ? .destructive : .secondary))
            }
        }
    }
}

extension InlineConfirm where Label == Text {
    /// A confirm whose first button reads `title`.
    init(_ title: String, confirmTitle: String, explanation: String, role: ChoiceOption.Role = .destructive,
         action: @escaping () -> Void) {
        self.init(confirmTitle: confirmTitle, explanation: explanation, role: role, action: action) { Text(title) }
    }
}

/// One option of an InlineChoice.
struct ChoiceOption: Identifiable {
    enum Role: Equatable { case normal, destructive }

    let id = UUID()
    let title: String
    var detail: String?
    var role: Role = .normal
    let action: () -> Void

    init(title: String, detail: String? = nil, role: Role = .normal, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.role = role
        self.action = action
    }
}

/// A question with 2–4 options and Cancel. The default option is the primary button and takes Return; Esc
/// cancels. It never times out: nothing happens until the user picks.
struct InlineChoice: View {
    let title: String
    var caption: String?
    let options: [ChoiceOption]
    var defaultIndex: Int
    let cancel: () -> Void

    init(title: String, caption: String? = nil, options: [ChoiceOption], defaultIndex: Int = 0,
         cancel: @escaping () -> Void) {
        self.title = title
        self.caption = caption
        self.options = options
        self.defaultIndex = defaultIndex
        self.cancel = cancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(title).font(DS.Font.bodyStrong).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
            if let caption { Text(caption).dsCaption().fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(options.prefix(4).enumerated()), id: \.element.id) { index, option in
                let isDefault = index == defaultIndex
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                    if isDefault {
                        DSButton(option.title, kind: .primary, action: option.action).keyboardShortcut(.defaultAction)
                    } else {
                        DSButton(option.title, kind: option.role == .destructive ? .destructive : .secondary,
                                 action: option.action)
                    }
                    if let detail = option.detail {
                        Text(detail).dsCaption().lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            DSButton(L.cancel, kind: .plain, action: cancel).keyboardShortcut(.cancelAction)
        }
        .padding(DS.Space.m)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
        .onExitCommand(perform: cancel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: - Banners and empty states

/// A status banner with an optional fix and Details.
struct DSBanner: View {
    let status: HealthStatus
    let title: String
    var caption: String?
    var primary: (String, () -> Void)?
    var details: (() -> Void)?

    init(status: HealthStatus, title: String, caption: String? = nil, primary: (String, () -> Void)? = nil,
         details: (() -> Void)? = nil) {
        self.status = status
        self.title = title
        self.caption = caption
        self.primary = primary
        self.details = details
    }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            Image(systemName: status.symbol).font(.system(size: DS.Icon.row)).foregroundStyle(status.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).font(DS.Font.bodyStrong).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                if let caption { Text(caption).dsCaption().fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: DS.Space.s)
            if let details { DSButton(L.details, kind: .plain, action: details) }
            if let primary { DSButton(primary.0, kind: .secondary, action: primary.1) }
        }
        .padding(DS.Space.m)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.statusTint(status.color)))
        .accessibilityElement(children: .contain)
    }
}

/// A centred state with a symbol, a title, a message, an optional live caption and up to two actions.
struct DSEmptyState: View {
    let symbol: String
    let title: String
    var message: String?
    var caption: String?
    var primary: (String, () -> Void)?
    var secondary: (String, () -> Void)?

    init(symbol: String, title: String, message: String? = nil, caption: String? = nil,
         primary: (String, () -> Void)? = nil, secondary: (String, () -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.caption = caption
        self.primary = primary
        self.secondary = secondary
    }

    var body: some View {
        VStack(spacing: DS.Space.m) {
            Image(systemName: symbol).symbolRenderingMode(.hierarchical).font(.system(size: 24))
                .foregroundStyle(DS.textMuted).accessibilityHidden(true)
            Text(title).font(DS.Font.title).foregroundStyle(DS.text).multilineTextAlignment(.center)
            if let message {
                Text(message).font(DS.Font.body).foregroundStyle(DS.textMuted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if primary != nil || secondary != nil {
                HStack(spacing: DS.Space.m) {
                    if let secondary { DSButton(secondary.0, kind: .secondary, action: secondary.1) }
                    if let primary { DSButton(primary.0, kind: .primary, action: primary.1) }
                }
                .padding(.top, DS.Space.xs)
            }
            if let caption { Text(caption).dsCaption() }
        }
        .padding(DS.Space.xxl)
        .frame(maxWidth: .infinity)
    }
}

/// A disclosure whose open state is remembered under "workspaceMenu.disclosure.<id>".
struct Disclosure<Content: View>: View {
    let title: String
    let content: Content
    @AppStorage private var open: Bool

    init(id: String, title: String = L.moreOptions, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        _open = AppStorage(wrappedValue: false, "workspaceMenu.disclosure.\(id)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Button {
                withDSAnimation(DS.Motion.reveal) { open.toggle() }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).font(DS.Font.caption)
                }
                .foregroundStyle(DS.textMuted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(open ? tr("Expanded", "已展开") : tr("Collapsed", "已收起"))
            if open { content }
        }
    }
}

/// A 28 pt search field with a clear button.
struct DSSearchField: View {
    @Binding var text: String
    let prompt: String

    init(text: Binding<String>, prompt: String) {
        _text = text
        self.prompt = prompt
    }

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "magnifyingglass").font(.system(size: DS.Icon.caption + 1)).foregroundStyle(DS.textMuted)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(DS.Font.body)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: DS.Icon.caption + 1))
                        .foregroundStyle(DS.textFaint)
                }
                .buttonStyle(.plain)
                .help(L.clearSearch)
                .accessibilityLabel(L.clearSearch)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .frame(height: DS.Height.searchField)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
    }
}
