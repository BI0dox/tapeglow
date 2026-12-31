import Foundation

/// Angaben zu einer Aufnahme, die von Hand eingetragen werden.
public struct RecordingInfo: Codable, Equatable, Sendable {
    public var title = ""
    public var year: Int?
    public var month: Int?
    public var day: Int?
    public var people = ""
    public var notes = ""
    /// nil until the app has looked for new scenes.
    public var chapters: [Chapter]?
    /// Parts that new copies leave out.
    public var cuts: [Cut]?
    /// Corrections of the picture that new copies get.
    public var adjustments: PictureAdjustments?

    public init(
        title: String = "", year: Int? = nil, month: Int? = nil, day: Int? = nil, people: String = "", notes: String = "",
        chapters: [Chapter]? = nil
    ) {
        self.title = title
        self.year = year
        self.month = month
        self.day = day
        self.people = people
        self.notes = notes
        self.chapters = chapters
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        year = try values.decodeIfPresent(Int.self, forKey: .year)
        month = try values.decodeIfPresent(Int.self, forKey: .month)
        day = try values.decodeIfPresent(Int.self, forKey: .day)
        people = try values.decodeIfPresent(String.self, forKey: .people) ?? ""
        notes = try values.decodeIfPresent(String.self, forKey: .notes) ?? ""
        chapters = try values.decodeIfPresent([Chapter].self, forKey: .chapters)
        cuts = try values.decodeIfPresent([Cut].self, forKey: .cuts)
        adjustments = try values.decodeIfPresent(PictureAdjustments.self, forKey: .adjustments)
    }

    /// Aufnahmedatum um 12 Uhr. Ohne Monat oder Tag gilt jeweils der erste; ohne Jahr gibt es kein Datum.
    public func date(calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        guard let year, (1900...2100).contains(year) else { return nil }
        let exact = DateComponents(year: year, month: month ?? 1, day: month == nil ? 1 : day ?? 1, hour: 12)
        if exact.isValidDate(in: calendar) { return calendar.date(from: exact) }
        // Etwa der 31. Februar: dann zählt nur der Monat.
        return calendar.date(from: DateComponents(year: year, month: month ?? 1, day: 1, hour: 12))
    }

    /// Alle Suchwörter müssen irgendwo vorkommen; Groß- und Kleinschreibung und Akzente sind egal.
    public func matches(_ search: String, fileName: String) -> Bool {
        let text = ([title, year.map(String.init) ?? "", people, notes, fileName] + (chapters ?? []).map(\.title)).joined(separator: " ")
        return search.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
