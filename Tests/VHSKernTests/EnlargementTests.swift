import AVFoundation
import XCTest
@testable import VHSKern

final class EnlargementTests: XCTestCase {
    func testSizeSuitsTelevisions() {
        func size(_ width: Int, _ height: Int, _ pixel: (Int, Int) = (1, 1)) -> [Int]? {
            PictureEnlarger.size(width: width, height: height, pixel: pixel).map { [$0.width, $0.height] }
        }
        XCTAssertEqual(size(720, 576, (16, 15)), [1440, 1080])
        XCTAssertEqual(size(720, 480, (8, 9)), [1440, 1080])
        XCTAssertEqual(size(720, 576, (64, 45)), [1920, 1080])
        XCTAssertEqual(size(576, 720), [1080, 1350])
        XCTAssertEqual(size(160, 120), [480, 360])
        XCTAssertNil(size(1920, 1080))
        XCTAssertNil(size(1080, 1920))
        XCTAssertNil(size(1440, 1080))
    }

    func testRemovesStripesOnlyWhereSomethingMoves() throws {
        // A bright bar that moved by 12 pixels between the two fields, next to a still pattern.
        func still(_ x: Int, _ y: Int) -> UInt8 { UInt8(60 + (x / 5 + y / 5) % 2 * 100) }
        let source = try buffer { x, y in
            if x >= 160 { return still(x, y) }
            let start = y % 2 == 0 ? 40 : 52
            return (start..<start + 50).contains(x) ? 200 : 50
        }
        let target = try buffer { _, _ in 0 }
        Deinterlacer.removeStripes(from: source, into: target)
        let (before, after) = (luma(source), luma(target))
        func stripes(_ picture: [[UInt8]]) -> Int {
            (0..<143).reduce(0) { sum, y in sum + (0..<160).reduce(0) { $0 + abs(Int(picture[y][$1]) - Int(picture[y + 1][$1])) } }
        }
        XCTAssertGreaterThan(stripes(before), 100_000)
        XCTAssertEqual(stripes(after), 0)
        XCTAssertEqual(after.map { $0[176...] }, before.map { $0[176...] })
    }

    func testEnlargedPictureMatchesTheOriginal() throws {
        let source = try buffer { x, y in UInt8(40 + x / 2 + y / 2) }
        // Some color on the left, so that a wrong conversion shows. White itself cannot have any.
        CVPixelBufferLockBaseAddress(source, [])
        let base = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<144 {
            for x in 0..<64 {
                base[y * CVPixelBufferGetBytesPerRow(source) + x * 4] = 110
                base[y * CVPixelBufferGetBytesPerRow(source) + x * 4 + 2] = 150
            }
        }
        CVPixelBufferUnlockBaseAddress(source, [])
        let enlarger = try XCTUnwrap(PictureEnlarger(strength: .gentle, width: 256, height: 144, pixel: (1, 1)))
        XCTAssertEqual([enlarger.width, enlarger.height], [768, 432])
        var created: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 768, 432, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, enlarger.bufferAttributes as CFDictionary, &created)
        let target = try XCTUnwrap(created)
        try enlarger.process(source, enhancer: nil, into: target)

        CVPixelBufferLockBaseAddress(target, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(target, .readOnly) }
        func value(_ plane: Int, _ x: Int, _ y: Int) -> Int {
            let base = CVPixelBufferGetBaseAddressOfPlane(target, plane)!.assumingMemoryBound(to: UInt8.self)
            return Int(base[y * CVPixelBufferGetBytesPerRowOfPlane(target, plane) + x])
        }
        // Up to the very edge, and the right way up.
        for (x, y) in [(0, 0), (767, 0), (0, 431), (767, 431), (288, 216), (100, 300)] {
            XCTAssertEqual(Double(value(0, x, y)), min(235, 40 + Double(x) / 6 + Double(y) / 6), accuracy: 3, "\(x), \(y)")
        }
        XCTAssertEqual(Double(value(1, 200, 100)), 110, accuracy: 2)
        XCTAssertEqual(Double(value(1, 201, 100)), 150, accuracy: 2)
        XCTAssertEqual(
            CVBufferCopyAttachment(target, kCVImageBufferYCbCrMatrixKey, nil) as? String, kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String)
    }

    private func buffer(luma: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, 256, 144, kCVPixelFormatType_422YpCbCr8, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ] as CFDictionary, &created)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<144 {
            for x in 0..<256 {
                base[y * CVPixelBufferGetBytesPerRow(buffer) + x * 2] = 128
                base[y * CVPixelBufferGetBytesPerRow(buffer) + x * 2 + 1] = luma(x, y)
            }
        }
        return buffer
    }

    private func luma(_ buffer: CVPixelBuffer) -> [[UInt8]] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        return (0..<CVPixelBufferGetHeight(buffer)).map { y in
            (0..<CVPixelBufferGetWidth(buffer)).map { base[y * stride + $0 * 2 + 1] }
        }
    }
}
