import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Keeps details and sleeve photos in the folder "VHS-Archiv" next to the videos.
/// That way they are kept when the whole folder is moved or backed up.
public struct ArchiveStore: Sendable {
    private let folder: URL

    /// - Parameter folder: Folder with the video files.
    public init(folder: URL) { self.folder = Self.folder(in: folder) }

    public static func folder(in videos: URL) -> URL { videos.appendingPathComponent("VHS-Archiv", isDirectory: true) }

    /// Names of the files that can belong to a video.
    static func details(of name: String) -> [String] { [".json", ".jpg", ".cover", ".speech"].map { name + $0 } }

    private func infoURL(_ video: URL) -> URL { folder.appendingPathComponent(video.lastPathComponent + ".json") }
    public func coverURL(_ video: URL) -> URL { folder.appendingPathComponent(video.lastPathComponent + ".jpg") }
    /// A cover that was designed for the tape in the library, with all its pictures.
    public func designURL(_ video: URL) -> URL { folder.appendingPathComponent(video.lastPathComponent + ".cover") }
    /// What is said in the video.
    private func speechURL(_ video: URL) -> URL { folder.appendingPathComponent(video.lastPathComponent + ".speech") }
    private func detailURLs(_ video: URL) -> [URL] { Self.details(of: video.lastPathComponent).map(folder.appendingPathComponent) }
    private var shelvesURL: URL { folder.appendingPathComponent("library.shelves") }

    /// Whether there are details or a photo for this file name, even if the video itself is missing.
    public func hasEntry(for video: URL) -> Bool {
        detailURLs(video).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func info(for video: URL) -> RecordingInfo? {
        guard let data = try? Data(contentsOf: infoURL(video)) else { return nil }
        return try? JSONDecoder().decode(RecordingInfo.self, from: data)
    }

    public func save(_ info: RecordingInfo, for video: URL) throws {
        let url = infoURL(video)
        try createFolder()
        if FileManager.default.fileExists(atPath: url.path), self.info(for: video) == nil {
            // Do not overwrite an unreadable file, it may still be possible to rescue it.
            let aside = FileNaming.freeURL(
                in: folder, baseName: video.lastPathComponent + " (unlesbar)", fileExtension: "json")
            try FileManager.default.moveItem(at: url, to: aside)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(info).write(to: url, options: .atomic)
    }

    /// Saves a smaller copy of the photo as JPEG.
    public func setCover(from image: URL, for video: URL) throws {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(image as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(target, small, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
        try createFolder()
        try (data as Data).write(to: coverURL(video), options: .atomic)
    }

    public func removeCover(for video: URL) throws {
        let url = coverURL(video)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    /// Moves a video with its details, photo and cover to the Trash.
    public func trash(_ video: URL) throws {
        // If this fails, for example on a disk without a Trash, everything stays together.
        try FileManager.default.trashItem(at: video, resultingItemURL: nil)
        for file in detailURLs(video) where FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.trashItem(at: file, resultingItemURL: nil)
        }
    }

    /// Copies details and photo unchanged to the folder of a backup copy.
    func mirror(_ video: URL, to copy: URL) throws {
        let target = ArchiveStore(folder: copy.deletingLastPathComponent())
        for (from, to) in zip(detailURLs(video), target.detailURLs(copy)) {
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            let data = try Data(contentsOf: from)
            guard data != (try? Data(contentsOf: to)) else { continue }
            try target.createFolder()
            try data.write(to: to, options: .atomic)
        }
    }

    /// Copies details and photo to a newly created copy.
    /// - Parameter parts: What the copy contains of the original; the chapters move along.
    public func copy(from video: URL, to copy: URL, titleSuffix: String, parts: [ClosedRange<Double>]? = nil) throws {
        if var info = info(for: video) {
            if !info.title.isEmpty { info.title += " – \(titleSuffix)" }
            if let parts { info.chapters = info.chapters.map { Chapter.moved($0, into: parts) } }
            // Both belong to the original and are already part of the copy.
            info.cuts = nil
            info.adjustments = nil
            try save(info, for: copy)
        }
        let cover = coverURL(video)
        if FileManager.default.fileExists(atPath: cover.path) {
            try Data(contentsOf: cover).write(to: coverURL(copy), options: .atomic)
        }
        let design = designURL(video)
        if FileManager.default.fileExists(atPath: design.path) {
            try Data(contentsOf: design).write(to: designURL(copy), options: .atomic)
        }
        if let parts, let transcript = transcript(for: video) {
            try save(transcript.moved(into: parts, size: Self.size(of: copy)), for: copy)
        }
    }

    // MARK: Speech

    /// nil if nobody has listened to this video yet.
    public func transcript(for video: URL) -> Transcript? {
        guard let data = try? Data(contentsOf: speechURL(video)),
              let transcript = try? JSONDecoder().decode(Transcript.self, from: data) else { return nil }
        return transcript.size == Self.size(of: video) ? transcript : nil
    }

    public func save(_ transcript: Transcript, for video: URL) throws {
        try createFolder()
        try JSONEncoder().encode(transcript).write(to: speechURL(video), options: .atomic)
    }

    /// Changes whenever there is a new transcript. nil without one.
    public func transcriptDate(for video: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: speechURL(video).path))?[.modificationDate] as? Date
    }

    static func size(of file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Library

    /// Saves the design of a cover as JSON, or removes it.
    public func setDesign(_ design: Data?, for video: URL) throws {
        let url = designURL(video)
        if let design {
            try createFolder()
            try design.write(to: url, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    /// The shelves and the places of all tapes as JSON.
    public func shelves() -> Data? { try? Data(contentsOf: shelvesURL) }

    public func saveShelves(_ shelves: Data) throws {
        try createFolder()
        if let old = self.shelves(), (try? JSONSerialization.jsonObject(with: old)) == nil {
            // Keep a file that can't be read, perhaps it can still be rescued.
            let aside = FileNaming.freeURL(in: folder, baseName: "library (unlesbar)", fileExtension: "shelves")
            try FileManager.default.moveItem(at: shelvesURL, to: aside)
        }
        try shelves.write(to: shelvesURL, options: .atomic)
    }

    private func createFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}
