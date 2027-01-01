import AVFoundation
@testable import VHSKern
import XCTest
@testable import VHSDigitalisierer

/// Bugs found in the review of version 1.3 that should not come back.
@MainActor
final class RegressionTests: XCTestCase {
    private let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Movies/test-\(UUID().uuidString)", isDirectory: true)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func model() -> AppModel {
        let model = AppModel(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
        model.folder = folder
        return model
    }

    private func wait(_ seconds: Double = 60, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), "Timed out")
    }

    private func length(_ url: URL?) async throws -> Double {
        guard let url else { return -1 }
        return try await AVURLAsset(url: url).load(.duration).seconds
    }

    func testSameNameAfterDeleting() async throws {
        let library = model().library
        let url = folder.appendingPathComponent("Urlaub.mp4")
        try await record(url, seconds: 4)
        library.refresh(folder: folder, recording: nil)
        library.analyze()
        try await wait { library.analysis != nil && library.durations.count == 1 }
        try FileManager.default.removeItem(at: url)
        try await record(url, seconds: 12)
        library.refresh(folder: folder, recording: nil)
        library.analyze()
        try await wait { library.analysis != nil && library.durations.count == 1 }
        let real = try await length(url)
        library.export()
        try await wait { !library.isExporting }
        let better = try await length(library.results.first)
        library.createPhoneVersion()
        try await wait { !library.isExporting }
        let phone = try await length(library.phoneVersion)
        XCTAssertEqual(real, 12, accuracy: 0.2)
        XCTAssertEqual(better, 12, accuracy: 0.3)
        XCTAssertEqual(phone, 12, accuracy: 0.3)
    }

    func testNewVideoAvoidsNamesWithArchiveEntries() throws {
        let old = folder.appendingPathComponent("Urlaub.mp4")
        XCTAssertEqual(FileNaming.freeVideoURL(in: folder, baseName: "Urlaub").lastPathComponent, "Urlaub.mp4")
        try ArchiveStore(folder: folder).save(RecordingInfo(title: "Ostsee"), for: old)
        XCTAssertEqual(FileNaming.freeVideoURL(in: folder, baseName: "Urlaub").lastPathComponent, "Urlaub (2).mp4")
    }

    func testOmittedParts() {
        let library = model().library
        library.analysis = RecordingAnalysis(duration: 100, segments: [10...40, 50...90], tones: .full, gain: 1)
        XCTAssertEqual(library.omitted, [0...10, 90...100])
        library.splits = true
        XCTAssertEqual(library.omitted, [0...10, 40...50, 90...100])
        library.splits = false
        library.trims = false
        XCTAssertEqual(library.omitted, [])
    }

    func testCutsByHand() async throws {
        let library = model().library
        let url = folder.appendingPathComponent("Tape.mp4")
        try await record(url, seconds: 12)
        library.refresh(folder: folder, recording: nil)
        try await wait { library.durations.count == 1 }
        let recording = try XCTUnwrap(library.selected)
        library.setChapters([Chapter(time: 0, title: "Sea/Beach"), Chapter(time: 6)], of: recording)
        XCTAssertEqual(library.scenes(of: recording).map(\.title), ["Sea/Beach", "Chapter 2"])

        library.cutOut(2...4, of: recording)
        XCTAssertTrue(library.isCut)
        XCTAssertEqual(library.films.map(\.count), [2])
        library.enhancesCut = false
        library.exportCut()
        try await wait { !library.isExporting }
        let cut = try await length(library.results.first)
        XCTAssertEqual(library.results.first?.lastPathComponent, "Tape – cut.mp4")
        XCTAssertEqual(cut, 10, accuracy: 0.3)

        library.export(try XCTUnwrap(library.scenes(of: recording).first))
        try await wait { !library.isExporting }
        let scene = try await length(library.results.first)
        XCTAssertEqual(library.results.first?.lastPathComponent, "Tape – Sea-Beach.mp4")
        XCTAssertEqual(scene, 4, accuracy: 0.3)

        // The cuts are still there the next time.
        let again = model().library
        again.refresh(folder: folder, recording: nil)
        again.selection = again.recordings.first { $0.name == "Tape" }?.url
        try await wait { again.durations.count == 3 }
        XCTAssertTrue(again.isCut)
        library.setCuts([], of: recording)
        XCTAssertFalse(library.isCut)
    }

    func testPreviewPlaysScenesOfRecording() async throws {
        let library = model().library
        try await record(folder.appendingPathComponent("Tape.mp4"), seconds: 20)
        library.refresh(folder: folder, recording: nil)
        try await wait { library.thumbnails.count == 1 }
        let found = await library.preview(of: try XCTUnwrap(library.recordings.first))
        let movie = try XCTUnwrap(found)
        let duration = try await movie.load(.duration).seconds
        XCTAssertEqual(duration, 15, accuracy: 0.1)

        let view = HoverPreview.LoopView(movie: movie)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        XCTAssertTrue(view.player.isMuted)
        try await wait { view.player.currentTime().seconds > 1 }
        XCTAssertTrue((view.layer as? AVPlayerLayer)?.isReadyForDisplay ?? false)
        view.stop()
        XCTAssertNil(view.player.currentItem)
    }

    func testCorrectionsBelongToOneRecording() async throws {
        let library = model().library
        for name in ["A", "B"] { try await record(folder.appendingPathComponent("\(name).mp4"), seconds: 2) }
        library.refresh(folder: folder, recording: nil)
        let a = try XCTUnwrap(library.recordings.first { $0.name == "A" })
        library.selection = a.url
        library.setAdjustments(PictureAdjustments(warmth: 0.5))
        library.selection = library.recordings.first { $0.name == "B" }?.url
        XCTAssertEqual(library.adjustments, .neutral)
        try await wait { library.info(for: a).adjustments != nil }
        library.selection = a.url
        XCTAssertEqual(library.adjustments.warmth, 0.5)
    }

    func testAddsVideos() async throws {
        let outside = folder.appendingPathComponent("Old", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let video = outside.appendingPathComponent("Wedding.mp4")
        try await record(video, seconds: 3)
        let broken = outside.appendingPathComponent("Broken.mov")
        try Data(count: 5_000).write(to: broken)
        let text = outside.appendingPathComponent("Letter.txt")
        try Data(count: 10).write(to: text)

        let model = model()
        model.addVideos([video, broken, text])
        XCTAssertFalse(model.canRecord)
        try await wait { !model.library.isBusy }
        XCTAssertEqual(model.library.recordings.map(\.name), ["Wedding"])
        XCTAssertEqual(model.library.selected?.name, "Wedding")
        XCTAssertEqual(model.page, .library)
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))
        let problem = try XCTUnwrap(model.notice?.text)
        XCTAssertTrue(problem.contains("Broken.mov") && problem.contains("Letter.txt"))

        // The same video a second time does not make a second copy.
        model.addVideos([video])
        try await wait { !model.library.isBusy }
        XCTAssertEqual(model.library.recordings.count, 1)
    }

    func testRemovesRecordings() throws {
        let model = model()
        let library = model.library
        let names = (1...3).map { "Tapeglow test \($0) \(UUID().uuidString)" }
        for (index, name) in names.enumerated() {
            let file = folder.appendingPathComponent("\(name).mp4")
            try Data(count: 1_000).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(Double(-index) * 3_600)], ofItemAtPath: file.path)
        }
        library.refresh(folder: folder, recording: nil)
        XCTAssertEqual(library.recordings.map(\.name), names)
        let second = library.recordings[1]
        library.update(RecordingInfo(title: "Beach", year: 1994), for: second)
        library.selection = second.url
        model.lastRecording = second.url

        model.remove(second)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.lastRecording)
        XCTAssertEqual(library.recordings.map(\.name), [names[0], names[2]])
        XCTAssertEqual(library.selected?.name, names[2])
        // A change that arrives late does not bring the details back.
        library.update(RecordingInfo(title: "Late"), for: second)
        XCTAssertFalse(ArchiveStore(folder: folder).hasEntry(for: second.url))
        XCTAssertNil(library.message)

        // Another one than the selected recording
        model.remove(library.recordings[0])
        XCTAssertEqual(library.selected?.name, names[2])
        // The file is gone already.
        let last = library.recordings[0]
        try FileManager.default.removeItem(at: last.url)
        model.remove(last)
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(library.recordings.isEmpty)
        XCTAssertNil(library.selection)
    }

    func testRemovesBackupCopyOnRequest() async throws {
        let model = model()
        let library = model.library
        let disk = folder.appendingPathComponent("disk", isDirectory: true)
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        let names = (1...4).map { "Tapeglow test \($0) \(UUID().uuidString)" }
        for (index, name) in names.enumerated() {
            let file = folder.appendingPathComponent("\(name).mp4")
            try Data(repeating: UInt8(index), count: 1_000).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(Double(-index) * 3_600)], ofItemAtPath: file.path)
        }
        library.refresh(folder: folder, recording: nil)
        for recording in library.recordings { library.update(RecordingInfo(title: "Beach"), for: recording) }
        model.backup.use(disk)
        model.backup.add(library.recordings.map(\.url))
        func copies() -> [String] {
            names.filter { FileManager.default.fileExists(atPath: disk.appendingPathComponent("\($0).mp4").path) }
        }
        try await wait { model.backup.pending.isEmpty && !model.backup.isBusy }
        XCTAssertEqual(copies(), names)
        XCTAssertTrue(library.recordings.allSatisfy { model.backup.includes($0.url) })

        model.remove(library.recordings[0])
        XCTAssertEqual(copies(), names, "Without being asked, the copy stays")
        model.remove(library.recordings[0], withCopy: true)
        XCTAssertNil(model.notice)
        XCTAssertEqual(copies(), [names[0], names[2], names[3]])
        XCTAssertFalse(ArchiveStore(folder: disk).hasEntry(for: disk.appendingPathComponent("\(names[1]).mp4")))

        // Someone has already deleted the copy.
        try FileManager.default.removeItem(at: disk.appendingPathComponent("\(names[2]).mp4"))
        model.remove(library.recordings[0], withCopy: true)
        XCTAssertNotNil(model.notice)
        model.notice = nil

        // The original can't be removed, so the copy stays.
        let last = library.recordings[0]
        try FileManager.default.removeItem(at: last.url)
        model.remove(last, withCopy: true)
        XCTAssertNotNil(model.notice)
        XCTAssertEqual(copies(), [names[0], names[3]])
    }

    func testLossSummary() {
        XCTAssertNil(CaptureEngine.Losses(frames: 2, audioSeconds: 0.02).summary)
        XCTAssertEqual(
            CaptureEngine.Losses(frames: 12, audioSeconds: 1.5).summary,
            "12 frames and 1.5 seconds of sound were lost along the way.")
    }

    func testPhoneVersionOfOtherRecording() async throws {
        let model = model()
        let library = model.library
        let a = folder.appendingPathComponent("A.mp4")
        let b = folder.appendingPathComponent("B.mp4")
        try await record(a, seconds: 15)
        try await record(b, seconds: 2)
        library.refresh(folder: folder, recording: nil)
        library.selection = library.recordings.first { $0.name == "A" }?.url
        try await wait { library.durations.count == 2 }
        library.createPhoneVersion()
        model.lastRecording = b
        model.showLastRecording()
        let running = library.isExporting
        try await wait { !library.isExporting }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(running, "The copy still has to be running when the selection changes")
        XCTAssertEqual(library.selected?.name, "B")
        XCTAssertNil(library.phoneVersion)
        library.selection = library.recordings.first { $0.name == "A" }?.url
        XCTAssertEqual(library.phoneVersion?.lastPathComponent, "A – for phone.mp4")
    }

    func testMemoryFilm() async throws {
        let library = model().library
        try await record(folder.appendingPathComponent("Tape.mp4"), seconds: 64)
        library.refresh(folder: folder, recording: nil)
        try await wait { library.durations.count == 1 }
        let recording = try XCTUnwrap(library.recordings.first)
        library.setChapters([Chapter(time: 1, title: "Beach")], of: recording)
        XCTAssertEqual(library.memoryLengths, [.short])
        // The recording is too short for the usual minute, so the film becomes shorter.
        XCTAssertEqual(library.memoryLength, .medium)
        library.findMemoryScenes()
        try await wait { library.memory != nil }
        XCTAssertEqual(library.memory?.scenes.count, 7)
        library.removeMemoryScene(try XCTUnwrap(library.memory?.scenes.first))
        library.createMemoryFilm()
        XCTAssertTrue(library.isExportingMemory)
        try await wait { !library.isExporting }
        XCTAssertNil(library.message)
        XCTAssertFalse(library.isExportingMemory)
        let film = try XCTUnwrap(library.memoryFilm)
        XCTAssertEqual(film.lastPathComponent, "Tape – memory film.mp4")
        let seconds = try await length(film)
        XCTAssertEqual(seconds, 27.5, accuracy: 0.3)
        let copy = try XCTUnwrap(library.recordings.first { $0.url.path == film.path })
        XCTAssertEqual(library.info(for: copy).chapters?.map(\.title), ["Beach"])

        library.findMemoryScenes()
        library.cutOut(0...10, of: recording)
        XCTAssertNil(library.memoryProgress)
        XCTAssertEqual(library.memoryLengths, [])
    }

    func testSoundAfterGap() async throws {
        // A beep at 8.0 s; pieces of sound are missing before it.
        let cases: [(lost: Double, skips: (Int) -> Bool)] = [
            (0, { _ in false }),
            (2, { (75..<125).contains($0) }),
            (0.8, { $0 >= 40 && $0 < 140 && $0 % 5 == 0 }),
        ]
        for (index, item) in cases.enumerated() {
            let url = folder.appendingPathComponent("ton\(index).mp4")
            let lost = try await record(url, seconds: 10, skipsAudio: item.skips) { (200..<210).contains($0) ? 9000 : 0 }
            XCTAssertEqual(lost, item.lost, accuracy: 0.01)
            let start = try await beep(url)
            XCTAssertEqual(start, 8, accuracy: 0.03, "Case \(index)")
        }
    }

    private func beep(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: values.count * 2, destination: &values)
            if let hit = values.firstIndex(where: { abs(Int($0)) > 2000 }) {
                let start = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                return start + Double(hit) / 48_000
            }
        }
        return -1
    }

    /// Returns the seconds of sound that the writer reports as lost.
    @discardableResult
    private func record(
        _ url: URL, seconds: Int, skipsAudio: (Int) -> Bool = { _ in false }, amplitude: (Int) -> Double = { _ in 3000 }
    ) async throws -> Double {
        let pictures = try (0..<4).map(picture)
        let writer = try RecordingWriter(
            url: url, videoFormat: try XCTUnwrap(CMSampleBufferGetFormatDescription(video(pictures[0], 0))),
            audioFormat: try XCTUnwrap(CMSampleBufferGetFormatDescription(audio(0, 0))), settings: RecordingSettings())
        for frame in 0..<(seconds * 25) {
            try writer.appendVideo(video(pictures[frame % 4], frame))
            if !skipsAudio(frame) { try writer.appendAudio(audio(frame, amplitude(frame))) }
            try await Task.sleep(for: .milliseconds(8))
            try await writer.waitUntilReady()
        }
        try await writer.finish()
        return writer.lostAudioSeconds
    }

    private func picture(_ step: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, 180, 144, kCVPixelFormatType_422YpCbCr8, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ] as CFDictionary, &created)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<144 {
            for x in 0..<180 {
                let value: Int = 30 + (x * 2 + y + step * 15) % 170
                base[y * stride + x * 2] = 128
                base[y * stride + x * 2 + 1] = UInt8(value)
            }
        }
        return buffer
    }

    private func video(_ image: CVPixelBuffer, _ frame: Int) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 25), presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 25),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: try XCTUnwrap(format), sampleTiming: &timing,
            sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    private func audio(_ frame: Int, _ amplitude: Double) throws -> CMSampleBuffer {
        let count = 1920
        let samples = (0..<count).map { index -> Int16 in
            let seconds = Double(frame * count + index) / 48_000
            return Int16(amplitude * sin(seconds * 2 * Double.pi * 440))
        }
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let data = try XCTUnwrap(block)
        CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: data, offsetIntoDestination: 0, dataLength: count * 2)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: data, formatDescription: try XCTUnwrap(format), sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 25), packetDescriptions: nil,
            sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }
}
