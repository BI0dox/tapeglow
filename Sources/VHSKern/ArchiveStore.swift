import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Legt Angaben und Hüllenfotos im Ordner "VHS-Archiv" neben den Videos ab.
/// So bleiben sie erhalten, wenn der ganze Ordner umzieht oder gesichert wird.
public struct ArchiveStore: Sendable {
    private let folder: URL

    /// - Parameter folder: Ordner mit den Videodateien.
    public init(folder: URL) { self.folder = folder.appendingPathComponent("VHS-Archiv", isDirectory: true) }

    private func infoURL(_ video: URL) -> URL { folder.appendingPathComponent(video.lastPathComponent + ".json") }
    public func coverURL(_ video: URL) -> URL { folder.appendingPathComponent(video.lastPathComponent + ".jpg") }

    /// Ob zu diesem Dateinamen Angaben oder ein Foto liegen, auch wenn das Video selbst fehlt.
    public func hasEntry(for video: URL) -> Bool {
        [infoURL(video), coverURL(video)].contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func info(for video: URL) -> RecordingInfo? {
        guard let data = try? Data(contentsOf: infoURL(video)) else { return nil }
        return try? JSONDecoder().decode(RecordingInfo.self, from: data)
    }

    public func save(_ info: RecordingInfo, for video: URL) throws {
        let url = infoURL(video)
        try createFolder()
        if FileManager.default.fileExists(atPath: url.path), self.info(for: video) == nil {
            // Eine unlesbare Datei nicht überschreiben, vielleicht lässt sie sich noch retten.
            let aside = FileNaming.freeURL(
                in: folder, baseName: video.lastPathComponent + " (unlesbar)", fileExtension: "json")
            try FileManager.default.moveItem(at: url, to: aside)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(info).write(to: url, options: .atomic)
    }

    /// Speichert eine verkleinerte Kopie des Fotos als JPEG.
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

    /// Copies details and photo unchanged to the folder of a backup copy.
    func mirror(_ video: URL, to copy: URL) throws {
        let target = ArchiveStore(folder: copy.deletingLastPathComponent())
        for (from, to) in [(infoURL(video), target.infoURL(copy)), (coverURL(video), target.coverURL(copy))] {
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            let data = try Data(contentsOf: from)
            guard data != (try? Data(contentsOf: to)) else { continue }
            try target.createFolder()
            try data.write(to: to, options: .atomic)
        }
    }

    /// Überträgt Angaben und Foto auf eine neu erstellte Kopie.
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
    }

    private func createFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}
