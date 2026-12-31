import AVFoundation

public enum RecordingError: LocalizedError {
    case noPicture
    case noAudio
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noPicture: String(localized: "The grabber delivered no picture. Nothing was saved.")
        case .noAudio: String(localized: "The selected sound device delivers no sound. Please check it and start again.")
        case .writeFailed(let reason): String(localized: "The video file could not be written: \(reason)")
        }
    }
}

/// Writes picture and sound to an MP4 file. All calls have to be made on the same queue.
public final class RecordingWriter {
    public let url: URL
    public private(set) var droppedFrames = 0
    /// Whether the encoder takes another frame. A recording cannot wait for it, but the tests can.
    var isReady: Bool {
        writer.status != .writing || videoInput.isReadyForMoreMediaData && audioInput?.isReadyForMoreMediaData ?? true
    }
    public private(set) var duration: Double = 0

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let settings: RecordingSettings
    private let width: Int
    private let height: Int
    private let crop: CropMargins
    private var startTime: CMTime?
    private var lastVideoTime = CMTime.invalid
    private var previousFrameTime = CMTime.invalid

    /// Seconds of sound that did not arrive and are in the file as silence.
    public private(set) var lostAudioSeconds: Double = 0
    /// Sound values written for each channel since `startTime`, including inserted silence.
    private var writtenAudioFrames: Int64 = 0
    private var lastAudioEnd: CMTime?
    private var hasSkippedAudio = false

    public init(
        url: URL, videoFormat: CMFormatDescription, audioFormat: CMFormatDescription?, settings: RecordingSettings
    ) throws {
        self.url = url
        self.settings = settings
        let size = CMVideoFormatDescriptionGetDimensions(videoFormat)
        let sourceWidth = Int(size.width)
        let sourceHeight = Int(size.height)
        crop = settings.crop.fitted(width: sourceWidth, height: sourceHeight)
        width = sourceWidth - crop.left - crop.right
        height = sourceHeight - crop.top - crop.bottom

        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Save a playable state every ten seconds, in case the Mac crashes.
        writer.movieFragmentInterval = CMTime(value: 10, timescale: 1)

        // The aspect ratio applies to the whole picture. This way the cropped part keeps its proportions.
        let pixel = settings.aspect.pixelAspect(width: sourceWidth, height: sourceHeight)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: settings.videoBitRate(width: width, height: height),
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
            AVVideoExpectedSourceFrameRateKey: Int((settings.standard.frameRate * (settings.deinterlace ? 2 : 1)).rounded()),
            AVVideoPixelAspectRatioKey: [
                AVVideoPixelAspectRatioHorizontalSpacingKey: pixel.horizontal,
                AVVideoPixelAspectRatioVerticalSpacingKey: pixel.vertical,
            ],
        ]
        if settings.codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: settings.codec.avCodec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        writer.add(videoInput)

        if let audioFormat, let source = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: source.mSampleRate == 44_100 ? 44_100 : 48_000,
                AVNumberOfChannelsKey: source.mChannelsPerFrame == 1 ? 1 : 2,
                AVEncoderBitRateKey: source.mChannelsPerFrame == 1 ? RecordingSettings.audioBitRate / 2 : RecordingSettings.audioBitRate,
            ], sourceFormatHint: audioFormat)
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audioInput = input
        } else {
            audioInput = nil
        }

        guard writer.startWriting() else {
            throw RecordingError.writeFailed(writer.error?.localizedDescription ?? String(localized: "unknown error"))
        }
    }

    public func appendVideo(_ sample: CMSampleBuffer) throws {
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return }
        try checkStatus()
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard time.isNumeric else { return }
        if startTime == nil {
            writer.startSession(atSourceTime: time)
            startTime = time
        }

        if settings.deinterlace {
            let step = halfFrameDuration(at: time)
            previousFrameTime = time
            try appendField(of: image, oddLines: settings.bottomFieldFirst, at: time)
            try appendField(of: image, oddLines: !settings.bottomFieldFirst, at: CMTimeAdd(time, step))
        } else {
            try append(cropped(image), at: time)
        }
    }

    public func appendAudio(_ sample: CMSampleBuffer) throws {
        guard let audioInput, let startTime else { return }
        try checkStatus()
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard time.isNumeric, time >= startTime,
              let format = CMSampleBufferGetFormatDescription(sample),
              let rate = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mSampleRate, rate > 0
        else { return }
        let count = CMSampleBufferGetNumSamples(sample)

        // The writer joins sound together regardless of time stamps. If a piece is missing, silence has to
        // go in, otherwise all the remaining sound moves forward.
        let isFirst = lastAudioEnd == nil
        let hasGap = lastAudioEnd.map { CMTimeSubtract(time, $0).seconds > 0.01 } ?? true
        lastAudioEnd = CMTimeAdd(time, CMTime(value: CMTimeValue(count), timescale: CMTimeScale(rate)))
        let missing = Int64((CMTimeSubtract(time, startTime).seconds * rate).rounded()) - writtenAudioFrames
        let isLoss = hasGap || hasSkippedAudio
        // Without dropouts, only tiny differences between the clocks add up; they are only evened out once the sum is larger.
        if missing > 0, isLoss || Double(missing) / rate > 0.08 {
            let filled = appendSilence(missing, format: format, rate: rate, to: audioInput)
            if isLoss, !isFirst { lostAudioSeconds += Double(filled) / rate }
            guard filled == missing else {
                hasSkippedAudio = true
                return try checkStatus()
            }
        }
        guard audioInput.isReadyForMoreMediaData, audioInput.append(sample) else {
            hasSkippedAudio = true
            return try checkStatus()
        }
        hasSkippedAudio = false
        writtenAudioFrames += Int64(count)
    }

    /// Writes silence and returns how many sound values for each channel the writer has accepted.
    private func appendSilence(
        _ count: Int64, format: CMFormatDescription, rate: Double, to input: AVAssetWriterInput
    ) -> Int64 {
        guard let startTime,
              let bytesPerFrame = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mBytesPerFrame,
              bytesPerFrame > 0 else { return 0 }
        var done: Int64 = 0
        while done < count, input.isReadyForMoreMediaData {
            let frames = Int(min(count - done, Int64(rate)))
            let bytes = frames * Int(bytesPerFrame)
            var block: CMBlockBuffer?
            guard CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
                blockBufferOut: &block) == noErr, let block,
                CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr
            else { break }
            var silence: CMSampleBuffer?
            guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
                presentationTimeStamp: CMTimeAdd(
                    startTime, CMTime(value: writtenAudioFrames, timescale: CMTimeScale(rate))),
                packetDescriptions: nil, sampleBufferOut: &silence) == noErr, let silence, input.append(silence)
            else { break }
            done += Int64(frames)
            writtenAudioFrames += Int64(frames)
        }
        return done
    }

    public func finish() async throws {
        guard startTime != nil else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw RecordingError.noPicture
        }
        try checkStatus()
        if audioInput != nil, let startTime {
            // Sound that was missing until the end. Small remainders are normal.
            let missing = duration - (lastAudioEnd.map { CMTimeSubtract($0, startTime).seconds } ?? 0)
            if missing > 1 { lostAudioSeconds += missing }
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw RecordingError.writeFailed(writer.error?.localizedDescription ?? String(localized: "unknown error"))
        }
    }

    private func halfFrameDuration(at time: CMTime) -> CMTime {
        let fallback = CMTimeMultiplyByRatio(settings.standard.frameDuration, multiplier: 1, divisor: 2)
        guard previousFrameTime.isNumeric else { return fallback }
        let half = CMTimeMultiplyByRatio(CMTimeSubtract(time, previousFrameTime), multiplier: 1, divisor: 2)
        // After a dropout, the distance would be too large.
        return half.seconds > 0.005 && half.seconds < 0.03 ? half : fallback
    }

    private func appendField(of image: CVPixelBuffer, oddLines: Bool, at time: CMTime) throws {
        let field = newBuffer()
        if let field { Deinterlacer.extractField(from: image, into: field, keepOddLines: oddLines, crop: crop) }
        try append(field, at: time)
    }

    private func cropped(_ image: CVPixelBuffer) -> CVPixelBuffer? {
        guard crop != .none else { return image }
        let target = newBuffer()
        if let target { Deinterlacer.copy(from: image, into: target, crop: crop) }
        return target
    }

    private func newBuffer() -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    private func append(_ image: CVPixelBuffer?, at time: CMTime) throws {
        if lastVideoTime.isNumeric, time <= lastVideoTime { return }
        guard let image, videoInput.isReadyForMoreMediaData else { droppedFrames += 1; return }
        guard adaptor.append(image, withPresentationTime: time) else {
            try checkStatus()
            droppedFrames += 1
            return
        }
        lastVideoTime = time
        if let startTime { duration = CMTimeSubtract(time, startTime).seconds }
    }

    private func checkStatus() throws {
        guard writer.status == .writing else {
            throw RecordingError.writeFailed(writer.error?.localizedDescription ?? String(localized: "recording is not active"))
        }
    }
}
