import AppKit
import AVFoundation
import VHSKern

struct Recording: Identifiable, Hashable {
    let url: URL
    var date: Date
    var size: Int64

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

@MainActor
final class LibraryModel: ObservableObject {
    enum Page { case info, chapters, cut, enhance, share }

    struct Comparison {
        let before: CGImage
        let after: CGImage
    }

    @Published var recordings: [Recording] = []
    @Published var thumbnails: [URL: CGImage] = [:]
    @Published var durations: [URL: Double] = [:]
    @Published var selection: URL? { didSet { if selection != oldValue { selectionChanged() } } }

    /// The selected recordings, if there is more than one. `selection` is then one of them.
    @Published var marked: Set<URL> = [] { didSet { if marked != oldValue { batchResult = nil } } }
    @Published var batchRun: BatchRun?
    @Published var batchResult: BatchResult?

    @Published var search = "" { didSet { if search != oldValue { findMoments() } } }

    /// A place in a recording where the search words are spoken.
    struct Moment: Identifiable, Equatable {
        let url: URL
        let time: Double
        let text: String
        var id: String { "\(time) \(url.path)" }
    }

    let speech: SpeechModel
    /// What is said in the recordings, as far as the app has listened to them.
    @Published private(set) var spoken: [URL: SpokenText] = [:] { didSet { findMoments() } }
    /// Everything that `search` finds in `spoken`.
    @Published private(set) var moments: [Moment] = []
    /// The page with the chapters shows the spoken words instead.
    @Published var showsSpoken = false
    /// A place that the page with the chapters should play next.
    @Published var jump: Moment?
    private var spokenDates: [URL: Date] = [:]
    private var spokenTask: Task<Void, Never>?
    /// Asks the app to play recordings on the television, from this second on.
    var onWatch: ([Recording], Double) -> Void = { _, _ in }

    /// Selected section in the view of a recording.
    @Published var page = Page.info
    @Published var infos: [URL: RecordingInfo] = [:]
    @Published var cover: NSImage?
    /// Phone version of each recording, as long as the app is running.
    @Published private var phoneVersions: [URL: URL] = [:]
    var phoneVersion: URL? { selection.flatMap { phoneVersions[$0] } }
    @Published var isAddingToPhotos = false

    /// The scenes that were found for the memory film of the selected recording.
    struct Memory: Equatable {
        let found: MemoryScenes
        var variant = 0
        /// The scenes that the film will show.
        var scenes: [ClosedRange<Double>]

        init(_ found: MemoryScenes) {
            self.found = found
            scenes = found.scenes()
        }
    }

    @Published private(set) var memory: Memory?
    @Published private(set) var memoryProgress: Double?
    @Published private(set) var memoryLength: MemoryLength
    /// Finished memory film of each recording, as long as the app is running.
    @Published private var memoryFilms: [URL: URL] = [:]
    var memoryFilm: URL? { selection.flatMap { memoryFilms[$0] } }
    /// Whether the running export is a memory film.
    @Published private(set) var isExportingMemory = false

    @Published var strength: EnhancementStrength {
        didSet { defaults.set(strength.rawValue, forKey: "strength"); updateComparison() }
    }
    /// Whether copies become larger for big televisions, and how much they are sharpened.
    @Published var enlargement: EnhancementStrength {
        didSet { defaults.set(enlargement.rawValue, forKey: "enlargement"); updateComparison() }
    }
    /// False for videos that are already in HD.
    var canEnlarge: Bool {
        comparison.map { RecordingExporter.canEnlarge(width: $0.before.width, height: $0.before.height) } ?? true
    }
    @Published var trims: Bool { didSet { defaults.set(trims, forKey: "trims") } }
    @Published var splits = false
    /// Corrections by hand for the selected recording.
    @Published private(set) var adjustments = PictureAdjustments.neutral
    /// Whether a film made on the page “Cut” is enhanced as well.
    @Published var enhancesCut: Bool { didSet { defaults.set(enhancesCut, forKey: "enhancesCut") } }
    @Published var raisesVolume: Bool { didSet { defaults.set(raisesVolume, forKey: "raisesVolume") } }

    @Published var analysis: RecordingAnalysis?
    @Published var analysisProgress: Double?
    @Published var comparison: Comparison?
    /// Position of the comparison picture as a share of the length.
    @Published var position = 0.3
    @Published var exportProgress: Double?
    @Published var results: [URL] = []
    @Published var message: String?

    var isExporting: Bool { exportProgress != nil }
    /// Set while videos are being added to the folder.
    @Published private(set) var importProgress: Double?
    /// Files are being written; quitting now would discard them.
    var isWriting: Bool { isExporting || importProgress != nil }
    var isBusy: Bool { isWriting || isAddingToPhotos }

    /// Dates seen in the picture, for each recording that has been searched.
    @Published var foundDates: [URL: [FoundDate]] = [:]
    @Published var dateProgress: Double?
    /// The recordings that someone wants to remove, while the app asks whether to do so.
    @Published var removing: [Recording] = []
    /// Told about each change of details, such as title, photo or chapters.
    var onDetailsChange: (URL) -> Void = { _ in }

    private var previewScenes: [Recording: [ClosedRange<Double>]] = [:]
    private let defaults: UserDefaults
    private var analysisTask: Task<Void, Never>?
    private var comparisonTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var dateTask: Task<Void, Never>?
    private var memoryTask: Task<Void, Never>?
    private var adjustmentsTask: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        speech = SpeechModel(defaults: defaults)
        strength = defaults.string(forKey: "strength").flatMap(EnhancementStrength.init) ?? .gentle
        enlargement = defaults.string(forKey: "enlargement").flatMap(EnhancementStrength.init) ?? .off
        trims = defaults.object(forKey: "trims") as? Bool ?? true
        enhancesCut = defaults.object(forKey: "enhancesCut") as? Bool ?? true
        raisesVolume = defaults.object(forKey: "raisesVolume") as? Bool ?? true
        memoryLength = MemoryLength(rawValue: defaults.integer(forKey: "memoryLength")) ?? .medium
        speech.onFinish = { [weak self] in self?.save($1, for: $0) }
    }

    var selected: Recording? { recordings.first { $0.url == selection } }

    var visibleRecordings: [Recording] {
        let heard = Set(moments.map(\.url))
        return recordings.filter { heard.contains($0.url) || info(for: $0).matches(search, fileName: $0.name) }
    }

    // MARK: Archive

    private func store(for url: URL) -> ArchiveStore { ArchiveStore(folder: url.deletingLastPathComponent()) }

    func info(for recording: Recording) -> RecordingInfo {
        infos[recording.url] ?? RecordingInfo()
    }

    func title(of recording: Recording) -> String {
        let title = info(for: recording).title
        return title.isEmpty ? recording.name : title
    }

    func update(_ info: RecordingInfo, for recording: Recording) {
        guard info != self.info(for: recording) else { return }
        // A late change must not bring back the details of a recording that was just removed.
        guard !isRemoved(recording.url) else { return }
        infos[recording.url] = info
        do {
            try store(for: recording.url).save(info, for: recording.url)
            onDetailsChange(recording.url)
        } catch {
            message = String(localized: "The details could not be saved: \(error.localizedDescription)")
        }
    }

    func setCover(from image: URL, for recording: Recording) {
        do {
            try store(for: recording.url).setCover(from: image, for: recording.url)
            onDetailsChange(recording.url)
            message = nil
        } catch {
            message = String(localized: "This photo can’t be used: \(error.localizedDescription)")
        }
        loadCover()
    }

    func removeCover(for recording: Recording) {
        do {
            try store(for: recording.url).removeCover(for: recording.url)
        } catch {
            message = String(localized: "The photo could not be removed: \(error.localizedDescription)")
        }
        loadCover()
    }

    func chooseCover(for recording: Recording) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url { setCover(from: url, for: recording) }
    }

    private func loadCover() {
        // Load from data, because NSImage would otherwise keep the old picture after it was replaced.
        cover = selection.flatMap { try? Data(contentsOf: store(for: $0).coverURL($0)) }.flatMap(NSImage.init(data:))
    }

    // MARK: Spoken words

    private func save(_ transcript: Transcript, for url: URL) {
        guard recordings.contains(where: { $0.url == url }), !isRemoved(url) else { return }
        do {
            try store(for: url).save(transcript, for: url)
            spokenDates[url] = store(for: url).transcriptDate(for: url)
            spoken[url] = SpokenText(transcript)
            onDetailsChange(url)
        } catch {
            message = String(localized: "The details could not be saved: \(error.localizedDescription)")
        }
    }

    /// Reads new transcripts from the disk. Those of long tapes are large, so this happens in the background.
    private func loadSpoken() {
        let dates = recordings.reduce(into: [URL: Date]()) { $0[$1.url] = store(for: $1.url).transcriptDate(for: $1.url) }
        let fresh = dates.filter { spokenDates[$0.key] != $0.value }.map(\.key)
        spokenDates = dates
        if spoken.contains(where: { dates[$0.key] == nil }) { spoken = spoken.filter { dates[$0.key] != nil } }
        guard !fresh.isEmpty else { return }
        let before = spokenTask
        spokenTask = Task {
            await before?.value
            let found = await Task.detached(priority: .userInitiated) {
                fresh.reduce(into: [URL: SpokenText]()) { result, url in
                    let store = ArchiveStore(folder: url.deletingLastPathComponent())
                    result[url] = store.transcript(for: url).map(SpokenText.init)
                }
            }.value
            var all = spoken
            for url in fresh where spokenDates[url] == dates[url] { all[url] = found[url] }
            spoken = all
        }
    }

    private func findMoments() {
        let found = search.allSatisfy(\.isWhitespace) ? [] : recordings.flatMap { recording in
            (spoken[recording.url]?.find(search) ?? []).map { Moment(url: recording.url, time: $0.time, text: $0.text) }
        }
        if found != moments { moments = found }
    }

    /// Shows the recording and plays it from there.
    func open(_ moment: Moment) {
        // While a copy is being created, its recording stays selected.
        guard !isExporting || moment.url == selection else { return }
        select([moment.url])
        guard selection == moment.url, marked.isEmpty else { return }
        page = .chapters
        showsSpoken = true
        jump = moment
    }

    // MARK: Removing

    private func isRemoved(_ url: URL) -> Bool {
        // Without the folder, its disk is missing, which is worth a message.
        !FileManager.default.fileExists(atPath: url.path)
            && FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path)
    }

    /// Moves the recording to the Trash and selects the one next to it.
    func remove(_ recording: Recording) throws {
        let visible = visibleRecordings
        speech.cancel(recording.url)
        try store(for: recording.url).trash(recording.url)
        marked.remove(recording.url)
        guard selection == recording.url else { return }
        adjustmentsTask?.cancel()
        let index = visible.firstIndex { $0.url == recording.url }
        selection = index.flatMap { index in
            index + 1 < visible.count ? visible[index + 1].url : index > 0 ? visible[index - 1].url : nil
        }
    }

    // MARK: Chapters

    func chapters(of recording: Recording) -> [Chapter] {
        // Under the same name there may be a shorter video by now.
        let end = durations[recording.url] ?? .infinity
        return (info(for: recording).chapters ?? []).filter { $0.time < end }
    }

    func setChapters(_ chapters: [Chapter], of recording: Recording) {
        var info = info(for: recording)
        info.chapters = chapters.sorted { $0.time < $1.time }
        update(info, for: recording)
    }

    func findChaptersAgain(in recording: Recording) {
        guard selection == recording.url else { return }
        cancelAnalysis()
        analysis = nil
        message = nil
        var info = info(for: recording)
        info.chapters = nil
        update(info, for: recording)
    }

    // MARK: Cutting

    /// A part of the recording from one chapter to the next.
    struct Scene: Identifiable {
        let range: ClosedRange<Double>
        let title: String
        var id: Double { range.lowerBound }
    }

    func scenes(of recording: Recording) -> [Scene] {
        guard let duration = durations[recording.url], duration > 0 else { return [] }
        let chapters = chapters(of: recording)
        var scenes: [Scene] = []
        if let first = chapters.first, first.time > 0.1 {
            scenes.append(Scene(range: 0...first.time, title: String(localized: "Beginning")))
        }
        for (index, chapter) in chapters.enumerated() {
            let end = index + 1 < chapters.count ? chapters[index + 1].time : duration
            let title = chapter.title.isEmpty ? String(localized: "Chapter \(index + 1)") : chapter.title
            scenes.append(Scene(range: chapter.time...max(chapter.time, end), title: title))
        }
        return scenes
    }

    func cuts(of recording: Recording) -> [Cut] {
        guard let duration = durations[recording.url] else { return [] }
        return Cut.tidied(info(for: recording).cuts ?? [], duration: duration)
    }

    func setCuts(_ cuts: [Cut], of recording: Recording) {
        var info = info(for: recording)
        info.cuts = cuts.isEmpty ? nil : cuts
        update(info, for: recording)
        // The scenes might show something that was just cut out.
        if recording.url == selection { discardMemory() }
    }

    func cutOut(_ range: ClosedRange<Double>, of recording: Recording) {
        guard let duration = durations[recording.url] else { return }
        setCuts(Cut.adding(range, to: cuts(of: recording), duration: duration), of: recording)
    }

    func restore(_ range: ClosedRange<Double>, of recording: Recording) {
        guard let duration = durations[recording.url] else { return }
        setCuts(Cut.restoring(range, in: cuts(of: recording), duration: duration), of: recording)
    }

    /// What the finished film shows of `range`, or of the whole recording.
    func kept(of recording: Recording, in range: ClosedRange<Double>? = nil) -> [ClosedRange<Double>] {
        guard let duration = durations[recording.url] else { return [] }
        return Cut.kept(cuts(of: recording), in: range ?? 0...duration, duration: duration)
    }

    // MARK: Correcting the picture

    func setAdjustments(_ value: PictureAdjustments) {
        guard let recording = selected, value != adjustments else { return }
        adjustments = value
        updateComparison()
        // Not for every step while a slider moves.
        adjustmentsTask?.cancel()
        adjustmentsTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            var info = info(for: recording)
            info.adjustments = value == .neutral ? nil : value
            update(info, for: recording)
        }
    }

    // MARK: Date in the picture

    /// Searches the selected recording, unless its year is known or it has been searched before.
    func findDate() {
        guard let recording = selected, info(for: recording).year == nil, foundDates[recording.url] == nil,
              dateTask == nil else { return }
        let url = recording.url
        dateProgress = 0
        dateTask = Task(priority: .utility) {
            let found = try? await DateFinder.find(in: url) { value in
                Task { @MainActor [weak self] in
                    if self?.selection == url, self?.dateProgress != nil { self?.dateProgress = value }
                }
            }
            guard !Task.isCancelled else { return }
            foundDates[url] = found ?? []
            dateProgress = nil
            dateTask = nil
        }
    }

    func cancelDateSearch() {
        dateTask?.cancel()
        dateTask = nil
        dateProgress = nil
    }

    func use(_ date: FoundDate, for recording: Recording) {
        var info = info(for: recording)
        info.year = date.year
        info.month = date.month
        info.day = date.day
        update(info, for: recording)
    }

    // MARK: Sharing

    func createPhoneVersion() {
        guard let recording = selected, let duration = durations[recording.url], !isBusy else { return }
        let info = info(for: recording)
        phoneVersions[recording.url] = nil
        run(recording, films: [[0...duration]], size: ExportOptions.compactSize(ofSeconds: duration),
            options: ExportOptions(isCompact: true, title: title(of: recording), date: info.date())
        ) { _ in String(localized: "for phone") } completion: { [weak self] in self?.phoneVersions[recording.url] = $0.first }
    }

    // MARK: Memory film

    /// The lengths that are possible for the selected recording. nil until its duration is known.
    var memoryLengths: [MemoryLength]? {
        guard let recording = selected, durations[recording.url] != nil else { return nil }
        return MemoryScenes.lengths(for: kept(of: recording))
    }

    func setMemoryLength(_ length: MemoryLength) {
        guard length != memoryLength else { return }
        memoryLength = length
        defaults.set(length.rawValue, forKey: "memoryLength")
        let wasShown = memory != nil || memoryProgress != nil
        discardMemory()
        if wasShown { findMemoryScenes() }
    }

    func discardMemory() {
        memoryTask?.cancel()
        memoryTask = nil
        memoryProgress = nil
        memory = nil
    }

    func findMemoryScenes() {
        guard let recording = selected, let longest = memoryLengths?.last, memoryTask == nil else { return }
        let url = recording.url
        let kept = kept(of: recording)
        let length = memoryLength.rawValue > longest.rawValue ? longest : memoryLength
        message = nil
        memoryProgress = 0
        memoryTask = Task {
            do {
                let found = try await MemoryScenes.find(in: url, kept: kept, length: length) { value in
                    Task { @MainActor [weak self] in
                        if self?.selection == url, self?.memoryProgress != nil { self?.memoryProgress = value }
                    }
                }
                guard !Task.isCancelled else { return }
                let result = Memory(found)
                if result.scenes.isEmpty {
                    message = String(localized: "No suitable scenes were found.")
                } else {
                    memory = result
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = String(localized: "The recording can’t be read: \(error.localizedDescription)")
            }
            memoryProgress = nil
            memoryTask = nil
        }
    }

    func showOtherMemoryScenes() {
        guard var changed = memory else { return }
        changed.variant += 1
        changed.scenes = changed.found.scenes(variant: changed.variant)
        memory = changed
    }

    func removeMemoryScene(_ scene: ClosedRange<Double>) {
        guard let count = memory?.scenes.count, count > 1 else { return }
        memory?.scenes.removeAll { $0 == scene }
    }

    func createMemoryFilm() {
        guard let recording = selected, let memory, !isBusy else { return }
        var options = ExportOptions(title: title(of: recording), date: info(for: recording).date())
        if enhancesCut {
            options.strength = strength
            options.tones = analysis?.tones ?? .full
            options.adjustments = adjustments
            options.gain = raisesVolume ? analysis?.gain ?? memory.found.gain : 1
        }
        memoryFilms[recording.url] = nil
        let scenes = memory.scenes
        let seconds = scenes.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        isExportingMemory = true
        run(recording, films: [MemoryFilm.parts(of: scenes)], size: ExportOptions.memorySize(ofSeconds: seconds), options: options
        ) { _ in String(localized: "memory film") } write: { target, progress in
            try await RecordingExporter.export(MemoryFilm(recording.url, scenes: scenes), options: options, to: target, progress: progress)
        } completion: { [weak self] in
            self?.memoryFilms[recording.url] = $0.first
        }
        // Without enough space it does not even start.
        if !isExporting { isExportingMemory = false }
    }

    func addToPhotos() {
        guard let recording = selected, !isBusy else { return }
        let date = info(for: recording).date()
        isAddingToPhotos = true
        message = nil
        Task {
            do {
                try await PhotosLibrary.add(recording.url, date: date)
                message = String(localized: "“\(title(of: recording))” is now in Photos.")
            } catch {
                message = String(localized: "That didn’t work: \(error.localizedDescription)")
            }
            isAddingToPhotos = false
        }
    }

    // MARK: Adding videos

    /// The formats that macOS can read without help.
    static func isVideo(_ url: URL) -> Bool { ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) }

    /// Copies videos into the folder of the recordings. The files themselves stay where they are.
    /// - Parameter completion: Gets the videos in the folder, and a text about those that could not be added.
    func importVideos(_ files: [URL], to folder: URL, completion: @escaping ([URL], String?) -> Void) {
        guard !isBusy, !files.isEmpty else { return }
        importProgress = 0
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Adding videos")
        exportTask = Task {
            var added: [URL] = []
            var problems: [String] = []
            for (index, file) in files.enumerated() {
                do {
                    guard Self.isVideo(file), try await Self.isReadable(file) else {
                        problems.append(String(localized: "“\(file.lastPathComponent)” can’t be used. Tapeglow opens videos in the formats MP4, MOV and M4V."))
                        continue
                    }
                    if file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path {
                        added.append(file)
                        continue
                    }
                    added.append(try await BackupStore(folder: folder).backUp(file, sharesSpace: true, progress: { value in
                        Task { @MainActor [weak self] in
                            if self?.importProgress != nil {
                                self?.importProgress = (Double(index) + value) / Double(files.count)
                            }
                        }
                    }))
                } catch is CancellationError {
                    break
                } catch BackupStore.Failure.noSpace {
                    problems.append(String(localized: "There is not enough free space for “\(file.lastPathComponent)”."))
                } catch BackupStore.Failure.damaged {
                    problems.append(String(localized: "“\(file.lastPathComponent)” could not be copied without errors. Please try again."))
                } catch {
                    problems.append(String(localized: "“\(file.lastPathComponent)” can’t be opened: \(error.localizedDescription)"))
                }
            }
            ProcessInfo.processInfo.endActivity(activity)
            importProgress = nil
            exportTask = nil
            completion(added, problems.isEmpty ? nil : problems.joined(separator: "\n\n"))
        }
    }

    private static func isReadable(_ url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            // A missing file has a reason of its own; anything else is no video.
            _ = try url.checkResourceIsReachable()
            return false
        }
        let isProtected = try await asset.load(.hasProtectedContent)
        let isDecodable = try await track.load(.isDecodable)
        return isDecodable && !isProtected
    }

    // MARK: List

    /// - Parameter recording: File of the running recording; it only shows up once it is finished.
    func refresh(folder: URL, recording: URL?) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        let old = recordings
        recordings = files
            .filter { Self.isVideo($0) && $0.path != recording?.path && !isExportTarget($0) }
            .map { url in
                let values = try? url.resourceValues(forKeys: keys)
                return Recording(
                    url: url, date: values?.contentModificationDate ?? .distantPast, size: Int64(values?.fileSize ?? 0))
            }
            .sorted { $0.date > $1.date }
        // A different video may have the same name by now.
        let unchanged = Set(old).intersection(recordings).reduce(into: Set<URL>()) { $0.insert($1.url) }
        durations = durations.filter { unchanged.contains($0.key) }
        thumbnails = thumbnails.filter { unchanged.contains($0.key) }
        foundDates = foundDates.filter { unchanged.contains($0.key) }
        spokenDates = spokenDates.filter { unchanged.contains($0.key) }
        let selectionIsStale = selection.map { url in old.contains { $0.url == url } && !unchanged.contains(url) } ?? false
        let store = ArchiveStore(folder: folder)
        infos = recordings.reduce(into: [:]) { $0[$1.url] = store.info(for: $1.url) }
        // The URL of the same file can be spelled differently than during the recording.
        if let selection, let match = recordings.first(where: { $0.url.path == selection.path }) {
            if match.url != selection { self.selection = match.url }
        } else if !isExporting {
            selection = recordings.first?.url
        }
        func remains(_ original: URL, _ copy: URL) -> Bool {
            !old.contains { $0.url == original } || unchanged.contains(original) && recordings.contains { $0.url.path == copy.path }
        }
        phoneVersions = phoneVersions.filter { remains($0.key, $0.value) }
        memoryFilms = memoryFilms.filter { remains($0.key, $0.value) }
        marked.formIntersection(recordings.map(\.url))
        for url in speech.queue where !recordings.contains(where: { $0.url == url }) { speech.cancel(url) }
        if selectionIsStale { selectionChanged() }
        findMoments()
        loadSpoken()
        loadThumbnails()
    }

    private var currentTarget: URL?
    private func isExportTarget(_ url: URL) -> Bool { url.path == currentTarget?.path }

    private func loadThumbnails() {
        let missing = recordings.filter { durations[$0.url] == nil }
        Task {
            for recording in missing {
                let url = recording.url
                let asset = AVURLAsset(url: url)
                guard let duration = try? await asset.load(.duration).seconds,
                      recordings.contains(recording) else { continue }
                durations[url] = duration
                if let image = await PreviewScenes.still(of: asset, duration: duration), recordings.contains(recording) {
                    thumbnails[url] = image
                }
            }
        }
    }

    /// Short scenes from the whole recording, without sound. The first time, finding them takes a moment.
    func preview(of recording: Recording) async -> AVAsset? {
        let asset = AVURLAsset(url: recording.url)
        do {
            let scenes: [ClosedRange<Double>]
            if let known = previewScenes[recording] {
                scenes = known
            } else {
                scenes = try await PreviewScenes.find(in: asset)
                previewScenes[recording] = scenes
            }
            return try await PreviewScenes.movie(of: asset, scenes: scenes)
        } catch {
            // The still picture simply stays.
            return nil
        }
    }

    // MARK: Analysis and comparison

    private func selectionChanged() {
        cancelAnalysis()
        cancelDateSearch()
        discardMemory()
        comparisonTask?.cancel()
        analysis = nil
        comparison = nil
        results = []
        message = nil
        splits = false
        adjustments = selection.flatMap { infos[$0]?.adjustments } ?? .neutral
        loadCover()
        updateComparison()
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        analysisProgress = nil
    }

    /// Looks for empty parts, contrast and volume of the selected recording.
    func analyze() {
        guard let url = selection, analysis == nil, analysisTask == nil else { return }
        analysisProgress = 0
        analysisTask = Task {
            do {
                let found = try await RecordingAnalysis.analyze(url) { value in
                    Task { @MainActor [weak self] in
                        if self?.selection == url, self?.analysisProgress != nil { self?.analysisProgress = value }
                    }
                }
                guard !Task.isCancelled, selection == url else { return }
                analysis = found
                analysisProgress = nil
                analysisTask = nil
                if let recording = selected, info(for: recording).chapters == nil {
                    setChapters(found.chapters, of: recording)
                }
                updateComparison()
            } catch {
                guard !Task.isCancelled, selection == url else { return }
                analysisProgress = nil
                message = String(localized: "The recording can’t be read: \(error.localizedDescription)")
            }
        }
    }

    func updateComparison() {
        comparisonTask?.cancel()
        guard let url = selection else { return }
        let strength = strength
        let tones = analysis?.tones ?? .full
        let position = position
        let adjustments = adjustments
        let enlargement = enlargement
        comparisonTask = Task {
            // While the slider is being dragged, do not compute every value in between.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let duration = try? await AVURLAsset(url: url).load(.duration).seconds else { return }
            let pair = try? await RecordingExporter.comparison(
                url, at: duration * position, strength: strength, tones: tones, adjustments: adjustments, enlargement: enlargement)
            guard !Task.isCancelled, let pair else { return }
            comparison = Comparison(before: pair.before, after: pair.after)
        }
    }

    // MARK: Creating a copy

    /// Whether the selected recording has been cut by hand. That then counts instead of the automatic cuts.
    var isCut: Bool { selected.map { !cuts(of: $0).isEmpty } ?? false }

    /// The new files, each with the parts of the recording that it joins.
    var films: [[ClosedRange<Double>]] {
        if let recording = selected, isCut {
            let kept = kept(of: recording)
            return kept.isEmpty ? [] : [kept]
        }
        guard let analysis else { return [] }
        if splits, analysis.segments.count > 1 { return analysis.segments.map { [$0] } }
        return [[trims ? analysis.trimmed : 0...analysis.duration]]
    }

    /// Everything that ends up in new files.
    var parts: [ClosedRange<Double>] { films.flatMap { $0 } }

    /// Parts that will be missing from the new files.
    var omitted: [ClosedRange<Double>] {
        guard let analysis else { return [] }
        var result: [ClosedRange<Double>] = []
        var position = 0.0
        for part in parts {
            if part.lowerBound - position > 0.1 { result.append(position...part.lowerBound) }
            position = max(position, part.upperBound)
        }
        if analysis.duration - position > 0.1 { result.append(position...analysis.duration) }
        return result
    }

    /// Shows the middle of the section in the comparison picture.
    func show(_ range: ClosedRange<Double>) {
        guard let analysis, analysis.duration > 0 else { return }
        position = min(0.98, (range.lowerBound + range.upperBound) / 2 / analysis.duration)
        updateComparison()
    }

    func export() {
        guard analysis != nil else { return }
        let films = films
        let single = enlargement != .off && canEnlarge ? String(localized: "for big TVs") : String(localized: "enhanced")
        export(films, enhanced: true) { index in
            films.count > 1 ? String(localized: "Part \(index + 1)") : single
        }
    }

    /// Creates a film without the parts that were cut out.
    func exportCut() {
        guard isCut else { return }
        export(films, enhanced: enhancesCut) { _ in String(localized: "cut") }
    }

    /// Saves one scene as a film of its own.
    func export(_ scene: Scene) {
        guard let recording = selected else { return }
        let kept = kept(of: recording, in: scene.range)
        // Someone who asks for a scene that was cut out wants it anyway.
        export([kept.isEmpty ? [scene.range] : kept], enhanced: enhancesCut) { _ in scene.title }
    }

    /// Creating an enhanced film has to wait for the results of the analysis.
    var canExportCut: Bool { !isBusy && (!enhancesCut || analysis != nil) }

    private func export(_ films: [[ClosedRange<Double>]], enhanced: Bool, suffix: @escaping (Int) -> String) {
        guard let recording = selected, !films.isEmpty, !isBusy, !enhanced || analysis != nil else { return }
        var options = ExportOptions(title: title(of: recording), date: info(for: recording).date())
        if enhanced, let analysis {
            options.strength = strength
            options.tones = analysis.tones
            options.adjustments = adjustments
            options.gain = raisesVolume ? analysis.gain : 1
            options.enlargement = canEnlarge ? enlargement : .off
        }
        let size = options.enlargement == .off ? recording.size
            : ExportOptions.enlargedSize(ofFile: recording.size, seconds: durations[recording.url] ?? 0)
        run(recording, films: films, size: size, options: options, suffix: suffix, completion: { [weak self] in
            if self?.selection == recording.url { self?.results = $0 }
        })
    }

    /// Creates the new files next to the original.
    private func run(
        _ recording: Recording, films: [[ClosedRange<Double>]], size: Int64, options: ExportOptions,
        suffix: @escaping (Int) -> String,
        write: ((URL, @escaping @Sendable (Double) -> Void) async throws -> Void)? = nil,
        completion: @escaping ([URL]) -> Void
    ) {
        guard Self.hasSpace(for: size, in: recording.url.deletingLastPathComponent()) else {
            message = WritingFailure.noSpace.localizedDescription
            return
        }

        results = []
        message = nil
        startWriting(reason: "Creating an enhanced copy") { [self] in
            func duration(of parts: [ClosedRange<Double>]) -> Double {
                parts.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            }
            let total = max(0.001, duration(of: films.flatMap { $0 }))
            var done = 0.0
            var created: [URL] = []
            do {
                for (index, parts) in films.enumerated() {
                    let length = duration(of: parts)
                    let before = done
                    created.append(try await self.write(
                        recording, parts: parts, size: 0, options: options, suffix: suffix(index), write: write
                    ) { value in
                        Task { @MainActor [weak self] in
                            if self?.exportProgress != nil { self?.exportProgress = (before + value * length) / total }
                        }
                    })
                    done += length
                }
            } catch is CancellationError {
                report(String(localized: "Canceled. The original is unchanged."), for: recording)
            } catch {
                report(String(localized: "The copy could not be created: \(error.localizedDescription)"), for: recording)
            }
            return created
        } completion: { completion($0) }
    }

    /// Does work that writes files. Until it ends, quitting asks first, and nothing else can be started.
    /// - Parameter work: Returns the new files.
    func startWriting(
        reason: String, work: @escaping @MainActor () async -> [URL], completion: @escaping ([URL]) -> Void = { _ in }
    ) {
        guard let folder = selection?.deletingLastPathComponent() else { return }
        exportProgress = 0
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: reason)
        exportTask = Task {
            let created = await work()
            ProcessInfo.processInfo.endActivity(activity)
            exportProgress = nil
            exportTask = nil
            isExportingMemory = false
            refresh(folder: folder, recording: nil)
            completion(created)
        }
    }

    /// Writes one new file next to the recording.
    func write(
        _ recording: Recording, parts: [ClosedRange<Double>], size: Int64, options: ExportOptions, suffix: String,
        write: ((URL, @escaping @Sendable (Double) -> Void) async throws -> Void)? = nil,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let folder = recording.url.deletingLastPathComponent()
        guard Self.hasSpace(for: size, in: folder) else { throw WritingFailure.noSpace }
        let target = FileNaming.freeVideoURL(
            in: folder, baseName: FileNaming.baseName(title: "\(recording.name) – \(suffix)", date: recording.date))
        currentTarget = target
        defer { currentTarget = nil }
        if let write {
            try await write(target, progress)
        } else {
            try await RecordingExporter.export(recording.url, parts: parts, options: options, to: target, progress: progress)
        }
        try? store(for: recording.url).copy(from: recording.url, to: target, titleSuffix: suffix, parts: parts)
        return target
    }

    private enum WritingFailure: LocalizedError {
        case noSpace

        var errorDescription: String? { String(localized: "There is not enough free space for the copy.") }
    }

    private static func hasSpace(for size: Int64, in folder: URL) -> Bool {
        // A new URL, because URL objects cache what they have read.
        let free = (try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?
            .volumeAvailableCapacity
        return free.map { Int64($0) >= size + AppModel.minimumFreeSpace } ?? true
    }

    /// Mentions the recording by name if a different one is selected by now.
    private func report(_ text: String, for recording: Recording) {
        message = selection == recording.url ? text : String(localized: "“\(title(of: recording))”: \(text)")
    }

    func cancelExport() { exportTask?.cancel() }

    func cancelThen(_ action: @escaping @MainActor () -> Void) {
        guard let exportTask else { return action() }
        exportTask.cancel()
        Task {
            await exportTask.value
            action()
        }
    }
}
