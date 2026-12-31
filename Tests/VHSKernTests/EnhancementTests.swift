import AVFoundation
import CoreText
import XCTest
@testable import VHSKern

final class EnhancementTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    // MARK: Bild

    func testCalmsNoiseButKeepsPicture() throws {
        for strength in [EnhancementStrength.gentle, .strong] {
            let enhancer = try XCTUnwrap(PictureEnhancer(strength: strength, tones: .full))
            var random = SystemRandomNumberGenerator()
            let output = try buffer { _, _ in 0 }
            var input = output
            for _ in 0..<12 {
                input = try buffer { _, _ in UInt8(120 + Int.random(in: -5...5, using: &random)) }
                enhancer.process(input, into: output)
            }
            XCTAssertLessThan(spread(output), spread(input) * 0.75)
            XCTAssertEqual(mean(output), 120, accuracy: 2)
        }
    }

    func testMotionLeavesNoGhost() throws {
        let enhancer = try XCTUnwrap(PictureEnhancer(strength: .strong, tones: .full))
        let output = try buffer { _, _ in 0 }
        for _ in 0..<5 { enhancer.process(try buffer { _, _ in 60 }, into: output) }
        enhancer.process(try buffer { _, _ in 180 }, into: output)
        XCTAssertEqual(mean(output), 180, accuracy: 1)
    }

    func testContrastStaysModest() throws {
        let enhancer = try XCTUnwrap(PictureEnhancer(strength: .gentle, tones: ToneRange(black: 60, white: 120)))
        let output = try buffer { _, _ in 0 }
        enhancer.process(try buffer { x, _ in x < 60 ? 60 : 180 }, into: output)
        let values = luma(output)
        XCTAssertGreaterThan(values.min()!, 45)
        XCTAssertLessThan(values.max()!, 205)
    }

    func testCorrectionsByHand() throws {
        XCTAssertNil(PictureEnhancer(strength: .off, tones: .full))
        func corrected(_ adjustments: PictureAdjustments) throws -> [UInt8] {
            let enhancer = try XCTUnwrap(PictureEnhancer(strength: .off, tones: .full, adjustments: adjustments))
            let output = try buffer { _, _ in 0 }
            // The second picture has to come out unblended.
            enhancer.process(try buffer { _, _ in 200 }, into: output)
            enhancer.process(try buffer { x, _ in x < 60 ? 16 : x < 120 ? 126 : 235 }, into: output)
            CVPixelBufferLockBaseAddress(output, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
            let row = CVPixelBufferGetBaseAddress(output)!.assumingMemoryBound(to: UInt8.self)
            // Blue and red, then dark, middle and bright.
            return [row[40], row[42], row[41], row[181], row[321]]
        }
        let bright = try corrected(PictureAdjustments(brightness: 0.5))
        XCTAssertEqual(bright[0...2], [128, 128, 16])
        XCTAssertGreaterThan(bright[3], 140)
        XCTAssertEqual(bright[4], 235)
        let dark = try corrected(PictureAdjustments(brightness: -0.5))
        XCTAssertLessThan(dark[3], 112)
        let warm = try corrected(PictureAdjustments(warmth: 0.5))
        XCTAssertEqual(warm, [119, 135, 16, 126, 235])
        let pink = try corrected(PictureAdjustments(tint: 1))
        XCTAssertEqual(pink[0...1], [138, 138])
        // Without color of its own, the picture stays gray.
        XCTAssertEqual(try corrected(PictureAdjustments(saturation: 1)), [128, 128, 16, 126, 235])
    }

    // MARK: Auswertung

    func testFindsFilmsBetweenBlankParts() {
        let blank: (Double) -> Bool = { $0 < 10 || (100...110).contains($0) || $0 == 150 || $0 > 190 }
        let samples = stride(from: 0.0, to: 200, by: 2).map { (time: $0, isBlank: blank($0)) }
        XCTAssertEqual(RecordingAnalysis.segments(samples: samples, duration: 200), [8...100, 110...192])
        let empty = samples.map { (time: $0.time, isBlank: true) }
        XCTAssertEqual(RecordingAnalysis.segments(samples: empty, duration: 200), [0...200])
        let full = samples.map { (time: $0.time, isBlank: false) }
        XCTAssertEqual(RecordingAnalysis.segments(samples: full, duration: 200), [0...200])
    }

    func testGainLiftsOnlyQuietSound() {
        XCTAssertEqual(RecordingAnalysis.gain([-30, -30, -80]), pow(10, 0.5), accuracy: 0.01)
        XCTAssertEqual(RecordingAnalysis.gain([-44, -44]), pow(10, 0.6), accuracy: 0.01)
        XCTAssertEqual(RecordingAnalysis.gain([-10]), 1)
        XCTAssertEqual(RecordingAnalysis.gain([]), 1)
        XCTAssertLessThanOrEqual(PCM.limited(4), 1)
        XCTAssertEqual(PCM.limited(-0.5), -0.5)
    }

    // MARK: Ganze Datei

    func testAnalyzesAndExportsBothFilms() async throws {
        // 6 s leer, 10 s Film, 10 s leer, 10 s Film, 6 s leer.
        let isBlank: (Double) -> Bool = { $0 < 6 || (16..<26).contains($0) || $0 >= 36 }
        let source = folder.appendingPathComponent("kassette.mp4")
        try await record(to: source, seconds: 42, isBlank: isBlank)
        let original = try Data(contentsOf: source)

        let analysis = try await RecordingAnalysis.analyze(source)
        XCTAssertEqual(analysis.segments.count, 2)
        guard analysis.segments.count == 2 else { return }
        for (segment, film) in zip(analysis.segments, [6.0...16.0, 26.0...36.0]) {
            XCTAssertLessThanOrEqual(segment.lowerBound, film.lowerBound + 0.1)
            XCTAssertGreaterThanOrEqual(segment.upperBound, film.upperBound - 0.1)
            XCTAssertLessThan(segment.upperBound - segment.lowerBound, 15)
        }
        XCTAssertGreaterThan(analysis.gain, 1.5)

        let options = ExportOptions(strength: .gentle, tones: analysis.tones, gain: analysis.gain)
        for (index, segment) in analysis.segments.enumerated() {
            let target = folder.appendingPathComponent("teil\(index).mp4")
            try await RecordingExporter.export(source, range: segment, options: options, to: target)
            let asset = AVURLAsset(url: target)
            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(duration, segment.upperBound - segment.lowerBound, accuracy: 0.3)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
            XCTAssertEqual(size.width / size.height, 4.0 / 3, accuracy: 0.02)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(audio.count, 1)
        }
        XCTAssertEqual(try Data(contentsOf: source), original, "Das Original muss unverändert bleiben")

        let pair = try await RecordingExporter.comparison(source, at: 10, strength: .gentle, tones: analysis.tones)
        let images = try XCTUnwrap(pair)
        XCTAssertEqual(Double(images.after.width) / Double(images.after.height), 4.0 / 3, accuracy: 0.02)
        XCTAssertEqual(images.before.width, images.after.width)
    }

    func testJoinsPartsInOneFile() async throws {
        // Dark, bright and medium scenes of 10 seconds each.
        let source = folder.appendingPathComponent("tape.mp4")
        let pictures = try [40, 200, 120].map { level in try buffer { _, _ in UInt8(level) } }
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(video(pictures[0], frame: 0, rate: 5)))
        let sound = try XCTUnwrap(CMSampleBufferGetFormatDescription(audio(frame: 0, rate: 5, amplitude: 0)))
        let writer = try RecordingWriter(url: source, videoFormat: format, audioFormat: sound, settings: RecordingSettings())
        for frame in 0..<150 {
            try writer.appendVideo(video(pictures[frame / 50], frame: frame, rate: 5))
            try writer.appendAudio(audio(frame: frame, rate: 5, amplitude: 1200))
            try await Task.sleep(for: .milliseconds(10))
            try await writer.waitUntilReady()
        }
        try await writer.finish()

        for strength in [EnhancementStrength.off, .gentle] {
            let target = folder.appendingPathComponent("cut-\(strength).mp4")
            try await RecordingExporter.export(
                source, parts: [2...8, 21...27], options: ExportOptions(strength: strength), to: target)
            let asset = AVURLAsset(url: target)
            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(duration, 12, accuracy: 0.3)
            for type in [AVMediaType.video, .audio] {
                let tracks = try await asset.loadTracks(withMediaType: type)
                let range = try await XCTUnwrap(tracks.first).load(.timeRange)
                XCTAssertEqual(range.duration.seconds, 12, accuracy: 0.3)
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            var levels: [Double] = []
            for time in [1.0, 5, 7, 11] {
                let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
                levels.append(try brightness(image))
            }
            // Nothing of the bright scene is left, and the change comes at the right place.
            XCTAssertEqual(levels[0], levels[1], accuracy: 6)
            XCTAssertEqual(levels[2], levels[3], accuracy: 6)
            XCTAssertGreaterThan(levels[2], levels[1] + 40)
            XCTAssertLessThan(levels[2], 160)
        }
    }

    private func brightness(_ image: CGImage) throws -> Double {
        var pixel: UInt8 = 0
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(context.data!.load(as: UInt8.self))
    }

    func testPhoneVersionIsSmallAndCarriesDate() async throws {
        let source = folder.appendingPathComponent("original.mp4")
        try await record(to: source, seconds: 6) { _ in false }
        let target = folder.appendingPathComponent("handy.mp4")
        let date = try XCTUnwrap(RecordingInfo(year: 1994, month: 7, day: 3).date())
        try await RecordingExporter.export(
            source, range: 0...6, options: ExportOptions(isCompact: true, title: "Ostsee", date: date), to: target)
        let asset = AVURLAsset(url: target)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let formats = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
        let size = CMVideoFormatDescriptionGetDimensions(try XCTUnwrap(formats.first))
        // Die Quelle hat 180 × 144 Pixel und soll 4:3 zeigen.
        XCTAssertEqual([size.width, size.height], [192, 144])
        let items = try await asset.load(.metadata)
        let titles = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierTitle)
        let title = try await titles.first?.load(.stringValue)
        XCTAssertEqual(title, "Ostsee")
        // MP4 führt das Datum als eigenes Feld, nicht als QuickTime-Aufnahmedatum.
        let dates = AVMetadataItem.metadataItems(
            from: items, filteredByIdentifier: AVMetadataIdentifier(rawValue: "uiso/date"))
        let stored = try await dates.first?.load(.stringValue)
        XCTAssertEqual(stored?.prefix(10), "1994-07-03")
    }

    func testCopyForBigTelevisions() async throws {
        let source = folder.appendingPathComponent("tape.mp4")
        try await record(to: source, seconds: 4) { _ in false }
        let target = folder.appendingPathComponent("large.mp4")
        try await RecordingExporter.export(
            source, range: 0...4, options: ExportOptions(strength: .gentle, enlargement: .gentle), to: target)
        let asset = AVURLAsset(url: target)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let loaded = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
        let format = try XCTUnwrap(loaded.first)
        let size = CMVideoFormatDescriptionGetDimensions(format)
        XCTAssertEqual([size.width, size.height], [576, 432])
        // Without a description, players would guess the colors of HD.
        XCTAssertEqual(
            CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String,
            kCMFormatDescriptionYCbCrMatrix_ITU_R_601_4 as String)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 4, accuracy: 0.3)
        let sound = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)

        let small = try await RecordingExporter.comparison(source, at: 2, strength: .off, tones: .full)
        let large = try await RecordingExporter.comparison(source, at: 2, strength: .off, tones: .full, enlargement: .gentle)
        let (before, after) = try (XCTUnwrap(small).after, XCTUnwrap(large).after)
        XCTAssertEqual([after.width, after.height], [576, 432])
        XCTAssertEqual(try brightness(after), try brightness(before), accuracy: 2)
    }

    func testFindsChapterAtNewScene() async throws {
        let source = folder.appendingPathComponent("scenes.mp4")
        // A dark scene, and from second 31 on a bright one.
        try await record(to: source, seconds: 62, luma: { x, y, time in
            UInt8((time < 31 ? 30 : 140) + (x + y + Int(time * 5) * 7) % 70)
        })
        let analysis = try await RecordingAnalysis.analyze(source)
        XCTAssertEqual(analysis.chapters.count, 2)
        XCTAssertEqual(analysis.chapters.first?.time, 0)
        XCTAssertEqual(analysis.chapters.last?.time ?? 0, 31, accuracy: 0.3)
    }

    func testPreviewSkipsEmptyPartsAndSnow() async throws {
        let source = folder.appendingPathComponent("preview.mp4")
        // Black until second 20, snow from second 60 on, with a moving picture in between.
        try await record(to: source, seconds: 90, luma: { x, y, time in
            if time < 20 { return 16 }
            return time >= 60 ? .random(in: 16...235) : UInt8(30 + (x + y + Int(time * 5) * 7) % 140)
        })
        let asset = AVURLAsset(url: source)
        let scenes = try await PreviewScenes.find(in: asset)
        XCTAssertEqual(scenes.count, 3)
        for scene in scenes {
            XCTAssertGreaterThanOrEqual(scene.lowerBound, 19)
            XCTAssertLessThanOrEqual(scene.upperBound, 61)
        }
        let joined = try await PreviewScenes.movie(of: asset, scenes: scenes)
        let movie = try XCTUnwrap(joined)
        let duration = try await movie.load(.duration).seconds
        XCTAssertEqual(duration, 15, accuracy: 0.1)
        let sound = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertTrue(sound.isEmpty)
    }

    func testReadsDateInPicture() async throws {
        let source = folder.appendingPathComponent("date.mp4")
        let text = try textMask("3. 7.1994", width: 720, height: 576)
        try await record(to: source, seconds: 12, width: 720, height: 576, luma: { x, y, time in
            // The date shows from second 4 on, white on a moving background.
            time >= 4 && text[y * 720 + x] > 128 ? 235 : UInt8(40 + (x / 4 + y / 4 + Int(time * 5) * 3) % 60)
        })
        let found = try await DateFinder.find(in: source)
        XCTAssertEqual(found.map { [$0.year, $0.month, $0.day] }, [[1994, 7, 3]])
        XCTAssertGreaterThanOrEqual(found.first?.time ?? 0, 4)
    }

    func testCancelLeavesNoFile() async throws {
        let source = folder.appendingPathComponent("quelle.mp4")
        try await record(to: source, seconds: 20) { _ in false }
        let target = folder.appendingPathComponent("abbruch.mp4")
        let options = ExportOptions(strength: .strong, tones: .full, gain: 1)
        let task = Task { try await RecordingExporter.export(source, range: 0...20, options: options, to: target) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            try await task.value
            XCTFail("Der Abbruch muss einen Fehler liefern")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    // MARK: Hilfen

    /// Kleines Bild und wenige Bilder pro Sekunde, damit der Test schnell bleibt.
    private func record(to url: URL, seconds: Int, isBlank: (Double) -> Bool) async throws {
        let rate = 5
        let blank = try buffer { _, _ in 30 }
        let pictures = try (0..<4).map { step in
            try buffer { x, y -> UInt8 in
                let value: Int = 30 + (x * 2 + y + step * 15) % 170
                return UInt8(value)
            }
        }
        let videoFormat = try XCTUnwrap(CMSampleBufferGetFormatDescription(video(blank, frame: 0, rate: rate)))
        let audioFormat = try XCTUnwrap(CMSampleBufferGetFormatDescription(audio(frame: 0, rate: rate, amplitude: 0)))
        let writer = try RecordingWriter(url: url, videoFormat: videoFormat, audioFormat: audioFormat, settings: RecordingSettings())
        for frame in 0..<(seconds * rate) {
            let empty = isBlank(Double(frame) / Double(rate))
            try writer.appendVideo(video(empty ? blank : pictures[frame % 4], frame: frame, rate: rate))
            try writer.appendAudio(audio(frame: frame, rate: rate, amplitude: empty ? 0 : 1200))
            try await Task.sleep(for: .milliseconds(10))
            try await writer.waitUntilReady()
        }
        XCTAssertEqual(writer.droppedFrames, 0)
        try await writer.finish()
    }

    /// Five frames per second, without sound.
    private func record(
        to url: URL, seconds: Int, width: Int = 180, height: Int = 144, luma: (Int, Int, Double) -> UInt8
    ) async throws {
        let rate = 5
        let first = try buffer(width: width, height: height) { _, _ in 0 }
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(video(first, frame: 0, rate: rate)))
        let writer = try RecordingWriter(url: url, videoFormat: format, audioFormat: nil, settings: RecordingSettings())
        for frame in 0..<(seconds * rate) {
            let time = Double(frame) / Double(rate)
            try writer.appendVideo(video(try buffer(width: width, height: height) { luma($0, $1, time) }, frame: frame, rate: rate))
            try await Task.sleep(for: .milliseconds(10))
            try await writer.waitUntilReady()
        }
        XCTAssertEqual(writer.droppedFrames, 0)
        try await writer.finish()
    }

    /// Text in the lower right corner, where most camcorders put the date.
    private func textMask(_ text: String, width: Int, height: Int) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Menlo-Bold" as CFString, 36, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            ]))
            context.textPosition = CGPoint(x: width - 300, y: 60)
            CTLineDraw(line, context)
        }
        return pixels
    }

    private func buffer(width: Int = 180, height: Int = 144, luma: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_422YpCbCr8, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ] as CFDictionary, &created)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                base[y * stride + x * 2] = 128
                base[y * stride + x * 2 + 1] = luma(x, y)
            }
        }
        return buffer
    }

    private func luma(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var values: [UInt8] = []
        for y in 0..<144 { for x in 0..<180 { values.append(base[y * stride + x * 2 + 1]) } }
        return values
    }

    private func mean(_ buffer: CVPixelBuffer) -> Double {
        let values = luma(buffer)
        return Double(values.reduce(0) { $0 + Int($1) }) / Double(values.count)
    }

    private func spread(_ buffer: CVPixelBuffer) -> Double {
        let average = mean(buffer)
        let values = luma(buffer)
        let sum = values.reduce(0.0) { $0 + (Double($1) - average) * (Double($1) - average) }
        return (sum / Double(values.count)).squareRoot()
    }

    private func video(_ image: CVPixelBuffer, frame: Int, rate: Int) throws -> CMSampleBuffer {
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

    private func audio(frame: Int, rate: Int, amplitude: Double) throws -> CMSampleBuffer {
        let count = 48_000 / rate
        let samples = (0..<count).map { index -> Int16 in
            let seconds = Double(frame * count + index) / 48_000
            return Int16(amplitude * sin(seconds * 2 * Double.pi * 440))
        }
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
