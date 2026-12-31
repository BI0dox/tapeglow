import Darwin
import Foundation

/// Moves videos with their details to another folder on the same disk.
/// Every step only gives a file a new place. Nothing is copied, replaced or deleted, and running it again finishes what was interrupted.
public enum FolderMove {
    public struct Result: Sendable {
        /// New places of the videos, including those of an interrupted move.
        public var moved: [URL: URL] = [:]
        /// Videos that stayed where they were.
        public var failed: [URL] = []
    }

    /// - Parameter names: File names of the videos. Everything else in the folder stays, except for the details of videos that no longer exist.
    public static func move(_ names: [String], from old: URL, to new: URL) throws -> Result {
        let files = FileManager.default
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        let archive = ArchiveStore.folder(in: old), newArchive = ArchiveStore.folder(in: new)
        let hasArchive = files.fileExists(atPath: archive.path)
        if hasArchive { try files.createDirectory(at: newArchive, withIntermediateDirectories: true) }

        var result = Result()
        for name in names {
            let video = old.appendingPathComponent(name), target = new.appendingPathComponent(name)
            // Moved the last time, or deleted since then.
            guard files.fileExists(atPath: video.path) else {
                // The backup still has to learn about the new place.
                if files.fileExists(atPath: target.path) { result.moved[video] = target }
                continue
            }
            var done: [(from: URL, to: URL)] = []
            do {
                guard !files.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
                // The details go first: a video without them would look as if they were lost.
                for detail in ArchiveStore.details(of: name) {
                    let from = archive.appendingPathComponent(detail), to = newArchive.appendingPathComponent(detail)
                    guard files.fileExists(atPath: from.path) else { continue }
                    try rename(from, to)
                    done.append((from, to))
                }
                try rename(video, target)
                result.moved[video] = target
            } catch {
                for step in done.reversed() { try? rename(step.to, step.from) }
                result.failed.append(video)
            }
        }
        if hasArchive { moveRest(of: archive, to: newArchive, besides: old) }
        return result
    }

    /// The shelves, and details of videos that are gone. Details of videos that stay here stay as well.
    private static func moveRest(of archive: URL, to target: URL, besides old: URL) {
        let files = FileManager.default
        let staying = (try? files.contentsOfDirectory(atPath: old.path)) ?? []
        for name in (try? files.contentsOfDirectory(atPath: archive.path)) ?? [] where name != ".DS_Store" {
            let belongs = staying.contains { ArchiveStore.details(of: $0).contains(name) || name.hasPrefix("\($0) (unlesbar)") }
            if !belongs { try? rename(archive.appendingPathComponent(name), target.appendingPathComponent(name)) }
        }
        let rest = (try? files.contentsOfDirectory(atPath: archive.path)) ?? [""]
        guard rest.allSatisfy({ $0 == ".DS_Store" }) else { return }
        unlink(archive.appendingPathComponent(".DS_Store").path)
        // Fails if anything else is left in it.
        rmdir(archive.path)
    }

    /// Unlike `FileManager`, this never falls back to copying and deleting, and never replaces a file.
    private static func rename(_ from: URL, _ to: URL) throws {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return }
        guard errno == ENOTSUP else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard !FileManager.default.fileExists(atPath: to.path) else { throw CocoaError(.fileWriteFileExists) }
        guard Darwin.rename(from.path, to.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
