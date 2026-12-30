import Foundation

public enum FileNaming {
    /// Macht aus einem Kassettentitel einen gültigen Dateinamen ohne Endung.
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
        // Dateinamen dürfen auf APFS 255 Bytes lang sein; Platz für Zähler und Endung lassen.
        while name.utf8.count > 200 { name.removeLast() }
        return name
    }

    /// Freier Name für ein neues Video. Meidet auch Namen gelöschter Videos, zu denen es noch
    /// Archivangaben gibt; sonst bekäme das neue Video fremde Angaben.
    public static func freeVideoURL(in folder: URL, baseName: String) -> URL {
        let archive = ArchiveStore(folder: folder)
        return freeURL(in: folder, baseName: baseName) {
            FileManager.default.fileExists(atPath: $0.path) || archive.hasEntry(for: $0)
        }
    }

    /// Liefert eine Adresse im Ordner, die noch keine Datei belegt.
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
