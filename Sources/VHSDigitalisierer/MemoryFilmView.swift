import AVFoundation
import SwiftUI
import VHSKern

/// Suggests lively scenes, plays them as a film and saves it for sending.
struct MemoryFilmSection: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool
    @State private var player = AVPlayer()
    @State private var images: [Double: CGImage] = [:]

    var body: some View {
        Section("Memory Film") {
            Text("Joins the liveliest moments of the whole recording to a short film with soft transitions.")
                .foregroundStyle(.secondary)
            if let lengths = library.memoryLengths, lengths.isEmpty {
                Text("This recording is too short for it. It needs at least one minute.")
            } else {
                if let lengths = library.memoryLengths, lengths.count > 1 {
                    Picker("Length", selection: length) {
                        ForEach(lengths, id: \.self) { Text(name(of: $0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isRecording || library.isBusy)
                }
                if let memory = library.memory {
                    film(memory)
                } else if let progress = library.memoryProgress {
                    HStack {
                        ProgressView(value: progress) { Text("Looking for lively scenes") }
                        Button("Cancel", action: library.discardMemory)
                    }
                } else {
                    Button("Suggest Scenes", action: library.findMemoryScenes)
                        .disabled(isRecording || library.isBusy || library.memoryLengths == nil)
                }
            }
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    @ViewBuilder private func film(_ memory: LibraryModel.Memory) -> some View {
        PlayerView(player: player)
            .frame(maxWidth: .infinity)
            .frame(height: 300)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: memory.scenes) { await open(memory.scenes) }
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(memory.scenes, id: \.lowerBound) { scene in tile(scene, canRemove: memory.scenes.count > 1) }
            }
            .padding(.vertical, 2)
        }
        .task(id: memory.scenes) { await loadImages(memory.scenes) }
        HStack {
            Button("Other Scenes", action: library.showOtherMemoryScenes).disabled(!memory.found.hasVariants)
            Spacer()
            Text("Remove scenes you do not like with the cross.").font(.callout).foregroundStyle(.secondary)
        }
        .disabled(library.isBusy)
        Toggle("Also enhance picture and sound", isOn: $library.enhancesCut)
            .help("Uses what you have set under “Enhance”.")
            .disabled(library.isBusy)
        if library.isExportingMemory, let progress = library.exportProgress {
            HStack {
                ProgressView(value: progress)
                Button("Cancel", action: library.cancelExport)
            }
        } else {
            HStack {
                Button("Create Memory Film", action: library.createMemoryFilm).disabled(isRecording || library.isBusy)
                if let url = library.memoryFilm { ShareLink("Share Memory Film", item: url) }
            }
        }
    }

    private func tile(_ scene: ClosedRange<Double>, canRemove: Bool) -> some View {
        VStack(spacing: 4) {
            ScenePicture(image: images[scene.lowerBound], isCurrent: false)
                .overlay(alignment: .topTrailing) {
                    if canRemove {
                        Button { library.removeMemoryScene(scene) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                        .padding(3)
                        .help("Remove Scene")
                        .accessibilityLabel("Remove Scene")
                        .disabled(library.isBusy)
                    }
                }
            Text(Format.time(scene.lowerBound)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    /// Shorter recordings do not offer the length that was chosen last.
    private var length: Binding<MemoryLength> {
        Binding {
            guard let longest = library.memoryLengths?.last, longest.rawValue < library.memoryLength.rawValue else {
                return library.memoryLength
            }
            return longest
        } set: { library.setMemoryLength($0) }
    }

    private func name(of length: MemoryLength) -> String {
        switch length {
        case .short: String(localized: "30 seconds")
        case .medium: String(localized: "1 minute")
        case .long: String(localized: "2 minutes")
        }
    }

    private func open(_ scenes: [ClosedRange<Double>]) async {
        let film = try? await MemoryFilm(recording.url, scenes: scenes)
        guard !Task.isCancelled, let film else { return }
        player.replaceCurrentItem(with: film.playerItem)
        // The film starts in black, so a moment later there is something to see.
        await player.seek(to: CMTime(seconds: 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func loadImages(_ scenes: [ClosedRange<Double>]) async {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.url))
        generator.maximumSize = CGSize(width: 160, height: 120)
        generator.appliesPreferredTrackTransform = true
        for scene in scenes where images[scene.lowerBound] == nil {
            let middle = CMTime(seconds: (scene.lowerBound + scene.upperBound) / 2, preferredTimescale: 600)
            let image = try? await generator.image(at: middle).image
            guard !Task.isCancelled else { return }
            if let image { images[scene.lowerBound] = image }
        }
    }
}
