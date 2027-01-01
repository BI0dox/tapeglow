import AVFoundation
import VHSKern

/// Several recordings that are worked on one after the other.
extension LibraryModel {
    enum BatchAction { case enhance, phone, photos }

    struct BatchRun: Equatable {
        let action: BatchAction
        let count: Int
        /// Starts at 1.
        var number = 1
        var title = ""
    }

    struct BatchResult: Equatable {
        let action: BatchAction
        var finished = 0
        var created: [URL] = []
        /// Each names its recording.
        var problems: [String] = []
        var isCanceled = false
    }

    /// The selected recordings, if there is more than one.
    var batch: [Recording] {
        guard marked.count > 1 else { return [] }
        let found = visibleRecordings.filter { marked.contains($0.url) }
        return found.count > 1 ? found : []
    }

    /// What someone has selected in the list.
    func select(_ urls: Set<URL>) {
        // The list keeps showing what is being worked on.
        guard batchRun == nil, !urls.isEmpty else { return }
        if urls.count == 1 {
            marked = []
            selection = urls.first
        } else {
            marked = urls
            if selection.map({ !urls.contains($0) }) ?? true {
                selection = visibleRecordings.first { urls.contains($0.url) }?.url
            }
        }
    }

    /// Enters the same details for all of them. Empty fields change nothing, and people are added to those already named.
    func describe(_ recordings: [Recording], year: Int?, people: String) {
        let people = people.trimmingCharacters(in: .whitespacesAndNewlines)
        for recording in recordings {
            var info = info(for: recording)
            if let year { info.year = year }
            if !people.isEmpty, info.people.range(of: people, options: .caseInsensitive) == nil {
                info.people = info.people.isEmpty ? people : "\(info.people), \(people)"
            }
            update(info, for: recording)
        }
    }

    func runBatch(_ action: BatchAction) {
        let recordings = batch
        guard !recordings.isEmpty, !isBusy else { return }
        cancelAnalysis()
        batchResult = nil
        message = nil
        batchRun = BatchRun(action: action, count: recordings.count)
        // What is set now counts for all of them, whatever is changed in the meantime.
        let settings = BatchSettings(
            strength: strength, enlargement: enlargement, trims: trims, raisesVolume: raisesVolume)
        let total = max(1, recordings.reduce(0) { $0 + (durations[$1.url] ?? 1) })
        startWriting(reason: "Creating several copies") { [self] in
            var result = BatchResult(action: action)
            var done = 0.0
            for (index, recording) in recordings.enumerated() {
                batchRun?.number = index + 1
                batchRun?.title = title(of: recording)
                let length = durations[recording.url] ?? 1
                let before = done
                let progress: @Sendable (Double) -> Void = { value in
                    Task { @MainActor [weak self] in
                        if self?.batchRun?.number == index + 1, self?.exportProgress != nil {
                            self?.exportProgress = (before + value * length) / total
                        }
                    }
                }
                do {
                    switch action {
                    case .enhance: result.created += [try await enhanced(recording, settings: settings, progress: progress)]
                    case .phone: result.created += [try await phoneVersion(of: recording, progress: progress)]
                    case .photos: try await PhotosLibrary.add(recording.url, date: info(for: recording).date())
                    }
                    result.finished += 1
                } catch {
                    if Task.isCancelled || error is CancellationError {
                        result.isCanceled = true
                        break
                    }
                    result.problems.append(String(localized: "“\(title(of: recording))”: \(error.localizedDescription)"))
                }
                if Task.isCancelled {
                    result.isCanceled = index + 1 < recordings.count
                    break
                }
                done += length
                exportProgress = done / total
            }
            batchRun = nil
            batchResult = result
            return result.created
        }
    }

    private struct BatchSettings {
        let strength: EnhancementStrength
        let enlargement: EnhancementStrength
        let trims: Bool
        let raisesVolume: Bool
    }

    private enum BatchFailure: LocalizedError {
        case nothingLeft

        var errorDescription: String? { String(localized: "Everything was cut out of this recording.") }
    }

    /// Each recording keeps its own cuts and corrections.
    private func enhanced(
        _ recording: Recording, settings: BatchSettings, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let analysis = try await RecordingAnalysis.analyze(recording.url) { progress($0 * 0.15) }
        try Task.checkCancellation()
        if info(for: recording).chapters == nil { setChapters(analysis.chapters, of: recording) }
        // Creating the list may not have got to this one yet.
        if durations[recording.url] == nil { durations[recording.url] = analysis.duration }
        let isCut = !cuts(of: recording).isEmpty
        let parts = isCut ? kept(of: recording) : [settings.trims ? analysis.trimmed : 0...analysis.duration]
        guard !parts.isEmpty else { throw BatchFailure.nothingLeft }
        let info = info(for: recording)
        var options = ExportOptions(
            strength: settings.strength, tones: analysis.tones, adjustments: info.adjustments ?? .neutral,
            gain: settings.raisesVolume ? analysis.gain : 1, title: title(of: recording), date: info.date())
        if settings.enlargement != .off, await RecordingExporter.canEnlarge(recording.url) { options.enlargement = settings.enlargement }
        let size = options.enlargement == .off ? recording.size
            : ExportOptions.enlargedSize(ofFile: recording.size, seconds: analysis.duration)
        return try await write(
            recording, parts: parts, size: size, options: options,
            suffix: options.enlargement == .off ? String(localized: "enhanced") : String(localized: "for big TVs")
        ) { progress(0.15 + $0 * 0.85) }
    }

    private func phoneVersion(of recording: Recording, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let duration = try await AVURLAsset(url: recording.url).load(.duration).seconds
        return try await write(
            recording, parts: [0...duration], size: ExportOptions.compactSize(ofSeconds: duration),
            options: ExportOptions(isCompact: true, title: title(of: recording), date: info(for: recording).date()),
            suffix: String(localized: "for phone"), progress: progress)
    }
}
