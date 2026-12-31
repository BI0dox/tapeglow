import SwiftUI
import VHSKern

/// Leaves out parts of a recording by hand. Nothing is changed until a new film is created.
struct CutView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool
    @StateObject private var playback = ChapterPlayer()
    /// Where a cut begins, until its end has been chosen as well.
    @State private var cutStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            PlayerView(player: playback.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            positionBar
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .background(.black, ignoresSafeAreaEdges: [.horizontal, .bottom])
        .environment(\.colorScheme, .dark)
        .inspector(isPresented: .constant(true)) {
            VStack(spacing: 0) {
                options
                footer.padding(20)
            }
            .inspectorColumnWidth(min: 290, ideal: 320, max: 400)
        }
        .onAppear {
            playback.open(recording.url, interval: 0.1)
            playback.cuts = cuts
            if let first = cuts.first, first.start == 0 { playback.seek(to: first.end) }
        }
        .onChange(of: cuts) { playback.cuts = cuts }
        .onDisappear(perform: playback.close)
        .task(id: isRecording) {
            if !isRecording { library.analyze() }
        }
        .task(id: scenes.map(\.id)) { await playback.loadImages(of: recording.url, at: scenes.map(\.id)) }
        .id(recording)
    }

    private var duration: Double { library.durations[recording.url] ?? 0 }
    private var cuts: [Cut] { library.cuts(of: recording) }
    private var scenes: [LibraryModel.Scene] { library.scenes(of: recording) }

    /// The scene that is playing.
    private var current: Double? { scenes.last { $0.id <= playback.time + 0.05 }?.id }

    private var positionBar: some View {
        HStack(spacing: 12) {
            Button { playback.step(by: -1) } label: { Image(systemName: "backward.frame") }
                .help("One frame back")
                .accessibilityLabel("One frame back")
            Button { playback.step(by: 1) } label: { Image(systemName: "forward.frame") }
                .help("One frame forward")
                .accessibilityLabel("One frame forward")
            CutTimeline(duration: duration, cuts: cuts, cutStart: cutStart, time: playback.time, seek: playback.seek)
            Text(Format.time(playback.time)).monospacedDigit()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .floatingBar()
    }

    private var options: some View {
        Form {
            Section {
                Button("Remove Everything Before") { cut(0...playback.time) }
                    .disabled(playback.time <= 0)
                if let start = cutStart {
                    Button("End Cut Here") {
                        cut(min(start, playback.time)...max(start, playback.time))
                        cutStart = nil
                    }
                    Button("Cancel Cut") { cutStart = nil }
                } else {
                    Button("Start Cut Here") { cutStart = playback.time }
                }
                Button("Remove Everything After") { cut(playback.time...max(duration, playback.time)) }
            } header: {
                Text("At this point in the film")
            } footer: {
                Text(cutStart.map { String(localized: "The cut starts at \(Format.time($0)). Now move to where the film should go on.") }
                    ?? String(localized: "Parts marked in red will be missing from the new film."))
                    .sectionFooter()
            }
            Section("Scenes") {
                if scenes.isEmpty {
                    Text(library.analysisProgress == nil ? "No chapters" : "Looking for new scenes").foregroundStyle(.secondary)
                }
                ForEach(scenes) { scene in row(scene) }
            }
        }
        .formStyle(.grouped)
        .disabled(library.isExporting || duration == 0)
    }

    private func cut(_ range: ClosedRange<Double>) { library.cutOut(range, of: recording) }

    private func row(_ scene: LibraryModel.Scene) -> some View {
        let length = scene.range.upperBound - scene.range.lowerBound
        let kept = library.kept(of: recording, in: scene.range).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return HStack(spacing: 10) {
            Toggle("Keep this scene", isOn: Binding {
                kept > 0
            } set: { keeps in
                if keeps { library.restore(scene.range, of: recording) } else { cut(scene.range) }
            })
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help("Keep this scene")
            Button { playback.jump(to: scene.range.lowerBound) } label: {
                ScenePicture(image: playback.images[scene.id], isCurrent: scene.id == current)
                    .opacity(kept > 0 ? 1 : 0.4)
            }
            .buttonStyle(.plain)
            .help("Play from here")
            .accessibilityLabel("Play from here")
            VStack(alignment: .leading, spacing: 2) {
                Text(scene.title).lineLimit(2).strikethrough(kept == 0)
                Text(kept > 0 && kept < length - 0.2
                    ? String(localized: "\(Format.time(kept)) of \(Format.time(length))") : Format.time(length))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { library.export(scene) } label: { Image(systemName: "square.and.arrow.down") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Save this scene as its own film")
                .accessibilityLabel("Save this scene as its own film")
                .disabled(isRecording || !library.canExportCut)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = library.exportProgress {
                ProgressView(value: progress) { Text("Creating the copy, \(Format.percent(progress))") }
                Button(action: library.cancelExport) { Text("Cancel").frame(maxWidth: .infinity) }
            } else if isRecording {
                Text("You can create the film once the recording is finished.").foregroundStyle(.secondary)
            } else {
                Text(status).font(.callout).foregroundStyle(.secondary)
                Toggle("Also enhance picture and sound", isOn: $library.enhancesCut)
                    .help("Uses what you have set under “Enhance”.")
                if library.enhancesCut, let progress = library.analysisProgress {
                    ProgressView(value: progress) { Text("Checking the recording") }
                }
                if !library.results.isEmpty {
                    Button { NSWorkspace.shared.activateFileViewerSelecting(library.results) } label: {
                        Text("Show New Files").frame(maxWidth: .infinity)
                    }
                }
                if !cuts.isEmpty {
                    Button { library.setCuts([], of: recording) } label: {
                        Text("Undo All Cuts").frame(maxWidth: .infinity)
                    }
                }
                Button(action: library.exportCut) { Text("Create Cut Film").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .disabled(cuts.isEmpty || library.films.isEmpty || !library.canExportCut)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var status: String {
        if let message = library.message { return message }
        if !library.results.isEmpty { return String(localized: "Done. The original is unchanged.") }
        guard !cuts.isEmpty else { return String(localized: "The original stays unchanged.") }
        let length = library.kept(of: recording).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return String(localized: "The new film will be \(Format.time(length)) long. The original stays unchanged.")
    }
}

/// The whole recording as a strip, with everything that will be missing in red.
private struct CutTimeline: View {
    let duration: Double
    let cuts: [Cut]
    let cutStart: Double?
    let time: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let scale = duration > 0 ? proxy.size.width / duration : 0
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.25))
                ForEach(cuts, id: \.start) { cut in part(from: cut.start, to: cut.end, scale: scale) }
                if let cutStart {
                    part(from: min(cutStart, time), to: max(cutStart, time), scale: scale).opacity(0.6)
                }
                Rectangle().fill(.white).frame(width: 2).offset(x: max(0, min(time, duration) * scale - 1))
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard scale > 0 else { return }
                seek(max(0, min(duration, value.location.x / scale)))
            })
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Position in film")
        .accessibilityValue(Format.time(time))
        .accessibilityAdjustableAction { direction in
            seek(max(0, min(duration, time + (direction == .increment ? 5 : -5))))
        }
    }

    private func part(from start: Double, to end: Double, scale: Double) -> some View {
        Rectangle().fill(.red.opacity(0.8))
            .frame(width: max(2, (end - start) * scale))
            .offset(x: start * scale)
    }
}
