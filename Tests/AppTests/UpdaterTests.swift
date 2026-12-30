import Sparkle
import XCTest
@testable import VHSDigitalisierer

@MainActor
final class UpdaterTests: XCTestCase {
    func testStaysOffWithoutKey() {
        let updater = Updater(isBusy: { false })
        XCTAssertFalse(updater.isAvailable)
        XCTAssertFalse(updater.checksAutomatically)
    }

    func testDoesNotCheckWhileBusy() throws {
        var busy = true
        let updater = Updater(enabled: false, isBusy: { busy })
        let sparkle = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil).updater
        XCTAssertThrowsError(try updater.updater(sparkle, mayPerform: .updatesInBackground))
        XCTAssertThrowsError(try updater.updater(sparkle, mayPerform: .updates))
        busy = false
        XCTAssertNoThrow(try updater.updater(sparkle, mayPerform: .updates))
    }
}
