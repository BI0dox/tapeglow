import AVFoundation
import CoreGraphics

/// Chooses short scenes from a whole recording and joins them to a silent preview.
/// The preview plays straight from the recording, so no file is written.
public enum PreviewScenes {
    static let length = 5.0

    /// Three scenes below ten minutes, otherwise six for each hour that has begun.
    static func count(for duration: Double) -> Int {
        duration < 600 ? 3 : 6 * Int((duration / 3_600).rounded(.up))
    }

    /// Up to three places for each scene, evenly spread. Some may turn out to be empty.
    static func candidates(duration: Double) -> [ClosedRange<Double>] {
        let count = count(for: duration)
        // Too short to choose from: the preview is simply the whole recording.
        guard duration > Double(count) * length else { return [0...max(0, duration)] }
        let places = count * min(3, Int(duration / (Double(count) * length)))
        let step = duration / Double(places)
        return (0..<places).map { index in
            let start = (Double(index) + 0.5) * step - length / 2
            return start...(start + length)
        }
    }

    static func pick<Scene>(_ count: Int, of scenes: [Scene]) -> [Scene] {
        guard scenes.count > count else { return scenes }
        return (0..<count).map { scenes[(2 * $0 + 1) * scenes.count / (2 * count)] }
    }

    public static func find(in asset: AVAsset) async throws -> [ClosedRange<Double>] {
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { return [] }
        let candidates = candidates(duration: duration)
        guard candidates.count > 1 else { return candidates }

        let checks = candidates.map { scene in
            [scene.lowerBound + 0.5, scene.upperBound - 0.5].map { CMTime(seconds: $0, preferredTimescale: 600) }
        }
        let generator = generator(for: asset)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 1)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 1)
        var good = Set<CMTime>()
        for await result in generator.images(for: checks.flatMap { $0 }) {
            try Task.checkCancellation()
            if case .success(let requested, let image, _) = result, hasContent(image) { good.insert(requested) }
        }
        let usable = zip(candidates, checks).filter { $0.1.allSatisfy(good.contains) }.map(\.0)
        return pick(count(for: duration), of: usable.isEmpty ? candidates : usable)
    }

    /// The scenes one after the other, without sound.
    public static func movie(of asset: AVAsset, scenes: [ClosedRange<Double>]) async throws -> AVAsset? {
        let movie = AVMutableComposition()
        guard let source = try await asset.loadTracks(withMediaType: .video).first,
              let track = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        let (whole, transform) = try await source.load(.timeRange, .preferredTransform)
        track.preferredTransform = transform
        var end = CMTime.zero
        for scene in scenes {
            let range = CMTimeRange(
                start: CMTime(seconds: scene.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: scene.upperBound, preferredTimescale: 600)).intersection(whole)
            guard range.duration > .zero else { continue }
            try track.insertTimeRange(range, of: source, at: end)
            end = end + range.duration
        }
        return end > .zero ? movie : nil
    }

    /// A still picture for the list or for a cover, if possible one that shows something.
    /// - Parameter share: Where to look first, as a share of the duration.
    public static func still(
        of asset: AVAsset, duration: Double, near share: Double = 0.3, size: CGSize = CGSize(width: 160, height: 120)
    ) async -> CGImage? {
        let generator = generator(for: asset, size: size)
        var fallback: CGImage?
        let first = share == 0.3 ? min(duration * 0.3, 120) : duration * share
        for time in [first, duration * share, duration * (share + 0.07), duration * 0.5, duration * 0.7, duration * 0.1] {
            guard !Task.isCancelled,
                  let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            else { continue }
            if hasContent(image) { return image }
            fallback = fallback ?? image
        }
        return fallback
    }

    private static func generator(for asset: AVAsset, size: CGSize = CGSize(width: 160, height: 120)) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = size
        generator.appliesPreferredTrackTransform = true
        return generator
    }

    /// Neither a black or blue screen nor the snow of an empty tape.
    static func hasContent(_ image: CGImage) -> Bool {
        guard let histogram = RecordingAnalysis.grayHistogram(image) else { return false }
        return !SignalMonitor.isPlain(histogram: histogram) && !isSnow(image)
    }

    /// In a real picture, neighboring pixels are alike. In snow they have nothing to do with each other.
    /// Not yet tuned with a real tape.
    static func isSnow(_ image: CGImage) -> Bool {
        let width = 160
        let height = 120
        guard let pixels = RecordingAnalysis.grayPixels(image, width: width, height: height) else { return false }
        let mean = Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count)
        var spread = 0.0
        var alike = 0.0
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let value = Double(pixels[y * width + x]) - mean
                let right = Double(pixels[y * width + x + 1]) - mean
                let below = Double(pixels[(y + 1) * width + x]) - mean
                spread += value * value
                alike += value * (right + below) / 2
            }
        }
        return spread > 0 && alike / spread < 0.5
    }
}
