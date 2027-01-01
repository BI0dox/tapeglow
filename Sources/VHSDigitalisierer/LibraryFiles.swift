import AVFoundation
import CryptoKit
import VHSKern
import WebKit

/// Hands the files of the library to its page: the page itself from the app, and videos and pictures of the recordings.
/// Nothing leaves the Mac, and no other program can read along, unlike with a local server.
@MainActor
final class LibraryFiles: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "tapeglow"
    static let start = URL(string: "\(scheme)://library/index.html")!
    /// In tests, the page lies in the source code instead of the app.
    static let folder: URL = {
        if let url = Bundle.main.url(forResource: "Library", withExtension: nil) { return url }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../App/Library", isDirectory: true).standardizedFileURL
    }()

    private var recordings: [String: Recording] = [:]
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// Largest number of bytes that a single request has received. For tests.
    private(set) var mostBytes = 0
    private(set) var allBytes = 0

    func update(_ recordings: [Recording]) {
        self.recordings = Dictionary(recordings.map { ($0.url.lastPathComponent, $0) }) { first, _ in first }
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        running[ObjectIdentifier(task)] = Task {
            do { try await answer(task) } catch {
                if isRunning(task) { task.didFailWithError(error) }
            }
            // A stopped request may already have made room for a new one with the same identity.
            if !Task.isCancelled { running[ObjectIdentifier(task)] = nil }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    /// WebKit raises an exception if a stopped request still gets an answer.
    private func isRunning(_ task: WKURLSchemeTask) -> Bool { !Task.isCancelled && running[ObjectIdentifier(task)] != nil }

    private func answer(_ task: WKURLSchemeTask) async throws {
        guard let url = task.request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        let path = parts.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let kind = path.first else { throw URLError(.fileDoesNotExist) }
        if path.count == 2, let recording = recordings[path[1]] {
            let store = ArchiveStore(folder: recording.url.deletingLastPathComponent())
            switch kind {
            case "video": return try await stream(recording.url, to: task)
            case "photo": return send(try Data(contentsOf: store.coverURL(recording.url)), "image/jpeg", to: task)
            case "design": return send(try Data(contentsOf: store.designURL(recording.url)), "application/json", to: task)
            case "still":
                let share = parts.queryItems?.first { $0.name == "at" }?.value.flatMap(Double.init) ?? 0.3
                let image = try await Self.still(of: recording, at: min(1, max(0, share)))
                return send(image, "image/jpeg", to: task)
            default: break
            }
        }
        guard !path.contains(".."), let type = Self.types[(path.last! as NSString).pathExtension] else { throw URLError(.fileDoesNotExist) }
        let file = path.reduce(Self.folder) { $0.appendingPathComponent($1) }
        send(try Data(contentsOf: file), type, to: task)
    }

    private static let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "woff2": "font/woff2"]

    private func send(_ data: Data, _ type: String, to task: WKURLSchemeTask) {
        guard isRunning(task), let url = task.request.url else { return }
        let headers = ["Content-Type": type, "Content-Length": "\(data.count)", "Cache-Control": "no-store"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }

    // MARK: Videos

    /// The part of a file that a request asks for, as in "bytes=100-199", "bytes=100-" or "bytes=-100".
    nonisolated static func range(_ header: String?, size: Int) -> Range<Int>? {
        guard let header else { return 0..<size }
        guard header.hasPrefix("bytes="), !header.contains(",") else { return nil }
        let ends = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard ends.count == 2 else { return nil }
        switch (ends[0], ends[1]) {
        case (let from?, let to?): return from <= to && from < size ? from..<min(size, to + 1) : nil
        case (let from?, nil): return from < size ? from..<size : nil
        case (nil, let count?): return count > 0 ? max(0, size - count)..<size : nil
        case (nil, nil): return nil
        }
    }

    private func stream(_ file: URL, to task: WKURLSchemeTask) async throws {
        guard let url = task.request.url else { return }
        if !isRunning(task) {
            fputs("TRACE stream begins after stop\n", stderr)
            if ProcessInfo.processInfo.environment["FIXED"] != nil { return }
        }
        let reader = try Reader(file)
        let header = task.request.value(forHTTPHeaderField: "Range")
        guard let range = Self.range(header, size: reader.size) else {
            task.didReceive(HTTPURLResponse(
                url: url, statusCode: 416, httpVersion: "HTTP/1.1", headerFields: ["Content-Range": "bytes */\(reader.size)"])!)
            return task.didFinish()
        }
        var headers = [
            "Content-Type": file.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4",
            "Content-Length": "\(range.count)", "Accept-Ranges": "bytes", "Cache-Control": "no-store",
        ]
        if header != nil { headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(reader.size)" }
        task.didReceive(HTTPURLResponse(url: url, statusCode: header == nil ? 200 : 206, httpVersion: "HTTP/1.1", headerFields: headers)!)
        var position = range.lowerBound
        while position < range.upperBound {
            let data = try await reader.read(at: position, count: min(1 << 19, range.upperBound - position))
            guard isRunning(task) else { return }
            guard !data.isEmpty else { throw URLError(.cannotDecodeRawData) }
            task.didReceive(data)
            position += data.count
            allBytes += data.count
            mostBytes = max(mostBytes, position - range.lowerBound)
            // A tape has gigabytes. Slower than the disk, but much faster than any film, so WebKit can say when it has enough.
            if position - range.lowerBound > 8 << 20 {
                try? await Task.sleep(for: .milliseconds(10))
                guard isRunning(task) else { return }
            }
        }
        task.didFinish()
    }

    /// Reads away from the main thread, so a slow disk never stops the app.
    private actor Reader {
        nonisolated let size: Int
        private let handle: FileHandle

        init(_ file: URL) throws {
            handle = try FileHandle(forReadingFrom: file)
            size = Int(try handle.seekToEnd())
        }

        deinit { try? handle.close() }

        func read(at position: Int, count: Int) throws -> Data {
            try handle.seek(toOffset: UInt64(position))
            return try handle.read(upToCount: count) ?? Data()
        }
    }

    // MARK: Stills

    /// A picture from the recording for its cover. They are kept, because finding them takes a moment.
    nonisolated private static func still(of recording: Recording, at share: Double) async throws -> Data {
        let name = "\(recording.url.path)|\(recording.date.timeIntervalSince1970)|\(recording.size)|\(share)"
        let key = SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "Tapeglow")/Stills", isDirectory: true)
        let file = folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: file) { return data }
        let asset = AVURLAsset(url: recording.url)
        let duration = try await asset.load(.duration).seconds
        guard let image = await PreviewScenes.still(of: asset, duration: duration, near: share, size: CGSize(width: 768, height: 768)),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
            throw URLError(.cannotDecodeContentData)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }
}
