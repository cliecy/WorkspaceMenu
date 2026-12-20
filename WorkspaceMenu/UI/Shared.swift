import Foundation

/// Picks the English or the Chinese text by the first preferred language. Both strings must mean the same.
func tr(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

