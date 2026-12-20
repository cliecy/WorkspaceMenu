import AppKit
import SwiftUI

/// The one design system (spec §2.1–§2.4): a flat, monochrome palette with hairline borders, where colour
/// only ever means status. Every colour is a light/dark pair that follows the view's effective appearance.
/// SwiftUI views use the `Color` tokens (`DS.text`); AppKit drawing uses the matching `NSColor` (`DS.NS.text`).
enum DS {
    // MARK: Colour (§2.1)

    /// AppKit colours. Each resolves against the appearance it is drawn in.
    enum NS {
        static let frame = pair(0xF5F5F5, 0x0A0A0A)
        static let sidebar = pair(0xFAFAFA, 0x2A2A2A)
        static let card = pair(0xFFFFFF, 0x171717)
        static let raised = pair(0xFFFFFF, 0x1F1F23)
        static let muted = pair(0xF5F5F5, 0x262626)
        static let hover = pair(0xF0F0F0, 0xFFFFFF, darkAlpha: 0x0D)
        static let selected = pair(0xEBEBEB, 0x353535)
        static let text = pair(0x0A0A0A, 0xFAFAFA)
        static let textMuted = pair(0x696969, 0xACACAC)
        /// Disabled text only.
        static let textFaint = pair(0xA3A3A3, 0x6B6B6B)
        static let hairline = pair(0xE5E5E5, 0xFFFFFF, darkAlpha: 0x12)
        static let divider = pair(0xE5E5E5, 0xFFFFFF, darkAlpha: 0x24)
        static let input = pair(0xE5E5E5, 0xFFFFFF, darkAlpha: 0x26)
        static let primary = pair(0x171717, 0xFAFAFA)
        static let onPrimary = pair(0xFFFFFF, 0x0A0A0A)

        static let ok = pair(0x16A34A, 0x86EFAC)
        static let warn = pair(0xCA8A04, 0xEAB308)
        static let error = pair(0xE40014, 0xFF6568)
        static let info = pair(0x2563EB, 0x60A5FA)

        /// A light/dark pair. Alpha values are 0–255, as in #RRGGBBAA.
        static func pair(_ light: UInt32, _ dark: UInt32, lightAlpha: UInt32 = 0xFF, darkAlpha: UInt32 = 0xFF) -> NSColor {
            let light = rgb(light, lightAlpha), dark = rgb(dark, darkAlpha)
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            }
        }

        static func rgb(_ hex: UInt32, _ alpha: UInt32 = 0xFF) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(alpha) / 255)
        }
    }

    static let frame = Color(nsColor: NS.frame)
    static let sidebar = Color(nsColor: NS.sidebar)
    static let card = Color(nsColor: NS.card)
    static let raised = Color(nsColor: NS.raised)
    static let muted = Color(nsColor: NS.muted)
    static let hover = Color(nsColor: NS.hover)
    static let selected = Color(nsColor: NS.selected)
    static let text = Color(nsColor: NS.text)
    static let textMuted = Color(nsColor: NS.textMuted)
    static let textFaint = Color(nsColor: NS.textFaint)
    static let hairline = Color(nsColor: NS.hairline)
    static let divider = Color(nsColor: NS.divider)
    static let input = Color(nsColor: NS.input)
    static let primary = Color(nsColor: NS.primary)
    static let onPrimary = Color(nsColor: NS.onPrimary)

    static let ok = Color(nsColor: NS.ok)
    static let warn = Color(nsColor: NS.warn)
    static let error = Color(nsColor: NS.error)
    static let info = Color(nsColor: NS.info)

    /// A status colour as a quiet background: the colour at 12% opacity.
    static func statusTint(_ color: Color) -> Color { color.opacity(0.12) }

    // MARK: Type (§2.2)

    enum Font {
        static let title = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 13)
        static let bodyStrong = SwiftUI.Font.system(size: 13, weight: .medium)
        /// Shown in textMuted; see `.dsCaption()`.
        static let caption = SwiftUI.Font.system(size: 11)
        /// 11 semibold, textMuted, sentence case, tracking 0.2; see `.dsSection()`.
        static let section = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let sectionTracking: CGFloat = 0.2
        /// Only for paths, raw patterns and the command line.
        static let mono = SwiftUI.Font.system(size: 11, design: .monospaced)
        static let number = SwiftUI.Font.system(size: 13, weight: .semibold).monospacedDigit()
        static let tileNumber = SwiftUI.Font.system(size: 15, weight: .semibold)
    }

    /// The same type scale for AppKit drawing.
    enum NSFonts {
        static let title = AppKit.NSFont.systemFont(ofSize: 15, weight: .semibold)
        static let body = AppKit.NSFont.systemFont(ofSize: 13)
        static let bodyStrong = AppKit.NSFont.systemFont(ofSize: 13, weight: .medium)
        static let caption = AppKit.NSFont.systemFont(ofSize: 11)
        static let section = AppKit.NSFont.systemFont(ofSize: 11, weight: .semibold)
        static let mono = AppKit.NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        static let number = AppKit.NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    }

    // MARK: Metrics (§2.3)

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 8
        static let l: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 24
        static let gutter: CGFloat = 6
    }

    enum Radius {
        static let card: CGFloat = 10
        static let control: CGFloat = 8
        static let pill: CGFloat = 6
        static let keyCap: CGFloat = 4
    }

    enum Height {
        static let windowHeader: CGFloat = 36
        static let row: CGFloat = 32
        static let pill: CGFloat = 26
        static let compactPill: CGFloat = 20
        static let statusBar: CGFloat = 24
        static let cardHeader: CGFloat = 24
        static let segmented: CGFloat = 26
        static let panelRow: CGFloat = 32
        static let button: CGFloat = 26
        static let statusPill: CGFloat = 20
        static let searchField: CGFloat = 28
    }

    enum Width {
        static let sidebar: CGFloat = 220
        static let inspector: CGFloat = 300
        static let panel: CGFloat = 320
    }

    enum Window {
        static let defaultSize = CGSize(width: 980, height: 640)
        static let minimumSize = CGSize(width: 760, height: 500)
    }

    enum Icon {
        /// SF Symbols in rows.
        static let row: CGFloat = 13
        /// SF Symbols in captions.
        static let caption: CGFloat = 11
    }

    /// One pixel on the main display, for hairline borders.
    static var hairlineWidth: CGFloat { 1 / max(1, NSScreen.main?.backingScaleFactor ?? 2) }

    // MARK: Motion (§2.4)

    enum Motion {
        /// Hover and press. nil under Reduce Motion.
        static var quick: Animation? { reduceMotion ? nil : .easeOut(duration: 0.15) }
        /// Selection, the inspector and panel sections. nil under Reduce Motion.
        static var reveal: Animation? { reduceMotion ? nil : .easeOut(duration: 0.18) }
        static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    }

    /// Under Reduce Transparency the Panel uses a solid `raised` background instead of a material.
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
}

// MARK: - Status colours

extension HealthStatus {
    /// The colour of a status dot or pill. Idle is the muted text colour: it needs nothing from the user.
    var color: Color {
        switch self {
        case .ok: return DS.ok
        case .warn: return DS.warn
        case .error: return DS.error
        case .info: return DS.info
        case .idle: return DS.textMuted
        }
    }

    var nsColor: NSColor {
        switch self {
        case .ok: return DS.NS.ok
        case .warn: return DS.NS.warn
        case .error: return DS.NS.error
        case .info: return DS.NS.info
        case .idle: return DS.NS.textMuted
        }
    }

    /// The symbol a banner or notice shows for this status.
    var symbol: String {
        switch self {
        case .ok: return "checkmark.circle"
        case .warn: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        case .info: return "info.circle"
        case .idle: return "circle.dashed"
        }
    }
}

// MARK: - Text styles

extension View {
    /// 11 pt caption in textMuted.
    func dsCaption() -> some View { font(DS.Font.caption).foregroundStyle(DS.textMuted) }

    /// 11 pt semibold section title in textMuted, tracking 0.2. Titles stay in sentence case.
    func dsSection() -> some View {
        font(DS.Font.section).tracking(DS.Font.sectionTracking).foregroundStyle(DS.textMuted)
    }

    /// 13 pt body text in the text colour.
    func dsBody() -> some View { font(DS.Font.body).foregroundStyle(DS.text) }

    /// Runs an animation from the design system, or none under Reduce Motion.
    func dsAnimation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        self.animation(animation, value: value)
    }
}

/// Runs a state change with a design system animation, or without one under Reduce Motion.
func withDSAnimation<Result>(_ animation: Animation?, _ body: () throws -> Result) rethrows -> Result {
    if let animation { return try withAnimation(animation, body) }
    return try body()
}
