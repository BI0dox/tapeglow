import AVFoundation
import XCTest
@testable import VHSKern

final class MemoryFilmTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    // MARK: Choosing

    func testLengthsNeedEnoughMaterial() {
        XCTAssertEqual(MemoryLength.allCases.map(\.sceneCount), [7, 13, 27])
        XCTAssertEqual(MemoryScenes.lengths(for: [0...59]), [])
        XCTAssertEqual(MemoryScenes.lengths(for: [0...40, 50...70]), [.short])
        XCTAssertEqual(MemoryScenes.lengths(for: [0...7_200]), [.short, .medium, .long])
    }

    func testCandidatesCoverTheTapeAndAvoidCuts() {
        let whole = MemoryScenes.candidates(in: [0...7_200], count: 13)
        XCTAssertEqual(whole.map(\.count), Array(repeating: 5, count: 13))
        let all = whole.flatMap { $0 }
        XCTAssertLessThan(all.first!.lowerBound, 120)
        XCTAssertGreaterThan(all.last!.upperBound, 7_080)
        for (a, b) in zip(all, all.dropFirst()) { XCTAssertLessThanOrEqual(a.upperBound, b.lowerBound) }

        let kept = [10.0...50.0, 100.0...103.0, 200.0...260.0]
        let scenes = MemoryScenes.candidates(in: kept, count: 7).flatMap { $0 }
        XCTAssertGreaterThan(scenes.count, 7)
        for scene in scenes {
            XCTAssertEqual(scene.upperBound - scene.lowerBound, 5, accuracy: 0.001)
            XCTAssertTrue(kept.contains { $0.lowerBound <= scene.lowerBound && scene.upperBound <= $0.upperBound }, "\(scene)")
        }
        XCTAssertEqual(MemoryScenes.candidates(in: [], count: 7).count, 0)
    }

    func testTakesTheBestOfEachPart() {
        func moment(_ start: Double, _ score: Double) -> MemoryScenes.Moment { .init(range: start...(start + 5), score: score) }
        let found = MemoryScenes(parts: [
            [moment(0, 1), moment(10, 3), moment(20, 2)], [], [moment(200, 0.5), moment(210, 1)],
        ])
        // The empty part is filled with the best of the others.
        XCTAssertEqual(found.scenes().map(\.lowerBound), [10, 20, 210])
        XCTAssertEqual(found.scenes(variant: 1).map(\.lowerBound), [10, 20, 200])
        XCTAssertTrue(found.hasVariants)
        XCTAssertFalse(MemoryScenes(parts: [[moment(0, 1)], [moment(9, 1)]]).hasVariants)
        XCTAssertEqual(MemoryScenes(parts: [[], []]).scenes(), [])
    }

    func testPrefersFacesVoicesAndLaughter() {
        func look(_ gray: UInt8, face: Bool = false, colors: Float = 0) -> MemoryScenes.Look {
            .init(gray: Array(repeating: gray, count: 100), colors: Array(repeating: colors, count: 24), hasFace: face)
        }
        let quiet = MemoryScenes.Sound()
        let still = MemoryScenes.score([look(100), look(100), look(100)], sound: quiet)
        XCTAssertEqual(still, 0)
        XCTAssertGreaterThan(MemoryScenes.score([look(100), look(108), look(100)], sound: quiet), still)
        XCTAssertGreaterThan(MemoryScenes.score([look(100), look(100, face: true), look(100)], sound: quiet), still)
        let talking = MemoryScenes.score([look(100), look(100), look(100)], sound: .init(level: -20, voice: 0.9))
        let laughing = MemoryScenes.score([look(100), look(100), look(100)], sound: .init(level: -20, laughter: 0.9))
        XCTAssertGreaterThan(talking, still)
        XCTAssertGreaterThan(laughing, talking)
        // A cut in the middle.
        var dark = [Float](repeating: 0, count: 24), bright = dark
        for channel in 0..<3 { dark[channel * 8] = 1; bright[channel * 8 + 7] = 1 }
        let cut = [look(100), look(108), look(100)].enumerated().map { index, look -> MemoryScenes.Look in
            var look = look
            look.colors = index == 0 ? dark : bright
            return look
        }
        XCTAssertLessThan(MemoryScenes.score(cut, sound: quiet), still)
    }

    func testHearsVoices() async throws {
        let file = folder.appendingPathComponent("voice.wav")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = [
            "-o", file.path, "--data-format=LEI16@48000",
            "Happy birthday, dear Peter. Come over here and blow out the candles, everybody is waiting for you.",
        ]
        try say.run()
        say.waitUntilExit()
        let asset = AVURLAsset(url: file)
        guard say.terminationStatus == 0, let seconds = try? await asset.load(.duration).seconds, seconds > 4 else {
            throw XCTSkip("This Mac has no voice")
        }
        let sound = try await MemoryScenes.Sound.measure(asset, in: 0...4)
        XCTAssertGreaterThan(sound.level, -45)
        XCTAssertGreaterThan(sound.voice, 0.5)
        XCTAssertLessThan(sound.laughter, 0.5)
    }

    // MARK: The film

    func testExactFrameRates() {
        XCTAssertEqual(MemoryFilm.frameDuration(25).seconds, 0.04, accuracy: 1e-9)
        XCTAssertEqual(MemoryFilm.frameDuration(50).seconds, 0.02, accuracy: 1e-9)
        XCTAssertEqual(MemoryFilm.frameDuration(29.97), CMTime(value: 1001, timescale: 30_000))
        XCTAssertEqual(MemoryFilm.frameDuration(59.94), CMTime(value: 1001, timescale: 60_000))
    }

    /// Black until second 12, then a dark scene, from second 50 on a bright one. The circle shows the proportions.
    private func tape() async throws -> URL {
        let url = folder.appendingPathComponent("tape.mp4")
        try await record(to: url, seconds: 90) { x, y, time in
            if time < 12 { return 16 }
            let (dx, dy) = ((Double(x) - 90) * 192 / 180, Double(y) - 72)
            if dx * dx + dy * dy < 40 * 40 { return 225 }
            return UInt8((time < 50 ? 40 : 130) + (x + y + Int(time * 5) * 3) % 30)
        }
        return url
    }

    func testFindsScenesAndWritesTheFilm() async throws {
        let source = try await tape()
        let original = try Data(contentsOf: source)
        let found = try await MemoryScenes.find(in: source, kept: [0...90], length: .short)
        let scenes = found.scenes()
        XCTAssertEqual(scenes.count, 7)
        for scene in scenes { XCTAssertGreaterThanOrEqual(scene.lowerBound, 11) }
        for (a, b) in zip(scenes, scenes.dropFirst()) { XCTAssertLessThanOrEqual(a.upperBound, b.lowerBound + 0.01) }

        // From the dark scene to the bright one and back.
        let film = try await MemoryFilm(source, scenes: [20...25, 60...65, 30...35])
        let target = folder.appendingPathComponent("memory.mp4")
        try await RecordingExporter.export(film, options: ExportOptions(title: "Summer"), to: target)
        let asset = AVURLAsset(url: target)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 14, accuracy: 0.3)
        let sound = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)
        let track = try await asset.loadTracks(withMediaType: .video).first
        let loaded = try await XCTUnwrap(track).load(.naturalSize)
        XCTAssertEqual(loaded, CGSize(width: 192, height: 144))

        let before = try await picture(of: source, at: 22)
        let after = try await picture(of: target, at: 2)
        XCTAssertEqual(try corner(after), try corner(before), accuracy: 4, "The colors have to stay the same")
        let shown = try circle(in: after)
        XCTAssertEqual(shown.width / shown.height, 1, accuracy: 0.06, "A circle has to stay round")
        XCTAssertEqual(shown.height, 80, accuracy: 4)

        let (dark, half, bright) = try await (
            corner(picture(of: target, at: 4)), corner(picture(of: target, at: 4.7)), corner(picture(of: target, at: 6)))
        XCTAssertGreaterThan(bright, dark + 60)
        XCTAssertGreaterThan(half, dark + 15)
        XCTAssertLessThan(half, bright - 15)
        // Fades in from black and out to black.
        let beginning = try await picture(of: target, at: 0)
        XCTAssertLessThan(try circle(in: beginning).height, 20)
        XCTAssertEqual(try Data(contentsOf: source), original, "The original has to stay unchanged")
    }

    func testCancelLeavesNoFile() async throws {
        let film = try await MemoryFilm(try await tape(), scenes: [20...30, 40...50, 60...70])
        let target = folder.appendingPathComponent("canceled.mp4")
        let task = Task { try await RecordingExporter.export(film, options: ExportOptions(strength: .strong), to: target) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        do {
            try await task.value
            XCTFail("Canceling has to throw an error")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    // MARK: Helpers

    private func picture(of url: URL, at time: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }

    /// The picture in the size at which it is shown.
    private func pixels(_ image: CGImage) throws -> [UInt8] {
        try XCTUnwrap(RecordingAnalysis.grayPixels(image, width: 192, height: 144))
    }

    private func corner(_ image: CGImage) throws -> Double {
        let pixels = try pixels(image)
        let values = (4..<40).flatMap { y in (4..<40).map { x in Double(pixels[y * 192 + x]) } }
        return values.reduce(0, +) / Double(values.count)
    }

    private func circle(in image: CGImage) throws -> CGSize {
        let pixels = try pixels(image)
        let row = (0..<192).filter { pixels[72 * 192 + $0] > 190 }.count
        let column = (0..<144).filter { pixels[$0 * 192 + 96] > 190 }.count
        return CGSize(width: row, height: max(1, column))
    }

    /// Five pictures per second with a tone, so that the test stays fast.
    private func record(to url: URL, seconds: Int, luma: (Int, Int, Double) -> UInt8) async throws {
        let rate = 5
        let first = try video(frame: 0, rate: rate) { _, _ in 0 }
        let writer = try RecordingWriter(
            url: url, videoFormat: try XCTUnwrap(CMSampleBufferGetFormatDescription(first)),
            audioFormat: try XCTUnwrap(CMSampleBufferGetFormatDescription(audio(frame: 0, rate: rate))), settings: RecordingSettings())
        for frame in 0..<(seconds * rate) {
            let time = Double(frame) / Double(rate)
            try writer.appendVideo(video(frame: frame, rate: rate) { luma($0, $1, time) })
            try writer.appendAudio(audio(frame: frame, rate: rate))
            try await Task.sleep(for: .milliseconds(10))
            try await writer.waitUntilReady()
        }
        XCTAssertEqual(writer.droppedFrames, 0)
        try await writer.finish()
    }

    private func video(frame: Int, rate: Int, luma: (Int, Int) -> UInt8) throws -> CMSampleBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, 180, 144, kCVPixelFormatType_422YpCbCr8, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ] as CFDictionary, &created)
        let image = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(image, [])
        let base = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(image)
        for y in 0..<144 {
            for x in 0..<180 {
                base[y * stride + x * 2] = 128
                base[y * stride + x * 2 + 1] = luma(x, y)
            }
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
            presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: try XCTUnwrap(format), sampleTiming: &timing,
            sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    private func audio(frame: Int, rate: Int) throws -> CMSampleBuffer {
        let count = 48_000 / rate
        let samples = (0..<count).map { Int16(3000 * sin(Double(frame * count + $0) / 48_000 * 2 * Double.pi * 440)) }
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let data = try XCTUnwrap(block)
        CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: data, offsetIntoDestination: 0, dataLength: count * 2)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: data, formatDescription: try XCTUnwrap(format), sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)), packetDescriptions: nil,
            sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }
}
