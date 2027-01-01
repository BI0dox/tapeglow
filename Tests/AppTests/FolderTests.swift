import XCTest
@testable import VHSDigitalisierer
@testable import VHSKern

/// The folder of the app, and the way there from the loose files of older versions.
@MainActor
final class FolderTests: XCTestCase {
    private let movies = FileManager.default.temporaryDirectory.appendingPathComponent("movies-\(UUID().uuidString)", isDirectory: true)
    private let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
    private var home: URL { movies.appendingPathComponent("Tapeglow", isDirectory: true) }

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: movies) }

    private func model() -> AppModel { AppModel(defaults: defaults, movies: movies) }

    private func usedBefore() throws {
        defaults.set(true, forKey: "setupDone")
        for name in ["Beach.mp4", "Party.mp4"] {
            let video = movies.appendingPathComponent(name)
            try Data(name.utf8).write(to: video)
            try ArchiveStore(folder: movies).save(RecordingInfo(title: name), for: video)
        }
    }

    func testNewUsersStartWithTheFolder() {
        XCTAssertEqual(model().folder.path, home.path)
        defaults.set(true, forKey: "setupDone")
        XCTAssertEqual(model().folder.path, home.path)
        // Someone who prefers “Movies” is not asked again.
        model().folder = movies
        XCTAssertEqual(model().folder.path, movies.path)
    }

    func testKeepsAnotherFolder() {
        let own = movies.appendingPathComponent("Own", isDirectory: true)
        defaults.set(true, forKey: "setupDone")
        defaults.set(own.path, forKey: "folder")
        XCTAssertEqual(model().folder.path, own.path)
    }

    func testMovesAfterTheQuestion() throws {
        try usedBefore()
        let disk = movies.appendingPathComponent("disk", isDirectory: true)
        let model = model()
        model.backup.use(disk)
        model.backup.add([movies.appendingPathComponent("Beach.mp4")])
        XCTAssertEqual(model.folder.path, movies.path)
        model.offerFolder()
        let videos = try XCTUnwrap(model.movable)
        XCTAssertEqual(Set(videos.map(\.name)), ["Beach", "Party"])
        model.moveToHome(videos.filter { $0.name == "Beach" })
        XCTAssertNil(model.movable)
        XCTAssertEqual(model.folder.path, home.path)
        XCTAssertEqual(model.library.recordings.map(\.name), ["Beach"])
        XCTAssertEqual(model.library.recordings.first.map(model.library.title), "Beach.mp4")
        XCTAssertEqual(model.backup.pending.map(\.path), [home.appendingPathComponent("Beach.mp4").path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: movies.appendingPathComponent("Party.mp4").path))
        let next = self.model()
        XCTAssertEqual(next.folder.path, home.path)
        next.offerFolder()
        XCTAssertNil(next.movable)
    }

    func testCanLeaveEverything() throws {
        try usedBefore()
        let model = model()
        model.offerFolder()
        model.keepFolder()
        XCTAssertNil(model.movable)
        XCTAssertEqual(model.library.recordings.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.path))
        let next = self.model()
        next.offerFolder()
        XCTAssertNil(next.movable)
        XCTAssertEqual(next.folder.path, movies.path)
    }

    func testContinuesAnInterruptedMove() throws {
        try usedBefore()
        defaults.set(["Beach.mp4", "Party.mp4"], forKey: "folderMove")
        let model = model()
        XCTAssertEqual(model.folder.path, home.path)
        XCTAssertEqual(model.library.recordings.count, 2)
        XCTAssertNil(defaults.stringArray(forKey: "folderMove"))
    }
}
