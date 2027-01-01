import CryptoKit
import Foundation

/// Keeps second copies of recordings in another folder. Only reads the originals, and never replaces a video.
public struct BackupStore: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case noSpace
        case fileTooLarge
        case damaged

        public var errorDescription: String? {
            switch self {
            case .noSpace: String(localized: "There is not enough free space on the backup disk.")
            case .fileTooLarge: String(localized: "The backup disk can’t hold files this large. It is probably formatted as FAT32. Choose a disk formatted as APFS or exFAT.")
            case .damaged: String(localized: "The copy did not match the original and was removed. The backup disk may be faulty.")
            }
        }
    }

    private static let chunk = 8 << 20
    private let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// Copies the video with its details and photo, unless the same video is already there.
    /// The copy is read back and compared, and only then gets its real name.
    /// - Parameter sharesSpace: Lets both files use the same place on the disk until one of them is changed. That takes no time
    ///   and no space, but it is no protection against a faulty disk, so a backup should not use it.
    /// - Parameter isPaused: While this is true, the copy waits, for example during a recording.
    @discardableResult
    public func backUp(
        _ video: URL, sharesSpace: Bool = false, isPaused: @Sendable () -> Bool = { false }, progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let copy = FileNaming.freeURL(
            in: folder, baseName: video.deletingPathExtension().lastPathComponent, fileExtension: video.pathExtension
        ) {
            FileManager.default.fileExists(atPath: $0.path) && !Self.isSame(video, $0)
        }
        if !FileManager.default.fileExists(atPath: copy.path), try !(sharesSpace && clone(video, to: copy)) {
            try await write(video, to: copy, isPaused: isPaused, progress: progress)
        }
        try ArchiveStore(folder: video.deletingLastPathComponent()).mirror(video, to: copy)
        return copy
    }

    /// Finds the copy of a video that `backUp` has made, by its name and its content. Reads only the beginning and the end.
    public func copy(of video: URL) -> URL? {
        let base = video.deletingPathExtension().lastPathComponent, type = video.pathExtension
        let original = video.resolvingSymlinksInPath().path
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        // “Beach.mp4”, or “Beach (2).mp4” if there was another video with the same name.
        let numbered = names.filter { name in
            guard name.hasPrefix("\(base) ("), name.hasSuffix(").\(type)") else { return false }
            return Int(name.dropFirst(base.count + 2).dropLast(type.count + 2)) != nil
        }
        return (["\(base).\(type)"] + numbered.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
            .map { folder.appendingPathComponent($0) }
            .first {
                FileManager.default.fileExists(atPath: $0.path) && $0.resolvingSymlinksInPath().path != original
                    && Self.isSame(video, $0)
            }
    }

    /// Works within one APFS disk. Returns false if the video has to be copied instead.
    private func clone(_ video: URL, to copy: URL) throws -> Bool {
        let part = part(of: copy)
        try? FileManager.default.removeItem(at: part)
        guard clonefile(video.path, part.path, 0) == 0 else { return false }
        do {
            // A file that is locked in the Finder could not be renamed.
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: part.path)
            try FileManager.default.moveItem(at: part, to: copy)
            return true
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
    }

    /// The leading dot hides the unfinished file, here and in the list of recordings.
    private func part(of copy: URL) -> URL { folder.appendingPathComponent(".\(copy.lastPathComponent).part") }

    private func write(
        _ video: URL, to copy: URL, isPaused: @Sendable () -> Bool, progress: @Sendable (Double) -> Void
    ) async throws {
        let size = try Self.size(video)
        // A new URL, because URL objects cache what they have read.
        let disk = try URL(fileURLWithPath: folder.path, isDirectory: true)
            .resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeMaximumFileSizeKey])
        if let limit = disk.volumeMaximumFileSize, limit > 0, size > limit { throw Failure.fileTooLarge }
        if let free = disk.volumeAvailableCapacity, size + 50_000_000 > free { throw Failure.noSpace }

        let part = part(of: copy)
        try? FileManager.default.removeItem(at: part)
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteNoPermission) }
        do {
            let total = Double(max(1, size)) * 2
            let output = try FileHandle(forWritingTo: part)
            defer { try? output.close() }
            let original = try await Self.read(video, isPaused: isPaused) { data, done in
                try output.write(contentsOf: data)
                progress(Double(done) / total)
            }
            try output.synchronize()
            let written = try await Self.read(part, isPaused: isPaused) { _, done in progress((Double(size) + Double(done)) / total) }
            guard written == original else { throw Failure.damaged }
            // Unlike `replaceItem`, this fails if a file with this name has appeared in the meantime.
            try FileManager.default.moveItem(at: part, to: copy)
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
        let date = try? FileManager.default.attributesOfItem(atPath: video.path)[.modificationDate]
        if let date { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: copy.path) }
    }

    /// Reads the whole file and returns its checksum.
    private static func read(
        _ url: URL, isPaused: @Sendable () -> Bool, each: (Data, Int) throws -> Void
    ) async throws -> SHA256.Digest {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        // Read from the disk itself, otherwise the comparison would only see the copy in memory.
        _ = fcntl(input.fileDescriptor, F_NOCACHE, 1)
        var hash = SHA256()
        var done = 0
        while true {
            while isPaused() { try await Task.sleep(for: .milliseconds(200)) }
            try Task.checkCancellation()
            let count = try autoreleasepool { () -> Int in
                guard let data = try input.read(upToCount: chunk), !data.isEmpty else { return 0 }
                hash.update(data: data)
                done += data.count
                try each(data, done)
                return data.count
            }
            if count == 0 { return hash.finalize() }
        }
    }

    /// Compares size, beginning and end. Two different recordings never agree in all three.
    static func isSame(_ a: URL, _ b: URL) -> Bool {
        guard let size = try? size(a), size == (try? Self.size(b)) else { return false }
        func ends(_ url: URL) -> [Data?]? {
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            let count = 1 << 20
            guard let head = try? file.read(upToCount: count),
                  (try? file.seek(toOffset: UInt64(max(0, size - count)))) != nil else { return nil }
            return [head, try? file.read(upToCount: count)]
        }
        guard let first = ends(a) else { return size == 0 }
        return first == ends(b)
    }

    private static func size(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
    }
}
