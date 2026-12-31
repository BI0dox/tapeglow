import Foundation

/// A place in a recording to jump to. The recording itself is not touched.
public struct Chapter: Codable, Equatable, Sendable {
    /// Seconds from the start of the recording.
    public var time: Double
    /// Empty until someone enters a name.
    public var title: String

    public init(time: Double, title: String = "") {
        self.time = time
        self.title = title
    }

    /// Chapters of a copy that only contains `range` of the recording.
    public static func moved(_ chapters: [Chapter], into range: ClosedRange<Double>) -> [Chapter] {
        moved(chapters, into: [range])
    }

    /// Chapters of a copy that joins several parts of the recording.
    public static func moved(_ chapters: [Chapter], into parts: [ClosedRange<Double>]) -> [Chapter] {
        var result: [Chapter] = []
        var last: Double?
        var offset = 0.0
        for part in parts {
            // A chapter that was already running before the cut simply goes on.
            if let running = chapters.last(where: { $0.time <= part.lowerBound }), running.time != last {
                result.append(Chapter(time: offset, title: running.title))
                last = running.time
            }
            for chapter in chapters where chapter.time > part.lowerBound && chapter.time < part.upperBound {
                result.append(Chapter(time: offset + chapter.time - part.lowerBound, title: chapter.title))
                last = chapter.time
            }
            offset += part.upperBound - part.lowerBound
        }
        return result
    }
}

/// Finds new scenes by comparing which colors the picture has before and after each moment.
/// Movement within a scene hardly changes the colors, a new scene usually does.
struct SceneFinder {
    struct Sample {
        var time: Double
        /// Share of dark to bright values for red, green and blue, see `profile`.
        var colors: [Float]
    }

    struct Cut: Equatable {
        /// The new scene starts between these two moments.
        var before: Double
        var after: Double
        var score: Float
    }

    static let binsPerChannel = 8
    /// How different two scenes have to be, see `distance`. In a film clip, movement within a scene stayed
    /// below 0.05. Not yet tuned with a real tape.
    static let threshold: Float = 0.08

    /// - Parameters:
    ///   - samples: Frames with content, sorted by time.
    ///   - fixed: Moments where a chapter starts anyway, such as the first picture after a blank part.
    static func cuts(samples: [Sample], fixed: [Double], duration: Double) -> [Cut] {
        guard samples.count > 1 else { return [] }
        var found: [Cut] = []
        for index in 1..<samples.count {
            let before = mean(samples[max(0, index - 3)..<index])
            let after = mean(samples[index..<min(samples.count, index + 3)])
            let score = distance(before, after)
            if score >= threshold {
                found.append(Cut(before: samples[index - 1].time, after: samples[index].time, score: score))
            }
        }
        // The clearest changes first. Long tapes get longer chapters, so that the list stays short.
        let spacing = max(20, duration / 40)
        var kept: [Cut] = []
        for cut in found.sorted(by: { $0.score > $1.score }) {
            let taken = fixed + kept.map(\.after)
            if taken.allSatisfy({ abs($0 - cut.after) >= spacing }) { kept.append(cut) }
        }
        return kept.sorted { $0.after < $1.after }
    }

    /// How far the brightness of each color has moved on average, from 0 to 1. A cloud in front of the sun
    /// moves everything a little and stays small; comparing the levels one by one would exaggerate it.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        var sum: Float = 0
        for channel in 0..<3 {
            var moved: Float = 0
            for bin in 0..<(binsPerChannel - 1) {
                moved += a[channel * binsPerChannel + bin] - b[channel * binsPerChannel + bin]
                sum += abs(moved)
            }
        }
        return sum / Float(3 * (binsPerChannel - 1))
    }

    private static func mean(_ samples: ArraySlice<Sample>) -> [Float] {
        var sum = [Float](repeating: 0, count: 3 * binsPerChannel)
        for sample in samples { for (index, value) in sample.colors.enumerated() { sum[index] += value } }
        return sum.map { $0 / Float(samples.count) }
    }

    /// Sorts the pixels (four bytes each, red first) into a few brightness levels per color.
    /// A value between two levels counts for both, so that small changes in light stay small.
    static func profile(rgba: [UInt8]) -> [Float] {
        var bins = [Float](repeating: 0, count: 3 * binsPerChannel)
        let count = rgba.count / 4
        guard count > 0 else { return bins }
        for pixel in 0..<count {
            for channel in 0..<3 {
                let place = Float(rgba[pixel * 4 + channel]) / 255 * Float(binsPerChannel - 1)
                let low = min(binsPerChannel - 2, Int(place))
                let share = place - Float(low)
                bins[channel * binsPerChannel + low] += 1 - share
                bins[channel * binsPerChannel + low + 1] += share
            }
        }
        return bins.map { $0 / Float(count) }
    }
}
