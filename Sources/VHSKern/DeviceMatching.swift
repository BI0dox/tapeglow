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
    /// Sucht das Tongerät, das zum Bildgerät gehört. Liefert nie das eingebaute Mikrofon,
    /// damit nicht unbemerkt Raumton statt Kassettenton aufgenommen wird.
    public static func audioDevice(for video: DeviceInfo, among audio: [DeviceInfo]) -> DeviceInfo? {
        let usb = audio.filter(\.isUSB)
        let name = video.name.lowercased()
        return usb.first { $0.name.lowercased() == name }
            ?? usb.first { $0.name.lowercased().hasPrefix(name) || name.hasPrefix($0.name.lowercased()) }
            ?? (usb.count == 1 ? usb.first : nil)
    }
}
