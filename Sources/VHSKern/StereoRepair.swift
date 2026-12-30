import CoreMedia

/// Manche günstigen USB-Grabber melden ihren Ton als 96 kHz Mono, liefern aber 48 kHz Stereo:
/// Die Werte beider Kanäle liegen abwechselnd hintereinander. Diese Korrektur liest sie wieder als
/// Stereo und entfernt den Gleichspannungsanteil. Echtes 96-kHz-Mono klingt danach praktisch gleich.
public final class StereoRepair {
    public static func applies(sampleRate: Double, channels: Int) -> Bool {
        channels == 1 && abs(sampleRate - 96_000) < 1
    }

    private var pending: Int16?
    private var lastInput: (Float, Float) = (0, 0)
    private var lastOutput: (Float, Float) = (0, 0)
    private let format: CMAudioFormatDescription

    public init?() {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var created: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0,
            magicCookie: nil, extensions: nil, formatDescriptionOut: &created) == noErr,
            let created else { return nil }
        format = created
    }

    /// Verarbeitet Mono-Werte und liefert verschachtelte Stereo-Werte. Ein einzelner Rest bleibt für den nächsten Aufruf.
    public func process(_ input: [Int16]) -> [Int16] {
        var samples = input
        if let pending { samples.insert(pending, at: 0) }
        pending = samples.count % 2 == 1 ? samples.removeLast() : nil

        // Hochpass erster Ordnung, etwa 10 Hz bei 48 kHz.
        let factor: Float = 0.9987
        for i in stride(from: 0, to: samples.count, by: 2) {
            let left = Float(samples[i])
            let right = Float(samples[i + 1])
            lastOutput.0 = left - lastInput.0 + factor * lastOutput.0
            lastOutput.1 = right - lastInput.1 + factor * lastOutput.1
            lastInput = (left, right)
            samples[i] = Int16(max(-32768, min(32767, lastOutput.0)))
            samples[i + 1] = Int16(max(-32768, min(32767, lastOutput.1)))
        }
        return samples
    }

    /// Wandelt einen 16-Bit-Puffer mit 96 kHz Mono in einen mit 48 kHz Stereo um.
    public func process(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return nil }
        let length = CMBlockBufferGetDataLength(block)
        var input = [Int16](repeating: 0, count: length / 2)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: input.count * 2, destination: &input) == noErr
        else { return nil }

        let carried = pending != nil
        let output = process(input)
        guard !output.isEmpty else { return nil }
        var start = CMSampleBufferGetPresentationTimeStamp(buffer)
        if carried { start = CMTimeSubtract(start, CMTime(value: 1, timescale: 96_000)) }

        let bytes = output.count * 2
        var newBlock: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &newBlock) == noErr, let newBlock,
            CMBlockBufferReplaceDataBytes(with: output, blockBuffer: newBlock, offsetIntoDestination: 0, dataLength: bytes) == noErr
        else { return nil }

        var result: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: newBlock, formatDescription: format, sampleCount: output.count / 2,
            presentationTimeStamp: start, packetDescriptions: nil, sampleBufferOut: &result) == noErr
        else { return nil }
        return result
    }
}
