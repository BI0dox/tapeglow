import SwiftUI
import VHSKern

struct LibraryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryModel

    var body: some View {
        Group {
            if library.recordings.isEmpty {
                VStack(spacing: 8) {
                    Text("Noch keine Aufnahmen").font(.title2)
                    Text("Fertige Aufnahmen aus dem Ordner „\(model.folder.lastPathComponent)“ erscheinen hier.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        TextField("Suchen", text: $library.search, prompt: Text("Titel, Jahr, Person …"))
                            .textFieldStyle(.roundedBorder)
                            .padding(8)
                        List(library.visibleRecordings, selection: $library.selection) { recording in
                            RecordingRow(
                                recording: recording, title: library.title(of: recording),
                                year: library.info(for: recording).year,
                                thumbnail: library.thumbnails[recording.url],
                                duration: library.durations[recording.url])
                        }
                        .overlay {
                            if library.visibleRecordings.isEmpty {
                                Text("Nichts gefunden").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 260)
                    .disabled(library.isExporting)
                    Divider()
                    if let recording = library.selected {
                        DetailView(library: library, recording: recording, isRecording: model.status.isRecording)
                    } else {
                        Text("Wähle links eine Aufnahme.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onAppear { library.refresh(folder: model.folder, recording: model.recordingURL) }
    }
}

struct RecordingRow: View {
    let recording: Recording
    let title: String
    let year: Int?
    let thumbnail: CGImage?
    let duration: Double?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.black
                if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable().scaledToFit() }
            }
            .frame(width: 64, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                Text([year.map(String.init), duration.map(Format.time), Format.bytes(recording.size)].compactMap { $0 }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct EnhanceView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool
    @State private var showsOmitted = false

    var body: some View {
        VStack(spacing: 0) {
            ComparisonView(comparison: library.comparison)
            HStack {
                Text("Stelle im Film").font(.caption)
                Slider(value: $library.position, in: 0...0.98) { editing in
                    if !editing { library.updateComparison() }
                }
                if !library.omitted.isEmpty {
                    Button("Was wegfällt (\(library.omitted.count))") { showsOmitted = true }
                        .popover(isPresented: $showsOmitted, arrowEdge: .bottom) { omittedList }
                }
                Button("Abspielen") { NSWorkspace.shared.open(recording.url) }
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([recording.url]) }
            }
            .padding(12)
            Divider()
            Form {
                Picker("Bild auffrischen", selection: $library.strength) {
                    ForEach(EnhancementStrength.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Leeren Anfang und Schluss entfernen", isOn: $library.trims)
                    .disabled(library.splits)
                if let count = library.analysis?.segments.count, count > 1 {
                    Toggle("In \(count) einzelne Filme aufteilen", isOn: $library.splits)
                }
                Toggle("Leisen Ton anheben", isOn: $library.raisesVolume)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 210)
            .disabled(library.isExporting)
            footer.padding(12)
        }
        // Die Auswertung liest die ganze Datei und soll keine laufende Aufnahme stören.
        .task(id: "\(recording.url.path)\(recording.date)\(isRecording)") {
            if !isRecording { library.analyze() }
        }
    }

    private var omittedList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Diese Stellen fehlen in der Kopie").font(.headline)
            Text("Sieh nach, ob dort wirklich nichts zu sehen ist. Stumme Texttafeln können wie leere Stellen wirken.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                ForEach(library.omitted, id: \.lowerBound) { range in
                    HStack {
                        Text("\(Format.time(range.lowerBound)) bis \(Format.time(range.upperBound))").monospacedDigit()
                        Spacer()
                        Button("Zeigen") { library.show(range) }
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .frame(width: 300)
        .padding()
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 12) {
            if let progress = library.exportProgress {
                ProgressView(value: progress) { Text("Kopie wird erstellt, \(Int(progress * 100)) %").font(.caption) }
                Button("Abbrechen", action: library.cancelExport)
            } else if isRecording {
                Text("Verbessern geht wieder, sobald die Aufnahme fertig ist.").foregroundStyle(.secondary)
                Spacer()
            } else if let progress = library.analysisProgress {
                ProgressView(value: progress) { Text("Aufnahme wird geprüft").font(.caption) }
            } else {
                Text(status).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if !library.results.isEmpty {
                    Button("Neue Dateien zeigen") { NSWorkspace.shared.activateFileViewerSelecting(library.results) }
                }
                Button("Verbesserte Kopie erstellen", action: library.export)
                    .buttonStyle(.borderedProminent)
                    .disabled(library.analysis == nil)
            }
        }
        .frame(height: 36)
    }

    private var status: String {
        if let message = library.message { return message }
        if !library.results.isEmpty { return "Fertig. Das Original ist unverändert." }
        return "Das Original bleibt unverändert."
    }
}

/// Zeigt links das Original und rechts die Verbesserung; die Trennlinie lässt sich ziehen.
struct ComparisonView: View {
    let comparison: LibraryModel.Comparison?
    @State private var split = 0.5

    var body: some View {
        ZStack {
            Color.black
            if let comparison {
                let ratio = CGFloat(comparison.after.width) / CGFloat(max(1, comparison.after.height))
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        picture(comparison.after, proxy.size)
                        picture(comparison.before, proxy.size)
                            .mask(alignment: .leading) { Rectangle().frame(width: proxy.size.width * split) }
                        Rectangle().fill(.white).frame(width: 2).offset(x: proxy.size.width * split - 1)
                        VStack {
                            HStack {
                                label("Vorher")
                                Spacer()
                                label("Nachher")
                            }
                            Spacer()
                        }
                        .padding(8)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                        split = min(1, max(0, $0.location.x / proxy.size.width))
                    })
                }
                .aspectRatio(ratio, contentMode: .fit)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Vergleich vorher und nachher")
    }

    private func picture(_ image: CGImage, _ size: CGSize) -> some View {
        Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
    }
}
