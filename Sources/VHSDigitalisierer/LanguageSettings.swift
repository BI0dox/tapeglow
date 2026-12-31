import SwiftUI

/// Language of the app. Without a choice, it follows macOS, or uses English if there is no translation.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, de, fr, es

    var id: String { rawValue }

    /// macOS sets the same key when the language of an app is chosen in System Settings.
    private static let key = "AppleLanguages"

    static func stored(in defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) -> AppLanguage {
        // Only the app's own entry counts; `object(forKey:)` would return the list of the whole system.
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
                    // Each language is written in its own language, so that it can always be found.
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
