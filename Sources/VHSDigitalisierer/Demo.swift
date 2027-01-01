#if DEBUG
import AppKit
import AVFoundation
import VHSKern
import WebKit

/// Sample states for tests and pictures. The finished app does not contain them.
/// With the environment variable `VHS_DEMO=aufnahme` the app starts in that state, see scripts/bilder.sh.
@MainActor
enum Demo: String, CaseIterable {
    case ohneGeraet = "ohne-geraet", aufnahme, raender, verbessern, infos, teilen
    case kapitel, schneiden, korrektur, datum, einrichtung, einrichtungFertig = "einrichtung-fertig"
    case bibliothek, bibliothekFilm = "bibliothek-film", bibliothekEinband = "bibliothek-einband"
    case erinnerung, entfernen, entfernenSicherung = "entfernen-sicherung", ordner
    case gesprochenes, suche, mehrere, fernseher

    static let current = ProcessInfo.processInfo.environment["VHS_DEMO"].flatMap(Demo.init)

    static func makeModel() -> AppModel {
        guard let current else { return AppModel() }
        let model = AppModel(defaults: UserDefaults(suiteName: "demo-\(UUID().uuidString)")!)
        do { try current.prepare(model) } catch { fatalError("Sample cannot be shown: \(error)") }
        return model
    }

    func prepare(_ model: AppModel) throws {
        // A folder of its own, so that the sidebar does not show the contents of “Movies”.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("vhs-\(UUID().uuidString)/VHS tapes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model.folder = folder
        model.access = .granted
        let library = model.library
        if [.bibliothek, .bibliothekFilm, .bibliothekEinband].contains(self) {
            try DemoFilms.fill(folder)
            library.refresh(folder: folder, recording: nil)
            DemoFilms.describe(library)
            model.showsShelves = true
            return
        }
        if self == .erinnerung {
            try DemoFilms.writeTape(to: folder.appendingPathComponent("Summer 1994.mp4"))
            library.refresh(folder: folder, recording: nil)
            library.setMemoryLength(.short)
            library.page = .share
            model.page = .library
            return
        }
        for (index, name) in ["Summer 1994", "First day of school", "Christmas at Grandma’s"].enumerated() {
            let file = folder.appendingPathComponent("\(name).mp4")
            try Data(count: 1_000).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(Double(-index) * 3_600)], ofItemAtPath: file.path)
        }
        library.refresh(folder: folder, recording: nil)
        for (recording, seconds) in zip(library.recordings, [4_521.0, 2_710, 5_403]) {
            library.durations[recording.url] = seconds
            library.thumbnails[recording.url] = Self.picture(faded: false)
        }
        guard let first = library.recordings.first else { return }
        library.update(
            RecordingInfo(
                title: "Summer at the seaside", year: 1994, month: 7, people: "Grandma Rose, Peter", notes: "Tape 3, side B"),
            for: first)

        switch self {
        case .ohneGeraet, .bibliothek, .bibliothekFilm, .bibliothekEinband, .erinnerung: break
        case .ordner: model.movable = library.recordings
        case .einrichtung: model.showsSetup = true
        case .einrichtungFertig:
            model.videoDevices = [DeviceInfo(id: "v", name: "AV to USB2.0", isUSB: true)]
            model.audioDevices = [DeviceInfo(id: "a", name: "AV to USB2.0 Mic", isUSB: true)]
            model.videoID = "v"
            model.showsSetup = true
        case .kapitel, .schneiden:
            var info = library.info(for: first)
            info.chapters = [
                Chapter(time: 12, title: "On the ferry"), Chapter(time: 341, title: "Building sandcastles"), Chapter(time: 1_120),
                Chapter(time: 2_020, title: "Peter’s birthday"), Chapter(time: 3_004),
            ]
            library.update(info, for: first)
            library.page = self == .kapitel ? .chapters : .cut
            if self == .schneiden {
                library.analysis = RecordingAnalysis(duration: 4_521, segments: [12...4_500], tones: .full, gain: 1)
                library.cutOut(0...12, of: first)
                library.cutOut(1_120...2_020, of: first)
                library.cutOut(4_400...4_521, of: first)
            }
            model.page = .library
        case .datum:
            library.update(RecordingInfo(title: "Summer at the seaside"), for: first)
            library.foundDates[first.url] = [
                FoundDate(year: 1994, month: 7, day: 3, time: 41), FoundDate(year: 1994, month: 7, day: 9, time: 2_024),
            ]
            library.page = .info
            model.page = .library
        case .gesprochenes, .suche:
            let phrases = [
                (74.0, "Look, the ferry is turning around already."), (81, "Peter, hold on to your hat!"),
                (352, "How high is the tower going to be?"), (359, "Higher than Grandma Rose."),
                (2_031, "Happy birthday, dear Peter, happy birthday to you."), (2_044, "Now blow out the candles, all eight of them."),
                (2_060, "What did you wish for?"), (3_012, "And this is our hotel. The birthday guests are upstairs."),
            ].map { Transcript.Phrase(time: $0.0, text: $0.1) }
            try ArchiveStore(folder: folder).save(Transcript(language: "en_US", size: first.size, phrases: phrases), for: first.url)
            library.refresh(folder: folder, recording: nil)
            if self == .suche { library.search = "birthday" }
            library.page = .chapters
            library.showsSpoken = true
            model.page = .library
        case .mehrere:
            library.select(Set(library.recordings.map(\.url)))
            model.page = .library
        case .fernseher:
            model.page = .library
            model.watch(Array(library.recordings.prefix(2)), from: 0)
        case .aufnahme, .raender:
            model.videoDevices = [DeviceInfo(id: "v", name: "AV to USB2.0", isUSB: true)]
            model.audioDevices = [DeviceInfo(id: "a", name: "AV to USB2.0 Mic", isUSB: true)]
            model.videoID = "v"
            model.title = "Peter’s first day of school"
            model.status.isRunning = true
            model.status.hasPicture = true
            model.status.width = 720
            model.status.height = 576
            model.status.framesPerSecond = 25
            model.status.audioLevels = [-18, -21]
            if self == .aufnahme {
                model.status.isRecording = true
                model.status.duration = 4_521
                model.status.fileSize = 4_600_000_000
            } else {
                model.crop = CropMargins(left: 16, top: 4, right: 20, bottom: 12)
                model.lastRecording = first.url
                model.backup.use(folder.deletingLastPathComponent().appendingPathComponent("Backup disk", isDirectory: true))
            }
        case .verbessern, .infos, .teilen, .korrektur, .entfernen, .entfernenSicherung:
            library.analysis = RecordingAnalysis(
                duration: 4_521, segments: [10...2_000, 2_020...4_500], tones: .full, gain: 1.4)
            library.comparison = LibraryModel.Comparison(
                before: Self.picture(faded: true), after: Self.picture(faded: false))
            library.splits = true
            if self == .korrektur {
                library.enlargement = .gentle
                library.setAdjustments(PictureAdjustments(brightness: 0.3, saturation: 0.2, warmth: -0.25))
                library.cutOut(0...12, of: first)
            }
            if self == .entfernen { library.removing = [first] }
            if self == .entfernenSicherung {
                let disk = folder.deletingLastPathComponent().appendingPathComponent("Backup disk", isDirectory: true)
                try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
                model.backup.use(disk)
                model.backup.add([first.url])
                library.removing = [first]
            }
            library.page = self == .infos ? .info : self == .teilen ? .share : .enhance
            model.page = .library
        }
    }

    /// Tells the script the window number as soon as the window is fully drawn.
    func showOff(_ model: AppModel) async {
        try? await Task.sleep(for: .seconds(1))
        guard let window = NSApp.windows.first(where: \.isVisible) else { return }
        let environment = ProcessInfo.processInfo.environment
        if environment["VHS_DEMO_DUNKEL"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if environment["CI"] != nil { Self.useLargeDisplay() }
        window.setContentSize(NSSize(width: 1240, height: 780))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        Self.previewLayer(in: window.contentView?.layer)?.contents = Self.picture(faded: true)
        if environment["VHS_DEMO_PROBE"] != nil { await probe(model, window) }
        if model.showsShelves { await showShelves(model.shelf) }
        if self == .erinnerung { await showMemory(model.library) }
        try? await Task.sleep(for: .seconds(1))
        if let path = environment["VHS_DEMO_FENSTER"] {
            var target = "-l\((window.attachedSheet ?? window).windowNumber)"
            // Pictures of the screen show web pages only in part on test machines, so the page draws its own.
            if model.showsShelves, let picture = await Self.picture(of: model.shelf) {
                try? picture.write(to: URL(fileURLWithPath: path + ".png"))
                target = "done"
            }
            try? target.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// The graphics of test machines lose the content of accelerated canvases.
    static let readableCanvases = WKUserScript(source: """
        window.steadyQuality = true;
        const getContext = HTMLCanvasElement.prototype.getContext;
        HTMLCanvasElement.prototype.getContext = function (kind, options) {
            return getContext.call(this, kind, kind === '2d' ? { ...options, willReadFrequently: true } : options);
        };
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    /// Canvases stay empty in snapshots, so images take their place.
    private static func picture(of shelf: ShelfModel) async -> Data? {
        _ = try? await shelf.page?.callAsyncJavaScript("""
            for (const canvas of document.querySelectorAll('canvas')) {
                if (!canvas.offsetWidth) continue;
                const image = new Image(), style = getComputedStyle(canvas);
                let source = canvas;
                const gl = canvas.getContext('webgl2');
                if (gl) {
                    // Test machines only hand out what is read directly.
                    library.parts.draw();
                    const { width, height } = canvas, bytes = new Uint8Array(width * height * 4);
                    gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, bytes);
                    source = Object.assign(document.createElement('canvas'), { width, height });
                    const context = source.getContext('2d'), flipped = context.createImageData(width, height);
                    for (let y = 0; y < height; y++)
                        flipped.data.set(bytes.subarray((height - 1 - y) * width * 4, (height - y) * width * 4), y * width * 4);
                    context.putImageData(flipped, 0, 0);
                }
                image.src = source.toDataURL();
                await image.decode();
                Object.assign(image.style, {
                    position: 'absolute', left: canvas.offsetLeft + 'px', top: canvas.offsetTop + 'px', zIndex: style.zIndex,
                    width: canvas.offsetWidth + 'px', height: canvas.offsetHeight + 'px', transform: style.transform, transformOrigin: style.transformOrigin,
                });
                image.className = 'frozen';
                canvas.after(image);
            }
            """, arguments: [:], in: nil, contentWorld: .page)
        try? await Task.sleep(for: .milliseconds(500))
        let image = try? await shelf.page?.takeSnapshot(configuration: nil)
        _ = try? await shelf.page?.callAsyncJavaScript(
            "document.querySelectorAll('.frozen').forEach(i => i.remove())", arguments: [:], in: nil, contentWorld: .page)
        return image?.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])
    }

    private func showMemory(_ library: LibraryModel) async {
        for _ in 0..<100 where library.memoryLengths == nil { try? await Task.sleep(for: .milliseconds(100)) }
        library.findMemoryScenes()
        for _ in 0..<300 where library.memory == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(3))
    }

    private func showShelves(_ shelf: ShelfModel) async {
        for _ in 0..<60 where !shelf.isShown { try? await Task.sleep(for: .milliseconds(500)) }
        try? await Task.sleep(for: .seconds(4))
        let script: String
        switch self {
        case .bibliothekFilm: script = "library.parts.settings.auto = false; document.querySelectorAll('#list button')[6].click()"
        case .bibliothekEinband: script = "library.parts.design(library.parts.tapes[0])"
        default: return
        }
        shelf.page?.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page)
        try? await Task.sleep(for: .seconds(self == .bibliothekFilm ? 9 : 3))
    }

    /// Runs every view through several window sizes. A layout that never settles crashes the app here.
    private func probe(_ model: AppModel, _ window: NSWindow) async {
        for size in [NSSize(width: 1000, height: 640), NSSize(width: 1240, height: 780), NSSize(width: 1700, height: 1000)] {
            window.setContentSize(size)
            for _ in 0..<2 {
                model.page = .capture
                for shows in [false, true] {
                    model.showsSettings = shows
                    try? await Task.sleep(for: .milliseconds(400))
                }
                model.showsShelves = true
                try? await Task.sleep(for: .milliseconds(700))
                model.showsShelves = false
                model.page = .library
                for page in [LibraryModel.Page.info, .chapters, .cut, .enhance, .share] {
                    model.library.page = page
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
        window.setContentSize(NSSize(width: 1000, height: 640))
        model.library.page = .enhance
    }

    /// The screen of the test machines is smaller than the window. The old size returns when the app ends.
    private static func useLargeDisplay() {
        let display = CGMainDisplayID()
        let modes = CGDisplayCopyAllDisplayModes(display, nil) as? [CGDisplayMode] ?? []
        if let largest = modes.max(by: { $0.width * $0.height < $1.width * $1.height }) {
            CGDisplaySetDisplayMode(display, largest, nil)
        }
    }

    private static func previewLayer(in layer: CALayer?) -> CALayer? {
        guard let layer else { return nil }
        if layer is AVCaptureVideoPreviewLayer { return layer }
        for child in layer.sublayers ?? [] {
            if let found = previewLayer(in: child) { return found }
        }
        return nil
    }

    /// A drawn beach, optionally in the faded colors of an old tape.
    static func picture(faded: Bool) -> CGImage {
        let context = CGContext(
            data: nil, width: 768, height: 576, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) {
            func tone(_ value: CGFloat) -> CGFloat {
                let grey = (red + green + blue) / 3
                return faded ? 0.15 + 0.65 * (grey + 0.55 * (value - grey)) : value
            }
            context.setFillColor(red: tone(red), green: tone(green), blue: tone(blue), alpha: 1)
        }
        fill(0.45, 0.72, 0.92); context.fill(CGRect(x: 0, y: 300, width: 768, height: 276))
        fill(0.10, 0.42, 0.62); context.fill(CGRect(x: 0, y: 190, width: 768, height: 110))
        fill(0.90, 0.78, 0.55); context.fill(CGRect(x: 0, y: 0, width: 768, height: 190))
        fill(1.00, 0.90, 0.45); context.fillEllipse(in: CGRect(x: 560, y: 440, width: 80, height: 80))
        fill(0.85, 0.20, 0.18); context.fill(CGRect(x: 210, y: 90, width: 90, height: 130))
        fill(0.96, 0.96, 0.94); context.fill(CGRect(x: 240, y: 90, width: 30, height: 130))
        return context.makeImage()!
    }
}

/// Short films made of drawings, so that the library has something to show.
@MainActor
enum DemoFilms {
    private static let years = [1991, 0, 1988, 0, 1994, 0, 0, 1993, 0, 1995, 0, 0, 1992, 1995, 1997, 0]
    private static var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/demo-films").standardizedFileURL
    }
    private static let titles = [
        "Summer by the Sea", "Neon Drive", "Christmas at Grandma’s", "Space Station Tangle", "Skiing Holiday", "Inspector Fog",
        "Robbie the Robot", "Lisa’s Birthday", "The Silent Deep", "Garden Party", "Light on the Moor", "Eagle Pass Railway",
        "Back to the Sea", "Jonah’s Birthday", "Village Fair", "Robbie Goes on Holiday",
    ]

    static func fill(_ target: URL) throws {
        for (index, title) in titles.enumerated() {
            let file = target.appendingPathComponent("\(title).mp4")
            let stills = (1...4).compactMap { NSImage(contentsOf: folder.appendingPathComponent("\(title)-\($0).jpg")) }
                .compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
            guard !stills.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            try write(stills, to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(Double(-index) * 3_600)], ofItemAtPath: file.path)
        }
    }

    static func describe(_ library: LibraryModel) {
        for (recording, year) in zip(library.recordings, years) where year > 0 {
            library.update(RecordingInfo(title: recording.name, year: year, month: year % 2 == 0 ? 12 : nil), for: recording)
        }
    }

    /// Drawings of several films, a bit more than a minute long.
    static func writeTape(to file: URL) throws {
        let stills = ["Summer by the Sea", "Lisa’s Birthday", "Garden Party", "Village Fair", "Skiing Holiday"].flatMap { title in
            (1...4).compactMap { NSImage(contentsOf: folder.appendingPathComponent("\(title)-\($0).jpg")) }
                .compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        }
        guard !stills.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        try write(stills, to: file, frames: 660, framesPerStill: 60)
    }

    /// Eight seconds, during which the picture slowly comes closer.
    static func write(_ stills: [CGImage], to file: URL, frames: Int = 80, framesPerStill: Int = 20) throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 480,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData, writer.status == .writing { usleep(2_000) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: 640, height: 480, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) {
                let closer = CGFloat(frame % framesPerStill) * 1.5
                context.draw(stills[frame / framesPerStill % stills.count], in: CGRect(x: -closer, y: -closer, width: 640 + 2 * closer, height: 480 + 2 * closer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
#endif
