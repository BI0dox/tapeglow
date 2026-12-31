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
    enum Page { case info, chapters, enhance, share }

    struct Comparison {
        let before: CGImage
        let after: CGImage
    }

    @Published var recordings: [Recording] = []
    @Published var thumbnails: [URL: CGImage] = [:]
    @Published var durations: [URL: Double] = [:]
    @Published var selection: URL? { didSet { if selection != oldValue { selectionChanged() } } }

    @Published var search = ""
    /// Gewählter Bereich in der Ansicht einer Aufnahme.
    @Published var page = Page.info
    @Published var infos: [URL: RecordingInfo] = [:]
    @Published var cover: NSImage?
    /// Handy-Version je Aufnahme, solange die App läuft.
    @Published private var phoneVersions: [URL: URL] = [:]
    var phoneVersion: URL? { selection.flatMap { phoneVersions[$0] } }
    @Published var isAddingToPhotos = false

    @Published var strength: EnhancementStrength {
        didSet { defaults.set(strength.rawValue, forKey: "strength"); updateComparison() }
    }
    @Published var trims: Bool { didSet { defaults.set(trims, forKey: "trims") } }
    @Published var splits = false
    @Published var raisesVolume: Bool { didSet { defaults.set(raisesVolume, forKey: "raisesVolume") } }

    @Published var analysis: RecordingAnalysis?
    @Published var analysisProgress: Double?
    @Published var comparison: Comparison?
    /// Stelle des Vergleichsbilds als Anteil der Länge.
    @Published var position = 0.3
    @Published var exportProgress: Double?
    @Published var results: [URL] = []
    @Published var message: String?

    var isExporting: Bool { exportProgress != nil }
    var isBusy: Bool { isExporting || isAddingToPhotos }

    /// Dates seen in the picture, for each recording that has been searched.
    @Published var foundDates: [URL: [FoundDate]] = [:]
    @Published var dateProgress: Double?
    /// Told about each change of details, such as title, photo or chapters.
    var onDetailsChange: (URL) -> Void = { _ in }

    private let defaults: UserDefaults
    private var analysisTask: Task<Void, Never>?
    private var comparisonTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var dateTask: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        strength = defaults.string(forKey: "strength").flatMap(EnhancementStrength.init) ?? .gentle
        trims = defaults.object(forKey: "trims") as? Bool ?? true
        raisesVolume = defaults.object(forKey: "raisesVolume") as? Bool ?? true
    }

    var selected: Recording? { recordings.first { $0.url == selection } }

    var visibleRecordings: [Recording] {
        recordings.filter { info(for: $0).matches(search, fileName: $0.name) }
    }

    // MARK: Archiv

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
        // Aus Daten laden, weil NSImage sonst nach einem Austausch das alte Bild behält.
        cover = selection.flatMap { try? Data(contentsOf: store(for: $0).coverURL($0)) }.flatMap(NSImage.init(data:))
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

    // MARK: Teilen

    func createPhoneVersion() {
        guard let recording = selected, let duration = durations[recording.url], !isBusy else { return }
        let info = info(for: recording)
        phoneVersions[recording.url] = nil
        run(recording, parts: [0...duration], size: ExportOptions.compactSize(ofSeconds: duration),
            options: ExportOptions(isCompact: true, title: title(of: recording), date: info.date())
        ) { _ in String(localized: "for phone") } completion: { [weak self] in self?.phoneVersions[recording.url] = $0.first }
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

    // MARK: Liste

    /// - Parameter recording: Datei der laufenden Aufnahme; sie erscheint erst, wenn sie fertig ist.
    func refresh(folder: URL, recording: URL?) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        let old = recordings
        recordings = files
            .filter { $0.pathExtension.lowercased() == "mp4" && $0.path != recording?.path && !isExportTarget($0) }
            .map { url in
                let values = try? url.resourceValues(forKeys: keys)
                return Recording(
                    url: url, date: values?.contentModificationDate ?? .distantPast, size: Int64(values?.fileSize ?? 0))
            }
            .sorted { $0.date > $1.date }
        // Unter demselben Namen kann inzwischen ein anderes Video liegen.
        let unchanged = Set(old).intersection(recordings).reduce(into: Set<URL>()) { $0.insert($1.url) }
        durations = durations.filter { unchanged.contains($0.key) }
        thumbnails = thumbnails.filter { unchanged.contains($0.key) }
        foundDates = foundDates.filter { unchanged.contains($0.key) }
        let selectionIsStale = selection.map { url in old.contains { $0.url == url } && !unchanged.contains(url) } ?? false
        let store = ArchiveStore(folder: folder)
        infos = recordings.reduce(into: [:]) { $0[$1.url] = store.info(for: $1.url) }
        // Dieselbe Datei kann als URL anders geschrieben sein als bei der Aufnahme.
        if let selection, let match = recordings.first(where: { $0.url.path == selection.path }) {
            if match.url != selection { self.selection = match.url }
        } else if !isExporting {
            selection = recordings.first?.url
        }
        phoneVersions = phoneVersions.filter { original, copy in
            !old.contains { $0.url == original } || unchanged.contains(original) && recordings.contains { $0.url.path == copy.path }
        }
        if selectionIsStale { selectionChanged() }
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
                let generator = AVAssetImageGenerator(asset: asset)
                generator.maximumSize = CGSize(width: 160, height: 120)
                let time = CMTime(seconds: min(duration * 0.3, 120), preferredTimescale: 600)
                if let image = try? await generator.image(at: time).image, recordings.contains(recording) { thumbnails[url] = image }
            }
        }
    }

    // MARK: Auswertung und Vergleich

    private func selectionChanged() {
        cancelAnalysis()
        cancelDateSearch()
        comparisonTask?.cancel()
        analysis = nil
        comparison = nil
        results = []
        message = nil
        splits = false
        loadCover()
        updateComparison()
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        analysisProgress = nil
    }

    /// Sucht leere Stellen, Kontrast und Lautstärke der gewählten Aufnahme.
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
        comparisonTask = Task {
            // Beim Ziehen am Regler nicht für jeden Zwischenwert rechnen.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let duration = try? await AVURLAsset(url: url).load(.duration).seconds else { return }
            let pair = try? await RecordingExporter.comparison(
                url, at: duration * position, strength: strength, tones: tones)
            guard !Task.isCancelled, let pair else { return }
            comparison = Comparison(before: pair.before, after: pair.after)
        }
    }

    // MARK: Kopie erstellen

    /// Abschnitte, aus denen neue Dateien entstehen.
    var parts: [ClosedRange<Double>] {
        guard let analysis else { return [] }
        if splits, analysis.segments.count > 1 { return analysis.segments }
        return [trims ? analysis.trimmed : 0...analysis.duration]
    }

    /// Stellen, die in den neuen Dateien fehlen werden.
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

    /// Zeigt die Mitte des Abschnitts im Vergleichsbild.
    func show(_ range: ClosedRange<Double>) {
        guard let analysis, analysis.duration > 0 else { return }
        position = min(0.98, (range.lowerBound + range.upperBound) / 2 / analysis.duration)
        updateComparison()
    }

    func export() {
        guard let recording = selected, let analysis, !isBusy else { return }
        let parts = parts
        let options = ExportOptions(
            strength: strength, tones: analysis.tones, gain: raisesVolume ? analysis.gain : 1,
            title: title(of: recording), date: info(for: recording).date())
        run(recording, parts: parts, size: recording.size, options: options) { index in
            parts.count > 1 ? String(localized: "Part \(index + 1)") : String(localized: "enhanced")
        } completion: { [weak self] in
            if self?.selection == recording.url { self?.results = $0 }
        }
    }

    /// Erstellt je Abschnitt eine neue Datei neben dem Original.
    private func run(
        _ recording: Recording, parts: [ClosedRange<Double>], size: Int64, options: ExportOptions,
        suffix: @escaping (Int) -> String, completion: @escaping ([URL]) -> Void
    ) {
        let folder = recording.url.deletingLastPathComponent()
        let free = (try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?
            .volumeAvailableCapacity
        if let free, Int64(free) < size + AppModel.minimumFreeSpace {
            message = String(localized: "There is not enough free space for the copy.")
            return
        }

        exportProgress = 0
        results = []
        message = nil
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Creating an enhanced copy")
        exportTask = Task {
            let total = parts.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            var done = 0.0
            var created: [URL] = []
            do {
                for (index, part) in parts.enumerated() {
                    let suffix = suffix(index)
                    let target = FileNaming.freeVideoURL(in: folder, baseName: "\(recording.name) – \(suffix)")
                    currentTarget = target
                    let length = part.upperBound - part.lowerBound
                    let before = done
                    try await RecordingExporter.export(recording.url, range: part, options: options, to: target) { value in
                        Task { @MainActor [weak self] in
                            if self?.exportProgress != nil { self?.exportProgress = (before + value * length) / total }
                        }
                    }
                    created.append(target)
                    try? store(for: recording.url).copy(from: recording.url, to: target, titleSuffix: suffix, range: part)
                    done += length
                }
            } catch is CancellationError {
                report(String(localized: "Canceled. The original is unchanged."), for: recording)
            } catch {
                report(String(localized: "The copy could not be created: \(error.localizedDescription)"), for: recording)
            }
            ProcessInfo.processInfo.endActivity(activity)
            currentTarget = nil
            exportProgress = nil
            exportTask = nil
            refresh(folder: folder, recording: nil)
            completion(created)
        }
    }

    /// Nennt die Aufnahme beim Namen, wenn inzwischen eine andere gewählt ist.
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
