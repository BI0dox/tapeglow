import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import VHSKern

final class ArchiveTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var video: URL { folder.appendingPathComponent("Urlaub.mp4") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testStoresInfoAndPassesItToCopies() throws {
        let store = ArchiveStore(folder: folder)
        XCTAssertNil(store.info(for: video))
        let info = RecordingInfo(title: "Ostsee", year: 1994, month: 7, day: 3, people: "Inge", notes: "Kassette 3")
        try store.save(info, for: video)
        XCTAssertEqual(ArchiveStore(folder: folder).info(for: video), info)
        let copy = folder.appendingPathComponent("Urlaub – Teil 1.mp4")
        try store.copy(from: video, to: copy, titleSuffix: "Teil 1")
        XCTAssertEqual(store.info(for: copy)?.title, "Ostsee – Teil 1")
        XCTAssertEqual(store.info(for: copy)?.year, 1994)
    }

    func testKeepsUnreadableFile() throws {
        let archive = folder.appendingPathComponent("VHS-Archiv")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        try Data("kaputt".utf8).write(to: archive.appendingPathComponent("Urlaub.mp4.json"))
        let store = ArchiveStore(folder: folder)
        try store.save(RecordingInfo(title: "Neu"), for: video)
        XCTAssertEqual(store.info(for: video)?.title, "Neu")
        let aside = archive.appendingPathComponent("Urlaub.mp4 (unlesbar).json")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "kaputt")
    }

    func testTrashTakesEverythingOfOneVideo() throws {
        let store = ArchiveStore(folder: folder)
        let other = folder.appendingPathComponent("Urlaub.mov")
        // Unique, because it ends up in the real Trash.
        let video = folder.appendingPathComponent("Tapeglow test \(UUID().uuidString).mp4")
        for file in [video, other] {
            try Data(count: 10).write(to: file)
            try store.save(RecordingInfo(title: "Ostsee"), for: file)
            try store.setDesign(Data("{}".utf8), for: file)
        }
        try store.trash(video)
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.path))
        XCTAssertFalse(store.hasEntry(for: video))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertEqual(store.info(for: other)?.title, "Ostsee")

        // If the video can't be moved, its details stay as well.
        try store.save(RecordingInfo(title: "Ostsee"), for: video)
        XCTAssertThrowsError(try store.trash(video))
        XCTAssertTrue(store.hasEntry(for: video))
    }

    func testKeepsShelvesAndDesigns() throws {
        let store = ArchiveStore(folder: folder)
        XCTAssertNil(store.shelves())
        try store.saveShelves(Data(#"{"v":2}"#.utf8))
        XCTAssertEqual(store.shelves(), Data(#"{"v":2}"#.utf8))
        try store.setDesign(Data("{}".utf8), for: video)
        XCTAssertTrue(store.hasEntry(for: video))
        let backup = folder.appendingPathComponent("Backup/Urlaub.mp4")
        try store.mirror(video, to: backup)
        XCTAssertTrue(ArchiveStore(folder: backup.deletingLastPathComponent()).hasEntry(for: backup))
        let enhanced = folder.appendingPathComponent("Urlaub (enhanced).mp4")
        try store.copy(from: video, to: enhanced, titleSuffix: "enhanced")
        XCTAssertTrue(store.hasEntry(for: enhanced))
        try store.setDesign(nil, for: video)
        XCTAssertFalse(store.hasEntry(for: video))
        // Shelves that can't be read are put aside instead of being lost.
        let archive = folder.appendingPathComponent("VHS-Archiv")
        try Data("broken".utf8).write(to: archive.appendingPathComponent("library.shelves"))
        try store.saveShelves(Data("{}".utf8))
        XCTAssertEqual(try String(contentsOf: archive.appendingPathComponent("library (unlesbar).shelves"), encoding: .utf8), "broken")
    }

    func testCoverIsScaledDown() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4000, height: 3000, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let photo = folder.appendingPathComponent("foto.png")
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(photo as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))

        let store = ArchiveStore(folder: folder)
        try store.setCover(from: photo, for: video)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(store.coverURL(video) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual([image.width, image.height], [1600, 1200])
        XCTAssertThrowsError(try store.setCover(from: video, for: video))
    }

    func testSearch() {
        let info = RecordingInfo(title: "Urlaub Dänemark", year: 1994, people: "Oma Inge")
        XCTAssertTrue(info.matches("", fileName: "x"))
        XCTAssertTrue(info.matches("inge 1994", fileName: "x"))
        XCTAssertTrue(info.matches("danemark", fileName: "x"))
        XCTAssertTrue(info.matches("VHS", fileName: "VHS 2026"))
        XCTAssertFalse(info.matches("inge 1995", fileName: "x"))
    }

    func testDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        func parts(_ info: RecordingInfo) -> [Int]? {
            info.date(calendar: calendar).map {
                let found = calendar.dateComponents([.year, .month, .day, .hour], from: $0)
                return [found.year!, found.month!, found.day!, found.hour!]
            }
        }
        XCTAssertNil(parts(RecordingInfo(month: 7)))
        XCTAssertNil(parts(RecordingInfo(year: 19)))
        XCTAssertEqual(parts(RecordingInfo(year: 1994)), [1994, 1, 1, 12])
        XCTAssertEqual(parts(RecordingInfo(year: 1994, day: 9)), [1994, 1, 1, 12])
        XCTAssertEqual(parts(RecordingInfo(year: 1994, month: 7, day: 3)), [1994, 7, 3, 12])
        XCTAssertEqual(parts(RecordingInfo(year: 1994, month: 2, day: 31)), [1994, 2, 1, 12])
    }
}
