import AVFoundation
import XCTest
@testable import VHSKern

final class SpeechTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func phrase(_ time: Double, _ text: String) -> Transcript.Phrase { .init(time: time, text: text) }

    func testJoinsWordsToPhrases() {
        let words = [
            phrase(1, "Blow"), phrase(1.3, " out"), phrase(1.5, "the"), phrase(1.8, "candles"), phrase(1.9, "!"),
            phrase(2.2, " "), phrase(2.5, "Well"), phrase(2.8, "done"), phrase(9, "Later"),
        ]
        XCTAssertEqual(Transcript.phrases(of: words), [phrase(1, "Blow out the candles!"), phrase(2.5, "Well done"), phrase(9, "Later")])
        let endless = (0..<100).map { phrase(Double($0) / 4, "word") }
        XCTAssertTrue(Transcript.phrases(of: endless).allSatisfy { $0.text.count <= 95 })
        XCTAssertEqual(Transcript.phrases(of: endless).reduce(0) { $0 + $1.text.split(separator: " ").count }, 100)
    }

    func testFindsWords() {
        let text = SpokenText(Transcript(language: "de_DE", size: 1, phrases: [
            phrase(3, "Schöne Grüße an Oma"), phrase(8, "und an René"), phrase(20, "Alles Gute zum"), phrase(22, "Geburtstag!"),
        ]))
        XCTAssertEqual(text.find("grusse oma").map(\.time), [], "Two different words for a German ear")
        XCTAssertEqual(text.find("SCHONE").map(\.time), [3])
        XCTAssertEqual(text.find("oma schöne").map(\.time), [3])
        XCTAssertEqual(text.find("rene").map(\.time), [8])
        // Spoken in one breath, but written down in two pieces.
        XCTAssertEqual(text.find("gute geburtstag"), [phrase(20, "Alles Gute zum Geburtstag!")])
        XCTAssertEqual(text.find("oma geburtstag"), [])
        XCTAssertEqual(text.find("  "), [])
    }

    func testBelongsToOneVideo() throws {
        let store = ArchiveStore(folder: folder)
        let video = folder.appendingPathComponent("Tape.mp4"), copy = folder.appendingPathComponent("Tape – cut.mp4")
        try Data(count: 100).write(to: video)
        try Data(count: 40).write(to: copy)
        let transcript = Transcript(language: "en_US", size: 100, phrases: [phrase(5, "first"), phrase(15, "second"), phrase(25, "third")])
        try store.save(transcript, for: video)
        XCTAssertEqual(store.transcript(for: video), transcript)
        // A copy takes along what is said in its parts.
        try store.copy(from: video, to: copy, titleSuffix: "cut", parts: [0...10, 20...30])
        XCTAssertEqual(store.transcript(for: copy)?.phrases, [phrase(5, "first"), phrase(15, "third")])
        XCTAssertTrue(ArchiveStore.details(of: "Tape.mp4").contains("Tape.mp4.speech"), "Moving and removing have to include it")
        // A different video with the same name
        try Data(count: 101).write(to: video)
        XCTAssertNil(store.transcript(for: video))
    }

    /// Needs a voice and the speech recognition of macOS, which test machines may not have.
    func testUnderstandsSpeech() async throws {
        let file = folder.appendingPathComponent("voice.wav")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = [
            "-o", file.path, "--data-format=LEI16@48000",
            "Happy birthday, dear Peter. [[slnc 4000]] Come over here and blow out the candles, everybody is waiting for you.",
        ]
        try say.run()
        say.waitUntilExit()
        guard say.terminationStatus == 0, let seconds = try? await AVURLAsset(url: file).load(.duration).seconds, seconds > 8 else {
            throw XCTSkip("This Mac has no voice")
        }
        guard let language = await SpeechReader.language(for: "en-US") else { throw XCTSkip("This Mac can't recognize speech") }
        let transcript: Transcript
        do {
            transcript = try await SpeechReader.read(file, language: language)
        } catch {
            throw XCTSkip("The speech recognition does not work here: \(error)")
        }
        print("Understood:", transcript.phrases)
        let text = SpokenText(transcript)
        let birthday = try XCTUnwrap(text.find("birthday").first), candles = try XCTUnwrap(text.find("candles").first)
        XCTAssertLessThan(birthday.time, 3)
        XCTAssertGreaterThan(candles.time, 4.5)
    }
}
