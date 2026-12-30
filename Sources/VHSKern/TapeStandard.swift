import CoreMedia

/// The TV standard a tape was recorded in. The grabber detects the signal itself; this only decides which
/// picture size and frame rate the app asks it for.
public enum TapeStandard: String, CaseIterable, Identifiable, Sendable {
    /// Also right for SECAM tapes, which share size and frame rate with PAL.
    case pal
    /// Also right for NTSC tapes that a PAL VCR plays as PAL-60.
    case ntsc

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pal: String(localized: "PAL (Europe)")
        case .ntsc: String(localized: "NTSC (USA, Japan)")
        }
    }

    public var frameDuration: CMTime {
        switch self {
        case .pal: CMTime(value: 1, timescale: 25)
        case .ntsc: CMTime(value: 1001, timescale: 30_000)
        }
    }

    public var frameRate: Double { 1 / frameDuration.seconds }

    /// Picture sizes from best to worst.
    var pictureSizes: [(width: Int, height: Int)] {
        switch self {
        case .pal: [(720, 576), (720, 480), (640, 480)]
        // An NTSC picture has 480 lines, so 576 would only be stretched.
        case .ntsc: [(720, 480), (640, 480)]
        }
    }

    public var pictureHeight: Int { pictureSizes[0].height }

    /// Many grabbers report NTSC as exactly 30 frames per second instead of 29.97.
    private var tolerance: Double { self == .pal ? 0.01 : 0.04 }

    private func distance(to rates: ClosedRange<Double>) -> Double {
        max(0, rates.lowerBound - frameRate, frameRate - rates.upperBound)
    }

    func isSupported(by rates: ClosedRange<Double>) -> Bool { distance(to: rates) <= tolerance }

    /// A range of frame rates as AVFoundation describes it.
    struct RateRange {
        let rates: ClosedRange<Double>
        let shortest: CMTime
        let longest: CMTime
    }

    /// The frame duration to set on the device, or nil if it does not offer this standard's rate.
    /// AVFoundation raises an exception for a duration outside the range, so near its ends use the device's own value.
    func frameDuration(in ranges: [RateRange]) -> CMTime? {
        guard let best = ranges.filter({ isSupported(by: $0.rates) })
            .min(by: { distance(to: $0.rates) < distance(to: $1.rates) }) else { return nil }
        let isFixed = best.rates.upperBound - best.rates.lowerBound < 0.1
        if isFixed || frameRate > best.rates.upperBound { return best.shortest }
        return frameRate < best.rates.lowerBound ? best.longest : frameDuration
    }
}
