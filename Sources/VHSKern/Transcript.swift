import Foundation

/// What is said in a recording, and when. It is kept next to the other details of the video.
public struct Transcript: Codable, Equatable, Sendable {
    public struct Phrase: Codable, Equatable, Sendable {
        /// Seconds from the start of the recording.
        public var time: Double
        public var text: String

        public init(time: Double, text: String) {
            self.time = time
            self.text = text
        }
    }

    /// Identifier of the language, such as “de_DE”.
    public var language: String
    /// Size of the video in bytes. Under the same name there may be a different video by now.
    public var size: Int64
    /// Sorted by time.
    public var phrases: [Phrase]

    public init(language: String, size: Int64, phrases: [Phrase]) {
        self.language = language
        self.size = size
        self.phrases = phrases
    }

    /// Joins single words to phrases that are short enough for a list. A phrase ends with a sentence, or with a pause.
    static func phrases(of words: [Phrase]) -> [Phrase] {
        var result: [Phrase] = []
        var last: Double?
        for word in words.sorted(by: { $0.time < $1.time }) {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let current = result.last, let last, word.time - last < 2, current.text.count + text.count < 90,
               !current.text.hasSuffix("."), !current.text.hasSuffix("?"), !current.text.hasSuffix("!") {
                // Punctuation can arrive as a piece of its own.
                let isMark = text.allSatisfy(\.isPunctuation)
                result[result.count - 1].text += (isMark ? "" : " ") + text
            } else {
                result.append(Phrase(time: word.time, text: text))
            }
            last = word.time
        }
        return result
    }

    /// What is said in a copy that joins several parts of the recording.
    public func moved(into parts: [ClosedRange<Double>], size: Int64) -> Transcript {
        var result: [Phrase] = []
        var offset = 0.0
        for part in parts {
            for phrase in phrases where phrase.time >= part.lowerBound && phrase.time < part.upperBound {
                result.append(Phrase(time: offset + phrase.time - part.lowerBound, text: phrase.text))
            }
            offset += part.upperBound - part.lowerBound
        }
        return Transcript(language: language, size: size, phrases: result)
    }
}

/// A transcript that is prepared for searching while someone types.
public struct SpokenText: Sendable {
    public let transcript: Transcript
    private let folded: [String]
    private let all: String

    public init(_ transcript: Transcript) {
        self.transcript = transcript
        folded = transcript.phrases.map { Self.fold($0.text) }
        all = folded.joined(separator: " ")
    }

    /// Phrases with all the search words, which may also be spread over two phrases in a row.
    /// Upper and lower case and accents do not matter.
    public func find(_ search: String) -> [Transcript.Phrase] {
        let words = Self.fold(search).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, words.allSatisfy({ all.contains($0) }) else { return [] }
        func has(_ text: String) -> Bool { words.allSatisfy { text.contains($0) } }
        var result: [Transcript.Phrase] = []
        for index in folded.indices {
            if has(folded[index]) {
                result.append(transcript.phrases[index])
            } else if index + 1 < folded.count, !has(folded[index + 1]), has(folded[index] + " " + folded[index + 1]) {
                let (first, second) = (transcript.phrases[index], transcript.phrases[index + 1])
                result.append(Transcript.Phrase(time: first.time, text: "\(first.text) \(second.text)"))
            }
        }
        return result
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
