import AVFoundation
import VHSKern
import WebKit
import XCTest
@testable import VHSDigitalisierer

/// Runs the library with a real film in a real window.
@MainActor
final class ShelfTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)", isDirectory: true)
    private var defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
    private var window: NSWindow?
    private weak var shown: AppModel?

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window?.close()
        try FileManager.default.removeItem(at: folder)
    }

    private func still(_ red: CGFloat, _ green: CGFloat) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // Without a pattern, it would count as an empty picture.
        for column in 0..<16 {
            context.setFillColor(red: red * CGFloat(column) / 15, green: green * CGFloat(column) / 15, blue: 0.2, alpha: 1)
            context.fill(CGRect(x: column * 40, y: 0, width: 40, height: 480))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func film(_ name: String, in folder: URL? = nil, frames: Int = 200) throws -> URL {
        let file = (folder ?? self.folder).appendingPathComponent(name)
        try DemoFilms.write([still(1, 0.2), still(0.2, 1)], to: file, frames: frames)
        return file
    }

    private func model() -> AppModel {
        let model = AppModel(defaults: defaults)
        model.folder = folder
        return model
    }

    private func show(_ model: AppModel) async throws {
        window?.contentView = nil
        window?.close()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = model.shelf.makePage()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        shown = model
        try await wait("the room appears") { model.shelf.isShown }
        // Test machines treat the window as hidden: nothing is drawn, and timers rarely fire. These steps keep the room moving in real time.
        try await js(model, """
            let last = performance.now();
            setInterval(() => {
                for (const now = performance.now(); last < now; last += 1000 / 60) library.parts.step(1 / 60);
                library.parts.draw();
            }, 25);
            """)
    }

    private func wait(_ what: String, seconds: Double = 45, until condition: () async throws -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        let state = try? await shown?.shelf.page?.callAsyncJavaScript(
            "return JSON.stringify({ ...library.state, video: library.parts.player.tape?.own?.error?.message, ready: library.parts.player.tape?.own?.readyState })",
            arguments: [:], in: nil, contentWorld: .page)
        XCTFail("Took too long: \(what). \(state.map { "\($0 ?? "")" } ?? "No page")")
        throw CancellationError()
    }

    @discardableResult
    private func js(_ model: AppModel, _ script: String) async throws -> Any? {
        let page = try XCTUnwrap(model.shelf.page)
        return try await page.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    func testPlaysAndRemembers() async throws {
        let video = try film("Holiday.mp4")
        _ = try film("Birthday.mp4")
        let before = try Data(contentsOf: video)
        let model = model()
        try await show(model)
        let tapes = try await js(model, "return library.state.tapes") as? Int
        XCTAssertEqual(tapes, 2)
        let recording = try XCTUnwrap(model.library.recordings.first { $0.name == "Holiday" })
        // Opened from outside: off the shelf, into the VCR, and the film runs.
        model.shelf.open(recording, isNew: false)
        try await wait("the film plays") {
            let state = try await js(model, "return [library.state.playing, library.state.time > 0.5]") as? [Any]
            return state?.first as? String == "Holiday.mp4" && state?.last as? Bool == true
        }
        // Its picture arrives on the tube: the colors of the film are red and green, not the blue of an empty VCR.
        try await js(model, "library.parts.player.mode = 'pause'; await new Promise(r => setTimeout(r, 600))")
        let color = try await js(model, """
            const c = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
            library.parts.draw();
            c.drawImage(library.parts.vg.canvas, 0, 0, 8, 8);
            return [...c.getImageData(6, 4, 1, 1).data];
            """) as? [Int]
        let pixel = try XCTUnwrap(color)
        XCTAssertGreaterThan(max(pixel[0], pixel[1]), pixel[2] + 30, "\(pixel)")

        // The film moves to the television and back.
        // The button only works once the slow move towards the screen is over. A key ends it early.
        try await js(model, "document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))")
        try await wait("the room is still") { try await js(model, "return !library.state.auto && !library.state.busy") as? Bool == true }
        try await js(model, "document.getElementById('tv').click()")
        try await wait("the television opens") { model.tv != nil }
        XCTAssertEqual(model.tv?.film.recording, recording)
        model.tv?.playback.seek(to: 3)
        try await wait("the television moves") { abs((model.tv?.playback.player.currentTime().seconds ?? 0) - 3) < 0.2 }
        model.showsShelves = true
        model.closeTV()
        try await wait("the tape goes on from there") { try await js(model, "return Math.abs(library.state.time - 3) < 0.3") as? Bool == true }

        try await js(model, "library.parts.shelves()[0].name = 'Our films'; document.getElementById('new').click()")
        try await wait("the shelves are saved") {
            guard let data = ArchiveStore(folder: folder).shelves(),
                  let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let shelves = saved["shelves"] as? [[String: Any]] else { return false }
            return shelves.count == 2 && shelves[0]["name"] as? String == "Our films"
        }
        try await show(model)
        let names = try await js(model, "return library.parts.shelves().map(s => s.name)") as? [String]
        XCTAssertEqual(names?.first, "Our films")
        XCTAssertEqual(names?.count, 2)
        XCTAssertEqual(try Data(contentsOf: video), before, "The library must never change a recording")
    }

    /// A whole tape has several gigabytes. Only the needed parts may be read, and the table of contents lies at the very end.
    /// Collects the answer, and like WebKit does not want one after the end.
    private final class Request: NSObject, WKURLSchemeTask {
        let request: URLRequest
        private(set) var bytes = 0
        private(set) var calls = 0
        private(set) var isFinished = false

        init(_ url: URL) { request = URLRequest(url: url) }
        func didReceive(_ response: URLResponse) { calls += 1 }
        func didReceive(_ data: Data) { calls += 1; bytes += data.count }
        func didFinish() { calls += 1; isFinished = true }
        func didFailWithError(_ error: Error) { calls += 1 }
    }

    /// WebKit raises an exception for an answer to a stopped request. That used to crash the app later on.
    func testStoppedRequestsGetNoAnswer() async throws {
        let video = try film("Holiday.mp4")
        let library = model().library
        library.refresh(folder: folder, recording: nil)
        let files = LibraryFiles()
        files.update(library.recordings)
        let view = WKWebView()
        let address = try XCTUnwrap(URL(string: "\(LibraryFiles.scheme)://library/video/Holiday.mp4"))
        let stopped = Request(address), other = Request(address)
        files.webView(view, start: stopped)
        files.webView(view, stop: stopped)
        files.webView(view, start: other)
        try await wait("the other request is answered") { other.isFinished }
        XCTAssertEqual(stopped.calls, 0)
        XCTAssertEqual(other.bytes, try Data(contentsOf: video).count)
    }

    func testPlaysHugeFilmsWithoutReadingThemWhole() async throws {
        let video = try film("Whole tape.mp4")
        let gap = 3 << 30
        try insertGap(of: gap, into: video)
        let model = model()
        try await show(model)
        model.shelf.open(try XCTUnwrap(model.library.recordings.first), isNew: false)
        try await wait("the film plays") { try await js(model, "return library.state.time > 0.5") as? Bool == true }
        try await Task.sleep(for: .seconds(8))
        print("BYTES", model.shelf.files.mostBytes, model.shelf.files.allBytes)
        XCTAssertLessThan(model.shelf.files.allBytes, 300 << 20)
        try await js(model, "library.parts.player.tape.own.currentTime = 15; await new Promise(r => setTimeout(r, 3000))")
        let state = try await js(model, "const v = library.parts.player.tape.own; return v.currentTime >= 15 && v.readyState >= 2") as? Bool
        XCTAssertEqual(state, true)
    }

    /// Puts an empty box before the table of contents. The file system does not store the gap.
    private func insertGap(of size: Int, into file: URL) throws {
        let data = try Data(contentsOf: file)
        var position = 0
        while position + 8 <= data.count {
            let head = data[position..<position + 8]
            let length = head.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            if head.suffix(4) == Data("moov".utf8) {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(position))
                try handle.write(contentsOf: withUnsafeBytes(of: UInt32(size).bigEndian) { Data($0) } + Data("free".utf8))
                try handle.seek(toOffset: UInt64(position + size))
                try handle.write(contentsOf: data[position...])
                return
            }
            // A length of 1 means that the real one follows in 64 bits.
            let long = length == 1 ? data[position + 8..<position + 16].reduce(0) { $0 << 8 | Int($1) } : length
            guard long >= 8 else { break }
            position += long
        }
        XCTFail("No table of contents")
    }

    func testAddsVideosFromOutside() async throws {
        let outside = folder.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let video = try film("From outside.mp4", in: outside)
        let model = model()
        model.showsShelves = true
        try await show(model)
        model.openVideos([video])
        try await wait("the new film plays") { try await js(model, "return library.state.playing") as? String == "From outside.mp4" }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("From outside.mp4").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))
        XCTAssertTrue(model.showsShelves)
        XCTAssertNil(model.notice)
    }

    /// While the disk is missing, the page starts with an empty shelf. That one must not replace the real shelves.
    func testKeepsShelvesOfMissingDisk() async throws {
        _ = try film("Holiday.mp4")
        let store = ArchiveStore(folder: folder)
        let shelves = Data(#"{"v":2,"cur":2,"shelves":[{"id":1,"name":"One"},{"id":2,"name":"Two"}],"tapes":{"Holiday.mp4":[2,3,7]}}"#.utf8)
        try store.saveShelves(shelves)
        let away = folder.appendingPathExtension("away")
        try FileManager.default.moveItem(at: folder, to: away)
        let model = model()
        try await show(model)
        try await js(model, "document.getElementById('new').click()")
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(model.notice)
        try FileManager.default.moveItem(at: away, to: folder)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await wait("the shelves return") {
            guard model.shelf.isShown else { return false }
            return try await js(model, "return library.parts.tapes[0]?.slot === 3 && library.parts.shelves().length === 2") as? Bool == true
        }
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(store.shelves())) as? [String: Any])
        XCTAssertEqual((saved["shelves"] as? [[String: Any]])?.map { $0["name"] as? String }, ["One", "Two"])
    }

    /// Opened again right after the launch, when the list of recordings has not been read yet.
    func testRecognizesVideosAfterLaunch() async throws {
        let video = try film("Holiday.mp4")
        let model = model()
        model.showsShelves = true
        XCTAssertTrue(model.library.recordings.isEmpty)
        model.openVideos([video])
        XCTAssertEqual(model.library.recordings.map(\.name), ["Holiday"])
        try await show(model)
        try await wait("the film plays") { try await js(model, "return library.state.playing") as? String == "Holiday.mp4" }
        XCTAssertEqual(model.library.recordings.count, 1)
    }

    /// Only own recordings stand on the shelf, never samples.
    func testStartsEmpty() async throws {
        let model = model()
        try await show(model)
        let state = try await js(model, "return [library.state.tapes, library.state.shelves]") as? [Int]
        XCTAssertEqual(state, [0, 1])
        let bundled = try FileManager.default.subpathsOfDirectory(atPath: LibraryFiles.folder.path)
        XCTAssertEqual(bundled.filter { ["mp4", "mov", "m4v", "jpg", "png"].contains(($0 as NSString).pathExtension) }, [])
    }

    func testSavesDesignedCover() async throws {
        let video = try film("Holiday.mp4")
        let model = model()
        try await show(model)
        try await js(model, """
            library.parts.design(library.parts.tapes[0]);
            await new Promise(r => setTimeout(r, 800));
            document.querySelector('[data-style=plain]').click();
            document.getElementById('sdone').click();
            """)
        let store = ArchiveStore(folder: folder)
        try await wait("the cover is saved") { FileManager.default.fileExists(atPath: store.designURL(video).path) }
        try await show(model)
        try await wait("the cover is back") { try await js(model, "return library.parts.tapes[0].design?.style") as? String == "plain" }
    }

    func testEveryLanguageHasEveryText() async throws {
        let model = model()
        try await show(model)
        let missing = try await js(model, """
            const { texts } = await import('./strings.js');
            const keys = Object.keys(texts.en);
            return Object.entries(texts).flatMap(([language, own]) =>
                [...new Set([...keys, ...Object.keys(own)])].filter(k => typeof own[k] !== typeof texts.en[k] || !own[k]).map(k => language + ' ' + k));
            """) as? [String]
        XCTAssertEqual(missing, [])
        let languages = try await js(model, "return Object.keys((await import('./strings.js')).texts)") as? [String]
        XCTAssertEqual(Set(languages ?? []), Set(AppLanguage.allCases.map(\.rawValue)).subtracting(["system"]))
    }

    func testStartsWhereItWasLeft() {
        let first = model()
        XCTAssertFalse(first.showsShelves)
        first.openShelves()
        XCTAssertTrue(AppModel(defaults: defaults).showsShelves)
        first.status.isRecording = true
        first.showsShelves = false
        first.openShelves()
        XCTAssertFalse(first.showsShelves, "While recording, the library stays closed")
    }

    func testRangesOfRequests() {
        XCTAssertEqual(LibraryFiles.range(nil, size: 10), 0..<10)
        XCTAssertEqual(LibraryFiles.range("bytes=0-1", size: 10), 0..<2)
        XCTAssertEqual(LibraryFiles.range("bytes=4-", size: 10), 4..<10)
        XCTAssertEqual(LibraryFiles.range("bytes=4-99", size: 10), 4..<10)
        XCTAssertEqual(LibraryFiles.range("bytes=-3", size: 10), 7..<10)
        for wrong in ["bytes=10-", "bytes=5-2", "bytes=-", "bytes=0-1,4-5", "items=0-1", "bytes=a-b"] {
            XCTAssertNil(LibraryFiles.range(wrong, size: 10), wrong)
        }
    }

    func testDates() {
        XCTAssertEqual(
            ShelfModel.day(RecordingInfo(year: 1994, month: 2, day: 31)), ShelfModel.day(RecordingInfo(year: 1994, month: 2)))
        XCTAssertEqual(ShelfModel.day(RecordingInfo()), "")
        XCTAssertEqual(ShelfModel.day(RecordingInfo(year: 1994)), "1994")
        XCTAssertTrue(ShelfModel.day(RecordingInfo(year: 1994, month: 7)).contains("1994"))
        XCTAssertNotEqual(ShelfModel.day(RecordingInfo(year: 1994, month: 7, day: 3)), ShelfModel.day(RecordingInfo(year: 1994, month: 7)))
    }
}
