import Foundation

/// A part of a recording that is left out of new copies. The recording itself is not touched.
public struct Cut: Codable, Equatable, Sendable {
    /// Seconds from the start of the recording.
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    /// Shorter leftovers are only a frame or two and would flash up in the finished film.
    static let shortest = 0.1

    /// Sorted, within the recording, and without overlaps.
    public static func tidied(_ cuts: [Cut], duration: Double) -> [Cut] {
        var result: [Cut] = []
        for cut in cuts.sorted(by: { $0.start < $1.start }) {
            var start = max(0, cut.start)
            var end = min(duration, cut.end)
            if start < shortest { start = 0 }
            if duration - end < shortest { end = duration }
            guard end - start >= 0.01 else { continue }
            if let last = result.last, start - last.end < shortest {
                result[result.count - 1].end = max(last.end, end)
            } else {
                result.append(Cut(start: start, end: end))
            }
        }
        return result
    }

    /// What remains of the recording; empty if everything has been cut out.
    public static func kept(_ cuts: [Cut], duration: Double) -> [ClosedRange<Double>] {
        var result: [ClosedRange<Double>] = []
        var position = 0.0
        for cut in tidied(cuts, duration: duration) {
            if cut.start > position { result.append(position...cut.start) }
            position = cut.end
        }
        if position < duration { result.append(position...duration) }
        return result
    }

    /// What remains within `range`.
    public static func kept(_ cuts: [Cut], in range: ClosedRange<Double>, duration: Double) -> [ClosedRange<Double>] {
        kept(cuts, duration: duration)
            .filter { min($0.upperBound, range.upperBound) - max($0.lowerBound, range.lowerBound) >= shortest }
            .map { $0.clamped(to: range) }
    }

    public static func adding(_ range: ClosedRange<Double>, to cuts: [Cut], duration: Double) -> [Cut] {
        tidied(cuts + [Cut(start: range.lowerBound, end: range.upperBound)], duration: duration)
    }

    /// Brings `range` back into the film.
    public static func restoring(_ range: ClosedRange<Double>, in cuts: [Cut], duration: Double) -> [Cut] {
        let rest = cuts.flatMap { cut -> [Cut] in
            guard cut.start < range.upperBound, cut.end > range.lowerBound else { return [cut] }
            return [Cut(start: cut.start, end: range.lowerBound), Cut(start: range.upperBound, end: cut.end)]
                .filter { $0.end - $0.start >= shortest }
        }
        return tidied(rest, duration: duration)
    }
}
