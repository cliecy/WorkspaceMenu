import Foundation
import SwiftUI

/// The interface language picked in Settings → General. Stored under its own key, which 1.2.0 and older
/// ignore; a missing or unknown value means Follow system.
enum AppLanguage: String, CaseIterable {
    case system, english = "en", chinese = "zh-Hans"

    static let key = "workspaceMenu.language"

    /// The language every `tr` call uses. Set at launch from the defaults and by `AppModel.setLanguage`.
    static var current: AppLanguage = load(.standard)

    static func load(_ defaults: UserDefaults) -> AppLanguage {
        defaults.string(forKey: key).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    func save(_ defaults: UserDefaults) {
        if self == .system { defaults.removeObject(forKey: Self.key) } else { defaults.set(rawValue, forKey: Self.key) }
    }

    /// Whether the interface is in Chinese with this choice and these system languages.
    func isChinese(preferred: [String] = Locale.preferredLanguages) -> Bool {
        switch self {
        case .system: return preferred.first?.hasPrefix("zh") == true
        case .english: return false
        case .chinese: return true
        }
    }

    /// Each language names itself, so someone who can't read the current interface still finds theirs.
    var title: String {
        switch self {
        case .system: return tr("Follow system", "跟随系统")
        case .english: return "English"
        case .chinese: return "简体中文"
        }
    }
}

/// True when the interface is in Chinese: the language picked in Settings, or the system's first language.
var interfaceIsChinese: Bool { AppLanguage.current.isChinese() }

/// Picks the English or the Chinese text by the interface language. Both strings must mean the same.
func tr(_ english: String, _ chinese: String) -> String {
    interfaceIsChinese ? chinese : english
}

/// Rebuilds its content when the interface language changes, so every `tr` text below it is read again.
struct FollowsLanguage<Content: View>: View {
    @ObservedObject var model: AppModel
    let content: Content

    var body: some View { content.id(model.language) }
}

extension Binding {
    /// A binding into an optional that never traps. SwiftUI's `Binding(_: Binding<Value?>)` force-unwraps on
    /// every read, and a child view can still read it for one more update after the optional became nil
    /// (closing a form while a control in it re-lays out), which crashes the app. This one reads `fallback`
    /// once the value is gone and ignores writes then, so a late write (a text field committing as it
    /// disappears) can't bring the closed value back.
    static func unwrapping(_ base: Binding<Value?>, fallback: Value) -> Binding<Value> {
        Binding(get: { base.wrappedValue ?? fallback },
                set: { newValue, transaction in
                    guard base.wrappedValue != nil else { return }
                    base.transaction(transaction).wrappedValue = newValue
                })
    }
}
