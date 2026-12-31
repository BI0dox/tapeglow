import Foundation

/// Corrections made by hand. Every value goes from -1 to 1, and 0 leaves the picture as it is.
public struct PictureAdjustments: Codable, Equatable, Sendable {
    public var brightness = 0.0
    public var saturation = 0.0
    /// From blue to orange.
    public var warmth = 0.0
    /// From green to pink.
    public var tint = 0.0

    public static let neutral = PictureAdjustments()

    public init(brightness: Double = 0, saturation: Double = 0, warmth: Double = 0, tint: Double = 0) {
        self.brightness = brightness
        self.saturation = saturation
        self.warmth = warmth
        self.tint = tint
    }

    /// Changes the middle tones most, so that black stays black and white stays white.
    /// - Parameter value: Brightness from 0 to 255.
    func brightened(_ value: Double) -> Double {
        guard brightness != 0 else { return value }
        return 255 * pow(max(0, value) / 255, pow(2, -brightness))
    }

    /// -1 leaves a black and white picture, 1 doubles the color.
    var saturationFactor: Double { 1 + saturation }
    var blueShift: Double { -18 * warmth + 10 * tint }
    var redShift: Double { 14 * warmth + 10 * tint }
}
