import CoreMedia
import CoreVideo

/// Zerlegt ein Bild aus zwei Halbbildern in zwei Vollbilder. Aus 25 werden so 50 Bilder
/// pro Sekunde, und die Bewegung bleibt so flüssig wie am Fernseher.
public enum Deinterlacer {
    /// - Parameters:
    ///   - keepOddLines: true übernimmt die Zeilen 1, 3, 5 …, false die Zeilen 0, 2, 4 …
    ///   - crop: Ränder der Quelle, die nicht ins Ziel kommen. Muss zur Quelle passen, siehe `CropMargins.fitted`.
    public static func extractField(
        from source: CVPixelBuffer, into target: CVPixelBuffer, keepOddLines: Bool, crop: CropMargins = .none
    ) {
        let parity = keepOddLines ? 1 : 0
        convert(source, into: target, crop: crop) { y, height, line, out, rowBytes in
            if y % 2 == parity {
                memcpy(out, line(y), rowBytes)
                return
            }
            // Fehlende Zeile aus den Nachbarn desselben Halbbilds mitteln.
            let above = y > 0 ? y - 1 : y + 1
            let below = y + 1 < height ? y + 1 : y - 1
            guard above < height, below >= 0 else { return }
            let a = line(above)
            let b = line(below)
            for x in 0..<rowBytes {
                out[x] = UInt8(truncatingIfNeeded: (UInt16(a[x]) + UInt16(b[x]) + 1) >> 1)
            }
        }
        CVBufferRemoveAttachment(target, kCVImageBufferFieldCountKey)
        CVBufferRemoveAttachment(target, kCVImageBufferFieldDetailKey)
    }

    /// Smooths stripes where something moves and copies everything else unchanged. Works without knowing the order of the
    /// fields, so also for finished files. Both pictures must have the same size.
    static func removeStripes(from source: CVPixelBuffer, into target: CVPixelBuffer) {
        copy(from: source, into: target, crop: .none)
        CVBufferPropagateAttachments(source, target)
        CVBufferRemoveAttachment(target, kCVImageBufferFieldCountKey)
        CVBufferRemoveAttachment(target, kCVImageBufferFieldDetailKey)
        CVPixelBufferLockBaseAddress(target, [])
        defer { CVPixelBufferUnlockBaseAddress(target, []) }
        guard let base = CVPixelBufferGetBaseAddress(target)?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = CVPixelBufferGetBytesPerRow(target)
        let rowBytes = CVPixelBufferGetWidth(target) * 2
        let height = CVPixelBufferGetHeight(target)
        let blockBytes = 32, blockLines = 16
        let columns = (rowBytes + blockBytes - 1) / blockBytes
        let rows = (height + blockLines - 1) / blockLines

        // Stripes: neighboring lines differ clearly more than lines of the same field.
        var certain = [Bool](repeating: false, count: columns * rows)
        for row in 0..<rows {
            let lines = row * blockLines..<min((row + 1) * blockLines, height - 2)
            guard !lines.isEmpty else { continue }
            for column in 0..<columns {
                let first = column * blockBytes + 1
                let last = min((column + 1) * blockBytes, rowBytes)
                var neighbors = 0, sameField = 0, count = 0
                for y in lines {
                    let line = base + y * stride
                    var x = first
                    while x < last {
                        let value = Int(line[x])
                        neighbors += abs(value - Int(line[x + stride]))
                        sameField += abs(value - Int(line[x + 2 * stride]))
                        count += 1
                        x += 4
                    }
                }
                certain[row * columns + column] = neighbors * 2 > sameField * 3 + count * 6
            }
        }

        for row in 0..<rows {
            for column in 0..<columns {
                let isCertain = certain[row * columns + column]
                guard isCertain || (max(0, row - 2)...min(rows - 1, row + 2)).contains(where: { y in
                    (max(0, column - 2)...min(columns - 1, column + 2)).contains { certain[y * columns + $0] }
                }) else { continue }
                let start = column * blockBytes
                let end = min(start + blockBytes, rowBytes)
                for y in Swift.stride(from: row * blockLines + 1, to: min((row + 1) * blockLines, height), by: 2) {
                    let line = base + y * stride
                    // Only the even lines are read, and they never change.
                    let above = line - stride
                    let below = y + 1 < height ? line + stride : above
                    func standsOut(_ x: Int) -> Bool {
                        guard x < end else { return false }
                        let (a, b, value) = (Int(above[x]), Int(below[x]), Int(line[x]))
                        return value < min(a, b) - 8 || value > max(a, b) + 8
                    }
                    // Two pixels share their color and are smoothed together.
                    for pair in Swift.stride(from: start, to: end, by: 4) {
                        // Around the stripes, only pixels that stand out from both neighbors belong to them.
                        guard isCertain || standsOut(pair + 1) || standsOut(pair + 3) else { continue }
                        for x in pair..<min(pair + 4, end) { line[x] = UInt8((Int(above[x]) + Int(below[x]) + 1) >> 1) }
                    }
                }
            }
        }
    }

    /// Kopiert das Bild ohne die Ränder.
    public static func copy(from source: CVPixelBuffer, into target: CVPixelBuffer, crop: CropMargins) {
        convert(source, into: target, crop: crop) { y, _, line, out, rowBytes in
            memcpy(out, line(y), rowBytes)
        }
    }

    /// Ruft `body` für jede Zielzeile mit der passenden Zeilennummer der Quelle auf.
    private static func convert(
        _ source: CVPixelBuffer, into target: CVPixelBuffer, crop: CropMargins,
        body: (
            _ y: Int, _ sourceHeight: Int, _ line: (Int) -> UnsafePointer<UInt8>,
            _ out: UnsafeMutablePointer<UInt8>, _ rowBytes: Int
        ) -> Void
    ) {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let sourceBase = CVPixelBufferGetBaseAddress(source),
              let targetBase = CVPixelBufferGetBaseAddress(target) else { return }

        let sourceHeight = CVPixelBufferGetHeight(source)
        let height = min(sourceHeight - crop.top - crop.bottom, CVPixelBufferGetHeight(target))
        let width = min(CVPixelBufferGetWidth(source) - crop.left - crop.right, CVPixelBufferGetWidth(target))
        guard width > 0, height > 0 else { return }
        let sourceStride = CVPixelBufferGetBytesPerRow(source)
        let targetStride = CVPixelBufferGetBytesPerRow(target)
        let line: (Int) -> UnsafePointer<UInt8> = { y in
            UnsafePointer(sourceBase.advanced(by: y * sourceStride + crop.left * 2).assumingMemoryBound(to: UInt8.self))
        }
        for y in 0..<height {
            let out = targetBase.advanced(by: y * targetStride).assumingMemoryBound(to: UInt8.self)
            body(y + crop.top, sourceHeight, line, out, width * 2)
        }
        CVBufferPropagateAttachments(source, target)
        // Diese Angabe bezieht sich auf die Größe der Quelle.
        if crop != .none { CVBufferRemoveAttachment(target, kCVImageBufferCleanApertureKey) }
    }
}
