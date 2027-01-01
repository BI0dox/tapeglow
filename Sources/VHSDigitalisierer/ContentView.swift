import SwiftUI
import VHSKern

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if model.showsShelves { ShelfView(shelf: model.shelf) } else { editor }
        }
        .sheet(isPresented: $model.showsSetup, onDismiss: model.setupClosed) { SetupView(model: model) }
        .sheet(item: Binding { model.movable.map(MoveView.Videos.init) } set: { _ in }) { MoveView(model: model, videos: $0.list) }
        .sheet(item: Binding { model.tv } set: { if $0 == nil { model.closeTV() } }) { TVView(tv: $0, close: model.closeTV) }
        // While the setup is open, it shows the messages itself.
        .alert(item: Binding { model.showsSetup || model.movable != nil ? nil : model.notice } set: { model.notice = $0 }) { notice in
            Alert(title: Text(notice.title), message: Text(notice.text), dismissButton: .default(Text("OK")))
        }
    }

    // No minimum size here: with an inspector the layout of macOS 27 then never settles, and the app
    // crashes on launch. The columns keep the window wide enough. scripts/bilder.sh checks this.
    private var editor: some View {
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
    }
}

struct CaptureView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            picture
            RecordingBar(model: model)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        // Black only around a video picture. The hints without one look like the rest of the window.
        // Never let it reach under the sidebar or the settings: they are translucent and would turn dark grey.
        .background { if showsVideo { Color.black.ignoresSafeArea(edges: .bottom) } }
        .environment(\.colorScheme, showsVideo ? .dark : colorScheme)
        .navigationTitle("New Recording")
        .inspector(isPresented: $model.showsSettings) {
            SettingsPanel(model: model)
                .inspectorColumnWidth(min: 290, ideal: 320, max: 400)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.showsSettings.toggle() } label: {
                    Label("Settings", systemImage: "sidebar.trailing")
                }
                .help(model.showsSettings ? "Hide settings" : "Show settings")
            }
        }
    }

    /// Stays black when the signal drops out during a recording, so the window does not flash.
    private var showsVideo: Bool { model.status.hasPicture || model.status.isRecording }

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
                Label("No access to camera and microphone", systemImage: "lock")
            } description: {
                Text("macOS treats the video grabber like a camera with a microphone. Allow both in System Settings, then reopen the app.")
            } actions: {
                Button("Open Camera Settings") { Privacy.open("Privacy_Camera") }
                Button("Open Microphone Settings") { Privacy.open("Privacy_Microphone") }
            }
        } else if model.videoDevices.isEmpty {
            ContentUnavailableView {
                Label("No video grabber found", systemImage: "cable.connector")
            } description: {
                Text("Connect the video grabber via USB. It will show up here automatically.")
            } actions: {
                Button("Get Help", action: model.openSetup)
            }
        } else {
            ContentUnavailableView {
                Label("No picture yet", systemImage: "play.tv")
            } description: {
                Text("Check the cables between the VCR and the grabber, then press Play on the VCR.")
            } actions: {
                Button("Get Help", action: model.openSetup)
            }
        }
    }
}

extension View {
    /// Floating control bar: Liquid Glass from macOS 26 on, the usual translucent material before that.
    @ViewBuilder func floatingBar() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }
}

/// Marks in red what will be cut off. During a recording, only the remaining part is visible.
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
                    model.status.isRecording ? "Stop" : "Record",
                    systemImage: model.status.isRecording ? "stop.fill" : "record.circle")
                    .frame(minWidth: 100)
            }
            .buttonStyle(RecordButtonStyle())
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
                Button("View", action: model.showLastRecording)
                    .help("View and enhance the last recording")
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
            var parts = [Format.bytes(model.status.fileSize)]
            if model.status.droppedFrames > 0 { parts.append(String(localized: "frames lost: \(model.status.droppedFrames)")) }
            if model.status.isAudioMissing { parts.append(String(localized: "no sound from the sound device")) }
            return parts.joined(separator: ", ")
        }
        if model.library.isBusy { return String(localized: "Available once the copy is finished") }
        guard model.status.hasPicture else { return String(localized: "Ready as soon as there is a picture") }
        let rate = Int(model.status.framesPerSecond.rounded())
        let picture = Format.picture(width: model.status.width, height: model.status.height, rate: "\(rate)")
        return model.crop == .none ? picture : "\(picture), \(String(localized: "borders are cropped"))"
    }
}

/// Red with a white label, grey while there is nothing to record. The system style turns a red tint on the dark bar into pale pink.
struct RecordButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(isEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(
                isEnabled ? AnyShapeStyle(Color(red: 0.85, green: 0.12, blue: 0.14)) : AnyShapeStyle(.quaternary), in: Capsule())
            .brightness(configuration.isPressed ? -0.12 : 0)
            .contentShape(Capsule())
    }
}

struct LevelMeter: View {
    let levels: [Float]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if levels.isEmpty {
                Text("No sound").font(.caption).foregroundStyle(.secondary)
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
        .accessibilityLabel("Sound level")
        .accessibilityValue(levels.max().map { String(localized: "\(Int($0)) decibels") } ?? String(localized: "No sound"))
    }
}

struct SettingsPanel: View {
    @ObservedObject var model: AppModel
    @State private var showsAdvanced = false
    private static let lastRow = "lastRow"

    var body: some View {
        ScrollViewReader { proxy in
            form.onChange(of: showsAdvanced) {
                guard showsAdvanced else { return }
                // The new rows exist only after this update.
                Task { withAnimation { proxy.scrollTo(Self.lastRow, anchor: .bottom) } }
            }
        }
    }

    private var form: some View {
        Form {
            Section("Tape") {
                TextField("Title", text: $model.title, prompt: Text("e.g. Summer 1994"))
                LabeledContent("Save to") {
                    Button(model.folder.displayName, action: model.chooseFolder)
                        .disabled(model.status.isRecording)
                }
                if let hours = model.remainingHours {
                    LabeledContent("Space for", value: String(localized: "about \(Int(hours)) hours"))
                }
                BackupRow(backup: model.backup, recordings: model.folder) {
                    model.backup.add(model.library.recordings.map(\.url))
                }
                if let url = model.lastRecording {
                    Button("Show Last Recording in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
            Section("Input") {
                Picker("Picture", selection: $model.videoID) {
                    if model.videoDevices.isEmpty { Text("No device").tag(String?.none) }
                    ForEach(model.videoDevices) { Text($0.name).tag(String?.some($0.id)) }
                }
                Picker("Sound", selection: $model.audioID) {
                    Text("Without sound").tag(String?.none)
                    ForEach(model.audioDevices) { Text($0.name).tag(String?.some($0.id)) }
                }
                Picker("TV standard", selection: $model.standard) {
                    ForEach(TapeStandard.allCases) { Text($0.label).tag($0) }
                }
                if model.videoID != nil, model.audioID == nil {
                    Label("Recording without sound.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            .disabled(model.status.isRecording)
            Section("Listen") {
                Slider(value: $model.monitorVolume, in: 0...1) { Text("Volume") }
            }
            Section {
                Picker("Quality", selection: $model.quality) {
                    ForEach(Quality.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Remove stripes in motion", isOn: $model.deinterlace)
                if model.deinterlace {
                    Toggle("Swap fields if motion stutters", isOn: $model.bottomFieldFirst)
                }
            } header: {
                Text("Recording")
            } footer: {
                Text("Only turn this on if you see fine horizontal stripes when things move. It changes the file, not the preview.")
                    .sectionFooter()
            }
            .disabled(model.status.isRecording)
            Section {
                edge("Left", $model.crop.left)
                edge("Right", $model.crop.right)
                edge("Top", $model.crop.top)
                edge("Bottom", $model.crop.bottom)
                HStack {
                    Button(model.isDetectingBorders ? "Searching …" : "Detect Borders", action: model.detectBorders)
                        .disabled(!model.status.hasPicture || model.isDetectingBorders)
                    Spacer()
                    Button("Reset") { model.crop = .none }
                        .disabled(model.crop == .none)
                }
            } header: {
                Text("Crop borders")
            } footer: {
                Text("Areas marked in red will be missing from the file. To remove a flickering strip at the lower edge, set “Bottom” by hand.")
                    .sectionFooter()
            }
            .disabled(model.status.isRecording)
            Section("Stop automatically") {
                Picker("After playing time", selection: $model.stopAfterMinutes) {
                    Text("Off").tag(0)
                    ForEach([30, 45, 60, 90, 120, 180, 195, 240, 300, 360, 480], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Toggle("After 5 minutes without picture and sound", isOn: $model.stopWhenIdle)
            }
            Section {
                // Not a DisclosureGroup: only its small arrow reacts to clicks, and at the end of the form
                // its content opens below the visible area.
                Button { showsAdvanced.toggle() } label: {
                    HStack {
                        Text("Advanced")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsAdvanced ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsAdvanced ? Text("Expanded") : Text("Collapsed"))
                if showsAdvanced {
                    Picker("Aspect ratio", selection: $model.aspect) {
                        ForEach(PictureAspect.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Video format", selection: $model.codec) {
                        ForEach(VideoCodec.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Format", selection: $model.formatIndex) {
                        Text("Automatic").tag(Int?.none)
                        ForEach(model.formats, id: \.index) { Text(Format.describe($0)).tag(Int?.some($0.index)) }
                    }
                    Toggle("Fix sound from 96 kHz mono sticks", isOn: $model.stereoRepair)
                        .id(Self.lastRow)
                }
            }
            .disabled(model.status.isRecording)
        }
        .formStyle(.grouped)
    }

    private func edge(_ label: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                Text("\(value.wrappedValue)").monospacedDigit()
                Stepper(label, value: value, in: 0...200, step: 2).labelsHidden()
            }
        }
    }
}

extension Text {
    /// Explanation below a form section. Without an alignment, macOS sets it flush right.
    func sectionFooter() -> some View {
        font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension URL {
    /// Name as the Finder shows it: “Movies” is called “Filme” on a German Mac. The path stays the same.
    var displayName: String { FileManager.default.displayName(atPath: path) }
}

enum Format {
    static func time(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    static func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)).locale(.app))
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func describe(_ format: CaptureFormat) -> String {
        let rates = format.frameRates.map { Int($0.upperBound.rounded()) }
        let unique = Array(Set(rates)).sorted().map(String.init).joined(separator: "/")
        let picture = Self.picture(width: format.width, height: format.height, rate: unique)
        return switch format.fidelity {
        case .uncompressed: "\(picture), \(String(localized: "uncompressed"))"
        case .compressed: "\(picture), \(String(localized: "compressed"))"
        case .unknown: picture
        }
    }

    static func picture(width: Int, height: Int, rate: String) -> String {
        // Inserted as text, because numbers in translated texts get thousands separators.
        let size = "\(width) × \(height)"
        return String(localized: "\(size), \(rate) fps")
    }
}
