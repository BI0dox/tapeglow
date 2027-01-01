import SwiftUI
import VHSKern

/// Takes the place of a single recording when several are selected.
struct BatchView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var speech: SpeechModel
    let isRecording: Bool
    @State private var year = ""
    @State private var people = ""
    @State private var hasDescribed = false

    private var recordings: [Recording] { library.batch }
    private var isLocked: Bool { isRecording || library.isBusy }

    var body: some View {
        Form {
            if let run = library.batchRun {
                Section { running(run) }
            } else if let result = library.batchResult {
                Section { finished(result) }
            }
            // First, because macOS scrolls to the first text field.
            details.disabled(library.isBusy)
            Section("Enhance") {
                Picker("Refresh picture", selection: $library.strength) {
                    ForEach(EnhancementStrength.allCases) { Text($0.label).tag($0) }
                }
                Picker("Larger copy for big TVs", selection: $library.enlargement) {
                    ForEach(EnhancementStrength.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Remove empty start and end", isOn: $library.trims)
                Toggle("Boost quiet sound", isOn: $library.raisesVolume)
                Text("Each recording keeps its own cuts and color corrections. The originals stay unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Create Enhanced Copies") { library.runBatch(.enhance) }
            }
            .disabled(isLocked)
            Section("Share") {
                HStack {
                    Button("Create Phone Versions") { library.runBatch(.phone) }
                    Button("Add to Photos") { library.runBatch(.photos) }
                }
                Text("Recordings with a year appear in the right place in Photos.").font(.callout).foregroundStyle(.secondary)
            }
            .disabled(isLocked)
            spokenWords
            Section {
                HStack {
                    Button("Watch on TV") { library.onWatch(recordings, 0) }
                        .help("Plays the recordings one after the other")
                    Spacer()
                    Button("Remove …", role: .destructive) { library.removing = recordings }
                }
            }
            .disabled(isLocked)
            if isRecording {
                Text("You can work on several recordings once the recording is finished.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("\(recordings.count) recordings")
        .navigationSubtitle(subtitle)
        .task { await speech.loadLanguages() }
        .onChange(of: library.marked) { hasDescribed = false }
    }

    private var subtitle: String {
        let seconds = recordings.reduce(0) { $0 + (library.durations[$1.url] ?? 0) }
        return [Format.time(seconds), Format.bytes(recordings.reduce(0) { $0 + $1.size })].joined(separator: ", ")
    }

    private func running(_ run: LibraryModel.BatchRun) -> some View {
        HStack {
            ProgressView(value: library.exportProgress ?? 0) {
                Text("\(run.number) of \(run.count): \(run.title)").lineLimit(1)
            }
            Button("Cancel", action: library.cancelExport)
        }
    }

    @ViewBuilder private func finished(_ result: LibraryModel.BatchResult) -> some View {
        HStack {
            Label(summary(result), systemImage: result.problems.isEmpty && !result.isCanceled ? "checkmark.circle" : "exclamationmark.triangle")
            Spacer()
            if !result.created.isEmpty {
                Button("Show New Files") { NSWorkspace.shared.activateFileViewerSelecting(result.created) }
            }
        }
        ForEach(result.problems, id: \.self) { Text($0).foregroundStyle(.secondary) }
    }

    private func summary(_ result: LibraryModel.BatchResult) -> String {
        let text = result.action == .photos
            ? String(localized: "Added to Photos: \(result.finished)") : String(localized: "New files: \(result.finished)")
        return result.isCanceled ? String(localized: "Canceled. \(text)") : text
    }

    private var spokenWords: some View {
        Section("Spoken Words") {
            let waiting = recordings.filter { speech.state(of: $0.url) != nil }
            let missing = recordings.filter { library.spoken[$0.url] == nil }
            if !SpeechReader.isSupported {
                Text("Searching for spoken words needs macOS 26 or later.").foregroundStyle(.secondary)
            } else if speech.languages?.isEmpty == true {
                Text("This Mac can’t recognize speech.").foregroundStyle(.secondary)
            } else if !waiting.isEmpty {
                HStack {
                    if let current = waiting.first, case .listening(let share) = speech.state(of: current.url) {
                        ProgressView(value: share) { Text("Listening to “\(library.title(of: current))”").lineLimit(1) }
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Waiting: \(waiting.count)")
                        Spacer()
                    }
                    Button("Cancel") { waiting.forEach { speech.cancel($0.url) } }
                }
            } else if missing.isEmpty {
                Text("You can already search for the spoken words of these recordings.").foregroundStyle(.secondary)
            } else {
                LanguagePicker(speech: speech)
                Button("Find Spoken Words") { speech.listen(to: missing.map(\.url)) }
                    .disabled(isRecording || speech.language == nil || speech.languages == nil)
                Text(SpeechNote.text).font(.callout).foregroundStyle(.secondary)
            }
            let failed = recordings.filter { speech.failures[$0.url] != nil }
            ForEach(failed) { Text("“\(library.title(of: $0))”: \(speech.failures[$0.url] ?? "")").foregroundStyle(.secondary) }
        }
    }

    private var details: some View {
        Section {
            TextField("Year", text: $year, prompt: Text("e.g. 1994"))
            TextField("People", text: $people, prompt: Text("e.g. Grandma Rose, Peter"))
            HStack {
                Button("Apply to All") {
                    library.describe(recordings, year: number, people: people)
                    hasDescribed = true
                    (year, people) = ("", "")
                }
                .disabled(number == nil && people.allSatisfy(\.isWhitespace))
                if hasDescribed { Label("Saved", systemImage: "checkmark").foregroundStyle(.secondary) }
            }
        } header: {
            Text("Details")
        } footer: {
            Text("The year replaces what is there. People are added to those already entered.").sectionFooter()
        }
    }

    /// Only complete years, so that half an entry does not end up in every recording.
    private var number: Int? { Int(year).flatMap { (1900...2100).contains($0) ? $0 : nil } }
}
