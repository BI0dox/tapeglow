import AVFoundation
import VHSKern
import XCTest
@testable import VHSDigitalisierer

/// Spoken words, several recordings at once, and the television.
@MainActor
final class EveningTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("evening-\(UUID().uuidString)", isDirectory: true)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func model() -> AppModel {
        let model = AppModel(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
        model.folder = folder
        return model
    }

    private func film(_ name: String) throws {
        // Eight seconds
        try DemoFilms.write([Demo.picture(faded: false), Demo.picture(faded: true)], to: folder.appendingPathComponent("\(name).mp4"))
    }

    private func wait(_ seconds: Double = 60, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), "Timed out")
    }

    /// A library with the films A, B and C.
    private func library(_ model: AppModel) async throws -> LibraryModel {
        for name in ["A", "B", "C"] { try film(name) }
        model.library.refresh(folder: folder, recording: nil)
        try await wait { model.library.durations.count == 3 }
        return model.library
    }

    private func url(_ name: String, _ library: LibraryModel) throws -> URL {
        try XCTUnwrap(library.recordings.first { $0.name == name }).url
    }

    // MARK: Spoken words

    func testFindsSpokenWordsInAllRecordings() async throws {
        let model = model()
        let library = try await library(model)
        let (a, b, c) = (try url("A", library), try url("B", library), try url("C", library))
        library.speech.language = "en_US"
        library.speech.read = { url, language, progress in
            progress(.listening(0.5))
            guard url != c else { throw SpeechReader.Failure.noSound }
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! Int64
            return Transcript(language: language, size: size, phrases: [
                .init(time: 1, text: "Hello there"), .init(time: 4, text: url == a ? "Happy birthday" : "Merry Christmas"),
            ])
        }
        library.speech.listen(to: [a, b, c])
        XCTAssertEqual(library.speech.state(of: b), .waiting)
        try await wait { !library.speech.isBusy }
        XCTAssertEqual(Set(library.spoken.keys), [a, b])
        XCTAssertNotNil(library.speech.failures[c])

        library.search = "birthday"
        XCTAssertEqual(library.visibleRecordings.map(\.name), ["A"])
        XCTAssertEqual(library.moments.map(\.time), [4])
        library.selection = b
        library.open(try XCTUnwrap(library.moments.first))
        XCTAssertEqual(library.selection, a)
        XCTAssertEqual(library.jump?.time, 4)
        XCTAssertTrue(library.page == .chapters && library.showsSpoken)

        // After a new start, it is still there.
        let again = self.model()
        again.library.refresh(folder: folder, recording: nil)
        again.library.search = "christmas"
        try await wait { again.library.moments.count == 1 }
        // An enhanced copy knows it as well.
        library.search = ""
        library.select([a])
        library.createPhoneVersion()
        try await wait { !library.isExporting }
        library.search = "birthday"
        try await wait { library.moments.count == 2 }
    }

    func testListeningWaitsForRecording() async throws {
        let model = model()
        let library = try await library(model)
        let a = try url("A", library)
        let speech = library.speech
        speech.language = "en_US"
        var starts = 0
        speech.read = { _, language, _ in
            starts += 1
            if starts == 1 { try await Task.sleep(for: .seconds(60)) }
            return Transcript(language: language, size: 0, phrases: [])
        }
        speech.listen(to: [a])
        try await wait { starts == 1 }
        speech.isPaused = true
        try await wait { speech.step == nil }
        XCTAssertEqual(speech.state(of: a), .waiting)
        speech.isPaused = false
        try await wait { !speech.isBusy }
        XCTAssertEqual(starts, 2)
        XCTAssertNil(speech.failures[a])
    }

    // MARK: Several recordings

    func testSelectsSeveral() async throws {
        let library = try await library(model())
        let (a, b) = (try url("A", library), try url("B", library))
        library.select([a])
        XCTAssertTrue(library.batch.isEmpty)
        library.select([a, b])
        XCTAssertEqual(Set(library.batch.map(\.name)), ["A", "B"])
        XCTAssertEqual(library.selection, a)
        library.describe(library.batch, year: 1994, people: "Rose")
        library.describe(library.batch, year: nil, people: "Peter")
        library.describe(library.batch, year: nil, people: "rose")
        XCTAssertEqual(library.infos[a]?.people, "Rose, Peter")
        XCTAssertEqual(library.infos[b]?.year, 1994)
        XCTAssertNil(library.infos[try url("C", library)]?.year)
        // Hidden recordings must not be changed or removed without anyone noticing.
        library.update(RecordingInfo(title: "Beach"), for: library.batch[0])
        library.search = "beach"
        XCTAssertTrue(library.batch.isEmpty)
    }

    func testSidebarSelection() async throws {
        let model = model()
        let library = try await library(model)
        let all = library.recordings.map { SidebarView.Item.recording($0.url) }
        model.show([all[1]])
        XCTAssertTrue(model.page == .library && library.batch.isEmpty)
        model.show([all[0], all[1]])
        XCTAssertEqual(library.batch.count, 2)
        model.show([all[0], all[1], .capture])
        XCTAssertEqual(model.page, .capture)
        // The Command key adds a recording to “New Recording”.
        model.show([.capture, all[2]])
        XCTAssertEqual(model.page, .library)
        XCTAssertEqual(library.selection, library.recordings[2].url)
        model.show(Set(all + [.capture, .shelves]))
        XCTAssertEqual(library.batch.count, 3)
        XCTAssertFalse(model.showsShelves)
        model.show([all[0], .shelves])
        XCTAssertTrue(model.showsShelves)
    }

    func testEnhancesSeveral() async throws {
        let library = try await library(model())
        let (a, b) = (try url("A", library), try url("B", library))
        library.cutOut(0...6, of: try XCTUnwrap(library.recordings.first { $0.url == a }))
        library.cutOut(0...100, of: try XCTUnwrap(library.recordings.first { $0.name == "C" }))
        library.select(Set(library.recordings.map(\.url)))
        library.runBatch(.enhance)
        XCTAssertTrue(library.isBusy)
        XCTAssertEqual(library.batchRun?.count, 3)
        // A click in the list does not get in the way.
        library.select([b])
        XCTAssertEqual(library.batch.count, 3)
        try await wait(120) { !library.isBusy }
        let result = try XCTUnwrap(library.batchResult)
        XCTAssertEqual(result.finished, 2, "\(result.problems)")
        XCTAssertEqual(result.problems.count, 1, "Nothing is left of C")
        XCTAssertEqual(library.recordings.count, 5)
        for file in result.created {
            let length = try await AVURLAsset(url: file).load(.duration).seconds
            XCTAssertEqual(length, file.lastPathComponent.hasPrefix("A") ? 2 : 8, accuracy: 0.3)
        }
    }

    func testCancelsSeveral() async throws {
        let library = try await library(model())
        library.select(Set(library.recordings.map(\.url)))
        library.runBatch(.phone)
        library.cancelExport()
        try await wait { !library.isBusy }
        XCTAssertEqual(library.batchResult?.isCanceled, true)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".mp4") }
        XCTAssertEqual(files.count, 3 + (library.batchResult?.created.count ?? 0), "No unfinished file stays behind")
    }

    // MARK: Television

    func testPlaysOneAfterTheOther() async throws {
        let model = model()
        let library = try await library(model)
        let recordings = library.recordings
        library.cutOut(0...6, of: recordings[1])
        model.watch(Array(recordings.prefix(2)), from: 7)
        let tv = try XCTUnwrap(model.tv)
        XCTAssertFalse(model.canRecord)
        XCTAssertEqual(tv.index, 0)
        tv.playback.player.isMuted = true
        try await wait { tv.playback.player.currentItem?.status == .readyToPlay }
        tv.playback.player.play()
        try await wait { tv.index == 1 }
        try await wait { tv.playback.player.currentTime().seconds > 5.9 }
        XCTAssertFalse(tv.hasNext)
        model.closeTV()
        XCTAssertNil(model.tv)
        XCTAssertNil(tv.playback.player.currentItem)
    }
}
