import CoreVideo

public enum EnhancementStrength: String, CaseIterable, Identifiable, Sendable {
    case off, gentle, strong

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: String(localized: "Off")
        case .gentle: String(localized: "Subtle")
        case .strong: String(localized: "Strong")
        }
    }

    struct Parameters {
        /// Bis zu diesem Unterschied zum vorigen Bild gilt eine Änderung als Rauschen.
        var lumaNoise: Int
        var chromaNoise: Int
        /// Anteil des neuen Bildes bei reinem Rauschen; kleiner heißt ruhiger.
        var blend: Double
        var sharpness: Double
        /// Größte Änderung durch das Schärfen, damit an Kanten keine Säume entstehen.
        var edgeLimit: Int32
        var saturation: Double
        /// Anteil der gemessenen Kontrastkorrektur.
        var contrast: Double
    }

    var parameters: Parameters {
        switch self {
        case .off:
            Parameters(lumaNoise: 0, chromaNoise: 0, blend: 1, sharpness: 0, edgeLimit: 0, saturation: 1, contrast: 0)
        case .gentle:
            Parameters(lumaNoise: 6, chromaNoise: 9, blend: 0.45, sharpness: 0.3, edgeLimit: 6, saturation: 1.06, contrast: 0.6)
        case .strong:
            Parameters(lumaNoise: 10, chromaNoise: 16, blend: 0.3, sharpness: 0.6, edgeLimit: 10, saturation: 1.14, contrast: 1)
        }
    }
}

/// Dunkelster und hellster Wert, den eine Aufnahme tatsächlich nutzt (0 bis 255).
public struct ToneRange: Equatable, Sendable {
    public var black: Int
    public var white: Int

    public static let full = ToneRange(black: 0, white: 255)

    public init(black: Int, white: Int) {
        self.black = black
        self.white = white
    }
}

/// Frischt Bilder im Format 2vuy auf: beruhigt das Rauschen, holt etwas Kontrast, Farbe und Schärfe zurück.
/// Die Bilder einer Aufnahme müssen der Reihe nach durch dasselbe Objekt laufen.
public final class PictureEnhancer {
    private let parameters: EnhancementStrength.Parameters
    private let lumaTable: [UInt8]
    private let blueTable: [UInt8]
    private let redTable: [UInt8]
    private let lumaBlend: [Int32]
    private let chromaBlend: [Int32]
    /// Beruhigtes voriges Bild mit vier Nachkommabits, damit kleine Unterschiede nicht verloren gehen.
    private var previous: [Int16] = []
    private var rowBytes = 0
    private var height = 0

    /// nil if there is nothing to change.
    public init?(strength: EnhancementStrength, tones: ToneRange, adjustments: PictureAdjustments = .neutral) {
        guard strength != .off || adjustments != .neutral else { return nil }
        let parameters = strength.parameters
        self.parameters = parameters

        // Nur kleine Korrekturen, damit dunkle Szenen dunkel und das Bild nach VHS aussieht.
        let black = Double(min(max(tones.black, 0), 16)) * parameters.contrast
        let white = 255 - Double(min(max(255 - tones.white, 0), 28)) * parameters.contrast
        lumaTable = (0..<256).map { value in
            let full = (Double(value) - 16) * 255 / 219
            let stretched = (full - black) * 255 / (white - black)
            return UInt8(min(254, max(1, (adjustments.brightened(stretched) * 219 / 255 + 16).rounded())))
        }
        let saturation = parameters.saturation * adjustments.saturationFactor
        func chromaTable(shift: Double) -> [UInt8] {
            (0..<256).map { value in
                UInt8(min(240, max(16, (128 + Double(value - 128) * saturation + shift).rounded())))
            }
        }
        blueTable = chromaTable(shift: adjustments.blueShift)
        redTable = chromaTable(shift: adjustments.redShift)
        lumaBlend = Self.blendTable(noise: parameters.lumaNoise, minimum: parameters.blend)
        chromaBlend = Self.blendTable(noise: parameters.chromaNoise, minimum: parameters.blend)
    }

    /// Kleine Unterschiede sind Rauschen und werden gedämpft, große sind Bewegung und bleiben erhalten.
    private static func blendTable(noise: Int, minimum: Double) -> [Int32] {
        (0..<512).map { index in
            let difference = abs(index - 256)
            let motion = noise == 0 ? 1 : min(1, max(0, Double(difference - noise) / Double(noise * 2)))
            return Int32(((minimum + (1 - minimum) * motion) * 256).rounded())
        }
    }

    public func process(_ source: CVPixelBuffer, into target: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let sourceBase = CVPixelBufferGetBaseAddress(source),
              let targetBase = CVPixelBufferGetBaseAddress(target),
              CVPixelBufferGetWidth(source) == CVPixelBufferGetWidth(target),
              CVPixelBufferGetHeight(source) == CVPixelBufferGetHeight(target) else { return }

        let bytes = CVPixelBufferGetWidth(source) * 2
        let lines = CVPixelBufferGetHeight(source)
        let sourceStride = CVPixelBufferGetBytesPerRow(source)
        let targetStride = CVPixelBufferGetBytesPerRow(target)
        let isFirst = bytes != rowBytes || lines != height
        if isFirst {
            rowBytes = bytes
            height = lines
            previous = [Int16](repeating: 0, count: bytes * lines)
        }
        let sharpness = Int32((parameters.sharpness * 256).rounded())
        let edgeLimit = parameters.edgeLimit << 4
        // Feinstes Rauschen nicht mitschärfen.
        let core = Int32(parameters.lumaNoise / 2)

        previous.withUnsafeMutableBufferPointer { previous in
        lumaBlend.withUnsafeBufferPointer { lumaBlend in
        chromaBlend.withUnsafeBufferPointer { chromaBlend in
        lumaTable.withUnsafeBufferPointer { lumaTable in
        blueTable.withUnsafeBufferPointer { blueTable in
        redTable.withUnsafeBufferPointer { redTable in
            for y in 0..<lines {
                let input = sourceBase.advanced(by: y * sourceStride).assumingMemoryBound(to: UInt8.self)
                let output = targetBase.advanced(by: y * targetStride).assumingMemoryBound(to: UInt8.self)
                let memory = previous.baseAddress! + y * bytes

                if isFirst {
                    for x in 0..<bytes { memory[x] = Int16(input[x]) << 4 }
                } else {
                    for x in 0..<bytes {
                        let old = Int32(memory[x])
                        let difference = (Int32(input[x]) << 4) - old
                        let index = Int(difference >> 4) + 256
                        let blend = x & 1 == 1 ? lumaBlend[index] : chromaBlend[index]
                        memory[x] = Int16(truncatingIfNeeded: old + (difference * blend) >> 8)
                    }
                }

                var x = 0
                while x < bytes {
                    // The bytes are blue, brightness, red, brightness.
                    let chroma = min(255, (Int(memory[x]) + 8) >> 4)
                    output[x] = x & 3 == 0 ? blueTable[chroma] : redTable[chroma]
                    let position = x + 1
                    let center = Int32(memory[position])
                    var value = center
                    if position >= 4, position + 4 < bytes {
                        let around = (Int32(memory[position - 4]) + Int32(memory[position + 4])) / 2
                        var detail = (center - around) >> 4
                        detail = detail > core ? detail - core : (detail < -core ? detail + core : 0)
                        value += max(-edgeLimit, min(edgeLimit, (detail * sharpness) >> 4))
                    }
                    output[position] = lumaTable[Int(max(0, min(255, (value + 8) >> 4)))]
                    x += 2
                }
            }
        }}}}}}
        CVBufferPropagateAttachments(source, target)
    }
}
