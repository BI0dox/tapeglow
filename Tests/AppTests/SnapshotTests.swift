import CoreImage
import SwiftUI
import VHSKern
import XCTest
@testable import VHSDigitalisierer

@MainActor
final class SnapshotTests: XCTestCase {
    private func model() -> AppModel {
        AppModel(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
    }

    func testRendersWithoutDevice() throws {
        let model = model()
        model.access = .granted
        try render(model, name: "ohne-geraet")
    }

    func testRendersWhileRecording() throws {
        let model = model()
        model.title = "Urlaub 1994"
        model.videoDevices = [DeviceInfo(id: "v", name: "AV to USB2.0", isUSB: true)]
        model.audioDevices = [DeviceInfo(id: "a", name: "AV to USB2.0 Mic", isUSB: true)]
        model.videoID = "v"
        XCTAssertEqual(model.audioID, "a", "Das Tongerät des Grabbers soll automatisch gewählt werden")
        model.deinterlace = true
        model.status.isRunning = true
        model.status.isRecording = true
        model.status.hasPicture = true
        model.status.duration = 4_521
        model.status.fileSize = 4_600_000_000
        model.status.audioLevels = [-18, -21]
        try render(model, name: "aufnahme")
    }

    func testRendersCropMarkers() throws {
        let model = model()
        model.crop = CropMargins(left: 16, top: 4, right: 20, bottom: 12)
        model.status.isRunning = true
        model.status.hasPicture = true
        model.status.width = 720
        model.status.height = 576
        model.status.framesPerSecond = 25
        try render(model, name: "raender")
    }

    func testRendersLibrary() throws {
        let model = model()
        let url = URL(fileURLWithPath: "/tmp/Urlaub 1994.mp4")
        let library = model.library
        library.recordings = [
            Recording(url: url, date: Date(), size: 4_600_000_000),
            Recording(url: URL(fileURLWithPath: "/tmp/Einschulung.mp4"), date: Date(), size: 2_100_000_000),
        ]
        library.durations[url] = 4_521
        library.selection = url
        library.analysis = RecordingAnalysis(duration: 4_521, segments: [10...2_000, 2_020...4_500], tones: .full, gain: 1.4)
        let context = CIContext()
        let area = CGRect(x: 0, y: 0, width: 768, height: 576)
        func picture(_ color: CIColor) throws -> CGImage {
            try XCTUnwrap(context.createCGImage(CIImage(color: color).cropped(to: area), from: area))
        }
        library.comparison = LibraryModel.Comparison(
            before: try picture(CIColor(red: 0.45, green: 0.5, blue: 0.5)),
            after: try picture(CIColor(red: 0.4, green: 0.55, blue: 0.6)))
        library.splits = true
        XCTAssertEqual(library.parts.count, 2)
        try renderView(HStack(spacing: 0) {
            List(library.recordings, selection: .constant(url)) {
                RecordingRow(
                    recording: $0, title: library.title(of: $0), year: library.info(for: $0).year, thumbnail: nil,
                    duration: library.durations[$0.url])
            }.frame(width: 260)
            EnhanceView(library: library, recording: library.recordings[0], isRecording: true)
        }, name: "meine-aufnahmen", height: 760)
        library.infos[url] = RecordingInfo(
            title: "Urlaub an der Ostsee", year: 1994, month: 7, people: "Oma Inge, Klaus", notes: "Kassette 3, Rückseite")
        library.search = "inge 1994"
        XCTAssertEqual(library.visibleRecordings.map(\.url), [url])
        try renderView(InfoView(library: library, recording: library.recordings[0]), name: "infos", height: 620)
        try renderView(
            ShareView(library: library, recording: library.recordings[0], isRecording: false), name: "teilen", height: 520)
        library.splits = false
        XCTAssertEqual(library.parts, [10...4_500])
        library.trims = false
        XCTAssertEqual(library.parts, [0...4_521])
    }

    func testCropIsStoredAndUsedForRecording() {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.crop = CropMargins(left: 8, top: 2, right: 10, bottom: 12)
        XCTAssertEqual(AppModel(defaults: defaults).crop, model.crop)
        XCTAssertEqual(model.settings.crop, model.crop)
    }

    private func render(_ model: AppModel, name: String) throws {
        try renderView(ContentView(model: model), name: name, height: 1240)
    }

    private func renderView(_ content: some View, name: String, height: CGFloat) throws {
        let size = NSSize(width: 1080, height: height)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: content)
        window.contentView = view
        window.setContentSize(size)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        window.orderOut(nil)
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
