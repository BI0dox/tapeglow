import AVKit
import SwiftUI
import VHSKern

@MainActor
final class ChapterPlayer: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var time = 0.0
    @Published private(set) var images: [Double: CGImage] = [:]
    /// Parts that playing jumps over. Moving there by hand still shows them.
    var cuts: [Cut] = []
    /// Called instead of playing a cut that lasts until the end.
    var onLastCut: () -> Void = {}
    private var observer: Any?

    /// - Parameter interval: Seconds between two updates of `time`.
    func open(_ url: URL, interval: Double = 0.5) {
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        time = 0
        guard observer == nil else { return }
        observer = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: interval, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.moved(to: time.seconds) }
        }
    }

    private func moved(to seconds: Double) {
        guard seconds.isFinite else { return }
        let before = time
        time = seconds
        guard player.rate > 0, seconds - before < 1,
              let cut = cuts.first(where: { before < $0.start && seconds >= $0.start && seconds < $0.end }) else { return }
        if let end = player.currentItem?.duration.seconds, cut.end >= end - 0.1 {
            player.pause()
            return onLastCut()
        }
        seek(to: cut.end)
    }

    func seek(to seconds: Double) {
        time = seconds
        player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func jump(to seconds: Double) {
        seek(to: seconds)
        player.play()
    }

    /// Moves by single frames, to find the exact place for a cut.
    func step(by frames: Int) {
        player.pause()
        player.currentItem?.step(byCount: frames)
        let now = player.currentTime().seconds
        if now.isFinite { time = now }
    }

    func loadImages(of url: URL, at times: [Double]) async {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: 160, height: 120)
        generator.appliesPreferredTrackTransform = true
        for time in times where images[time] == nil {
            // A moment later, because the first frame after a cut is often distorted.
            let image = try? await generator.image(at: CMTime(seconds: time + 0.5, preferredTimescale: 600)).image
            guard !Task.isCancelled else { return }
            if let image { images[time] = image }
        }
    }

    func close() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        player.replaceCurrentItem(with: nil)
    }
}

/// AppKit's player, because SwiftUI's own brings a second framework along just for this.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

struct ScenePicture: View {
    let image: CGImage?
    let isCurrent: Bool

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .frame(width: 72, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.tint, lineWidth: isCurrent ? 2 : 0)
        }
    }
}

struct ChaptersView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool
    @StateObject private var playback = ChapterPlayer()
    @State private var asksBeforeSearch = false

    var body: some View {
        PlayerView(player: playback.player)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black, ignoresSafeAreaEdges: .bottom)
            .inspector(isPresented: .constant(true)) {
                VStack(spacing: 0) {
                    Picker("Show", selection: $library.showsSpoken) {
                        Text("Chapters").tag(false)
                        Text("Spoken Words").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(16)
                    if library.showsSpoken {
                        SpokenList(
                            library: library, speech: library.speech, recording: recording, isRecording: isRecording,
                            time: playback.time, jump: playback.jump)
                    } else {
                        list
                        footer.padding(20)
                    }
                }
                .inspectorColumnWidth(min: 290, ideal: 320, max: 400)
            }
            .onAppear {
                playback.open(recording.url)
                playMoment()
            }
            .onChange(of: library.jump) { playMoment() }
            .onDisappear(perform: playback.close)
            .task(id: "\(isRecording)\(library.info(for: recording).chapters == nil)") {
                if !isRecording, library.info(for: recording).chapters == nil { library.analyze() }
            }
            .task(id: chapters.map(\.time)) { await playback.loadImages(of: recording.url, at: chapters.map(\.time)) }
            // A player, pictures and text fields of its own for each recording.
            .id(recording)
    }

    /// Plays what was found in the list on the left.
    private func playMoment() {
        guard let moment = library.jump, moment.url == recording.url else { return }
        library.jump = nil
        playback.jump(to: moment.time)
    }

    private var chapters: [Chapter] { library.chapters(of: recording) }

    /// The chapter that is playing.
    private var current: Double? { chapters.last { $0.time <= playback.time + 0.1 }?.time }

    private var list: some View {
        List {
            ForEach(Array(chapters.enumerated()), id: \.element.time) { index, chapter in
                HStack(spacing: 10) {
                    Button { playback.jump(to: chapter.time) } label: {
                        ScenePicture(image: playback.images[chapter.time], isCurrent: chapter.time == current)
                    }
                        .buttonStyle(.plain)
                        .help("Play from here")
                        .accessibilityLabel("Play from here")
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Name", text: title(of: chapter), prompt: Text("Chapter \(index + 1)"))
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .fontWeight(chapter.time == current ? .semibold : .regular)
                        Text(Format.time(chapter.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button { library.setChapters(chapters.filter { $0.time != chapter.time }, of: recording) } label: {
                        Image(systemName: "xmark").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Remove Chapter")
                    .accessibilityLabel("Remove Chapter")
                }
                .padding(.vertical, 2)
            }
        }
        .overlay {
            if chapters.isEmpty, library.analysisProgress == nil {
                Text(isRecording ? String(localized: "Chapters are found once the recording is finished.") : library.message ?? String(localized: "No chapters"))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = library.analysisProgress {
                ProgressView(value: progress) { Text("Looking for new scenes") }
            } else {
                Button { add() } label: { Text("Add Chapter Here").frame(maxWidth: .infinity) }
                    .disabled(library.durations[recording.url] == nil)
                Button { asksBeforeSearch = true } label: { Text("Find Chapters Again").frame(maxWidth: .infinity) }
                    .disabled(isRecording)
                    .confirmationDialog("Find chapters again?", isPresented: $asksBeforeSearch) {
                        Button("Replace Chapters") { library.findChaptersAgain(in: recording) }
                    } message: {
                        Text("This replaces the list, including the names you entered. The video is not changed.")
                    }
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(of chapter: Chapter) -> Binding<String> {
        Binding {
            chapters.first { $0.time == chapter.time }?.title ?? ""
        } set: { text in
            library.setChapters(
                chapters.map { $0.time == chapter.time ? Chapter(time: $0.time, title: text) : $0 }, of: recording)
        }
    }

    private func add() {
        let time = playback.player.currentTime().seconds
        guard time.isFinite, !chapters.contains(where: { abs($0.time - time) < 1 }) else { return }
        library.setChapters(chapters + [Chapter(time: time)], of: recording)
    }
}
