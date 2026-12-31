public struct DeviceInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isUSB: Bool

    public init(id: String, name: String, isUSB: Bool) {
        self.id = id
        self.name = name
        self.isUSB = isUSB
    }
}

public enum DeviceMatching {
    /// Looks for the sound device that belongs to the video device. Never returns the built-in microphone,
    /// so that the sound of the room is not recorded by accident instead of the tape.
    public static func audioDevice(for video: DeviceInfo, among audio: [DeviceInfo]) -> DeviceInfo? {
        let usb = audio.filter(\.isUSB)
        let name = video.name.lowercased()
        return usb.first { $0.name.lowercased() == name }
            ?? usb.first { $0.name.lowercased().hasPrefix(name) || name.hasPrefix($0.name.lowercased()) }
            ?? (usb.count == 1 ? usb.first : nil)
    }
}
