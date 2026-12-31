import AVFoundation
import CoreGraphics
import SoundAnalysis
import Vision

/// How long a memory film becomes, in seconds.
public enum MemoryLength: Int, CaseIterable, Sendable {
    case short = 30, medium = 60, long = 120

    var sceneCount: Int {
        Int(((Double(rawValue) - MemoryFilm.overlap) / (MemoryScenes.length - MemoryFilm.overlap)).rounded())
    }
}

/// Lively moments for a memory film. The recording is divided evenly, and each part offers its best moments,
/// so that the film tells something of the whole tape and not only of its liveliest minutes.
public struct MemoryScenes: Equatable, Sendable {
    struct Moment: Equatable {
        var range: ClosedRange<Double>
        var score: Double
    }

    static let length = 5.0
    /// Moments that are looked at for each scene of the film.
    static let choices = 5

    /// The moments of each part of the recording, best first.
    private let parts: [[Moment]]
    /// Factor that brings quiet sound to the usual volume.
    public let gain: Float

    init(parts: [[Moment]], gain: Float = 1) {
        self.parts = parts.map { $0.sorted { $0.score > $1.score } }
        self.gain = gain
    }

    /// The lengths for which there is enough to choose from.
    public static func lengths(for kept: [ClosedRange<Double>]) -> [MemoryLength] {
        let seconds = kept.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return MemoryLength.allCases.filter { seconds >= Double($0.rawValue) * 2 }
    }

    /// The scenes of the film in the order of the recording.
    /// - Parameter variant: 0 for the best moments. Every other number exchanges them for different ones where possible.
    public func scenes(variant: Int = 0) -> [ClosedRange<Double>] {
        let chosen = parts.filter { !$0.isEmpty }.map { $0[variant % $0.count] }
        // Empty parts of the tape leave gaps, which the best of the other moments fill.
        let others = parts.flatMap { $0 }.filter { !chosen.contains($0) }.sorted { $0.score > $1.score }
        return (chosen + others.prefix(parts.count - chosen.count)).map(\.range).sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Whether there are different scenes to offer.
    public var hasVariants: Bool { scenes(variant: 1) != scenes() }

    /// Places to look at, evenly spread over what is kept of the recording.
    static func candidates(in kept: [ClosedRange<Double>], count: Int) -> [[ClosedRange<Double>]] {
        let total = kept.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        guard count > 0, total >= length else { return [] }
        let places = min(choices, max(1, Int(total / (Double(count) * length))))
        let step = total / Double(count * places)
        return (0..<count).map { part in
            (0..<places).compactMap { place in
                var start = (Double(part * places + place) + 0.5) * step - length / 2
                for range in kept {
                    let seconds = range.upperBound - range.lowerBound
                    if start < seconds {
                        // A scene must not reach into something that was cut out.
                        guard start >= 0, start + length <= seconds else { return nil }
                        return (range.lowerBound + start)...(range.lowerBound + start + length)
                    }
                    start -= seconds
                }
                return nil
            }
        }
    }

    /// - Parameter kept: What is left of the recording after cutting, in seconds.
    public static func find(
        in url: URL, kept: [ClosedRange<Double>], length: MemoryLength,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> MemoryScenes {
        let asset = AVURLAsset(url: url)
        let candidates = candidates(in: kept, count: length.sceneCount)
        let total = Double(max(1, candidates.reduce(0) { $0 + $1.count }))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.appliesPreferredTrackTransform = true
        // Not every picture has to be decoded, only the next key frame.
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)

        var parts: [[Moment]] = []
        var levels: [Float] = []
        var done = 0.0
        for ranges in candidates {
            var moments: [Moment] = []
            for range in ranges {
                try Task.checkCancellation()
                if let looks = await looks(at: range, with: generator) {
                    let sound = try await Sound.measure(asset, in: range)
                    levels.append(sound.level)
                    moments.append(Moment(range: range, score: score(looks, sound: sound)))
                }
                done += 1
                progress(done / total)
            }
            parts.append(moments)
        }
        return MemoryScenes(parts: parts, gain: RecordingAnalysis.gain(levels))
    }

    // MARK: Rating

    /// What a single picture shows.
    struct Look {
        var gray: [UInt8]
        var colors: [Float]
        var hasFace: Bool
    }

    /// nil if one of the pictures is empty.
    private static func looks(at range: ClosedRange<Double>, with generator: AVAssetImageGenerator) async -> [Look]? {
        var looks: [Look] = []
        for offset in [0.6, 2.5, 4.4] {
            let time = CMTime(seconds: range.lowerBound + offset, preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image, PreviewScenes.hasContent(image),
                  let gray = RecordingAnalysis.grayPixels(image, width: 64, height: 48),
                  let colors = RecordingAnalysis.colorProfile(image) else { return nil }
            looks.append(Look(gray: gray, colors: colors, hasFace: hasFace(image)))
        }
        return looks
    }

    private static func hasFace(_ image: CGImage) -> Bool {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.contains { $0.confidence > 0.5 } ?? false
    }

    /// Faces, voices and some movement make a moment. The weights are not yet tuned with a real tape.
    static func score(_ looks: [Look], sound: Sound) -> Double {
        let pairs = zip(looks, looks.dropFirst())
        let motion = pairs.map { a, b in
            Double(zip(a.gray, b.gray).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(max(1, a.gray.count)) / 255
        }.max() ?? 0
        // Very large changes are a fast swing of the camera.
        var score = motion > 0.2 ? 0.3 : min(1, motion / 0.06)
        score += 1.5 * Double(looks.filter(\.hasFace).count) / Double(max(1, looks.count))
        score += 0.5 * min(1, max(0, Double(sound.level - SignalMonitor.silenceThreshold) / 25))
        score += Double(sound.voice) + 1.5 * Double(sound.laughter)
        // A new scene in the middle looks like a mistake in such a short film.
        if pairs.contains(where: { SceneFinder.distance($0.colors, $1.colors) >= SceneFinder.threshold }) { score -= 1.5 }
        return score
    }

    /// What is to be heard, with the sound recognition of macOS. It runs on this Mac.
    struct Sound {
        /// In dB.
        var level: Float = -160
        /// From 0 to 1.
        var voice: Float = 0
        var laughter: Float = 0

        static func measure(_ asset: AVAsset, in range: ClosedRange<Double>) async throws -> Sound {
            guard let track = try await asset.loadTracks(withMediaType: .audio).first,
                  let format = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32, sampleRate: PCM.sampleRate, channels: 1, interleaved: false),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(PCM.sampleRate * (length + 1))),
                  let target = buffer.floatChannelData?[0] else { return Sound() }
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: PCM.settings)
            reader.add(output)
            guard reader.startReading() else { return Sound() }
            var count = 0
            var energy: Float = 0
            while let sample = output.copyNextSampleBuffer() {
                PCM.withSamples(of: sample) { values in
                    for index in stride(from: 0, to: values.count - 1, by: 2) where count < Int(buffer.frameCapacity) {
                        target[count] = (values[index] + values[index + 1]) / 2
                        energy += target[count] * target[count]
                        count += 1
                    }
                }
            }
            guard count > 0 else { return Sound() }
            buffer.frameLength = AVAudioFrameCount(count)
            var sound = Sound(level: 10 * log10(max(energy / Float(count), 1e-16)))
            guard sound.level > SignalMonitor.silenceThreshold else { return sound }

            let listener = Listener()
            let analyzer = SNAudioStreamAnalyzer(format: format)
            if let request = try? SNClassifySoundRequest(classifierIdentifier: .version1),
               (try? analyzer.add(request, withObserver: listener)) != nil {
                analyzer.analyze(buffer, atAudioFramePosition: 0)
                analyzer.completeAnalysis()
            }
            sound.voice = listener.voice
            sound.laughter = listener.laughter
            return sound
        }

        private final class Listener: NSObject, SNResultsObserving {
            var voice: Float = 0
            var laughter: Float = 0

            func request(_ request: SNRequest, didProduce result: SNResult) {
                guard let result = result as? SNClassificationResult else { return }
                func confidence(_ names: [String]) -> Float {
                    names.compactMap { result.classification(forIdentifier: $0)?.confidence }.map(Float.init).max() ?? 0
                }
                voice = max(voice, confidence(["speech", "singing", "children_shouting", "cheering", "applause"]))
                laughter = max(laughter, confidence(["laughter", "baby_laughter", "giggling"]))
            }
        }
    }
}
