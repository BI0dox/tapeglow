import CoreVideo

/// Detects the end of a tape: a picture in a single color (blue or black) without sound.
public struct SignalMonitor: Sendable {
    public static let silenceThreshold: Float = -45

    private var idleSince: Double?

    public init() {}

    /// Reports for how many seconds there has been neither picture nor sound.
    public mutating func update(pictureIsPlain: Bool, audioLevel: Float?, time: Double) -> Double {
        guard pictureIsPlain, (audioLevel ?? -160) < Self.silenceThreshold else {
            idleSince = nil
            return 0
        }
        let start = idleSince ?? time
        idleSince = start
        return max(0, time - start)
    }

    /// Checks in the format 2vuy whether almost all pixels have the same brightness.
    /// A small text inserted by the VCR, such as "STOP", does not change that.
    /// Cropped borders do not count, otherwise a blue picture with a black border would go unnoticed.
    public static func isPlain(_ buffer: CVPixelBuffer, crop: CropMargins = .none) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let width = CVPixelBufferGetWidth(buffer) - crop.left - crop.right
        let height = CVPixelBufferGetHeight(buffer) - crop.top - crop.bottom
        let stride = CVPixelBufferGetBytesPerRow(buffer)

        // Leave out the borders: they contain disturbed lines from the switching of the video heads.
        var histogram = [Int](repeating: 0, count: 256)
        for y in Swift.stride(from: height / 16, to: height * 14 / 16, by: 6) {
            let row = base.advanced(by: (y + crop.top) * stride + crop.left * 2).assumingMemoryBound(to: UInt8.self)
            for x in Swift.stride(from: width / 16, to: width * 15 / 16, by: 6) {
                histogram[Int(row[x * 2 + 1])] += 1
            }
        }
        return isPlain(histogram: histogram)
    }

    /// Checks how often each of the 256 brightness values occurs, to see whether almost all are close together.
    static func isPlain(histogram: [Int]) -> Bool {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return false }

        var seen = 0
        var median = 0
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen * 2 >= total { median = value; break }
        }
        let near = histogram[max(0, median - 8)...min(255, median + 8)].reduce(0, +)
        return Double(near) / Double(total) >= 0.95
    }
}
