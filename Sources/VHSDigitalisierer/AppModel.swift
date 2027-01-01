import AppKit
import AVFoundation
import UniformTypeIdentifiers
import VHSKern

@MainActor
final class AppModel: ObservableObject {
    enum Access { case unknown, granted, denied }

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    enum Page { case capture, library }

    let engine = CaptureEngine()
    let library: LibraryModel
    let backup: BackupModel
    let shelf: ShelfModel

    @Published var page = Page.capture
    /// Shows the VHS library instead of the editor. The app starts with whatever was used last.
    @Published var showsShelves: Bool {
        didSet {
            store(showsShelves, "showsShelves")
            updateMonitorVolume()
        }
    }
    /// Someone is working on a cover in the library. Leaving now would lose the changes.
    @Published var isDesigning = false
    @Published var showsSettings: Bool { didSet { store(showsSettings, "showsSettings") } }

    @Published var showsSetup = false
    /// Videos that could move from “Movies” to the folder of the app. Set while the question is showing.
    @Published var movable: [Recording]?
    /// Recordings are being shown on a television.
    @Published private(set) var tv: TVModel? { didSet { updateMonitorVolume() } }
    @Published private(set) var signal = SignalCheck()
    @Published var access = Access.unknown
    @Published var videoDevices: [DeviceInfo] = []
    @Published var audioDevices: [DeviceInfo] = []
    @Published var formats: [CaptureFormat] = []
    @Published var status = CaptureEngine.Status()
    @Published var notice: Notice?
    @Published var lastRecording: URL?
    @Published var freeSpace: Int64?

    @Published var videoID: String? { didSet { if videoID != oldValue { signal = SignalCheck(); videoDeviceChanged() } } }
    @Published var audioID: String? { didSet { if audioID != oldValue { signal = SignalCheck(); reconfigure() } } }
    @Published var formatIndex: Int? { didSet { if formatIndex != oldValue { reconfigure() } } }

    @Published var standard: TapeStandard {
        didSet {
            guard standard != oldValue else { return }
            store(standard.rawValue, "standard")
            // A format picked by hand for the other standard would get in the way.
            if formatIndex != nil { formatIndex = nil } else { reconfigure() }
        }
    }

    @Published var title = ""
    @Published var folder: URL { didSet {
        store(folder.path, "folder")
        refreshFreeSpace()
        // Someone chose a place of their own.
        if folder.path != movies.path { isUndecided = false }
    } }
    @Published var codec: VideoCodec { didSet { store(codec.rawValue, "codec") } }
    @Published var quality: Quality { didSet { store(quality.rawValue, "quality") } }
    @Published var aspect: PictureAspect { didSet { store(aspect.rawValue, "aspect") } }
    @Published var deinterlace: Bool { didSet { store(deinterlace, "deinterlace") } }
    @Published var bottomFieldFirst: Bool { didSet { store(bottomFieldFirst, "bottomFieldFirst") } }
    @Published var crop: CropMargins {
        didSet { store([crop.left, crop.top, crop.right, crop.bottom], "crop") }
    }
    @Published var isDetectingBorders = false
    @Published var stereoRepair: Bool {
        didSet { store(stereoRepair, "stereoRepair"); engine.setStereoRepair(stereoRepair) }
    }
    @Published var monitorVolume: Double {
        didSet { store(monitorVolume, "monitorVolume"); updateMonitorVolume() }
    }
    /// 0 turns this off.
    @Published var stopAfterMinutes: Int { didSet { store(stopAfterMinutes, "stopAfterMinutes") } }
    @Published var stopWhenIdle: Bool { didSet { store(stopWhenIdle, "stopWhenIdle") } }

    static let idleLimit: Double = 5 * 60
    static let minimumFreeSpace: Int64 = 2_000_000_000

    private let defaults: UserDefaults
    /// Before version 2.1, recordings lay loose in “Movies”.
    private let movies: URL
    /// The usual place for recordings.
    private let home: URL
    /// The recordings are still loose in “Movies”, and nobody has decided yet whether they should move.
    private var isUndecided = false
    private var waitingVideos: [URL] = []
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private(set) var recordingURL: URL?
    private var stopReason: String?
    private var recordingTitle = ""
    private var isStopping = false
    private var isUpdatingDevices = false
    private var needsReconfigure = false
    private var reconnectAttempts = 0
    private var lastSpaceCheck = Date.distantPast
    private var onIdle: [() -> Void] = []

    /// - Parameter movies: The folder “Movies”, or another one for tests.
    init(defaults: UserDefaults = .standard, movies: URL? = nil) {
        self.defaults = defaults
        library = LibraryModel(defaults: defaults)
        backup = BackupModel(defaults: defaults)
        showsSettings = defaults.object(forKey: "showsSettings") as? Bool ?? true
        showsShelves = defaults.bool(forKey: "showsShelves")
        shelf = ShelfModel(library: library, defaults: defaults)
        let movies = movies ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        self.movies = movies
        home = movies.appendingPathComponent("Tapeglow", isDirectory: true)
        let chosen = defaults.string(forKey: "folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        let isDecided = defaults.bool(forKey: "folderDecided")
        if let chosen, isDecided || chosen.standardizedFileURL.path != movies.standardizedFileURL.path {
            folder = chosen
        } else if isDecided {
            folder = home
        } else if chosen == nil, !defaults.bool(forKey: "setupDone"), defaults.object(forKey: "SUHasLaunchedBefore") == nil,
                  !FileManager.default.fileExists(atPath: ArchiveStore.folder(in: movies).path) {
            // Tapeglow is new on this Mac.
            folder = home
            defaults.set(true, forKey: "folderDecided")
        } else {
            folder = movies
            isUndecided = true
        }
        standard = defaults.string(forKey: "standard").flatMap(TapeStandard.init) ?? .pal
        codec = defaults.string(forKey: "codec").flatMap(VideoCodec.init) ?? .h264
        quality = defaults.string(forKey: "quality").flatMap(Quality.init) ?? .high
        aspect = defaults.string(forKey: "aspect").flatMap(PictureAspect.init) ?? .standard
        deinterlace = defaults.bool(forKey: "deinterlace")
        bottomFieldFirst = defaults.bool(forKey: "bottomFieldFirst")
        let edges = defaults.array(forKey: "crop") as? [Int] ?? []
        crop = edges.count == 4
            ? CropMargins(left: edges[0], top: edges[1], right: edges[2], bottom: edges[3]) : .none
        stereoRepair = defaults.object(forKey: "stereoRepair") as? Bool ?? true
        monitorVolume = defaults.object(forKey: "monitorVolume") as? Double ?? 0.5
        stopAfterMinutes = defaults.integer(forKey: "stopAfterMinutes")
        stopWhenIdle = defaults.object(forKey: "stopWhenIdle") as? Bool ?? true
        library.onDetailsChange = { [backup] in backup.detailsChanged($0) }
        library.onWatch = { [weak self] in self?.watch($0, from: $1) }
        shelf.model = self
        // Moving takes only a moment. If the app was ended just then, the rest follows before anything is shown.
        if isUndecided, let names = defaults.stringArray(forKey: "folderMove") { move(names) }
    }

    private func store(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    // MARK: Start

    func start() async {
        guard timer == nil else { return }
        engine.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        updateMonitorVolume()
        engine.setStereoRepair(stereoRepair)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        createHome()
        backup.start()
        showsSetup = !defaults.bool(forKey: "setupDone")
        if !showsSetup { offerFolder() }
        // At the first launch, the setup explains why macOS asks before it does.
        if !showsSetup || CaptureEngine.isAccessDecided { await requestAccess() }
    }

    /// A VCR that is still running must not be heard over a film in the library.
    private func updateMonitorVolume() { engine.setMonitorVolume(showsShelves || tv != nil ? 0 : Float(monitorVolume)) }

    func requestAccess() async {
        let result = await CaptureEngine.requestAccess()
        access = result.video && result.audio ? .granted : .denied
        if access == .granted { refreshDevices() }
    }

    // MARK: Setup

    /// macOS also counts the microphone of the Mac as a sound input, which would record the room.
    var soundComesFromGrabber: Bool { audioDevices.first { $0.id == audioID }?.isUSB == true }

    func isSetUp(_ step: SetupStep) -> Bool {
        switch step {
        case .access: access == .granted
        case .grabber: selectedVideo != nil
        case .picture: signal.hasPicture
        case .sound: signal.hasSound && soundComesFromGrabber
        }
    }

    func openSetup() {
        guard !status.isRecording else { return }
        showsShelves = false
        page = .capture
        signal = SignalCheck()
        showsSetup = true
    }

    func setupClosed() {
        store(true, "setupDone")
        offerFolder()
        if access == .unknown { Task { await requestAccess() } }
    }

    // MARK: Folder of the app

    private func createHome() {
        guard folder.path == home.path else { return }
        // If this fails, recording says that it can't write there.
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    /// Asks which videos in “Movies” belong to Tapeglow. Other films may lie there as well.
    func offerFolder() {
        guard movable == nil, !status.isRecording else { return }
        guard isUndecided else { return folderDecided() }
        library.refresh(folder: movies, recording: nil)
        // A backup in the new folder must not mix with the originals.
        if backup.folder?.standardizedFileURL.path == home.standardizedFileURL.path { return keepFolder() }
        if library.recordings.isEmpty { moveToHome([]) } else { movable = library.recordings }
    }

    func keepFolder() {
        store(true, "folderDecided")
        folder = movies
        folderDecided()
    }

    func moveToHome(_ recordings: [Recording]) {
        let names = recordings.map(\.url.lastPathComponent)
        library.speech.cancelAll()
        // A copy to the backup disk could be reading one of the files.
        backup.cancelThen { [self] in
            store(names, "folderMove")
            move(names)
            shelf.reload()
            folderDecided()
        }
    }

    private func move(_ names: [String]) {
        do {
            let result = try FolderMove.move(names, from: movies, to: home)
            store(true, "folderDecided")
            folder = home
            isUndecided = false
            backup.moved(result.moved)
            if !result.failed.isEmpty {
                let list = result.failed.map { "“\($0.lastPathComponent)”" }.joined(separator: ", ")
                notice = Notice(
                    title: String(localized: "Some videos could not be moved"),
                    text: String(localized: "They are unchanged and still in “\(movies.displayName)”: \(list)"))
            }
        } catch {
            // Everything is still in its old place. The next launch asks again.
            notice = Notice(title: String(localized: "The videos could not be moved"), text: error.localizedDescription)
        }
        defaults.removeObject(forKey: "folderMove")
        library.refresh(folder: folder, recording: recordingURL)
    }

    private func folderDecided() {
        isUndecided = false
        movable = nil
        let files = waitingVideos
        waitingVideos = []
        if !files.isEmpty { openVideos(files) }
    }

    // MARK: Devices

    var selectedVideo: DeviceInfo? { videoDevices.first { $0.id == videoID } }

    func refreshDevices() {
        guard access == .granted else { return }
        isUpdatingDevices = true
        videoDevices = CaptureEngine.videoDevices()
        audioDevices = CaptureEngine.audioDevices()
        let oldVideo = videoID
        let oldAudio = audioID
        if !videoDevices.contains(where: { $0.id == videoID }) { videoID = videoDevices.first?.id }
        if videoID != oldVideo || !audioDevices.contains(where: { $0.id == audioID }) { matchAudio() }
        isUpdatingDevices = false
        if videoID != oldVideo || audioID != oldAudio { reconfigure() }
    }

    private func videoDeviceChanged() {
        formats = videoID.map(CaptureEngine.formats(ofDevice:)) ?? []
        let wasUpdating = isUpdatingDevices
        isUpdatingDevices = true
        formatIndex = nil
        if !wasUpdating { matchAudio() }
        isUpdatingDevices = wasUpdating
        reconfigure()
    }

    private func matchAudio() {
        audioID = selectedVideo.flatMap { DeviceMatching.audioDevice(for: $0, among: audioDevices)?.id }
    }

    private func reconfigure() {
        guard !isUpdatingDevices, access == .granted else { return }
        guard !status.isRecording else {
            needsReconfigure = true
            return
        }
        needsReconfigure = false
        engine.configure(videoID: videoID, audioID: audioID, formatIndex: formatIndex, standard: standard)
    }

    /// Reconnects after a dropout, at most three times without a picture in between.
    private func reconnect() {
        needsReconfigure = true
        // After a recording, `recordingEnded` takes care of this.
        guard !status.isRecording, reconnectAttempts < 3 else { return }
        reconnectAttempts += 1
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard needsReconfigure else { return }
            refreshDevices()
            if needsReconfigure { reconfigure() }
        }
    }

    // MARK: Recording

    /// Doing both at once could cost frames, so recording waits until a running copy is finished.
    var canRecord: Bool { status.hasPicture && !status.isRecording && !isStopping && !library.isBusy && !showsSetup && movable == nil && tv == nil }

    var settings: RecordingSettings {
        RecordingSettings(
            codec: codec, quality: quality, aspect: aspect, deinterlace: deinterlace, bottomFieldFirst: bottomFieldFirst,
            crop: crop, standard: standard)
    }

    func detectBorders() {
        guard status.hasPicture, !status.isRecording else { return }
        isDetectingBorders = true
        engine.detectBorders()
    }

    /// How many more hours of recording fit on the disk.
    var remainingHours: Double? {
        guard let freeSpace else { return nil }
        let width = status.width > 0 ? status.width : 720
        let height = status.height > 0 ? status.height : standard.pictureHeight
        return Double(max(0, freeSpace - Self.minimumFreeSpace)) / Double(settings.bytesPerHour(width: width, height: height))
    }

    func toggleRecording() {
        if status.isRecording { stopRecording(reason: nil) } else { startRecording() }
    }

    private func startRecording() {
        guard canRecord else { return }
        createHome()
        refreshFreeSpace()
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            notice = Notice(title: String(localized: "Can’t write to this folder"), text: String(localized: "Please choose a different location."))
            return
        }
        if let freeSpace, freeSpace < Self.minimumFreeSpace {
            notice = Notice(title: String(localized: "Not enough free space"), text: String(localized: "Please free up some space or choose a different location."))
            return
        }
        stopReason = nil
        let url = FileNaming.freeVideoURL(in: folder, baseName: FileNaming.baseName(title: title, date: Date()))
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: "Recording a VHS tape")
        engine.startRecording(to: url, settings: settings)
        recordingURL = url
        recordingTitle = title
        library.cancelAnalysis()
        library.cancelDateSearch()
        library.speech.isPaused = true
        backup.isPaused = true
        status.isRecording = true
    }

    func stopRecording(reason: String?) {
        guard status.isRecording, !isStopping else { return }
        isStopping = true
        stopReason = reason
        engine.stopRecording()
    }

    /// What someone has selected in the sidebar.
    func show(_ items: Set<SidebarView.Item>) {
        let urls = Set(items.compactMap { item -> URL? in
            if case .recording(let url) = item { return url }
            return nil
        })
        // “Select All” takes the two entries at the top along, but means the recordings.
        let isAll = !urls.isEmpty && items.isSuperset(of: [.shelves, .capture])
        if items.contains(.shelves), !isAll {
            openShelves()
        } else if items.contains(.capture), !isAll, urls.isEmpty || page != .capture {
            // Added to recordings with the Command key, it can still only be shown alone.
            page = .capture
        } else if !urls.isEmpty {
            library.select(urls)
            page = .library
        }
    }

    func showLastRecording() {
        library.refresh(folder: folder, recording: recordingURL)
        library.selection = lastRecording
        showsShelves = false
        page = .library
    }

    /// Ends a running recording and then calls `action`.
    func finishThen(_ action: @escaping () -> Void) {
        guard status.isRecording else { return action() }
        onIdle.append(action)
        stopRecording(reason: nil)
    }

    private func tick() {
        let fresh = engine.status
        // Between the click and the start of the recording, the engine still reports the old state.
        let pendingStart = status.isRecording && activity != nil && !fresh.isRecording
        status = fresh
        if pendingStart { status.isRecording = true }

        if fresh.hasPicture { reconnectAttempts = 0 } else { isDetectingBorders = false }
        if showsSetup { signal.update(fresh) }
        if Date().timeIntervalSince(lastSpaceCheck) > 5 { refreshFreeSpace() }
        guard fresh.isRecording, !isStopping else { return }
        if stopAfterMinutes > 0, fresh.duration >= Double(stopAfterMinutes * 60) {
            stopRecording(reason: String(localized: "The time limit of \(stopAfterMinutes) minutes has been reached."))
        } else if stopWhenIdle, fresh.idleSeconds >= Self.idleLimit {
            stopRecording(reason: String(localized: "There was no picture and no sound for five minutes. The tape has probably ended."))
        } else if let freeSpace, freeSpace < Self.minimumFreeSpace {
            stopRecording(reason: String(localized: "The disk is almost full."))
        }
    }

    private func handle(_ event: CaptureEngine.Event) {
        switch event {
        case .finished(let url, let losses):
            lastRecording = url
            // The title belongs to this tape, not to the next one.
            if title == recordingTitle { title = "" }
            recordingEnded()
            library.refresh(folder: folder, recording: nil)
            backup.add([url])
            let waiting = backup.folder != nil && !backup.isAvailable
                ? String(localized: "The backup disk is not connected. The copy will be made as soon as you connect it.") : nil
            let text = [stopReason, losses.summary.map { String(localized: "\($0) Check the file and record the tape again if necessary.") }, waiting]
                .compactMap { $0 }.joined(separator: "\n\n")
            if !text.isEmpty { notice = Notice(title: String(localized: "Recording finished and saved"), text: text) }
            stopReason = nil
        case .failed(let text):
            recordingEnded()
            notice = Notice(title: String(localized: "Something went wrong"), text: text)
        case .problem(let text):
            notice = Notice(title: String(localized: "Something went wrong"), text: text)
        case .connectionLost(let text):
            notice = Notice(title: String(localized: "Something went wrong"), text: String(localized: "\(text)\n\nTrying to reconnect."))
            reconnect()
        case .deviceLost(let name):
            // Also after a brief loose contact, when the same device is back right away.
            reconnect()
            notice = Notice(
                title: String(localized: "Device disconnected"),
                text: String(localized: "“\(name)” is no longer connected. If a recording was running, it has been saved up to this point."))
        case .bordersDetected(let found):
            guard isDetectingBorders else { return }
            isDetectingBorders = false
            // The borders of a running recording are fixed.
            guard !status.isRecording else { return }
            if let found {
                crop = found
                if found == .none { notice = Notice(title: String(localized: "No black borders found"), text: String(localized: "You can still set the values by hand.")) }
            } else {
                notice = Notice(title: String(localized: "The picture is too dark"), text: String(localized: "Play a bright scene and try again."))
            }
        case .devicesChanged:
            refreshDevices()
        }
    }

    private func recordingEnded() {
        isStopping = false
        status.isRecording = false
        library.speech.isPaused = false
        backup.isPaused = false
        recordingURL = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        refreshFreeSpace()
        // Catch up on device changes that happened during the recording.
        refreshDevices()
        if needsReconfigure { reconfigure() }
        let actions = onIdle
        onIdle = []
        actions.forEach { $0() }
    }

    func refreshFreeSpace() {
        lastSpaceCheck = Date()
        // A new URL, because URL objects cache what they have read.
        let fresh = URL(fileURLWithPath: folder.path, isDirectory: true)
        let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        freeSpace = values?.volumeAvailableCapacity.map(Int64.init)
    }

    var canAddVideos: Bool { !status.isRecording && !library.isBusy && movable == nil }

    func chooseVideos() {
        guard canAddVideos else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.mpeg4Movie, UTType.quickTimeMovie, UTType("com.apple.m4v-video")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.message = String(localized: "Choose videos to add to your recordings. The files stay where they are, Tapeglow works with a copy. On the same disk, the copy usually needs no extra space.")
        panel.prompt = String(localized: "Add")
        if panel.runModal() == .OK { addVideos(panel.urls) }
    }

    /// Shows the library. Not while recording, because drawing and playing could cost frames.
    var canShowShelves: Bool { !status.isRecording && !showsSetup }

    func openShelves() {
        guard canShowShelves else { return }
        showsShelves = true
    }

    /// Videos opened in the Finder or dropped on the icon of the app.
    func openVideos(_ files: [URL]) {
        guard !isUndecided else {
            waitingVideos += files
            return
        }
        guard canAddVideos else {
            notice = Notice(title: String(localized: "The video can’t be opened right now"), text: String(localized: "Please wait until the recording or the copy is finished."))
            return
        }
        addVideos(files)
    }

    func addVideos(_ files: [URL]) {
        guard canAddVideos else { return }
        createHome()
        // Right after the launch, the list is still empty.
        library.refresh(folder: folder, recording: recordingURL)
        let known = Set(library.recordings.map(\.url.standardizedFileURL.path))
        library.importVideos(files, to: folder) { [weak self] added, problem in
            guard let self else { return }
            library.refresh(folder: folder, recording: recordingURL)
            if !added.isEmpty {
                backup.add(added)
                let paths = Set(added.map(\.standardizedFileURL.path))
                if let match = library.recordings.first(where: { paths.contains($0.url.standardizedFileURL.path) }) {
                    library.search = ""
                    library.selection = match.url
                    page = .library
                    if showsShelves { shelf.open(match, isNew: !known.contains(match.url.standardizedFileURL.path)) }
                }
            }
            if let problem { notice = Notice(title: String(localized: "Some videos could not be added"), text: problem) }
        }
    }

    // MARK: Television

    /// Plays recordings on a television. Not while recording, because reading a second video could cost frames.
    func watch(_ recordings: [Recording], from start: Double) {
        guard tv == nil, !recordings.isEmpty, !status.isRecording, !isStopping else { return }
        tv = TVModel(
            films: recordings.map { TVModel.Film(recording: $0, title: library.title(of: $0), cuts: library.cuts(of: $0)) }, start: start)
    }

    func closeTV() {
        guard let tv else { return }
        let time = tv.close()
        // The tape in the library goes on from there.
        if showsShelves { shelf.watched(tv.film.recording, until: time) }
        self.tv = nil
    }

    // MARK: Removing

    func remove(_ recordings: [Recording], withCopies: Bool = false) {
        for recording in recordings { remove(recording, withCopy: withCopies && backup.includes(recording.url)) }
    }

    /// - Parameter withCopy: Whether the copy on the backup disk goes to the Trash as well.
    func remove(_ recording: Recording, withCopy: Bool = false) {
        guard !library.isBusy else { return }
        if backup.isCopying(recording.url) {
            // Otherwise the copy could be finished just after the recording is gone.
            return backup.cancelThen { [self] in
                remove(recording, withCopy: withCopy)
                backup.run()
            }
        }
        do {
            // The copy is recognized by the original, so it has to be found first.
            let copy = withCopy ? backup.copy(of: recording.url) : nil
            let isMissing = withCopy && copy == nil && !(backup.isAvailable && backup.isWaiting(recording.url))
            try library.remove(recording)
            backup.forget(recording.url)
            if lastRecording?.path == recording.url.path { lastRecording = nil }
            if let copy { removeCopy(copy) }
            if isMissing {
                notice = Notice(
                    title: String(localized: "The backup copy was not removed"),
                    text: String(localized: "It was not found on the backup disk. The recording itself is in the Trash."))
            }
        } catch {
            notice = Notice(
                title: String(localized: "The recording could not be removed"), text: error.localizedDescription)
        }
        library.refresh(folder: folder, recording: recordingURL)
        refreshFreeSpace()
    }

    private func removeCopy(_ copy: URL) {
        do {
            try ArchiveStore(folder: copy.deletingLastPathComponent()).trash(copy)
        } catch {
            notice = Notice(title: String(localized: "The backup copy was not removed"), text: error.localizedDescription)
        }
    }

    func chooseFolder() {
        // During a recording, the free space of this folder is being watched.
        guard !status.isRecording else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }
}
