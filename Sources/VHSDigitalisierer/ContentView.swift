import SwiftUI
import VHSKern

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Ansicht", selection: $model.page) {
                Text("Aufnehmen").tag(AppModel.Page.capture)
                Text("Meine Aufnahmen").tag(AppModel.Page.library)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)
            .padding(10)
            Divider()
            switch model.page {
            case .capture: CaptureView(model: model)
            case .library: LibraryView(model: model, library: model.library)
            }
        }
        .frame(minWidth: 960, minHeight: 640)
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.text), dismissButton: .default(Text("OK")))
        }
    }
}

struct CaptureView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                picture
                RecordingBar(model: model)
            }
            Divider()
            SettingsPanel(model: model)
                .frame(width: 330)
        }
    }

    private var picture: some View {
        ZStack {
            Color.black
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
        VStack(spacing: 12) {
            if model.access == .denied {
                Text("Kein Zugriff auf Kamera und Mikrofon").font(.title2)
                Text("macOS behandelt den Grabber wie eine Kamera mit Mikrofon. Erlaube der App beides in den Systemeinstellungen und starte sie danach neu.")
                Button("Kamera-Freigabe öffnen") { openPrivacy("Privacy_Camera") }
                Button("Mikrofon-Freigabe öffnen") { openPrivacy("Privacy_Microphone") }
            } else if model.videoDevices.isEmpty {
                Text("Kein Grabber gefunden").font(.title2)
                Text("Schließe den Video-Grabber per USB an. Er erscheint hier automatisch.")
            } else {
                Text("Noch kein Bild").font(.title2)
                Text("Prüfe die Kabel zwischen Rekorder und Grabber und drücke am Rekorder auf Play.")
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .frame(maxWidth: 380)
        .padding()
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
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
                    .frame(minWidth: 110)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!model.status.isRecording && !model.canRecord)
            .keyboardShortcut("r", modifiers: .command)

            VStack(alignment: .leading, spacing: 2) {
                Text(Format.time(model.status.duration))
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(model.status.isRecording ? .primary : .secondary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            if model.lastRecording != nil, !model.status.isRecording {
                Button("Ansehen und verbessern", action: model.showLastRecording)
            }
            Spacer()
            LevelMeter(levels: model.status.audioLevels)
                .frame(width: 180)
        }
        .padding(16)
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
                    .font(.caption).foregroundStyle(.secondary)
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
                    .font(.caption).foregroundStyle(.secondary)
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
        Stepper(value: value, in: 0...200, step: 2) {
            LabeledContent(label, value: "\(value.wrappedValue)")
        }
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
