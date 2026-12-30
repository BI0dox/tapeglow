/// Ein Bildformat, wie es der Grabber anbietet.
public struct CaptureFormat: Equatable, Sendable {
    /// Je kleiner, desto weniger Bilddetails gehen zwischen Grabber und App verloren.
    public enum Fidelity: Int, Sendable { case uncompressed, unknown, compressed }

    public let index: Int
    public let width: Int
    public let height: Int
    public let frameRates: [ClosedRange<Double>]
    public let fidelity: Fidelity

    public init(index: Int, width: Int, height: Int, frameRates: [ClosedRange<Double>], fidelity: Fidelity = .unknown) {
        self.index = index
        self.width = width
        self.height = height
        self.frameRates = frameRates
        self.fidelity = fidelity
    }

    /// The best format for tapes of this standard, or nil to keep the system's default.
    public static func preferred(from formats: [CaptureFormat], for standard: TapeStandard) -> CaptureFormat? {
        for (width, height) in standard.pictureSizes {
            let matches = formats.filter {
                $0.width == width && $0.height == height && $0.frameRates.contains(where: standard.isSupported)
            }
            // Bei Gleichstand gewinnt das erste Format des Geräts.
            if let match = matches.min(by: { ($0.fidelity.rawValue, $0.index) < ($1.fidelity.rawValue, $1.index) }) {
                return match
            }
        }
        return nil
    }
}
