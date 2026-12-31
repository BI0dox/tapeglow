import Foundation

public extension Locale {
    /// How dates and numbers are written in the language the app is running in.
    /// `current` alone can differ, for example when macOS is set to Italian and the app therefore speaks English.
    static let app: Locale = {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return current.identifier.hasPrefix(language) ? current : Locale(identifier: language)
    }()
}
