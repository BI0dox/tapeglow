import CoreImage
import CoreVideo

/// Enlarges pictures to HD for big televisions and brings back some sharpness.
/// Nothing is invented: every detail and all the grain come from the tape.
final class PictureEnlarger {
    let width: Int
    let height: Int
    private let sharpness: Double
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    /// The picture without stripes, and after refreshing.
    private var steps: [CVPixelBuffer] = []

    /// The size in square pixels, or nil if the picture is already large enough.
    static func size(width: Int, height: Int, pixel: (horizontal: Int, vertical: Int) = (1, 1)) -> (width: Int, height: Int)? {
        guard width > 0, height > 0, pixel.horizontal > 0, pixel.vertical > 0 else { return nil }
        let shown = Double(width * pixel.horizontal) / Double(pixel.vertical)
        let lines = Double(height)
        // Tiny videos would only become blurry on a full screen.
        let scale = min(1920 / max(shown, lines), 1080 / min(shown, lines), 3)
        guard scale >= 1.25 else { return nil }
        func even(_ value: Double) -> Int { Int((value / 2).rounded()) * 2 }
        return (even(shown * scale), even(lines * scale))
    }

    /// nil if there is nothing to do.
    init?(strength: EnhancementStrength, width: Int, height: Int, pixel: (horizontal: Int, vertical: Int)) {
        guard strength != .off, let size = Self.size(width: width, height: height, pixel: pixel) else { return nil }
        self.width = size.width
        self.height = size.height
        sharpness = strength == .gentle ? 0.4 : 0.8
    }

    var bufferAttributes: [String: Any] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
    }

    /// Removes stripes, refreshes and enlarges, in this order: enlarged stripes could not be removed any more.
    func process(_ source: CVPixelBuffer, enhancer: PictureEnhancer?, into target: CVPixelBuffer) throws {
        while steps.count < 2 {
            var created: CVPixelBuffer?
            CVPixelBufferCreate(
                nil, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source), kCVPixelFormatType_422YpCbCr8,
                [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &created)
            guard let created else { throw RecordingError.writeFailed(String(localized: "not enough memory")) }
            steps.append(created)
        }
        Deinterlacer.removeStripes(from: source, into: steps[0])
        Self.nameColors(of: steps[0])
        var frame = steps[0]
        if let enhancer {
            enhancer.process(frame, into: steps[1])
            frame = steps[1]
        }

        // The numbers stay as they are; the target gets the same color description.
        let picture = CIImage(cvPixelBuffer: frame, options: [.colorSpace: NSNull()])
        let vertical = Double(height) / Double(CVPixelBufferGetHeight(frame))
        let horizontal = Double(width) / Double(CVPixelBufferGetWidth(frame))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // Values beyond white would otherwise come out darker than white after sharpening.
        let enlarged = picture.applyingFilter("CIColorClamp").clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: vertical, kCIInputAspectRatioKey: horizontal / vertical,
            ])
            .applyingFilter("CISharpenLuminance", parameters: [
                kCIInputSharpnessKey: sharpness, kCIInputRadiusKey: 2.5,
            ])
            .cropped(to: bounds)
        for key in Self.colorKeys {
            if let value = CVBufferCopyAttachment(frame, key, nil) { CVBufferSetAttachment(target, key, value, .shouldPropagate) }
        }
        let destination = CIRenderDestination(pixelBuffer: target)
        destination.colorSpace = nil
        _ = try context.startTask(toRender: enlarged, from: bounds, to: destination, at: .zero).waitUntilCompleted()
    }

    private static let colorKeys = [
        kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferYCbCrMatrixKey,
    ]

    /// Players guess missing color descriptions from the size. After enlarging they would guess wrong.
    private static func nameColors(of buffer: CVPixelBuffer) {
        guard CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) == nil else { return }
        let isHD = CVPixelBufferGetHeight(buffer) > 576
        let values = isHD
            ? [kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_709_2]
            : [kCVImageBufferColorPrimaries_SMPTE_C, kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_601_4]
        for (key, value) in zip(colorKeys, values) { CVBufferSetAttachment(buffer, key, value, .shouldPropagate) }
    }
}
