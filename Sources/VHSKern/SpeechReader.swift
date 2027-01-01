import AVFoundation
import Speech

/// Writes down what is said in a recording. macOS does this on the Mac itself; nothing of the recording is sent anywhere.
/// Only the speech model of a language is loaded from Apple, once.
public enum SpeechReader {
    public enum Failure: LocalizedError {
        case unavailable
        case noSound

        public var errorDescription: String? {
            switch self {
            case .unavailable: String(localized: "This Mac can’t recognize speech in this language.")
            case .noSound: String(localized: "This recording has no sound.")
            }
        }
    }

    public enum Step: Equatable, Sendable {
        /// macOS is loading the language.
        case preparing
        /// Share of the recording that is done.
        case listening(Double)
    }

    /// The speech recognition for long recordings came with macOS 26.
    public static var isSupported: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// Identifiers of all languages that this Mac can understand.
    public static func languages() async -> [String] {
        guard #available(macOS 26, *) else { return [] }
        let locales = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : await DictationTranscriber.supportedLocales
        return locales.map(\.identifier)
    }

    /// The available language that fits best to a language such as “de”.
    public static func language(for identifier: String) async -> String? {
        guard #available(macOS 26, *) else { return nil }
        // “en” alone would also fit to Australia, so the most common region counts.
        let wanted = Locale.Language(identifier: identifier)
        let region = wanted.region == nil ? Locale.Language(identifier: wanted.maximalIdentifier).region : nil
        let locale = Locale(identifier: region.map { "\(identifier)-\($0.identifier)" } ?? identifier)
        let found = SpeechTranscriber.isAvailable
            ? await SpeechTranscriber.supportedLocale(equivalentTo: locale) : await DictationTranscriber.supportedLocale(equivalentTo: locale)
        return found?.identifier
    }

    public static func read(
        _ url: URL, language: String, progress: @escaping @Sendable (Step) -> Void = { _ in }
    ) async throws -> Transcript {
        guard #available(macOS 26, *) else { throw Failure.unavailable }
        let size = ArchiveStore.size(of: url)
        let words = try await Listener(language: language).listen(to: url, progress: progress)
        return Transcript(language: language, size: size, phrases: Transcript.phrases(of: words))
    }
}

@available(macOS 26, *)
private struct Listener {
    private enum Module {
        case general(SpeechTranscriber)
        /// Also runs on Macs that lack what the better one needs.
        case dictation(DictationTranscriber)

        var module: any SpeechModule {
            switch self {
            case .general(let module): module
            case .dictation(let module): module
            }
        }
    }

    /// Seconds of sound that are handed over at once, so that hours of it never fill the memory.
    private static let slice = 300.0

    private let module: Module
    private let locale: Locale

    init(language: String) {
        locale = Locale(identifier: language)
        module = SpeechTranscriber.isAvailable
            ? .general(SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange]))
            : .dictation(DictationTranscriber(
                locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange]))
    }

    func listen(to url: URL, progress: @escaping @Sendable (SpeechReader.Step) -> Void) async throws -> [Transcript.Phrase] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw SpeechReader.Failure.noSound }
        let duration = max(1, try await asset.load(.duration).seconds)
        progress(.preparing)
        try await install()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.module]) else {
            throw SpeechReader.Failure.unavailable
        }
        try Task.checkCancellation()
        progress(.listening(0))

        let sound = try Sound(asset, track: track, format: format)
        let analyzer = SpeechAnalyzer(modules: [module.module], options: .init(priority: .utility, modelRetention: .whileInUse))
        let words = Task { try await collect { progress(.listening(min(1, $0 / duration))) } }
        return try await withTaskCancellationHandler {
            do {
                var end: CMTime?
                while let inputs = try sound.next(seconds: Self.slice) {
                    try Task.checkCancellation()
                    let stream = AsyncStream { continuation in
                        for input in inputs { continuation.yield(input) }
                        continuation.finish()
                    }
                    if let last = try await analyzer.analyzeSequence(stream) {
                        try await analyzer.finalize(through: last)
                        end = last
                    }
                }
                if let end { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
                try Task.checkCancellation()
                return try await words.value
            } catch {
                await analyzer.cancelAndFinishNow()
                words.cancel()
                // Whatever the analyzer says, it ended because someone wanted that.
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private func install() async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module.module]) else { return }
        // An app may only keep a few languages at the same time.
        let kept = await AssetInventory.reservedLocales
        if kept.count >= AssetInventory.maximumReservedLocales, let oldest = kept.first(where: { $0.identifier != locale.identifier }) {
            await AssetInventory.release(reservedLocale: oldest)
        }
        try await request.downloadAndInstall()
    }

    private func collect(reached: (Double) -> Void) async throws -> [Transcript.Phrase] {
        var words: [Transcript.Phrase] = []
        func add(_ text: AttributedString, _ range: CMTimeRange) {
            // Not every piece says when it was spoken.
            var time = range.start.seconds
            for run in text.runs {
                if let start = run.audioTimeRange?.start.seconds, start.isFinite { time = start }
                words.append(Transcript.Phrase(time: max(0, time), text: String(text[run.range].characters)))
            }
            reached(range.end.seconds)
        }
        switch module {
        case .general(let module): for try await result in module.results { add(result.text, result.range) }
        case .dictation(let module): for try await result in module.results { add(result.text, result.range) }
        }
        return words
    }
}

/// Reads the sound of a video piece by piece in the format that the speech recognition wants.
@available(macOS 26, *)
private final class Sound {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let format: AVAudioFormat
    /// Number of samples from the start of the recording.
    private var position: Int64?

    init(_ asset: AVAsset, track: AVAssetTrack, format: AVAudioFormat) throws {
        self.format = format
        reader = try AVAssetReader(asset: asset)
        var settings = format.settings
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    }

    deinit { reader.cancelReading() }

    /// nil at the end of the recording.
    func next(seconds: Double) throws -> [AnalyzerInput]? {
        var inputs: [AnalyzerInput] = []
        var length = 0.0
        while length < seconds, let sample = output.copyNextSampleBuffer() {
            let count = CMSampleBufferGetNumSamples(sample)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { continue }
            buffer.frameLength = AVAudioFrameCount(count)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else { continue }
            let rate = format.sampleRate
            let stamp = Int64((CMSampleBufferGetPresentationTimeStamp(sample).seconds * rate).rounded())
            // Time may not run backwards, not even by a rounding error. Only real gaps count.
            var start = position ?? max(0, stamp)
            if stamp > start + Int64(rate / 10) { start = stamp }
            inputs.append(AnalyzerInput(buffer: buffer, bufferStartTime: CMTime(value: start, timescale: CMTimeScale(rate))))
            position = start + Int64(count)
            length += Double(count) / rate
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        return inputs.isEmpty ? nil : inputs
    }
}
