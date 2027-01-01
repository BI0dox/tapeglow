import AVKit
import SwiftUI
import VHSKern

/// Plays recordings on a television, one after the other. macOS sends the picture and the sound there with AirPlay.
@MainActor
final class TVModel: ObservableObject, Identifiable {
    struct Film {
        let recording: Recording
        let title: String
        /// Parts that someone has cut out. Playing jumps over them.
        let cuts: [Cut]
    }

    let films: [Film]
    let playback = ChapterPlayer()
    @Published private(set) var index = 0
    /// Whether a television shows the film right now.
    @Published private(set) var isOnTV = false

    private var observers: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var activity: NSObjectProtocol?

    init(films: [Film], start: Double = 0) {
        self.films = films
        let player = playback.player
        player.allowsExternalPlayback = true
        // Both can arrive on any thread.
        observers = [
            player.observe(\.isExternalPlaybackActive) { player, _ in
                let isOn = player.isExternalPlaybackActive
                Task { @MainActor [weak self] in self?.isOnTV = isOn }
            },
            player.observe(\.timeControlStatus) { player, _ in
                let isPaused = player.timeControlStatus == .paused
                Task { @MainActor [weak self] in self?.stayAwake(!isPaused) }
            },
        ]
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.playback.player.currentItem else { return }
                self.ended()
            }
        }
        // A cut at the very end stops the film before its last frame.
        playback.onLastCut = { [weak self] in self?.ended() }
        show(0, from: start)
    }

    var film: Film { films[index] }
    var hasNext: Bool { index + 1 < films.count }

    func show(_ index: Int, from start: Double = 0) {
        guard films.indices.contains(index) else { return }
        self.index = index
        playback.open(film.recording.url)
        playback.cuts = film.cuts
        if start > 0 {
            playback.seek(to: start)
        } else if let first = film.cuts.first, first.start == 0 {
            playback.seek(to: first.end)
        }
    }

    func next() { show(index + 1); playback.player.play() }
    func previous() { show(index - 1); playback.player.play() }

    private func ended() { if hasNext { next() } }

    /// A Mac that goes to sleep would end the film on the television as well.
    private func stayAwake(_ on: Bool) {
        guard on != (activity != nil) else { return }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = on && !observers.isEmpty ? ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Playing on a television") : nil
    }

    /// Ends playing and returns the place that was reached.
    func close() -> Double {
        let time = playback.player.currentTime().seconds
        observers = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        playback.close()
        stayAwake(false)
        return time.isFinite ? time : 0
    }
}

/// The button of macOS with all televisions in the network.
private struct RoutePicker: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = true
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}

struct TVView: View {
    @ObservedObject var tv: TVModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tv.film.title).font(.title2.bold()).lineLimit(1)
                if tv.films.count > 1 {
                    Text("Film \(tv.index + 1) of \(tv.films.count)").foregroundStyle(.secondary)
                }
            }
            PlayerView(player: tv.playback.player)
                .frame(height: 340)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 12) {
                RoutePicker(player: tv.playback.player)
                    .frame(width: 44, height: 30)
                    .help("Choose a television")
                    .accessibilityLabel("Choose a television")
                Text(tv.isOnTV ? "The film is on your television. Pause and jump with the controls above."
                    : "Click the AirPlay symbol and choose your television. It needs AirPlay or an Apple TV, and has to be in the same network as this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !tv.film.cuts.isEmpty {
                Text("Parts that you have cut out are skipped.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if tv.films.count > 1 {
                    Button("Previous Film", action: tv.previous).disabled(tv.index == 0)
                    Button("Next Film", action: tv.next).disabled(!tv.hasNext)
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .controlSize(.large)
        .padding(24)
        .frame(width: 640)
    }
}
