import AVFoundation
import Vision

/// Looks for the date that many camcorders write into the picture. Works on the Mac itself, without the internet.
public enum DateFinder {
    /// Reads a frame every few seconds, at most 400 per recording.
    public static func find(
        in url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [FoundDate] {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let step = max(4, duration / 400)
        let count = max(1, Int(duration / step))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 1)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 1)
        let times = (0..<count).map { CMTime(seconds: Double($0) * step + 1, preferredTimescale: 600) }

        var found: [(reading: DateReader.Reading, time: Double)] = []
        var done = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            done += 1
            guard case .success(_, let image, let actual) = result else { continue }
            let readings = try autoreleasepool { try lines(in: image).flatMap(DateReader.readings) }
            for reading in Set(readings) { found.append((reading, actual.seconds)) }
            progress(Double(done) / Double(count))
        }
        return DateReader.summary(found)
    }

    /// Text in the picture, row by row. Pieces next to each other belong to the same row.
    static func lines(in image: CGImage) throws -> [String] {
        func recognize(_ level: VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = level
            request.recognitionLanguages = ["en-US"]
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results ?? []
        }
        // The accurate way fails on virtual Macs, such as the ones that run the tests.
        let found: [VNRecognizedTextObservation]
        do { found = try recognize(.accurate) } catch { found = try recognize(.fast) }
        let pieces = found.compactMap { piece in
            piece.topCandidates(1).first.map { (text: $0.string, box: piece.boundingBox) }
        }
        var rows: [[(text: String, box: CGRect)]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < min(last.box.height, piece.box.height) / 2 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }
}
