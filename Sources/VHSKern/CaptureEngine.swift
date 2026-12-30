import AVFoundation

/// Verbindet Grabber, Vorschau und Aufnahme.
public final class CaptureEngine: NSObject, @unchecked Sendable {
    public struct Status: Sendable {
        public var isRunning = false
        public var isRecording = false
        public var duration: Double = 0
        public var fileSize: Int64 = 0
        public var droppedFrames = 0
        public var width = 0
        public var height = 0
        public var framesPerSecond: Double = 0
        /// Pegel in dB je Kanal; leer, wenn kein Ton ankommt.
        public var audioLevels: [Float] = []
        public var hasPicture = false
        /// The picture has a single color, like the blue or black one of a grabber without a signal.
        public var isPicturePlain = false
        /// Ein Tongerät ist gewählt, liefert aber seit über zwei Sekunden nichts.
        public var isAudioMissing = false
        /// Sekunden ohne Bild und Ton.
        public var idleSeconds: Double = 0

        public init() {}
    }

    /// Was in einer fertigen Aufnahme fehlt.
    public struct Losses: Sendable, Equatable {
        public var frames: Int
        public var audioSeconds: Double

        public init(frames: Int, audioSeconds: Double) {
            self.frames = frames
            self.audioSeconds = audioSeconds
        }

        /// Hinweis in Worten; nil, wenn nichts Hörbares oder Sichtbares fehlt.
        public var summary: String? {
            var parts: [String] = []
            if frames >= 5 { parts.append(String(localized: "\(frames) frames")) }
            if audioSeconds >= 0.1 {
                let seconds = audioSeconds.formatted(.number.precision(.fractionLength(1)).locale(.app))
                parts.append(String(localized: "\(seconds) seconds of sound"))
            }
            guard !parts.isEmpty else { return nil }
            let list = parts.formatted(.list(type: .and).locale(.app))
            return String(localized: "\(list) were lost along the way.")
        }
    }

    public enum Event: Sendable {
        case finished(URL, Losses)
        /// Die Aufnahme ist mit einem Fehler zu Ende gegangen.
        case failed(String)
        /// Der Grabber macht Probleme; eine laufende Aufnahme meldet ihr Ende gesondert.
        case problem(String)
        case connectionLost(String)
        case devicesChanged
        /// Ergebnis von `detectBorders`; nil, wenn das Bild zu dunkel war.
        case bordersDetected(CropMargins?)
        case deviceLost(String)
    }

    public let session = AVCaptureSession()
    /// Wird auf dem Main Thread aufgerufen.
    public var onEvent: ((Event) -> Void)?

    private let sessionQueue = DispatchQueue(label: "vhs.session")
    private let dataQueue = DispatchQueue(label: "vhs.data", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let previewAudio = AVCaptureAudioPreviewOutput()

    private let lock = NSLock()
    private var currentStatus = Status()

    // Nur auf sessionQueue:
    private var activeDeviceIDs: Set<String> = []

    // Nur auf dataQueue:
    private struct Request { let url: URL; let settings: RecordingSettings; let requestedAt: Double }
    private var request: Request?
    private var writer: RecordingWriter?
    private var hasAudioDevice = false
    private var audioFormat: CMFormatDescription?
    private var repair: StereoRepair?
    private var repairEnabled = true
    private var monitor = SignalMonitor()
    private var recordingCrop = CropMargins.none
    private var borderDetector: BorderDetector?
    private var frameTimes: [Double] = []
    private var lastSizeCheck = 0.0

    public override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(deviceConnected), name: .AVCaptureDeviceWasConnected, object: nil)
        center.addObserver(self, selector: #selector(deviceDisconnected), name: .AVCaptureDeviceWasDisconnected, object: nil)
        center.addObserver(self, selector: #selector(sessionFailed), name: .AVCaptureSessionRuntimeError, object: session)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    // MARK: Geräte

    public static func videoDevices() -> [DeviceInfo] {
        let external = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        return external.devices.map(info)
    }

    public static func audioDevices() -> [DeviceInfo] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map(info)
    }

    public static func formats(ofDevice id: String) -> [CaptureFormat] {
        AVCaptureDevice(uniqueID: id).map(captureFormats) ?? []
    }

    private static func info(_ device: AVCaptureDevice) -> DeviceInfo {
        // Core Audio und AVFoundation melden den Anschluss als Vierzeichen-Code "usb ".
        DeviceInfo(id: device.uniqueID, name: device.localizedName, isUSB: device.transportType == 0x7573_6220)
    }

    private static func captureFormats(_ device: AVCaptureDevice) -> [CaptureFormat] {
        device.formats.enumerated().map { index, format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CaptureFormat(
                index: index, width: Int(size.width), height: Int(size.height),
                frameRates: format.videoSupportedFrameRateRanges.map { $0.minFrameRate...max($0.minFrameRate, $0.maxFrameRate) },
                fidelity: fidelity(CMFormatDescriptionGetMediaSubType(format.formatDescription)))
        }
    }

    private static func fidelity(_ type: FourCharCode) -> CaptureFormat.Fidelity {
        switch type {
        case kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_422YpCbCr8_yuvs: .uncompressed
        case kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML, kCMVideoCodecType_H264, kCMVideoCodecType_HEVC: .compressed
        default: .unknown
        }
    }

    /// Whether macOS has already asked for camera and microphone.
    public static var isAccessDecided: Bool {
        [AVMediaType.video, .audio].allSatisfy { AVCaptureDevice.authorizationStatus(for: $0) != .notDetermined }
    }

    public static func requestAccess() async -> (video: Bool, audio: Bool) {
        let video = await AVCaptureDevice.requestAccess(for: .video)
        let audio = await AVCaptureDevice.requestAccess(for: .audio)
        return (video, audio)
    }

    // MARK: Status

    public var status: Status {
        lock.lock()
        defer { lock.unlock() }
        var copy = currentStatus
        let gap = CACurrentMediaTime() - lastFrameTime
        copy.hasPicture = copy.isRunning && copy.width > 0 && gap < 1
        // Manche Grabber schicken ohne Signal gar keine Bilder mehr.
        if copy.isRunning, gap > 1 { copy.idleSeconds = max(copy.idleSeconds, gap) }
        // Ohne neue Daten bliebe sonst der letzte Pegel stehen und verhinderte den automatischen Stopp.
        let audioGap = CACurrentMediaTime() - lastAudioTime
        copy.audioLevels = copy.isRunning && audioGap < 1 ? copy.audioLevels : []
        copy.isAudioMissing = copy.isRunning && expectsAudio && audioGap > 2
        return copy
    }

    /// Unter `lock` gelesen und geschrieben.
    private var lastFrameTime = 0.0
    private var lastAudioTime = 0.0
    private var expectsAudio = false

    private func updateStatus(_ change: (inout Status) -> Void) {
        lock.lock()
        change(&currentStatus)
        lock.unlock()
    }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { self.onEvent?(event) }
    }

    // MARK: Vorschau

    /// - Parameter formatIndex: Index aus `formats(ofDevice:)`; nil wählt das beste Format für `standard`.
    public func configure(videoID: String?, audioID: String?, formatIndex: Int?, standard: TapeStandard) {
        sessionQueue.async {
            self.configureNow(videoID: videoID, audioID: audioID, formatIndex: formatIndex, standard: standard)
        }
    }

    private func configureNow(videoID: String?, audioID: String?, formatIndex: Int?, standard: TapeStandard) {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        activeDeviceIDs = []
        dataQueue.sync {
            hasAudioDevice = false
            audioFormat = nil
            repair = nil
            frameTimes = []
            borderDetector = nil
            monitor = SignalMonitor()
        }
        updateStatus { $0 = Status() }

        guard let videoID, let device = AVCaptureDevice(uniqueID: videoID) else {
            session.commitConfiguration()
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw RecordingError.noPicture }
            session.addInput(input)
            activeDeviceIDs.insert(videoID)

            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8]
            videoOutput.alwaysDiscardsLateVideoFrames = false
            videoOutput.setSampleBufferDelegate(self, queue: dataQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }

            if let audioID, let audioDevice = AVCaptureDevice(uniqueID: audioID) {
                // Auch ohne Zugriff als gewählt merken: Dann bricht eine Aufnahme mit Hinweis ab, statt stumm zu laufen.
                dataQueue.sync { hasAudioDevice = true }
                let audioInput = try? AVCaptureDeviceInput(device: audioDevice)
                if let audioInput, session.canAddInput(audioInput) {
                    session.addInput(audioInput)
                    activeDeviceIDs.insert(audioID)
                    audioOutput.audioSettings = [
                        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
                    ]
                    audioOutput.setSampleBufferDelegate(self, queue: dataQueue)
                    if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
                    if session.canAddOutput(previewAudio) { session.addOutput(previewAudio) }
                } else {
                    emit(.problem(String(localized: "The sound device “\(audioDevice.localizedName)” can’t be opened. Choose another device or “Without sound” under “Sound”.")))
                }
            }

            // Die Sperre muss bis nach startRunning halten, sonst stellt die Session das Format wieder um.
            try device.lockForConfiguration()
            let formats = Self.captureFormats(device)
            let wanted = formatIndex.flatMap { index in formats.first { $0.index == index } }
                ?? CaptureFormat.preferred(from: formats, for: standard)
            if let wanted { Self.apply(wanted, standard: standard, to: device) }
        } catch {
            session.commitConfiguration()
            emit(.problem(String(localized: "“\(device.localizedName)” can’t be opened: \(error.localizedDescription)")))
            return
        }

        session.commitConfiguration()
        session.startRunning()
        device.unlockForConfiguration()
        let running = session.isRunning
        lock.lock()
        lastFrameTime = CACurrentMediaTime()
        lastAudioTime = lastFrameTime
        expectsAudio = audioID != nil
        currentStatus.isRunning = running
        lock.unlock()
    }

    private static func apply(_ wanted: CaptureFormat, standard: TapeStandard, to device: AVCaptureDevice) {
        let format = device.formats[wanted.index]
        device.activeFormat = format
        let ranges = format.videoSupportedFrameRateRanges.map {
            TapeStandard.RateRange(
                rates: $0.minFrameRate...max($0.minFrameRate, $0.maxFrameRate),
                shortest: $0.minFrameDuration, longest: $0.maxFrameDuration)
        }
        guard let duration = standard.frameDuration(in: ranges) else { return }
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    public func setMonitorVolume(_ volume: Float) {
        sessionQueue.async { self.previewAudio.volume = volume }
    }

    public func setStereoRepair(_ enabled: Bool) {
        dataQueue.async {
            // Während der Aufnahme darf sich das Tonformat nicht ändern.
            guard self.writer == nil else { return }
            self.repairEnabled = enabled
            self.audioFormat = nil
            self.repair = nil
        }
    }

    /// Beobachtet etwa zwei Sekunden lang das Bild und meldet dann `bordersDetected`.
    public func detectBorders() {
        dataQueue.async { self.borderDetector = BorderDetector() }
    }

    // MARK: Aufnahme

    public func startRecording(to url: URL, settings: RecordingSettings) {
        dataQueue.async {
            guard self.writer == nil, self.request == nil else { return }
            self.request = Request(url: url, settings: settings, requestedAt: CACurrentMediaTime())
            self.monitor = SignalMonitor()
            self.recordingCrop = settings.crop
            self.updateStatus {
                $0.isRecording = true
                $0.duration = 0
                $0.fileSize = 0
                $0.droppedFrames = 0
                $0.idleSeconds = 0
            }
        }
    }

    public func stopRecording() {
        dataQueue.async { self.finish(error: nil) }
    }

    /// Nur auf dataQueue.
    private func finish(error: Error?) {
        let hadRequest = request != nil
        request = nil
        guard let writer else {
            updateStatus { $0.isRecording = false }
            if hadRequest { emit(.failed((error ?? RecordingError.noPicture).localizedDescription)) }
            return
        }
        self.writer = nil
        Task {
            var failure = error
            do { try await writer.finish() } catch let finishError { failure = failure ?? finishError }
            var frames = 0
            self.updateStatus {
                $0.isRecording = false
                frames = $0.droppedFrames
            }
            let losses = Losses(frames: frames, audioSeconds: writer.lostAudioSeconds)
            self.emit(failure.map { .failed($0.localizedDescription) } ?? .finished(writer.url, losses))
        }
    }

    /// Nur auf dataQueue. Legt die Datei an, sobald Bild- und Tonformat bekannt sind.
    private func beginWritingIfReady(video: CMSampleBuffer) throws {
        guard let request, writer == nil, let format = CMSampleBufferGetFormatDescription(video) else { return }
        if hasAudioDevice, audioFormat == nil {
            if CACurrentMediaTime() - request.requestedAt > 3 { throw RecordingError.noAudio }
            return
        }
        writer = try RecordingWriter(
            url: request.url, videoFormat: format, audioFormat: audioFormat, settings: request.settings)
        self.request = nil
    }

    // MARK: Meldungen

    @objc private func deviceConnected(_ note: Notification) { emit(.devicesChanged) }

    @objc private func deviceDisconnected(_ note: Notification) {
        guard let device = note.object as? AVCaptureDevice else { return }
        let id = device.uniqueID
        let name = device.localizedName
        sessionQueue.async {
            if self.activeDeviceIDs.contains(id) {
                self.stopRecording()
                self.emit(.deviceLost(name))
            }
            self.emit(.devicesChanged)
        }
    }

    @objc private func sessionFailed(_ note: Notification) {
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
        stopRecording()
        updateStatus { $0.isRunning = false }
        let reason = error?.localizedDescription ?? String(localized: "unknown error")
        emit(.connectionLost(String(localized: "The connection to the grabber was lost: \(reason)")))
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        do {
            if output === videoOutput {
                try handleVideo(sampleBuffer)
            } else {
                try handleAudio(sampleBuffer, levels: connection.audioChannels.map(\.averagePowerLevel))
            }
        } catch {
            finish(error: error)
        }
    }

    public func captureOutput(
        _ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        if output === videoOutput, writer != nil { updateStatus { $0.droppedFrames += 1 } }
    }

    private func handleVideo(_ sample: CMSampleBuffer) throws {
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return }
        let now = CACurrentMediaTime()

        frameTimes.append(now)
        frameTimes.removeAll { now - $0 > 2 }
        let rate = frameTimes.count > 1 ? Double(frameTimes.count - 1) / max(0.001, now - frameTimes[0]) : 0
        let crop = recordingCrop.fitted(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        let plain = SignalMonitor.isPlain(image, crop: crop)
        borderDetector?.add(image)
        if let detector = borderDetector, detector.frameCount >= 50 {
            borderDetector = nil
            emit(.bordersDetected(detector.margins))
        }
        let level = status.audioLevels.max()
        let idle = monitor.update(pictureIsPlain: plain, audioLevel: level, time: now)

        try beginWritingIfReady(video: sample)
        let droppedBefore = writer?.droppedFrames ?? 0
        try writer?.appendVideo(sample)
        let newlyDropped = (writer?.droppedFrames ?? 0) - droppedBefore

        var size: Int64?
        if let writer, now - lastSizeCheck > 1 {
            lastSizeCheck = now
            size = (try? FileManager.default.attributesOfItem(atPath: writer.url.path)[.size] as? NSNumber)?.int64Value
        }
        let duration = writer?.duration
        lock.lock()
        lastFrameTime = now
        currentStatus.width = CVPixelBufferGetWidth(image)
        currentStatus.height = CVPixelBufferGetHeight(image)
        currentStatus.framesPerSecond = rate
        currentStatus.idleSeconds = idle
        currentStatus.isPicturePlain = plain
        currentStatus.droppedFrames += newlyDropped
        if let duration { currentStatus.duration = duration }
        if let size { currentStatus.fileSize = size }
        lock.unlock()
    }

    private func handleAudio(_ sample: CMSampleBuffer, levels: [Float]) throws {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let source = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return }
        updateStatus {
            $0.audioLevels = levels
            lastAudioTime = CACurrentMediaTime()
        }

        var output = sample
        if repairEnabled, StereoRepair.applies(sampleRate: source.mSampleRate, channels: Int(source.mChannelsPerFrame)) {
            if repair == nil { repair = StereoRepair() }
            guard let repaired = repair?.process(sample) else { return }
            output = repaired
        }
        if audioFormat == nil { audioFormat = CMSampleBufferGetFormatDescription(output) }
        try writer?.appendAudio(output)
    }
}
