import SwiftUI
import VHSKern

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(
                model: model, library: model.library, page: model.page,
                recordingTime: model.status.isRecording ? Int(model.status.duration) : nil)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            switch model.page {
            case .capture: CaptureView(model: model)
            case .library: LibraryDetail(library: model.library, isRecording: model.status.isRecording)
            }
        }
        .frame(minWidth: 1000, minHeight: 640)
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.text), dismissButton: .default(Text("OK")))
        }
    }
}

struct CaptureView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        picture
            .safeAreaInset(edge: .bottom, spacing: 0) {
                RecordingBar(model: model)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
            .background(.black)
            // Auf dem schwarzen Grund des Videobilds sind helle Schrift und dunkles Glas gut lesbar.
            .environment(\.colorScheme, .dark)
            .navigationTitle("Neue Aufnahme")
            .inspector(isPresented: $model.showsSettings) {
                SettingsPanel(model: model)
                    .inspectorColumnWidth(min: 290, ideal: 320, max: 400)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.showsSettings.toggle() } label: {
                        Label("Einstellungen", systemImage: "sidebar.trailing")
                    }
                    .help(model.showsSettings ? "Einstellungen ausblenden" : "Einstellungen einblenden")
                }
            }
    }

    private var picture: some View {
        ZStack {
            PreviewView(session: model.engine.session)
                .overlay { CropOverlay(crop: fittedCrop, width: model.status.width, height: model.status.height, isRecording: model.status.isRecording) }
                .aspectRatio(displayRatio, contentMode: .fit)
                .opacity(model.status.hasPicture ? 1 : 0)
            if !model.status.hasPicture { hint }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fittedCrop: CropMargins {
        model.crop.fitted(width: model.status.width, height: model.status.height)
    }

    private var displayRatio: CGFloat {
        if let ratio = model.aspect.ratio { return CGFloat(ratio.width) / CGFloat(ratio.height) }
        guard model.status.height > 0 else { return 4 / 3 }
        return CGFloat(model.status.width) / CGFloat(model.status.height)
    }

    @ViewBuilder private var hint: some View {
        if model.access == .denied {
            ContentUnavailableView {
                Label("Kein Zugriff auf Kamera und Mikrofon", systemImage: "lock")
            } description: {
                Text("macOS behandelt den Grabber wie eine Kamera mit Mikrofon. Erlaube der App beides in den Systemeinstellungen und starte sie danach neu.")
            } actions: {
                Button("Kamera-Freigabe öffnen") { openPrivacy("Privacy_Camera") }
                Button("Mikrofon-Freigabe öffnen") { openPrivacy("Privacy_Microphone") }
            }
        } else if model.videoDevices.isEmpty {
            ContentUnavailableView(
                "Kein Grabber gefunden", systemImage: "cable.connector",
                description: Text("Schließe den Video-Grabber per USB an. Er erscheint hier automatisch."))
        } else {
            ContentUnavailableView(
                "Noch kein Bild", systemImage: "play.tv",
                description: Text("Prüfe die Kabel zwischen Rekorder und Grabber und drücke am Rekorder auf Play."))
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension View {
    /// Schwebende Bedienleiste: Liquid Glass ab macOS 26, davor das übliche durchscheinende Material.
    @ViewBuilder func floatingBar() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }
}

/// Markiert rot, was wegfällt. Während der Aufnahme ist nur noch der Ausschnitt zu sehen.
struct CropOverlay: View {
    let crop: CropMargins
    let width: Int
    let height: Int
    let isRecording: Bool

    var body: some View {
        GeometryReader { proxy in
            let x = proxy.size.width / CGFloat(max(1, width))
            let y = proxy.size.height / CGFloat(max(1, height))
            let middle = CGFloat(max(0, height - crop.top - crop.bottom)) * y
            VStack(spacing: 0) {
                color.frame(height: CGFloat(crop.top) * y)
                HStack(spacing: 0) {
                    color.frame(width: CGFloat(crop.left) * x)
                    Spacer(minLength: 0)
                    color.frame(width: CGFloat(crop.right) * x)
                }
                .frame(height: middle)
                color.frame(height: CGFloat(crop.bottom) * y)
            }
        }
        .allowsHitTesting(false)
    }

    private var color: Color { isRecording ? .black : .red.opacity(0.5) }
}

struct RecordingBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 16) {
            Button(action: model.toggleRecording) {
                Label(
                    model.status.isRecording ? "Stopp" : "Aufnehmen",
                    systemImage: model.status.isRecording ? "stop.fill" : "record.circle")
                    .frame(minWidth: 100)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.red)
            .disabled(!model.status.isRecording && !model.canRecord)

            VStack(alignment: .leading, spacing: 2) {
                Text(Format.time(model.status.duration))
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(model.status.isRecording ? .primary : .secondary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(2)
            .layoutPriority(1)
            if model.lastRecording != nil, !model.status.isRecording {
                Button("Ansehen", action: model.showLastRecording)
                    .help("Letzte Aufnahme ansehen und verbessern")
                    .fixedSize()
                    .buttonBorderShape(.capsule)
            }
            Spacer()
            LevelMeter(levels: model.status.audioLevels)
                .frame(minWidth: 60, maxWidth: 120)
        }
        .padding(.leading, 12)
        .padding(.trailing, 24)
        .padding(.vertical, 10)
        .floatingBar()
    }

    private var detail: String {
        if model.status.isRecording {
            var text = Format.bytes(model.status.fileSize)
            if model.status.droppedFrames > 0 { text += ", \(model.status.droppedFrames) Bilder verloren" }
            if model.status.isAudioMissing { text += ", kein Ton vom Tongerät" }
            return text
        }
        if model.library.isBusy { return "Möglich, sobald die Verbesserung fertig ist" }
        guard model.status.hasPicture else { return "Bereit, sobald ein Bild ankommt" }
        let rate = Int(model.status.framesPerSecond.rounded())
        let crop = model.crop == .none ? "" : ", Ränder werden abgeschnitten"
        return "\(model.status.width) × \(model.status.height), \(rate) Bilder/s\(crop)"
    }
}

struct LevelMeter: View {
    let levels: [Float]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if levels.isEmpty {
                Text("Kein Ton").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(levels.prefix(2).enumerated()), id: \.offset) { _, level in
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule().fill(level > -3 ? .red : .green)
                                .frame(width: proxy.size.width * CGFloat(max(0, min(1, (level + 60) / 60))))
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Tonpegel")
        .accessibilityValue(levels.max().map { "\(Int($0)) Dezibel" } ?? "kein Ton")
    }
}

struct SettingsPanel: View {
    @ObservedObject var model: AppModel
    @State private var showsAdvanced = false

    var body: some View {
        Form {
            Section("Kassette") {
                TextField("Titel", text: $model.title, prompt: Text("z. B. Urlaub 1994"))
                LabeledContent("Speicherort") {
                    Button(model.folder.lastPathComponent, action: model.chooseFolder)
                        .disabled(model.status.isRecording)
                }
                if let hours = model.remainingHours {
                    LabeledContent("Platz für", value: "etwa \(Int(hours)) Stunden")
                }
                if let url = model.lastRecording {
                    Button("Letzte Aufnahme im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
            Section("Eingang") {
                Picker("Bild", selection: $model.videoID) {
                    if model.videoDevices.isEmpty { Text("Kein Gerät").tag(String?.none) }
                    ForEach(model.videoDevices) { Text($0.name).tag(String?.some($0.id)) }
                }
                Picker("Ton", selection: $model.audioID) {
                    Text("Ohne Ton").tag(String?.none)
                    ForEach(model.audioDevices) { Text($0.name).tag(String?.some($0.id)) }
                }
                if model.videoID != nil, model.audioID == nil {
                    Label("Es wird ohne Ton aufgenommen.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            .disabled(model.status.isRecording)
            Section("Mithören") {
                Slider(value: $model.monitorVolume, in: 0...1) { Text("Lautstärke") }
            }
            Section {
                Picker("Qualität", selection: $model.quality) {
                    ForEach(Quality.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Streifen bei Bewegung entfernen", isOn: $model.deinterlace)
                if model.deinterlace {
                    Toggle("Halbbilder vertauschen, falls Bewegung ruckelt", isOn: $model.bottomFieldFirst)
                }
            } header: {
                Text("Aufnahme")
            } footer: {
                Text("Schalte die Streifen-Korrektur nur ein, wenn du bei Bewegung feine waagerechte Streifen siehst. Sie wirkt in der Datei, nicht in der Vorschau.")
                    .sectionFooter()
            }
            .disabled(model.status.isRecording)
            Section {
                edge("Links", $model.crop.left)
                edge("Rechts", $model.crop.right)
                edge("Oben", $model.crop.top)
                edge("Unten", $model.crop.bottom)
                HStack {
                    Button(model.isDetectingBorders ? "Suche läuft …" : "Ränder erkennen", action: model.detectBorders)
                        .disabled(!model.status.hasPicture || model.isDetectingBorders)
                    Spacer()
                    Button("Zurücksetzen") { model.crop = .none }
                        .disabled(model.crop == .none)
                }
            } header: {
                Text("Ränder abschneiden")
            } footer: {
                Text("Rot markierte Bereiche fehlen später in der Datei. Einen flackernden Streifen am unteren Rand stellst du unter „Unten“ von Hand ein.")
                    .sectionFooter()
            }
            .disabled(model.status.isRecording)
            Section("Automatisch stoppen") {
                Picker("Nach Spielzeit", selection: $model.stopAfterMinutes) {
                    Text("Aus").tag(0)
                    ForEach([30, 45, 60, 90, 120, 180, 195, 240, 300, 360, 480], id: \.self) { Text("\($0) Minuten").tag($0) }
                }
                Toggle("Nach 5 Minuten ohne Bild und Ton", isOn: $model.stopWhenIdle)
            }
            Section {
                DisclosureGroup("Erweitert", isExpanded: $showsAdvanced) {
                    Picker("Seitenverhältnis", selection: $model.aspect) {
                        ForEach(PictureAspect.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Videoformat", selection: $model.codec) {
                        ForEach(VideoCodec.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Format", selection: $model.formatIndex) {
                        Text("Automatisch").tag(Int?.none)
                        ForEach(model.formats, id: \.index) { Text(Format.describe($0)).tag(Int?.some($0.index)) }
                    }
                    Toggle("Ton von 96-kHz-Mono-Sticks korrigieren", isOn: $model.stereoRepair)
                }
            }
            .disabled(model.status.isRecording)
        }
        .formStyle(.grouped)
    }

    private func edge(_ label: String, _ value: Binding<Int>) -> some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                Text("\(value.wrappedValue)").monospacedDigit()
                Stepper(label, value: value, in: 0...200, step: 2).labelsHidden()
            }
        }
    }
}

extension Text {
    /// Erklärung unter einem Formularabschnitt. Ohne Ausrichtung setzt macOS sie rechtsbündig.
    func sectionFooter() -> some View {
        font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum Format {
    static func time(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func describe(_ format: CaptureFormat) -> String {
        let rates = format.frameRates.map { Int($0.upperBound.rounded()) }
        let unique = Array(Set(rates)).sorted().map(String.init).joined(separator: "/")
        let kind = switch format.fidelity {
        case .uncompressed: ", unkomprimiert"
        case .compressed: ", komprimiert"
        case .unknown: ""
        }
        return "\(format.width) × \(format.height), \(unique) Bilder/s\(kind)"
    }
}
