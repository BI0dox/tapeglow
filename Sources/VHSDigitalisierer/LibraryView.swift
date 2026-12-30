import SwiftUI
import VHSKern

/// Seitenleiste: oben die neue Aufnahme, darunter alle fertigen.
/// Das Modell wird nicht beobachtet, damit nicht jeder Pegelausschlag die Liste neu aufbaut.
struct SidebarView: View {
    enum Item: Hashable { case capture, recording(URL) }

    let model: AppModel
    @ObservedObject var library: LibraryModel
    let page: AppModel.Page
    /// Sekunden seit Beginn der laufenden Aufnahme.
    let recordingTime: Int?

    var body: some View {
        List(selection: selection) {
            Label("Neue Aufnahme", systemImage: "record.circle")
                .badge(recordingTime.map { Text(Format.time(Double($0))).monospacedDigit() })
                .tag(Item.capture)
            Section("Meine Aufnahmen") {
                ForEach(library.visibleRecordings) { recording in
                    RecordingRow(
                        recording: recording, title: library.title(of: recording),
                        year: library.info(for: recording).year,
                        thumbnail: library.thumbnails[recording.url],
                        duration: library.durations[recording.url])
                        .tag(Item.recording(recording.url))
                        // Während eine Kopie entsteht, bleibt ihre Aufnahme gewählt.
                        .selectionDisabled(library.isExporting && recording.url != library.selection)
                }
                if library.visibleRecordings.isEmpty {
                    Text(library.recordings.isEmpty ? "Noch keine Aufnahmen" : "Nichts gefunden")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $library.search, placement: .sidebar, prompt: "Titel, Jahr, Person …")
        .onAppear(perform: refresh)
        .onChange(of: page) { refresh() }
        .onReceive(model.$folder.dropFirst().receive(on: RunLoop.main)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private var selection: Binding<Item?> {
        Binding {
            page == .capture ? .capture : library.selection.map(Item.recording)
        } set: { item in
            switch item {
            case .capture: model.page = .capture
            case .recording(let url):
                library.selection = url
                model.page = .library
            case nil: break
            }
        }
    }

    private func refresh() { library.refresh(folder: model.folder, recording: model.recordingURL) }
}

struct LibraryDetail: View {
    @ObservedObject var library: LibraryModel
    let isRecording: Bool

    var body: some View {
        if let recording = library.selected {
            DetailView(library: library, recording: recording, isRecording: isRecording)
        } else {
            ContentUnavailableView(
                "Keine Aufnahme gewählt", systemImage: "film.stack",
                description: Text("Wähle links eine Aufnahme aus."))
                .navigationTitle("Meine Aufnahmen")
        }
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
            .frame(width: 56, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                Text([year.map(String.init), duration.map(Format.time)].compactMap { $0 }.joined(separator: ", "))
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
        ComparisonView(comparison: library.comparison)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                positionBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
            .background(.black)
            .environment(\.colorScheme, .dark)
            .inspector(isPresented: .constant(true)) {
                options.inspectorColumnWidth(min: 290, ideal: 320, max: 400)
            }
            // Die Auswertung liest die ganze Datei und soll keine laufende Aufnahme stören.
            .task(id: "\(recording.url.path)\(recording.date)\(isRecording)") {
                if !isRecording { library.analyze() }
            }
    }

    private var positionBar: some View {
        HStack(spacing: 12) {
            Text("Stelle im Film")
            Slider(value: $library.position, in: 0...0.98) { editing in
                if !editing { library.updateComparison() }
            }
            .accessibilityLabel("Stelle im Film")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .floatingBar()
    }

    private var options: some View {
        Form {
            Section("Bild auffrischen") {
                Picker("Bild auffrischen", selection: $library.strength) {
                    ForEach(EnhancementStrength.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section("Länge") {
                Toggle("Leeren Anfang und Schluss entfernen", isOn: $library.trims)
                    .disabled(library.splits)
                if let count = library.analysis?.segments.count, count > 1 {
                    Toggle("In \(count) einzelne Filme aufteilen", isOn: $library.splits)
                }
                if !library.omitted.isEmpty {
                    Button("Was wegfällt (\(library.omitted.count))") { showsOmitted = true }
                        .popover(isPresented: $showsOmitted, arrowEdge: .leading) { omittedList }
                }
            }
            Section("Ton") {
                Toggle("Leisen Ton anheben", isOn: $library.raisesVolume)
            }
        }
        .formStyle(.grouped)
        .disabled(library.isExporting)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer.padding(20) }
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

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = library.exportProgress {
                ProgressView(value: progress) { Text("Kopie wird erstellt, \(Int(progress * 100)) %") }
                Button(action: library.cancelExport) { Text("Abbrechen").frame(maxWidth: .infinity) }
            } else if isRecording {
                Text("Verbessern geht wieder, sobald die Aufnahme fertig ist.").foregroundStyle(.secondary)
            } else if let progress = library.analysisProgress {
                ProgressView(value: progress) { Text("Aufnahme wird geprüft") }
            } else {
                Text(status).foregroundStyle(.secondary)
                if !library.results.isEmpty {
                    Button { NSWorkspace.shared.activateFileViewerSelecting(library.results) } label: {
                        Text("Neue Dateien zeigen").frame(maxWidth: .infinity)
                    }
                }
                Button(action: library.export) {
                    Text("Verbesserte Kopie erstellen").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(library.analysis == nil)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                        Rectangle().fill(.white).frame(width: 2)
                            .overlay { handle }
                            .offset(x: proxy.size.width * split - 1)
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

    private var handle: some View {
        Image(systemName: "chevron.left.chevron.right")
            .font(.caption.bold())
            .foregroundStyle(.black)
            .frame(width: 28, height: 28)
            .background(.white, in: Circle())
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
    }
}
