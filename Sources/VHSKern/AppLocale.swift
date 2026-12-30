import Foundation

public extension Locale {
    /// Schreibweise von Datum und Zahlen in der Sprache, in der die App gerade läuft.
    /// `current` allein kann davon abweichen, etwa wenn macOS auf Französisch steht und die App deshalb Englisch spricht.
    static let app: Locale = {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return current.identifier.hasPrefix(language) ? current : Locale(identifier: language)
    }()
}
