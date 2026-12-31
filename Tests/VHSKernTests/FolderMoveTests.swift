import XCTest
@testable import VHSKern

final class FolderMoveTests: XCTestCase {
    private let old = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var new: URL { old.appendingPathComponent("Tapeglow", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        for name in ["Beach.mp4", "Party.mov", "Other.mp4"] { try add(name) }
        try ArchiveStore(folder: old).saveShelves(Data(#"{"v":2}"#.utf8))
        // Details of a deleted video
        try ArchiveStore(folder: old).save(RecordingInfo(title: "Lost"), for: old.appendingPathComponent("Lost.mp4"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: old) }

    private func add(_ name: String) throws {
        let video = old.appendingPathComponent(name)
        try Data(name.utf8).write(to: video)
        try ArchiveStore(folder: old).save(RecordingInfo(title: "Title of \(name)"), for: video)
        try ArchiveStore(folder: old).setDesign(Data("{}".utf8), for: video)
    }

    private func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    func testMovesVideosWithTheirDetails() throws {
        let result = try FolderMove.move(["Beach.mp4", "Party.mov"], from: old, to: new)
        XCTAssertEqual(result.failed, [])
        XCTAssertEqual(result.moved.count, 2)
        XCTAssertEqual(names(new), ["Beach.mp4", "Party.mov", "VHS-Archiv"])
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent("Beach.mp4")), Data("Beach.mp4".utf8))
        let store = ArchiveStore(folder: new)
        XCTAssertEqual(store.info(for: new.appendingPathComponent("Beach.mp4"))?.title, "Title of Beach.mp4")
        XCTAssertEqual(store.info(for: new.appendingPathComponent("Lost.mp4"))?.title, "Lost")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.designURL(new.appendingPathComponent("Party.mov")).path))
        XCTAssertEqual(store.shelves(), Data(#"{"v":2}"#.utf8))
        // The film that has nothing to do with the app stays, with what is known about it.
        XCTAssertEqual(names(old), ["Other.mp4", "Tapeglow", "VHS-Archiv"])
        XCTAssertEqual(names(ArchiveStore.folder(in: old)), ["Other.mp4.cover", "Other.mp4.json"])
    }

    func testLeavesNothingBehindWhenEverythingMoves() throws {
        try Data().write(to: ArchiveStore.folder(in: old).appendingPathComponent(".DS_Store"))
        _ = try FolderMove.move(["Beach.mp4", "Party.mov", "Other.mp4"], from: old, to: new)
        XCTAssertEqual(names(old), ["Tapeglow"])
    }

    func testNeverReplacesAnything() throws {
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("precious".utf8).write(to: new.appendingPathComponent("Beach.mp4"))
        // Details in the way: nothing of this video may move then.
        try ArchiveStore(folder: new).setDesign(Data("precious".utf8), for: new.appendingPathComponent("Party.mov"))
        let result = try FolderMove.move(["Beach.mp4", "Party.mov", "Other.mp4"], from: old, to: new)
        XCTAssertEqual(result.failed.map(\.lastPathComponent), ["Beach.mp4", "Party.mov"])
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent("Beach.mp4")), Data("precious".utf8))
        for name in ["Beach.mp4", "Party.mov"] {
            let video = old.appendingPathComponent(name)
            XCTAssertEqual(try Data(contentsOf: video), Data(name.utf8))
            XCTAssertEqual(ArchiveStore(folder: old).info(for: video)?.title, "Title of \(name)")
        }
        XCTAssertEqual(names(new), ["Beach.mp4", "Other.mp4", "VHS-Archiv"])
    }

    /// The app was ended after the details of a video had moved, but not yet the video.
    func testFinishesAnInterruptedMove() throws {
        let archive = ArchiveStore.folder(in: new)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        try FileManager.default.moveItem(
            at: ArchiveStore.folder(in: old).appendingPathComponent("Beach.mp4.json"), to: archive.appendingPathComponent("Beach.mp4.json"))
        try FileManager.default.moveItem(at: old.appendingPathComponent("Other.mp4"), to: new.appendingPathComponent("Other.mp4"))
        let all = ["Beach.mp4", "Other.mp4", "Party.mov"]
        let result = try FolderMove.move(all, from: old, to: new)
        XCTAssertEqual(result.failed, [])
        XCTAssertEqual(Set(result.moved.values.map(\.lastPathComponent)), Set(all))
        XCTAssertEqual(names(old), ["Tapeglow"])
        XCTAssertEqual(names(new), all + ["VHS-Archiv"])
        for name in all { XCTAssertEqual(ArchiveStore(folder: new).info(for: new.appendingPathComponent(name))?.title, "Title of \(name)") }
    }
}
