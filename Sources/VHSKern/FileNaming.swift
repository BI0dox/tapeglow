import Foundation

public enum FileNaming {
    /// Turns the title of a tape into a valid file name without extension.
    public static func baseName(title: String, date: Date, timeZone: TimeZone = .current) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        var name = title.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd HH.mm"
            return "VHS \(formatter.string(from: date))"
        }
        // File names on APFS can be 255 bytes long; leave room for counter and extension.
        while name.utf8.count > 200 { name.removeLast() }
        return name
    }

    /// A free name for a new video. Also avoids names of deleted videos that still have
    /// details in the archive; the new video would otherwise get the details of another one.
    public static func freeVideoURL(in folder: URL, baseName: String) -> URL {
        let archive = ArchiveStore(folder: folder)
        return freeURL(in: folder, baseName: baseName) {
            FileManager.default.fileExists(atPath: $0.path) || archive.hasEntry(for: $0)
        }
    }

    /// Returns a URL in the folder that no file uses yet.
    public static func freeURL(
        in folder: URL, baseName: String, fileExtension: String = "mp4",
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        var url = folder.appendingPathComponent("\(baseName).\(fileExtension)")
        var number = 2
        while exists(url) {
            url = folder.appendingPathComponent("\(baseName) (\(number)).\(fileExtension)")
            number += 1
        }
        return url
    }
}
