import Foundation
import SwiftUI

/// Picks the English or the Chinese text by the first preferred language. Both strings must mean the same.
func tr(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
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
