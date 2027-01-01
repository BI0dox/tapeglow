import XCTest
@testable import VHSKern

final class BackupTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var tapes: URL { root.appendingPathComponent("tapes") }
    private var disk: URL { root.appendingPathComponent("disk") }

    override func setUpWithError() throws {
        for folder in [tapes, disk] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func video(_ name: String, _ byte: UInt8, size: Int = 20_000_000) throws -> URL {
        let url = tapes.appendingPathComponent(name)
        try Data(repeating: byte, count: size).write(to: url)
        return url
    }

    private func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: disk.path).sorted() }

    func testCopiesVideoAndDetailsOnce() async throws {
        let tape = try video("Beach.mp4", 7)
        let archive = ArchiveStore(folder: tapes)
        try archive.save(RecordingInfo(title: "Beach"), for: tape)
        let store = BackupStore(folder: disk)
        let copy = try await store.backUp(tape)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: tape))
        XCTAssertEqual(ArchiveStore(folder: disk).info(for: copy)?.title, "Beach")

        try archive.save(RecordingInfo(title: "Beach 1994"), for: tape)
        let again = try await store.backUp(tape)
        XCTAssertEqual(again.lastPathComponent, copy.lastPathComponent)
        XCTAssertEqual(ArchiveStore(folder: disk).info(for: copy)?.title, "Beach 1994")
        XCTAssertEqual(try files(), ["Beach.mp4", "VHS-Archiv"])
    }

    func testKeepsTheFileType() async throws {
        let copy = try await BackupStore(folder: disk).backUp(try video("Beach.mov", 7))
        XCTAssertEqual(copy.lastPathComponent, "Beach.mov")
    }

    func testKeepsAnotherVideoWithTheSameName() async throws {
        let store = BackupStore(folder: disk)
        try await store.backUp(try video("Beach.mp4", 7))
        let second = try video("Beach.mp4", 8)
        let copy = try await store.backUp(second)
        XCTAssertEqual(copy.lastPathComponent, "Beach (2).mp4")
        XCTAssertEqual(try Data(contentsOf: disk.appendingPathComponent("Beach.mp4")).first, 7)
        XCTAssertEqual(try Data(contentsOf: copy).first, 8)
    }

    func testFindsTheCopyOfAVideo() async throws {
        let store = BackupStore(folder: disk)
        let first = try video("Beach.mp4", 7)
        XCTAssertNil(store.copy(of: first))
        try await store.backUp(first)
        XCTAssertEqual(store.copy(of: first)?.lastPathComponent, "Beach.mp4")
        // Another video with the same name must never be taken for the copy.
        let second = try video("Beach.mp4", 8)
        XCTAssertNil(store.copy(of: second))
        try await store.backUp(second)
        XCTAssertEqual(store.copy(of: second)?.lastPathComponent, "Beach (2).mp4")
        // Neither is the same video under a name that someone else has given it.
        let third = try video("Beach.mp4", 9)
        try FileManager.default.copyItem(at: third, to: disk.appendingPathComponent("Beach (mine).mp4"))
        XCTAssertNil(store.copy(of: third))
        XCTAssertNil(BackupStore(folder: tapes).copy(of: third), "A video is not its own copy")
    }

    func testCancelLeavesNothingBehind() async throws {
        let tape = try video("Beach.mp4", 7)
        let store = BackupStore(folder: disk)
        let task = Task { try await store.backUp(tape, isPaused: { true }) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Canceling has to end the copy")
        } catch is CancellationError {}
        XCTAssertEqual(try files(), [])
    }

    private func freeSpace() throws -> Int {
        let values = try URL(fileURLWithPath: root.path, isDirectory: true).resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return try XCTUnwrap(values.volumeAvailableCapacity)
    }

    /// Adding a video from the same disk must not use its space twice.
    func testAddedVideoSharesItsSpace() async throws {
        let size = 400_000_000
        let tape = try video("Beach.mp4", 7, size: size)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: tape.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: tape.path) }
        sync()
        let before = try freeSpace()
        let copy = try await BackupStore(folder: disk).backUp(tape, sharesSpace: true)
        sync()
        XCTAssertLessThan(before - (try freeSpace()), size / 2)
        XCTAssertEqual(try files(), ["Beach.mp4"])

        // Both are files of their own: one can change or disappear without the other.
        let file = try FileHandle(forWritingTo: copy)
        try file.write(contentsOf: Data([1, 2, 3]))
        try file.close()
        XCTAssertEqual(try Data(contentsOf: tape), Data(repeating: 7, count: size))
        try FileManager.default.removeItem(at: copy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tape.path))
    }
}
