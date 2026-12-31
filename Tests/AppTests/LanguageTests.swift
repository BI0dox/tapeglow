import XCTest
@testable import VHSDigitalisierer

final class LanguageTests: XCTestCase {
    private let domain = "test-\(UUID().uuidString)"

    func testStoresLanguage() {
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        XCTAssertEqual(AppLanguage.stored(in: defaults, domain: domain), .system)
        AppLanguage.de.store(in: defaults)
        XCTAssertEqual(AppLanguage.stored(in: defaults, domain: domain), .de)
        AppLanguage.system.store(in: defaults)
        XCTAssertEqual(AppLanguage.stored(in: defaults, domain: domain), .system)
    }

    /// This is how macOS stores the choice made in System Settings.
    func testReadsLanguageChosenInSystemSettings() {
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(["de-DE", "en-DE"], forKey: "AppleLanguages")
        XCTAssertEqual(AppLanguage.stored(in: defaults, domain: domain), .de)
        defaults.set(["fr-CA"], forKey: "AppleLanguages")
        XCTAssertEqual(AppLanguage.stored(in: defaults, domain: domain), .fr)
        defaults.set(["es-419"], forKey: "AppleLanguages")
        XCTAssertEqual(AppLanguage.stored(in: defaults, domain: domain), .es)
    }
}
