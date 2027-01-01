import AVFoundation
import CoreImage

public struct ExportOptions: Sendable {
    public var strength: EnhancementStrength
    public var tones: ToneRange
    public var adjustments: PictureAdjustments
    public var gain: Float
    /// Small file with square pixels that phones and messengers play reliably.
    public var isCompact: Bool
    /// How much a copy in HD for big televisions is sharpened. `off` keeps the size.
    public var enlargement: EnhancementStrength
    public var title: String?
    public var date: Date?

    /// Data rate of the small file at PAL size.
    static let compactVideoBitRate = 1_500_000
    static let compactAudioBitRate = 128_000
    /// A memory film is short, so it may look better than a whole tape.
    static let memoryVideoBitRate = 3_000_000

    public static func memorySize(ofSeconds seconds: Double) -> Int64 {
        Int64(seconds * Double(memoryVideoBitRate + compactAudioBitRate) / 8)
    }

    public static func compactSize(ofSeconds seconds: Double) -> Int64 {
        Int64(seconds * Double(compactVideoBitRate + compactAudioBitRate) / 8)
    }

    /// A larger picture needs more data, but not in proportion, since it shows no more detail.
    static func enlargedBitRate(_ rate: Int) -> Int { min(25_000_000, max(minimumEnlargedBitRate, rate * 2)) }
    private static let minimumEnlargedBitRate = 8_000_000

    /// Estimated size of an enlarged copy.
    public static func enlargedSize(ofFile size: Int64, seconds: Double) -> Int64 {
        max(size * 2, Int64(seconds * Double(minimumEnlargedBitRate + RecordingSettings.audioBitRate) / 8))
    }

    public init(
        strength: EnhancementStrength = .off, tones: ToneRange = .full, adjustments: PictureAdjustments = .neutral,
        gain: Float = 1, isCompact: Bool = false, enlargement: EnhancementStrength = .off,
        title: String? = nil, date: Date? = nil
    ) {
        self.isCompact = isCompact
        self.enlargement = enlargement
        self.title = title
        self.date = date
        self.strength = strength
        self.tones = tones
        self.adjustments = adjustments
        self.gain = gain
    }
}

/// Creates enhanced copies. The original file is only read.
public enum RecordingExporter {
    private static let pixelFormat: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]

    /// Writes the section `range` (seconds) to a new file. After an error or a cancellation, no partial file is left behind.
    public static func export(
        _ source: URL, range: ClosedRange<Double>, options: ExportOptions, to target: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        try await export(source, parts: [range], options: options, to: target, progress: progress)
    }

    /// Joins several parts (seconds) into one new file.
    public static func export(
        _ source: URL, parts: [ClosedRange<Double>], options: ExportOptions, to target: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        let original = AVURLAsset(url: source)
        guard let first = parts.first, let picture = try await original.loadTracks(withMediaType: .video).first,
              let format = try await picture.load(.formatDescriptions).first else { throw RecordingError.noPicture }
        let bitRate = try await picture.load(.estimatedDataRate)
        let frameRate = try await picture.load(.nominalFrameRate)
        let transform = try await picture.load(.preferredTransform)

        var asset: AVAsset = original
        var range = first
        if parts.count > 1 {
            let joined = AVMutableComposition()
            var end = CMTime.zero
            for part in parts {
                let start = CMTime(seconds: part.lowerBound, preferredTimescale: 600)
                let length = CMTimeSubtract(CMTime(seconds: part.upperBound, preferredTimescale: 600), start)
                try await joined.insertTimeRange(CMTimeRange(start: start, duration: length), of: original, at: end)
                end = CMTimeAdd(end, length)
            }
            asset = joined
            range = 0...end.seconds
        }
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.noPicture }
        let audio = try await asset.loadTracks(withMediaType: .audio).first

        let output = AVAssetReaderTrackOutput(track: video, outputSettings: pixelFormat)
        let size = CMVideoFormatDescriptionGetDimensions(format)
        try await run(Job(
            asset: asset, video: output, audio: audio.map { AVAssetReaderTrackOutput(track: $0, outputSettings: PCM.settings) },
            picture: Picture(
                width: Int(size.width), height: Int(size.height), pixel: pixelAspect(format),
                isHEVC: CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC,
                bitRate: bitRate, frameRate: frameRate, transform: transform),
            range: range, options: options, compactBitRate: ExportOptions.compactVideoBitRate, target: target, progress: progress))
    }

    /// Writes a memory film as a file for sending. Corrections and volume of `options` apply, a larger size does not.
    public static func export(
        _ film: MemoryFilm, options: ExportOptions, to target: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        let video = AVAssetReaderVideoCompositionOutput(
            videoTracks: try await film.asset.loadTracks(withMediaType: .video), videoSettings: pixelFormat)
        video.videoComposition = film.videoComposition
        let tracks = try await film.asset.loadTracks(withMediaType: .audio)
        let audio = tracks.isEmpty ? nil : AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: PCM.settings)
        audio?.audioMix = film.audioMix
        var options = options
        options.isCompact = true
        options.enlargement = .off
        let size = film.videoComposition.renderSize
        try await run(Job(
            asset: film.asset, video: video, audio: audio,
            // Already upright and with square pixels.
            picture: Picture(
                width: Int(size.width), height: Int(size.height), pixel: (1, 1), isHEVC: false, bitRate: 0,
                frameRate: film.framesPerSecond, transform: .identity),
            range: 0...film.duration.seconds, options: options, compactBitRate: ExportOptions.memoryVideoBitRate,
            target: target, progress: progress))
    }

    private static func run(_ job: Job) async throws {
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    DispatchQueue.global(qos: .userInitiated).async {
                        continuation.resume(with: Result { try job.run() })
                    }
                }
                try await job.finish()
            } onCancel: {
                job.cancel()
            }
            try Task.checkCancellation()
        } catch {
            job.abandon()
            try? FileManager.default.removeItem(at: job.target)
            throw error
        }
    }

    /// Whether a picture shown at this size becomes larger in a copy for big televisions.
    public static func canEnlarge(width: Int, height: Int) -> Bool { PictureEnlarger.size(width: width, height: height) != nil }

    public static func canEnlarge(_ source: URL) async -> Bool {
        guard let video = try? await AVURLAsset(url: source).loadTracks(withMediaType: .video).first,
              let format = try? await video.load(.formatDescriptions).first else { return false }
        let size = CMVideoFormatDescriptionGetDimensions(format)
        return PictureEnlarger.size(width: Int(size.width), height: Int(size.height), pixel: pixelAspect(format)) != nil
    }

    /// Picture at `time` before and after enhancing.
    public static func comparison(
        _ source: URL, at time: Double, strength: EnhancementStrength, tones: ToneRange,
        adjustments: PictureAdjustments = .neutral, enlargement: EnhancementStrength = .off
    ) async throws -> (before: CGImage, after: CGImage)? {
        let asset = AVURLAsset(url: source)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        // The noise reduction needs a few pictures of lead-in.
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, time - 0.5), preferredTimescale: 600),
            end: CMTime(seconds: max(0.1, time + 0.05), preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: pixelFormat)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }

        let enhancer = PictureEnhancer(strength: strength, tones: tones, adjustments: adjustments)
        let pixel = pixelAspect(format)
        let size = CMVideoFormatDescriptionGetDimensions(format)
        let enlarger = PictureEnlarger(strength: enlargement, width: Int(size.width), height: Int(size.height), pixel: pixel)
        var last: CVPixelBuffer?
        var enhanced: CVPixelBuffer?
        while let sample = output.copyNextSampleBuffer() {
            guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            if enhanced == nil, let enlarger {
                CVPixelBufferCreate(
                    nil, enlarger.width, enlarger.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                    enlarger.bufferAttributes as CFDictionary, &enhanced)
            } else if enhanced == nil {
                CVPixelBufferCreate(
                    nil, CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image), kCVPixelFormatType_422YpCbCr8,
                    pixelFormat as CFDictionary, &enhanced)
            }
            if let enlarger, let enhanced {
                try enlarger.process(image, enhancer: enhancer, into: enhanced)
            } else if let enhancer, let enhanced { enhancer.process(image, into: enhanced) }
            last = image
        }
        guard let last, let enhanced else { return nil }

        // Core Image counts lines from the bottom, video from the top.
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        let transform = try await video.load(.preferredTransform)
        let upright = flip.concatenating(transform).concatenating(flip)
        let context = CIContext()
        func render(_ buffer: CVPixelBuffer, pixel: (horizontal: Int, vertical: Int)) -> CGImage? {
            let image = CIImage(cvPixelBuffer: buffer)
                .transformed(by: CGAffineTransform(scaleX: CGFloat(pixel.horizontal) / CGFloat(pixel.vertical), y: 1))
                .transformed(by: upright)
            return context.createCGImage(image, from: image.extent.integral)
        }
        guard let before = render(last, pixel: pixel),
              let after = enlarger != nil ? render(enhanced, pixel: (1, 1)) : render(enhancer == nil ? last : enhanced, pixel: pixel) else { return nil }
        return (before, after)
    }

    private static func metadata(title: String?, date: Date?) -> [AVMetadataItem] {
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.extendedLanguageTag = "und"
            return item
        }
        var items: [AVMetadataItem] = []
        if let title, !title.isEmpty { items.append(item(.commonIdentifierTitle, title)) }
        if let date { items.append(item(.commonIdentifierCreationDate, ISO8601DateFormatter().string(from: date))) }
        return items
    }

    static func pixelAspect(_ format: CMFormatDescription) -> (horizontal: Int, vertical: Int) {
        guard let values = CMFormatDescriptionGetExtension(
            format, extensionKey: kCMFormatDescriptionExtension_PixelAspectRatio) as? [String: Any],
            let horizontal = values[kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing as String] as? Int,
            let vertical = values[kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing as String] as? Int,
            horizontal > 0, vertical > 0 else { return (1, 1) }
        return (horizontal, vertical)
    }

    /// What a job reads.
    private struct Picture {
        var width: Int
        var height: Int
        var pixel: (horizontal: Int, vertical: Int)
        var isHEVC: Bool
        var bitRate: Float
        var frameRate: Float
        var transform: CGAffineTransform
    }

    /// A running export. `run` works on a single thread; only `cancel` comes from outside.
    private final class Job: @unchecked Sendable {
        private let reader: AVAssetReader
        private let writer: AVAssetWriter
        let target: URL
        private let videoOutput: AVAssetReaderOutput
        private let videoInput: AVAssetWriterInput
        private let adaptor: AVAssetWriterInputPixelBufferAdaptor
        private var audioOutput: AVAssetReaderOutput?
        private var audioInput: AVAssetWriterInput?
        private let enhancer: PictureEnhancer?
        private let enlarger: PictureEnlarger?
        private let gain: Float
        private let range: CMTimeRange
        private let progress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var isCancelled = false

        init(
            asset: AVAsset, video: AVAssetReaderOutput, audio: AVAssetReaderOutput?, picture: Picture,
            range: ClosedRange<Double>, options: ExportOptions, compactBitRate: Int, target: URL,
            progress: @escaping @Sendable (Double) -> Void
        ) throws {
            self.range = CMTimeRange(
                start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
            self.progress = progress
            self.target = target
            gain = options.gain
            enhancer = PictureEnhancer(
                strength: options.strength, tones: options.tones, adjustments: options.adjustments)

            reader = try AVAssetReader(asset: asset)
            reader.timeRange = self.range
            videoOutput = video
            videoOutput.alwaysCopiesSampleData = false
            reader.add(videoOutput)

            writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            writer.metadata = RecordingExporter.metadata(title: options.title, date: options.date)
            var (width, height, pixel) = (picture.width, picture.height, picture.pixel)
            // Copies of barely compressed videos would otherwise be just as huge.
            let limit = 20_000_000 * max(1, Double(width * height) / Double(720 * 576))
            var rate = max(3_000_000, Int(min(Double(picture.bitRate), limit)))
            enlarger = PictureEnlarger(strength: options.enlargement, width: width, height: height, pixel: pixel)
            if let enlarger {
                (width, height, pixel) = (enlarger.width, enlarger.height, (1, 1))
                rate = ExportOptions.enlargedBitRate(rate)
            }
            if options.isCompact, enlarger == nil {
                let scale = min(1, 720 / Double(height))
                width = Int((Double(width * pixel.horizontal) / Double(pixel.vertical) * scale / 2).rounded()) * 2
                height = Int((Double(height) * scale / 2).rounded()) * 2
                pixel = (1, 1)
                rate = Int(Double(compactBitRate) * Double(width * height) / Double(768 * 576))
            }
            let isHEVC = !options.isCompact && picture.isHEVC
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: rate,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoExpectedSourceFrameRateKey: max(1, Int(picture.frameRate.rounded())),
                AVVideoPixelAspectRatioKey: [
                    AVVideoPixelAspectRatioHorizontalSpacingKey: pixel.horizontal,
                    AVVideoPixelAspectRatioVerticalSpacingKey: pixel.vertical,
                ],
            ]
            if !isHEVC { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: isHEVC ? AVVideoCodecType.hevc : .h264,
                AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoScalingModeKey: AVVideoScalingModeResize,
                AVVideoCompressionPropertiesKey: compression,
            ])
            videoInput.expectsMediaDataInRealTime = false
            // Videos from phones are often stored lying on their side.
            videoInput.transform = picture.transform
            var attributes = enlarger?.bufferAttributes ?? RecordingExporter.pixelFormat
            if enlarger == nil {
                attributes[kCVPixelBufferWidthKey as String] = picture.width
                attributes[kCVPixelBufferHeightKey as String] = picture.height
            }
            adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput, sourcePixelBufferAttributes: attributes)
            writer.add(videoInput)

            if let audio {
                reader.add(audio)
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: PCM.sampleRate,
                    AVNumberOfChannelsKey: PCM.channels, AVEncoderBitRateKey: options.isCompact ? ExportOptions.compactAudioBitRate : RecordingSettings.audioBitRate,
                ])
                input.expectsMediaDataInRealTime = false
                writer.add(input)
                audioOutput = audio
                audioInput = input
            }
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            lock.unlock()
        }

        private var cancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return isCancelled
        }

        func run() throws {
            guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
            guard writer.startWriting() else { throw failure }
            writer.startSession(atSourceTime: range.start)
            var videoDone = false
            var audioDone = audioInput == nil
            while !videoDone || !audioDone {
                if cancelled { throw CancellationError() }
                guard writer.status == .writing else { throw failure }
                var didWork = false
                if !videoDone, videoInput.isReadyForMoreMediaData {
                    didWork = true
                    videoDone = try autoreleasepool { try !copyVideo() }
                    if videoDone { videoInput.markAsFinished() }
                }
                if !audioDone, let audioInput, let audioOutput, audioInput.isReadyForMoreMediaData {
                    didWork = true
                    try autoreleasepool {
                        if let sample = audioOutput.copyNextSampleBuffer() {
                            PCM.amplify(sample, by: gain)
                            guard audioInput.append(sample) else { throw failure }
                        } else {
                            audioInput.markAsFinished()
                            audioDone = true
                        }
                    }
                }
                if !didWork { usleep(2_000) }
            }
            guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        }

        private func copyVideo() throws -> Bool {
            guard let sample = videoOutput.copyNextSampleBuffer() else { return false }
            guard let image = CMSampleBufferGetImageBuffer(sample) else { return true }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            var frame = image
            if enhancer != nil || enlarger != nil {
                var created: CVPixelBuffer?
                if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) }
                guard let created else { throw RecordingError.writeFailed(String(localized: "not enough memory")) }
                if let enlarger {
                    try enlarger.process(image, enhancer: enhancer, into: created)
                } else {
                    enhancer?.process(image, into: created)
                }
                frame = created
            }
            guard adaptor.append(frame, withPresentationTime: time) else { throw failure }
            progress(min(1, max(0, CMTimeSubtract(time, range.start).seconds / max(0.001, range.duration.seconds))))
            return true
        }

        func finish() async throws {
            writer.endSession(atSourceTime: range.end)
            await writer.finishWriting()
            guard writer.status == .completed else { throw failure }
        }

        func abandon() {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }

        private var failure: RecordingError {
            .writeFailed(writer.error?.localizedDescription ?? String(localized: "unknown error"))
        }
    }
}
