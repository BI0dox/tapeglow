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
