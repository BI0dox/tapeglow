import AVFoundation
import CoreGraphics

/// Was die App über eine fertige Aufnahme herausgefunden hat.
public struct RecordingAnalysis: Sendable {
    public var duration: Double
    /// Abschnitte mit Bild oder Ton, in Sekunden. Dazwischen liegen leere Stellen.
    public var segments: [ClosedRange<Double>]
    public var tones: ToneRange
    /// Faktor, der leisen Ton auf übliche Lautstärke bringt.
    public var gain: Float
    /// Start of the first scene and of each clearly different one after it.
    public var chapters: [Chapter]

    public init(
        duration: Double, segments: [ClosedRange<Double>], tones: ToneRange, gain: Float, chapters: [Chapter] = []
    ) {
        self.duration = duration
        self.segments = segments
        self.tones = tones
        self.gain = gain
        self.chapters = chapters
    }

    /// Die Aufnahme ohne leeren Anfang und Schluss.
    public var trimmed: ClosedRange<Double> {
        guard let first = segments.first, let last = segments.last else { return 0...duration }
        return first.lowerBound...last.upperBound
    }

    public static func analyze(
        _ url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> RecordingAnalysis {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let levels = try await audioLevels(asset)
        progress(0.2)

        let step = 2.0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 160, height: 160)
        // Schlüsselbilder liegen alle zwei Sekunden; so muss nicht jedes Bild entpackt werden.
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 1)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 1)
        let count = max(1, Int(duration / step))
        let times = (0..<count).map { CMTime(seconds: Double($0) * step, preferredTimescale: 600) }

        var samples: [(time: Double, isBlank: Bool)] = []
        var scenes: [SceneFinder.Sample] = []
        var tones = [Int](repeating: 0, count: 256)
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard case .success(_, let image, let actual) = result, let histogram = grayHistogram(image) else { continue }
            let time = actual.seconds
            let blank = SignalMonitor.isPlain(histogram: histogram) && isSilent(levels, around: time)
            samples.append((time, blank))
            if !blank {
                for value in 0..<256 { tones[value] += histogram[value] }
                if let colors = colorProfile(image) { scenes.append(SceneFinder.Sample(time: time, colors: colors)) }
            }
            progress(0.2 + 0.8 * Double(samples.count) / Double(count))
        }
        samples.sort { $0.time < $1.time }
        scenes.sort { $0.time < $1.time }
        let segments = segments(samples: samples, duration: duration)
        return RecordingAnalysis(
            duration: duration, segments: segments, tones: toneRange(tones), gain: gain(levels),
            chapters: try await chapters(asset, scenes: scenes, segments: segments, duration: duration))
    }

    private static func chapters(
        _ asset: AVURLAsset, scenes: [SceneFinder.Sample], segments: [ClosedRange<Double>], duration: Double
    ) async throws -> [Chapter] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 160, height: 160)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let starts = segments.map(\.lowerBound)
        var times = starts
        for cut in SceneFinder.cuts(samples: scenes, fixed: starts, duration: duration) {
            guard let old = scenes.last(where: { $0.time <= cut.before }),
                  let new = scenes.first(where: { $0.time >= cut.after }) else { continue }
            // The samples are two seconds apart. Halving the gap a few times finds the first new frame.
            var before = cut.before
            var after = cut.after
            while after - before > 0.1 {
                try Task.checkCancellation()
                let middle = (before + after) / 2
                guard let image = try? await generator.image(at: CMTime(seconds: middle, preferredTimescale: 600)).image,
                      let colors = colorProfile(image) else { break }
                if SceneFinder.distance(colors, old.colors) < SceneFinder.distance(colors, new.colors) {
                    before = middle
                } else {
                    after = middle
                }
            }
            times.append(after)
        }
        return times.sorted().map { Chapter(time: $0) }
    }

    /// Schneidet nur zwischen zwei sicher leeren Stellen, damit am Rand kein Inhalt verloren geht.
    static func segments(
        samples: [(time: Double, isBlank: Bool)], duration: Double, minimumGap: Double = 4
    ) -> [ClosedRange<Double>] {
        var gaps: [ClosedRange<Double>] = []
        var start: Double?
        var end = 0.0
        for (index, sample) in samples.enumerated() {
            if sample.isBlank {
                if start == nil { start = index == 0 ? 0 : sample.time }
                end = index == samples.count - 1 ? duration : sample.time
            }
            if !sample.isBlank || index == samples.count - 1 {
                if let gapStart = start, end - gapStart >= minimumGap || gapStart == 0 || end == duration {
                    gaps.append(gapStart...max(gapStart, end))
                }
                start = nil
            }
        }
        var result: [ClosedRange<Double>] = []
        var position = 0.0
        for gap in gaps {
            if gap.lowerBound > position { result.append(position...gap.lowerBound) }
            position = max(position, gap.upperBound)
        }
        if position < duration { result.append(position...duration) }
        // Eine durchgehend leere Aufnahme bleibt, wie sie ist.
        return result.isEmpty ? [0...duration] : result
    }

    static func toneRange(_ histogram: [Int]) -> ToneRange {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return .full }
        func value(at share: Double) -> Int {
            var seen = 0
            for (value, count) in histogram.enumerated() {
                seen += count
                if Double(seen) >= Double(total) * share { return value }
            }
            return 255
        }
        let range = ToneRange(black: value(at: 0.005), white: value(at: 0.995))
        return range.white - range.black < 64 ? .full : range
    }

    /// Hebt die lauten Stellen auf etwa -20 dB an, höchstens um 12 dB. Lauter Ton bleibt unverändert.
    static func gain(_ levels: [Float]) -> Float {
        let audible = levels.filter { $0 > SignalMonitor.silenceThreshold }.sorted()
        guard !audible.isEmpty else { return 1 }
        let loud = audible[min(audible.count - 1, audible.count * 9 / 10)]
        return pow(10, min(12, max(0, -20 - loud)) / 20)
    }

    private static func isSilent(_ levels: [Float], around time: Double) -> Bool {
        guard !levels.isEmpty else { return true }
        let first = min(max(0, Int(time) - 1), levels.count - 1)
        let last = min(Int(time) + 1, levels.count - 1)
        return first > last || levels[first...last].allSatisfy { $0 < SignalMonitor.silenceThreshold }
    }

    /// Mittlerer Pegel jeder Sekunde in dB; leer ohne Tonspur.
    private static func audioLevels(_ asset: AVURLAsset) async throws -> [Float] {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: PCM.settings)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        var levels: [Float] = []
        var energy = 0.0
        var filled = 0
        let perSecond = Int(PCM.sampleRate) * PCM.channels
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            PCM.withSamples(of: sample) { values in
                for value in values {
                    energy += Double(value) * Double(value)
                    filled += 1
                    if filled == perSecond {
                        levels.append(decibels(energy / Double(filled)))
                        energy = 0
                        filled = 0
                    }
                }
            }
        }
        if filled > perSecond / 10 { levels.append(decibels(energy / Double(filled))) }
        return levels
    }

    private static func decibels(_ meanSquare: Double) -> Float {
        Float(max(-160, 10 * log10(max(meanSquare, 1e-16))))
    }

    private static func colorProfile(_ image: CGImage) -> [Float]? {
        let width = 48
        let height = 36
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? SceneFinder.profile(rgba: pixels) : nil
    }

    static func grayPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    static func grayHistogram(_ image: CGImage) -> [Int]? {
        let width = 64
        let height = 48
        guard let pixels = grayPixels(image, width: width, height: height) else { return nil }
        var histogram = [Int](repeating: 0, count: 256)
        // Ränder weglassen, wie bei der Erkennung während der Aufnahme.
        for y in 4..<(height - 6) {
            for x in 4..<(width - 4) { histogram[Int(pixels[y * width + x])] += 1 }
        }
        return histogram
    }
}

/// Entpackter Ton als Gleitkommawerte, 48 kHz Stereo.
enum PCM {
    static let sampleRate = 48_000.0
    static let channels = 2
    static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    static func withSamples(of sample: CMSampleBuffer, _ body: (UnsafeMutableBufferPointer<Float>) -> Void) {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        var offset = 0
        let total = CMBlockBufferGetDataLength(block)
        while offset < total {
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(
                block, atOffset: offset, lengthAtOffsetOut: &length, totalLengthOut: nil, dataPointerOut: &pointer) == noErr,
                let pointer, length > 0 else { return }
            let count = length / MemoryLayout<Float>.size
            pointer.withMemoryRebound(to: Float.self, capacity: count) {
                body(UnsafeMutableBufferPointer(start: $0, count: count))
            }
            offset += length
        }
    }

    /// Verstärkt und rundet Spitzen weich ab, statt sie hart abzuschneiden.
    static func amplify(_ sample: CMSampleBuffer, by gain: Float) {
        guard gain != 1 else { return }
        withSamples(of: sample) { values in
            for index in values.indices { values[index] = limited(values[index] * gain) }
        }
    }

    static func limited(_ value: Float) -> Float {
        let knee: Float = 0.7
        let size = abs(value)
        guard size > knee else { return value }
        let rounded = knee + (1 - knee) * tanh((size - knee) / (1 - knee)) * 0.95
        return value < 0 ? -rounded : rounded
    }
}
