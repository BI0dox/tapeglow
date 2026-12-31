import AVFoundation

/// Scenes of a recording that flow into each other. The film plays straight from the recording,
/// and `RecordingExporter` writes exactly the same to a file.
public struct MemoryFilm: @unchecked Sendable {
    /// How long two scenes are seen and heard at the same time.
    static let overlap = 0.5

    public let asset: AVAsset
    public let videoComposition: AVVideoComposition
    public let audioMix: AVAudioMix?
    let duration: CMTime
    let framesPerSecond: Float

    /// Something new to play in a player.
    @MainActor
    public var playerItem: AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        return item
    }

    /// What the finished film contains of the recording, without the seconds that are shown twice.
    public static func parts(of scenes: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        scenes.enumerated().map { index, scene in
            index == scenes.count - 1 ? scene : scene.lowerBound...max(scene.lowerBound, scene.upperBound - overlap)
        }
    }

    /// - Parameter scenes: Each at least a second long. They may have any order.
    public init(_ url: URL, scenes: [ClosedRange<Double>]) async throws {
        let source = AVURLAsset(url: url)
        guard let picture = try await source.loadTracks(withMediaType: .video).first else { throw RecordingError.noPicture }
        let sound = try await source.loadTracks(withMediaType: .audio).first
        let (natural, transform, whole, rate) = try await picture.load(
            .naturalSize, .preferredTransform, .timeRange, .nominalFrameRate)

        // Neighboring scenes lie on different tracks, so that they can overlap.
        let film = AVMutableComposition()
        func tracks(_ type: AVMediaType) throws -> [AVMutableCompositionTrack] {
            try (0..<2).map { _ in
                guard let track = film.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw RecordingError.noPicture
                }
                return track
            }
        }
        let pictures = try tracks(.video)
        let sounds = try sound == nil ? [] : tracks(.audio)
        let volumes = sounds.map { AVMutableAudioMixInputParameters(track: $0) }
        let overlap = CMTime(seconds: Self.overlap, preferredTimescale: 600)
        var places: [CMTimeRange] = []
        for scene in scenes {
            let range = CMTimeRange(
                start: CMTime(seconds: scene.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: scene.upperBound, preferredTimescale: 600)).intersection(whole)
            guard range.duration.seconds >= 2 * Self.overlap else { continue }
            let start = places.last.map { $0.end - overlap } ?? .zero
            let place = CMTimeRange(start: start, duration: range.duration)
            let side = places.count % 2
            try pictures[side].insertTimeRange(range, of: picture, at: start)
            if let sound {
                try sounds[side].insertTimeRange(range, of: sound, at: start)
                volumes[side].setVolumeRamp(
                    fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: start, duration: overlap))
                volumes[side].setVolumeRamp(
                    fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: place.end - overlap, duration: overlap))
            }
            places.append(place)
        }
        guard let end = places.last?.end else { throw RecordingError.noPicture }

        // The picture upright and with its top left corner at zero, also for videos from phones.
        let shown = CGRect(origin: .zero, size: natural).applying(transform)
        let upright = transform.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
        func layer(_ side: Int, opacity: (Float, Float)? = nil, during range: CMTimeRange = .zero) -> AVVideoCompositionLayerInstruction {
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: pictures[side])
            layer.setTransform(upright, at: .zero)
            if let opacity { layer.setOpacityRamp(fromStartOpacity: opacity.0, toEndOpacity: opacity.1, timeRange: range) }
            return layer
        }
        var instructions: [AVVideoCompositionInstruction] = []
        func show(_ range: CMTimeRange, _ layers: [AVVideoCompositionLayerInstruction]) {
            guard range.duration > .zero else { return }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = range
            instruction.layerInstructions = layers
            instructions.append(instruction)
        }
        for (index, place) in places.enumerated() {
            let side = index % 2
            let isLast = index == places.count - 1
            let ending = CMTimeRange(start: place.end - overlap, duration: overlap)
            if index == 0 {
                let beginning = CMTimeRange(start: .zero, duration: overlap)
                show(beginning, [layer(side, opacity: (0, 1), during: beginning)])
            }
            show(CMTimeRange(start: place.start + overlap, end: ending.start), [layer(side)])
            // The old scene lies on top and fades away; the last one fades to black.
            let old = layer(side, opacity: (1, 0), during: ending)
            show(ending, isLast ? [old] : [old, layer(1 - side)])
        }

        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded() * 2) }
        let composition = AVMutableVideoComposition()
        composition.renderSize = CGSize(width: even(shown.width), height: even(shown.height))
        // Phones film with a varying rate, which needs a fixed one here.
        framesPerSecond = rate > 1 ? min(60, rate) : 25
        composition.frameDuration = Self.frameDuration(framesPerSecond)
        composition.instructions = instructions
        videoComposition = composition
        if volumes.isEmpty {
            audioMix = nil
        } else {
            let mix = AVMutableAudioMix()
            mix.inputParameters = volumes
            audioMix = mix
        }
        asset = film
        duration = end
    }

    /// 29.97 and 59.94 pictures per second need their exact value, or pictures repeat now and then.
    static func frameDuration(_ rate: Float) -> CMTime {
        let whole = rate.rounded(.up)
        if whole - rate > 0.01, abs(rate - whole / 1.001) < 0.01 {
            return CMTime(value: 1001, timescale: CMTimeScale(whole) * 1000)
        }
        return CMTime(value: 100, timescale: CMTimeScale((rate * 100).rounded()))
    }
}
