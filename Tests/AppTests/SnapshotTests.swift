import SwiftUI
import VHSKern
import XCTest
@testable import VHSDigitalisierer

@MainActor
final class SnapshotTests: XCTestCase {
    private func model() -> AppModel {
        AppModel(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
    }

    /// Baut jede Ansicht einmal auf. Die Bilder für die Projektseite macht scripts/bilder.sh.
    func testRendersEveryScene() throws {
        for scene in Demo.allCases {
            let model = model()
            try scene.prepare(model)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = NSHostingView(rootView: ContentView(model: model))
            view.sizingOptions = []
            window.contentView = view
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            window.close()
        }
    }

    func testPrefersSoundOfGrabber() {
        let model = model()
        model.videoDevices = [DeviceInfo(id: "v", name: "AV to USB2.0", isUSB: true)]
        model.audioDevices = [DeviceInfo(id: "a", name: "AV to USB2.0 Mic", isUSB: true)]
        model.videoID = "v"
        XCTAssertEqual(model.audioID, "a", "Das Tongerät des Grabbers soll automatisch gewählt werden")
    }

    func testSearchAndParts() throws {
        let model = model()
        try Demo.verbessern.prepare(model)
        let library = model.library
        XCTAssertEqual(library.recordings.map(\.name), ["Summer 1994", "First day of school", "Christmas at Grandma’s"])
        XCTAssertEqual(library.parts.count, 2)
        library.search = "rose 1994"
        XCTAssertEqual(library.visibleRecordings.map(\.name), ["Summer 1994"])
        library.splits = false
        XCTAssertEqual(library.parts, [10...4_500])
        library.trims = false
        XCTAssertEqual(library.parts, [0...4_521])
    }

    func testTapeStandardIsStoredAndUsedForRecording() {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        XCTAssertEqual(model.settings.standard, .pal)
        model.formatIndex = 3
        model.standard = .ntsc
        XCTAssertNil(model.formatIndex)
        XCTAssertEqual(model.settings.standard, .ntsc)
        XCTAssertEqual(AppModel(defaults: defaults).standard, .ntsc)
    }

    func testCropIsStoredAndUsedForRecording() {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.crop = CropMargins(left: 8, top: 2, right: 10, bottom: 12)
        XCTAssertEqual(AppModel(defaults: defaults).crop, model.crop)
        XCTAssertEqual(model.settings.crop, model.crop)
    }
}
