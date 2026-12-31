#if DEBUG
import AppKit
import AVFoundation
import VHSKern

/// Beispielzustände für Tests und Bilder. Die fertige App enthält sie nicht.
/// Mit der Umgebungsvariable `VHS_DEMO=aufnahme` startet die App in diesem Zustand, siehe scripts/bilder.sh.
@MainActor
enum Demo: String, CaseIterable {
    case ohneGeraet = "ohne-geraet", aufnahme, raender, verbessern, infos, teilen
    case kapitel, schneiden, korrektur, datum, einrichtung, vorschau, einrichtungFertig = "einrichtung-fertig"

    static let current = ProcessInfo.processInfo.environment["VHS_DEMO"].flatMap(Demo.init)

    static func makeModel() -> AppModel {
        guard let current else { return AppModel() }
        let model = AppModel(defaults: UserDefaults(suiteName: "demo-\(UUID().uuidString)")!)
        do { try current.prepare(model) } catch { fatalError("Beispiel nicht darstellbar: \(error)") }
        return model
    }

    func prepare(_ model: AppModel) throws {
        // Ein eigener Ordner, damit die Seitenleiste nicht den Inhalt von „Filme“ zeigt.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("vhs-\(UUID().uuidString)/VHS tapes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model.folder = folder
        model.access = .granted
        let library = model.library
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
        case .ohneGeraet: break
        case .vorschau:
            try Self.writeMovie(to: first.url)
            library.durations[first.url] = nil
            library.thumbnails[first.url] = nil
            library.refresh(folder: folder, recording: nil)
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
        case .verbessern, .infos, .teilen, .korrektur:
            library.analysis = RecordingAnalysis(
                duration: 4_521, segments: [10...2_000, 2_020...4_500], tones: .full, gain: 1.4)
            library.comparison = LibraryModel.Comparison(
                before: Self.picture(faded: true), after: Self.picture(faded: false))
            library.splits = true
            if self == .korrektur {
                library.setAdjustments(PictureAdjustments(brightness: 0.3, saturation: 0.2, warmth: -0.25))
                library.cutOut(0...12, of: first)
            }
            library.page = self == .infos ? .info : self == .teilen ? .share : .enhance
            model.page = .library
        }
    }

    /// Meldet dem Skript die Fensternummer, sobald das Fenster fertig gezeichnet ist.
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
        if self == .vorschau {
            try? await Task.sleep(for: .seconds(2))
            let height = CGDisplayBounds(CGMainDisplayID()).height
            for y in stride(from: 90.0, to: 175, by: 5) {
                let point = CGPoint(x: window.frame.minX + 60, y: height - window.frame.maxY + y)
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(30))
            }
            try? await Task.sleep(for: .seconds(2))
        }
        if environment["VHS_DEMO_PROBE"] != nil { await probe(model, window) }
        try? await Task.sleep(for: .seconds(1))
        if let path = environment["VHS_DEMO_FENSTER"] {
            try? "\((window.attachedSheet ?? window).windowNumber)".write(toFile: path, atomically: true, encoding: .utf8)
        }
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

    /// Der Bildschirm der Testrechner ist kleiner als das Fenster. Mit dem Ende der App gilt wieder die alte Größe.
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

    /// A minute long: black first, then a new color every ten seconds.
    static func writeMovie(to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(url: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 480])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let beach = picture(faded: false)
        for frame in 0..<600 {
            while !input.isReadyForMoreMediaData { usleep(1_000) }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32ARGB, nil, &made)
            let buffer = made!
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: 640, height: 480, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            let all = CGRect(x: 0, y: 0, width: 640, height: 480)
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(all)
            if frame >= 150 {
                context.draw(beach, in: all)
                context.setFillColor(CGColor(red: frame / 100 % 2 == 0 ? 1 : 0, green: 0.2, blue: frame / 100 % 3 == 0 ? 1 : 0, alpha: 0.5))
                context.fill(all)
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: frame * 6 % 600, y: 200, width: 80, height: 80))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
    }

    /// Gezeichneter Strand, wahlweise mit den flauen Farben einer alten Kassette.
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
#endif
