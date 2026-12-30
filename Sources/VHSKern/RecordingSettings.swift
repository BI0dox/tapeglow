import AVFoundation

public enum VideoCodec: String, CaseIterable, Identifiable, Sendable {
    case h264, hevc

    public var id: String { rawValue }
    public var avCodec: AVVideoCodecType { self == .h264 ? .h264 : .hevc }
    public var label: String { self == .h264 ? String(localized: "H.264 (plays everywhere)") : String(localized: "HEVC (smaller files)") }
}

public enum Quality: String, CaseIterable, Identifiable, Sendable {
    case normal, high, maximum

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .normal: String(localized: "Normal")
        case .high: String(localized: "High")
        case .maximum: String(localized: "Maximum")
        }
    }

    /// H.264-Bitrate für ein Bild in PAL-Auflösung.
    var baseBitRate: Double {
        switch self {
        case .normal: 4_000_000
        case .high: 8_000_000
        case .maximum: 15_000_000
        }
    }
}

public enum PictureAspect: String, CaseIterable, Identifiable, Sendable {
    case standard, wide, source

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: String(localized: "4:3 (standard for VHS)")
        case .wide: "16:9"
        case .source: String(localized: "As delivered by the grabber")
        }
    }

    /// Seitenverhältnis des angezeigten Bildes; nil, wenn die Pixel quadratisch bleiben sollen.
    public var ratio: (width: Int, height: Int)? {
        switch self {
        case .standard: (4, 3)
        case .wide: (16, 9)
        case .source: nil
        }
    }

    /// Form eines einzelnen Pixels, damit ein Bild dieser Größe im gewünschten Verhältnis erscheint.
    public func pixelAspect(width: Int, height: Int) -> (horizontal: Int, vertical: Int) {
        guard let ratio, width > 0, height > 0 else { return (1, 1) }
        let h = ratio.width * height
        let v = ratio.height * width
        let divisor = gcd(h, v)
        return (h / divisor, v / divisor)
    }
}

public struct RecordingSettings: Sendable {
    public var codec: VideoCodec
    public var quality: Quality
    public var aspect: PictureAspect
    public var deinterlace: Bool
    public var bottomFieldFirst: Bool
    public var crop: CropMargins
    public var standard: TapeStandard

    public init(
        codec: VideoCodec = .h264, quality: Quality = .high, aspect: PictureAspect = .standard,
        deinterlace: Bool = false, bottomFieldFirst: Bool = false, crop: CropMargins = .none,
        standard: TapeStandard = .pal
    ) {
        self.codec = codec
        self.quality = quality
        self.aspect = aspect
        self.deinterlace = deinterlace
        self.bottomFieldFirst = bottomFieldFirst
        self.crop = crop
        self.standard = standard
    }

    public static let audioBitRate = 192_000

    public func videoBitRate(width: Int, height: Int) -> Int {
        let scale = min(max(Double(width * height) / Double(720 * 576), 0.75), 4)
        return Int(quality.baseBitRate * scale * (codec == .hevc ? 0.65 : 1))
    }

    /// Geschätzte Dateigröße einer Stunde Aufnahme in Bytes.
    public func bytesPerHour(width: Int, height: Int) -> Int64 {
        Int64(videoBitRate(width: width, height: height) + Self.audioBitRate) / 8 * 3600
    }
}

private func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
