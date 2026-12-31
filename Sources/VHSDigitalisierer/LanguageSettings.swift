import SwiftUI

/// Sprache der App. Ohne eigene Wahl gilt die Sprache von macOS, und Englisch, wenn es dafür keine Übersetzung gibt.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, de, fr, es

    var id: String { rawValue }

    /// Denselben Schlüssel setzt macOS, wenn man die Sprache einer App in den Systemeinstellungen wählt.
    private static let key = "AppleLanguages"

    static func stored(in defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) -> AppLanguage {
        // Nur der eigene Eintrag zählt; `object(forKey:)` lieferte sonst die Liste des ganzen Systems.
        let own = domain.flatMap(defaults.persistentDomain(forName:))?[key] as? [String]
        return own?.first.flatMap { AppLanguage(rawValue: String($0.prefix(2))) } ?? .system
    }

    func store(in defaults: UserDefaults = .standard) {
        if self == .system { defaults.removeObject(forKey: Self.key) } else { defaults.set([rawValue], forKey: Self.key) }
    }
}

struct LanguageSettings: View {
    let updater: Updater
    @State private var language = AppLanguage.stored()

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: $language) {
                    Text("Same as macOS").tag(AppLanguage.system)
                    // Jede Sprache steht in ihrer eigenen Schreibweise da, damit man sie immer findet.
                    Text(verbatim: "English").tag(AppLanguage.en)
                    Text(verbatim: "Deutsch").tag(AppLanguage.de)
                    Text(verbatim: "Français").tag(AppLanguage.fr)
                    Text(verbatim: "Español").tag(AppLanguage.es)
                }
            } footer: {
                Text("The new language appears the next time you open the app.").sectionFooter()
            }
            UpdateSettings(updater: updater)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
        .onChange(of: language) { language.store() }
    }
}
