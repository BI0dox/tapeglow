import CoreVideo

/// Borders in pixels that are cut off during recording.
public struct CropMargins: Equatable, Sendable {
    public var left: Int
    public var top: Int
    public var right: Int
    public var bottom: Int

    public static let none = CropMargins()

    public init(left: Int = 0, top: Int = 0, right: Int = 0, bottom: Int = 0) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// At most a quarter on each side, and always even values: colors apply to pairs of
    /// pixels, and odd numbers of lines would swap the fields.
    public func fitted(width: Int, height: Int) -> CropMargins {
        func fit(_ value: Int, _ size: Int) -> Int { min(max(0, value), size / 4) / 2 * 2 }
        return CropMargins(
            left: fit(left, width), top: fit(top, height), right: fit(right, width), bottom: fit(bottom, height))
    }
}

/// Looks for black borders across several pictures, so that dark parts of a scene do not count as a border.
public struct BorderDetector {
    private static let blackLimit: UInt8 = 40
    private static let step = 2

    private var width = 0
    private var height = 0
    /// Highest share of bright pixels that a line or column had in any of the pictures.
    private var rows: [Double] = []
    private var columns: [Double] = []
    public private(set) var frameCount = 0

    public init() {}

    /// Evaluates a picture in the format 2vuy.
    public mutating func add(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let step = Self.step
        if width != CVPixelBufferGetWidth(buffer) || height != CVPixelBufferGetHeight(buffer) {
            width = CVPixelBufferGetWidth(buffer)
            height = CVPixelBufferGetHeight(buffer)
            rows = [Double](repeating: 0, count: height / step)
            columns = [Double](repeating: 0, count: width / step)
            frameCount = 0
        }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var rowHits = [Int](repeating: 0, count: rows.count)
        var columnHits = [Int](repeating: 0, count: columns.count)
        for y in 0..<rows.count {
            let line = base.advanced(by: y * step * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<columns.count where line[x * step * 2 + 1] > Self.blackLimit {
                rowHits[y] += 1
                columnHits[x] += 1
            }
        }
        for y in 0..<rows.count { rows[y] = max(rows[y], Double(rowHits[y]) / Double(columns.count)) }
        for x in 0..<columns.count { columns[x] = max(columns[x], Double(columnHits[x]) / Double(rows.count)) }
        frameCount += 1
    }

    /// Borders that were found; nil if the picture is too dark to tell.
    public var margins: CropMargins? {
        guard frameCount > 0 else { return nil }
        func edge(_ values: some Sequence<Double>) -> Int {
            let black = values.prefix { $0 < 0.02 }.count
            // The transition to the picture is blurred, so take away two more pixels.
            return black == 0 ? 0 : (black + 1) * Self.step
        }
        let found = CropMargins(
            left: edge(columns), top: edge(rows), right: edge(columns.reversed()), bottom: edge(rows.reversed()))
        return found == found.fitted(width: width, height: height) ? found : nil
    }
}
