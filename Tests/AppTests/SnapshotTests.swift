import SwiftUI
import VHSKern
import XCTest
@testable import VHSDigitalisierer

@MainActor
final class SnapshotTests: XCTestCase {
    private func model() -> AppModel {
        AppModel(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
    }

    /// Builds every view once. The pictures for the project page are made by scripts/bilder.sh.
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
        XCTAssertEqual(model.audioID, "a", "The sound device of the grabber should be chosen automatically")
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

    func testSetupNeedsRealPictureAndSoundOfGrabber() {
        let model = model()
        model.access = .granted
        model.videoDevices = [DeviceInfo(id: "v", name: "AV to USB2.0", isUSB: true)]
        model.audioDevices = [DeviceInfo(id: "a", name: "AV to USB2.0 Mic", isUSB: true), DeviceInfo(id: "m", name: "MacBook", isUSB: false)]
        model.videoID = "v"
        XCTAssertTrue(model.isSetUp(.access) && model.isSetUp(.grabber))
        XCTAssertTrue(model.soundComesFromGrabber)
        model.audioID = "m"
        XCTAssertFalse(model.soundComesFromGrabber)

        var signal = SignalCheck()
        var status = CaptureEngine.Status()
        status.hasPicture = true
        status.isPicturePlain = true
        status.audioLevels = [-70, -70]
        for _ in 0..<50 { signal.update(status) }
        XCTAssertFalse(signal.hasPicture || signal.hasSound)
        status.isPicturePlain = false
        status.audioLevels = [-70, -20]
        for _ in 0..<10 { signal.update(status) }
        XCTAssertTrue(signal.hasPicture && signal.hasSound)
    }

    func testBackupFollowsRecordingsAndTheirDetails() async throws {
        let model = model()
        try Demo.infos.prepare(model)
        let library = model.library
        let recording = try XCTUnwrap(library.recordings.first)
        let disk = FileManager.default.temporaryDirectory.appendingPathComponent("disk-\(UUID().uuidString)")
        model.backup.use(disk)
        model.backup.add([recording.url])
        XCTAssertFalse(model.backup.isAvailable)
        XCTAssertEqual(model.backup.pending, [recording.url], "Without the disk, the recording waits")

        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: disk) }
        model.backup.run()
        try await wait { model.backup.pending.isEmpty && !model.backup.isBusy }
        let copy = disk.appendingPathComponent(recording.url.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))

        library.use(FoundDate(year: 1995, month: 8, day: 4, time: 0), for: recording)
        try await wait { ArchiveStore(folder: disk).info(for: copy)?.year == 1995 }
    }

    private func wait(until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), "Timed out")
    }

    func testChaptersAreSortedAndSearchable() throws {
        let model = model()
        try Demo.kapitel.prepare(model)
        let library = model.library
        let recording = try XCTUnwrap(library.recordings.first)
        library.setChapters(library.chapters(of: recording) + [Chapter(time: 60, title: "Lighthouse")], of: recording)
        XCTAssertEqual(library.chapters(of: recording).map(\.time), [12, 60, 341, 1_120, 2_020, 3_004])
        library.search = "lighthouse"
        XCTAssertEqual(library.visibleRecordings, [recording])
        library.durations[recording.url] = 1_000
        XCTAssertEqual(library.chapters(of: recording).count, 3)
    }

    func testCropIsStoredAndUsedForRecording() {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.crop = CropMargins(left: 8, top: 2, right: 10, bottom: 12)
        XCTAssertEqual(AppModel(defaults: defaults).crop, model.crop)
        XCTAssertEqual(model.settings.crop, model.crop)
    }
}
