import AVFoundation
import XCTest
@testable import VHSKern

/// Sends artificial PAL pictures and sounds through the real recording and reads the file back in.
final class RecordingTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testRecordsPictureAndSoundIn4to3() async throws {
        for codec in VideoCodec.allCases {
            let url = folder.appendingPathComponent("\(codec.rawValue).mp4")
            try await record(to: url, seconds: 4, settings: RecordingSettings(codec: codec))
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(duration, 4, accuracy: 0.15)

            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let video = try XCTUnwrap(videoTracks.first)
            let size = try await video.load(.naturalSize)
            XCTAssertEqual(size.width / size.height, 4.0 / 3, accuracy: 0.01)
            let frames = try await frameCount(asset, video)
            XCTAssertEqual(frames, 100)

            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let audio = try XCTUnwrap(audioTracks.first)
            let audioRange = try await audio.load(.timeRange)
            XCTAssertEqual(audioRange.duration.seconds, 4, accuracy: 0.15)
        }
    }

    func testDeinterlacingDoublesFrameRate() async throws {
        let url = folder.appendingPathComponent("bob.mp4")
        try await record(to: url, seconds: 4, settings: RecordingSettings(deinterlace: true))
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let frames = try await frameCount(asset, track)
        XCTAssertEqual(frames, 200)
    }

    func testNTSCKeepsRateAndProportionsUpToThePhoneVersion() async throws {
        let picture = try pixelBuffer(width: 720, height: 480) { x, y -> UInt8 in
            let value: Int = 16 + (x + y) % 200
            return UInt8(value)
        }
        func sample(_ frame: Int) throws -> CMSampleBuffer {
            var format: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: picture, formatDescriptionOut: &format)
            var timing = CMSampleTimingInfo(
                duration: TapeStandard.ntsc.frameDuration,
                presentationTimeStamp: CMTime(value: CMTimeValue(frame * 1001), timescale: 30_000), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: picture, formatDescription: try XCTUnwrap(format), sampleTiming: &timing,
                sampleBufferOut: &sample)
            return try XCTUnwrap(sample)
        }
        let url = folder.appendingPathComponent("ntsc.mp4")
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(sample(0)))
        let writer = try RecordingWriter(
            url: url, videoFormat: format, audioFormat: nil,
            settings: RecordingSettings(deinterlace: true, standard: .ntsc))
        for frame in 0..<60 {
            try writer.appendVideo(sample(frame))
            try await Task.sleep(for: .milliseconds(40))
            try await writer.waitUntilReady()
        }
        XCTAssertEqual(writer.droppedFrames, 0)
        try await writer.finish()

        let phone = folder.appendingPathComponent("phone.mp4")
        try await RecordingExporter.export(url, range: 0...2, options: ExportOptions(isCompact: true), to: phone)
        for file in [url, phone] {
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let rate = try await track.load(.nominalFrameRate)
            XCTAssertEqual(rate, 59.94, accuracy: 0.5)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size.width / size.height, 4.0 / 3, accuracy: 0.01)
        }
    }

    func testCropKeepsProportions() async throws {
        let crop = CropMargins(left: 16, top: 4, right: 24, bottom: 12)
        for deinterlace in [false, true] {
            let url = folder.appendingPathComponent("rand-\(deinterlace).mp4")
            try await record(to: url, seconds: 2, settings: RecordingSettings(deinterlace: deinterlace, crop: crop))
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let formats = try await track.load(.formatDescriptions)
            let stored = CMVideoFormatDescriptionGetDimensions(try XCTUnwrap(formats.first))
            XCTAssertEqual([stored.width, stored.height], [680, 560])
            let shown = try await track.load(.naturalSize)
            XCTAssertEqual(shown.width / shown.height, 680.0 * 16 / 15 / 560, accuracy: 0.01)
            let frames = try await frameCount(asset, track)
            XCTAssertEqual(frames, deinterlace ? 100 : 50)
        }
    }

    func testCropTakesTheRightPartOfThePicture() throws {
        let crop = CropMargins(left: 10, top: 6, right: 20, bottom: 30)
        let source = try pixelBuffer { x, y in
            (10..<700).contains(x) && (6..<546).contains(y) ? (y % 2 == 0 ? 60 : 180) : 16
        }
        let target = try pixelBuffer(width: 690, height: 540) { _, _ in 0 }
        Deinterlacer.copy(from: source, into: target, crop: crop)
        XCTAssertEqual(lumaValues(target), [60, 180])
        Deinterlacer.extractField(from: source, into: target, keepOddLines: false, crop: crop)
        // Only the last line is averaged with a border line.
        XCTAssertEqual(lumaValues(target, lines: 0..<539), [60])
    }

    func testDetectsBlackBorders() throws {
        var detector = BorderDetector()
        // Analog black is noisy; a dark half in the first picture must not count as a border.
        for frame in 0..<3 {
            detector.add(try pixelBuffer { x, y in
                let inside = (12..<704).contains(x) && (4..<576).contains(y)
                if !inside || (frame == 0 && x < 360) { return UInt8(16 + (x * 7 + y * 3) % 15) }
                return 120
            })
        }
        XCTAssertEqual(detector.margins, CropMargins(left: 14, top: 6, right: 18, bottom: 0))

        var dark = BorderDetector()
        dark.add(try pixelBuffer { _, _ in 18 })
        XCTAssertNil(dark.margins)
    }

    func testCropFitsPictureSize() {
        let fitted = CropMargins(left: 7, top: -4, right: 900, bottom: 10).fitted(width: 720, height: 576)
        XCTAssertEqual(fitted, CropMargins(left: 6, top: 0, right: 180, bottom: 10))
    }

    /// Copies the file in the middle of the recording, the way it would be on the disk after a crash.
    func testFileIsPlayableAfterCrash() async throws {
        let url = folder.appendingPathComponent("lauf.mp4")
        let copy = folder.appendingPathComponent("absturz.mp4")
        try await record(to: url, seconds: 35, settings: RecordingSettings()) {
            try FileManager.default.copyItem(at: url, to: copy)
        }
        let asset = AVURLAsset(url: copy)
        let duration = try await asset.load(.duration).seconds
        XCTAssertGreaterThan(duration, 15)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let frames = try await frameCount(asset, try XCTUnwrap(tracks.first))
        XCTAssertGreaterThan(frames, 15 * 25)
    }

    func testStoppingBeforeFirstFrameLeavesNoFile() async throws {
        let url = folder.appendingPathComponent("leer.mp4")
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(videoSample(0)))
        let writer = try RecordingWriter(url: url, videoFormat: format, audioFormat: nil, settings: RecordingSettings())
        do {
            try await writer.finish()
            XCTFail("Without a picture there has to be an error")
        } catch RecordingError.noPicture {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testDeinterlacerKeepsOneFieldAndFillsTheOther() throws {
        let source = try pixelBuffer { _, y in y % 2 == 0 ? 60 : 180 }
        let target = try pixelBuffer { _, _ in 0 }
        Deinterlacer.extractField(from: source, into: target, keepOddLines: false)
        XCTAssertEqual(lumaValues(target), [60])
        Deinterlacer.extractField(from: source, into: target, keepOddLines: true)
        XCTAssertEqual(lumaValues(target), [180])
    }

    func testPlainPictureDetection() throws {
        XCTAssertTrue(SignalMonitor.isPlain(try pixelBuffer { _, _ in 40 }))
        // Text inserted by the VCR at the top left.
        XCTAssertTrue(SignalMonitor.isPlain(try pixelBuffer { x, y in x < 200 && (60..<100).contains(y) ? 235 : 40 }))
        // A blue picture between black bars.
        let bars = try pixelBuffer { x, _ in (100..<620).contains(x) ? 60 : 16 }
        XCTAssertFalse(SignalMonitor.isPlain(bars))
        XCTAssertTrue(SignalMonitor.isPlain(bars, crop: CropMargins(left: 100, right: 100)))
        XCTAssertFalse(SignalMonitor.isPlain(try pixelBuffer { x, _ in UInt8(x % 200) }))
    }

    // MARK: Helpers

    private func record(
        to url: URL, seconds: Int, settings: RecordingSettings, beforeFinish: () throws -> Void = {}
    ) async throws {
        let videoFormat = try XCTUnwrap(CMSampleBufferGetFormatDescription(videoSample(0)))
        let audioFormat = try XCTUnwrap(CMSampleBufferGetFormatDescription(audioSample(0)))
        let writer = try RecordingWriter(url: url, videoFormat: videoFormat, audioFormat: audioFormat, settings: settings)
        for frame in 0..<(seconds * 25) {
            try writer.appendVideo(videoSample(frame))
            try writer.appendAudio(audioSample(frame))
            // Faster than real time, but slow enough for the encoder of the test Mac.
            try await Task.sleep(for: .milliseconds(settings.deinterlace ? 40 : 15))
            try await writer.waitUntilReady()
        }
        XCTAssertEqual(writer.droppedFrames, 0)
        try beforeFinish()
        try await writer.finish()
    }

    private func frameCount(_ asset: AVAsset, _ track: AVAssetTrack) async throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetImageBuffer(sample) != nil { count += 1 }
        }
        return count
    }

    private func pixelBuffer(width: Int = 720, height: Int = 576, luma: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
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

    private func lumaValues(_ buffer: CVPixelBuffer, lines: Range<Int>? = nil) -> Set<UInt8> {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var values = Set<UInt8>()
        for y in lines ?? 0..<CVPixelBufferGetHeight(buffer) { for x in 0..<CVPixelBufferGetWidth(buffer) { values.insert(base[y * stride + x * 2 + 1]) } }
        return values
    }

    private var pictures: [CVPixelBuffer] = []

    private func videoSample(_ frame: Int) throws -> CMSampleBuffer {
        if pictures.isEmpty {
            for step in 0..<8 {
                let shift = step * 20
                pictures.append(try pixelBuffer { x, y -> UInt8 in
                    let value: Int = 16 + (x + y + shift) % 200
                    return UInt8(value)
                })
            }
        }
        let image = pictures[frame % pictures.count]
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 25),
            presentationTimeStamp: CMTime(value: CMTimeValue(1000 + frame), timescale: 25), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: try XCTUnwrap(format), sampleTiming: &timing,
            sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    /// Sound for one picture, created the same way as with a 96 kHz mono stick.
    private let repair = StereoRepair()

    private func audioSample(_ frame: Int) throws -> CMSampleBuffer {
        let count = 96_000 / 25
        let samples = (0..<count).map { index -> Int16 in
            let seconds = Double(frame * count + index) / 96_000
            return Int16(6000 * sin(seconds * 2 * Double.pi * 440))
        }
        var description = AudioStreamBasicDescription(
            mSampleRate: 96_000, mFormatID: kAudioFormatLinearPCM,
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
            presentationTimeStamp: CMTime(value: CMTimeValue(1000 + frame), timescale: 25), packetDescriptions: nil,
            sampleBufferOut: &sample)
        return try XCTUnwrap(repair?.process(try XCTUnwrap(sample)))
    }
}
