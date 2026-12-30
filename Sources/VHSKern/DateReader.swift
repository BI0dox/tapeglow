import Foundation

/// A date that a camcorder wrote into the picture.
public struct FoundDate: Equatable, Hashable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int
    /// Where in the recording it shows up first, in seconds.
    public var time: Double

    public init(year: Int, month: Int, day: Int, time: Double) {
        self.year = year
        self.month = month
        self.day = day
        self.time = time
    }
}

/// Understands the ways camcorders write a date, such as "3. 7.1994", "7/3/94" or "JUL 3 1994".
enum DateReader {
    enum Order { case dayFirst, monthFirst, unknown }

    /// Two numbers whose meaning depends on the country the camcorder is from.
    struct Reading: Hashable {
        var year: Int
        var first: Int
        var second: Int
        var order: Order
    }

    /// Camcorders for VHS came up in the late seventies and were gone thirty years later.
    static let years = 1976...2012

    private static let months: [(name: String, number: Int)] = [
        ("JAN(?:UARY|UAR)?", 1), ("FEB(?:RUARY|RUAR)?", 2), ("MAR(?:CH)?|MÄRZ?|MRZ", 3), ("APR(?:IL)?", 4),
        ("MAY|MAI", 5), ("JUN[EI]?", 6), ("JUL[YI]?", 7), ("AUG(?:UST)?", 8), ("SEPT?(?:EMBER)?", 9),
        ("O[CK]T(?:OBER)?", 10), ("NOV(?:EMBER)?", 11), ("DE[CZ](?:EMBER)?", 12),
    ]

    // Text recognition mixes up 0 and O as well as 1, I and L in the coarse letters of a camcorder.
    private static let number = "([0-9OIL]{1,2})"
    private static let longYear = "([12I][0-9OIL]{3})"
    private static let anyYear = "([12I][0-9OIL]{3}|'?[0-9OIL]{2})"
    private static let start = "(?<![0-9A-ZÄÖÜ:.,/-])"
    private static let end = "(?![0-9A-ZÄÖÜ:])"

    private static let numeric = expression("\(start)\(number) {0,2}([./-]) {0,2}\(number) {0,2}\\2 {0,2}\(anyYear)\(end)")
    private static let spaced = expression("\(start)\(number) {1,2}\(number) {1,2}\(longYear)\(end)")
    private static let yearFirst = expression("\(start)([12I][0-9OIL]{3}|'[0-9OIL]{2})[ ./-]{1,3}\(number)[ ./-]{1,3}\(number)\(end)")
    private static let named = months.map { month in
        (number: month.number,
         monthFirst: expression("\(start)(?:\(month.name))[ .,/-]{0,3}\(number)[ .,/-]{1,3}\(anyYear)\(end)"),
         dayFirst: expression("\(start)\(number)[ .,/-]{0,3}(?:\(month.name))[ .,/-]{0,3}\(anyYear)\(end)"))
    }

    private static func expression(_ pattern: String) -> NSRegularExpression {
        // The patterns are fixed, and the tests use each of them.
        try! NSRegularExpression(pattern: pattern)
    }

    static func readings(in line: String) -> [Reading] {
        let text = line.uppercased().replacingOccurrences(of: "[’‘`´]", with: "'", options: .regularExpression)
        var result: [Reading] = []
        func add(year: String, first: String, second: String, order: Order) {
            guard let year = Self.year(year), let first = value(first), let second = value(second) else { return }
            var reading = Reading(year: year, first: first, second: second, order: order)
            if order == .unknown {
                // Only one of the two can be a month if the other is above twelve.
                if first > 12 { reading.order = .dayFirst } else if second > 12 { reading.order = .monthFirst }
            }
            if !dates(reading, order: .unknown).isEmpty, !result.contains(reading) { result.append(reading) }
        }
        for match in matches(numeric, text) {
            add(year: match[4], first: match[1], second: match[3], order: match[2] == "." && (value(match[3]) ?? 0) <= 12 ? .dayFirst : .unknown)
        }
        for match in matches(spaced, text) { add(year: match[3], first: match[1], second: match[2], order: .unknown) }
        for match in matches(yearFirst, text) { add(year: match[1], first: match[2], second: match[3], order: .monthFirst) }
        for month in named {
            for match in matches(month.monthFirst, text) {
                add(year: match[2], first: "\(month.number)", second: match[1], order: .monthFirst)
            }
            for match in matches(month.dayFirst, text) {
                add(year: match[2], first: match[1], second: "\(month.number)", order: .dayFirst)
            }
        }
        return result
    }

    /// The most frequent dates of a recording, in the order in which they appear.
    static func summary(_ found: [(reading: Reading, time: Double)], limit: Int = 3) -> [FoundDate] {
        // One date like 7/14/94 shows how this camcorder writes all the others.
        let known = Set(found.map(\.reading.order)).subtracting([.unknown])
        let order = known.count == 1 ? known.first! : .unknown
        var tally: [[Int]: (date: FoundDate, count: Int)] = [:]
        for (reading, time) in found {
            for parts in dates(reading, order: order) {
                var entry = tally[parts] ?? (FoundDate(year: parts[0], month: parts[1], day: parts[2], time: time), 0)
                entry.count += 1
                entry.date.time = min(entry.date.time, time)
                tally[parts] = entry
            }
        }
        // A date seen only once next to others seen several times is most likely misread.
        let isCertain = tally.values.contains { $0.count > 1 }
        return tally.values
            .filter { !isCertain || $0.count > 1 }
            .sorted { ($1.count, $0.date.time, $0.date.month) < ($0.count, $1.date.time, $1.date.month) }
            .prefix(limit).map(\.date)
            .sorted { ($0.time, $0.month) < ($1.time, $1.month) }
    }

    /// Year, month and day; two results if both ways of reading make sense.
    private static func dates(_ reading: Reading, order: Order) -> [[Int]] {
        let order = reading.order == .unknown ? order : reading.order
        var result: [[Int]] = []
        if order != .monthFirst { result.append([reading.year, reading.second, reading.first]) }
        if order != .dayFirst, order == .monthFirst || reading.first != reading.second {
            result.append([reading.year, reading.first, reading.second])
        }
        let calendar = Calendar(identifier: .gregorian)
        return result.filter { DateComponents(year: $0[0], month: $0[1], day: $0[2]).isValidDate(in: calendar) }
    }

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> [[String]] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }

    private static func value(_ text: String) -> Int? {
        // Without any real digit it is a word.
        guard text.contains(where: { ("0"..."9").contains($0) }) else { return nil }
        return Int(text.replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "[IL]", with: "1", options: .regularExpression))
    }

    private static func year(_ text: String) -> Int? {
        guard let value = value(text.replacingOccurrences(of: "'", with: "")) else { return nil }
        let year = value >= 100 ? value : value >= years.lowerBound - 1900 ? 1900 + value : 2000 + value
        return years.contains(year) ? year : nil
    }
}
