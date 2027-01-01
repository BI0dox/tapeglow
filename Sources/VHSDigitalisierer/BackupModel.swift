import AppKit
import SwiftUI
import VHSKern

/// Copies each new recording to a second disk. If the disk is not connected, the recordings wait for it.
@MainActor
final class BackupModel: ObservableObject {
    /// Read by the copy, which does not run on the main thread.
    private final class Switch: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    @Published private(set) var folder: URL?
    @Published private(set) var pending: [URL] { didSet { defaults.set(pending.map(\.path), forKey: "backupPending") } }
    @Published private(set) var progress: Double?
    @Published private(set) var isAvailable = false
    @Published private(set) var failure: String?

    /// A recording is running; copying at the same time could cost frames.
    @Published var isPaused = false { didSet { pause.isOn = isPaused } }

    var isBusy: Bool { task != nil }

    private let defaults: UserDefaults
    private let pause = Switch()
    /// Recordings that belong on the backup disk, so that later changes to their details follow.
    private var known: Set<String> { didSet { defaults.set(known.sorted(), forKey: "backupKnown") } }
    private var volume: String? { didSet { defaults.set(volume, forKey: "backupVolume") } }
    private var task: Task<Void, Never>?
    private var current: URL?
    private var needsAnotherRound = false
    private var delayedRun: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults) {
        self.defaults = defaults
        folder = defaults.string(forKey: "backupFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        volume = defaults.string(forKey: "backupVolume")
        pending = (defaults.stringArray(forKey: "backupPending") ?? []).map { URL(fileURLWithPath: $0) }
        known = Set(defaults.stringArray(forKey: "backupKnown") ?? [])
    }

    /// Continues what was left over and waits for the disk to be connected.
    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.run() }
            }
        }
        run()
    }

    // MARK: Choice of the folder

    func use(_ folder: URL) {
        self.folder = folder
        volume = Self.volume(of: folder)
        defaults.set(folder.path, forKey: "backupFolder")
        restart()
    }

    func turnOff() {
        folder = nil
        volume = nil
        defaults.removeObject(forKey: "backupFolder")
        pending = []
        known = []
        restart()
    }

    private func restart() {
        failure = nil
        let old = task
        old?.cancel()
        Task {
            await old?.value
            run()
        }
    }

    private static func volume(of folder: URL) -> String? {
        try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    /// Two copies on one disk do not help when that disk fails.
    func isOnSameDisk(as recordings: URL) -> Bool {
        guard let folder, isAvailable, let disk = Self.volume(of: folder) else { return false }
        return disk == Self.volume(of: recordings)
    }

    private func checkDisk() {
        guard let folder else { return isAvailable = false }
        // Another disk with the same name, or an empty folder left behind by macOS, is not the backup disk.
        isAvailable = FileManager.default.isWritableFile(atPath: folder.path)
            && (volume == nil || volume == Self.volume(of: folder))
    }

    // MARK: Copying

    func add(_ videos: [URL]) {
        guard folder != nil else { return }
        known.formUnion(videos.map(\.path))
        for video in videos {
            if video == current { needsAnotherRound = true }
            if !pending.contains(video) { pending.append(video) }
        }
        run()
    }

    /// Whether the recording belongs on the backup disk. Its copy may still be waiting for the disk.
    func includes(_ video: URL) -> Bool {
        guard let folder else { return false }
        return known.contains(video.path)
            && folder.standardizedFileURL != video.deletingLastPathComponent().standardizedFileURL
    }

    func isWaiting(_ video: URL) -> Bool { pending.contains { $0.path == video.path } }
    func isCopying(_ video: URL) -> Bool { current?.path == video.path }

    /// The copy on the backup disk, if the disk is connected.
    func copy(of video: URL) -> URL? {
        checkDisk()
        guard let folder, isAvailable, includes(video) else { return nil }
        return BackupStore(folder: folder).copy(of: video)
    }

    /// The recordings have a new place on the disk. Copies that were made before stay valid.
    func moved(_ places: [URL: URL]) {
        let places = Dictionary(uniqueKeysWithValues: places.map { ($0.path, $1) })
        known = Set(known.map { places[$0]?.path ?? $0 })
        pending = pending.map { places[$0.path] ?? $0 }
        run()
    }

    /// The recording was removed, so nothing waits for the disk any more. A finished copy stays there.
    func forget(_ video: URL) {
        known.remove(video.path)
        pending.removeAll { $0.path == video.path }
    }

    /// Title, date or chapters have changed. Waits for a pause in typing.
    func detailsChanged(_ video: URL) {
        guard folder != nil, known.contains(video.path) else { return }
        if video == current { needsAnotherRound = true }
        if !pending.contains(video) { pending.append(video) }
        delayedRun?.cancel()
        delayedRun = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { run() }
        }
    }

    func run() {
        checkDisk()
        guard task == nil, let folder, isAvailable, !pending.isEmpty else { return }
        failure = nil
        progress = 0
        let store = BackupStore(folder: folder)
        let pause = pause
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying recordings to the backup disk")
        task = Task {
            var tried: Set<URL> = []
            while !Task.isCancelled, let video = pending.first(where: { !tried.contains($0) }) {
                tried.insert(video)
                guard shouldCopy(video, to: folder) else { continue }
                current = video
                needsAnotherRound = false
                do {
                    try await store.backUp(video, isPaused: { pause.isOn }) { value in
                        Task { @MainActor [weak self] in if self?.current == video { self?.progress = value } }
                    }
                    if needsAnotherRound { tried.remove(video) } else { pending.removeAll { $0 == video } }
                } catch is CancellationError {
                    break
                } catch {
                    checkDisk()
                    // Without the disk there is nothing to report: the recording simply waits.
                    guard isAvailable else { break }
                    failure = error.localizedDescription
                }
            }
            ProcessInfo.processInfo.endActivity(activity)
            current = nil
            progress = nil
            task = nil
        }
    }

    private func shouldCopy(_ video: URL, to folder: URL) -> Bool {
        let source = video.deletingLastPathComponent()
        let isMissing = !FileManager.default.fileExists(atPath: video.path)
        // The folder is there but the video is not: it was deleted. Otherwise its own disk is missing.
        if source.standardizedFileURL == folder.standardizedFileURL
            || isMissing && FileManager.default.fileExists(atPath: source.path) {
            pending.removeAll { $0 == video }
            return false
        }
        return !isMissing
    }

    /// Stops a running copy without leaving an unfinished file. It starts over with the next launch.
    func cancelThen(_ action: @escaping @MainActor () -> Void) {
        guard let task else { return action() }
        task.cancel()
        Task {
            await task.value
            action()
        }
    }
}

/// Row in the settings. Has its own view, so that the sound level does not redraw it ten times a second.
struct BackupRow: View {
    @ObservedObject var backup: BackupModel
    let recordings: URL
    let copyAll: () -> Void

    var body: some View {
        LabeledContent("Backup copy") {
            if let folder = backup.folder {
                Menu(folder.displayName) {
                    Button("Copy All Recordings Now", action: copyAll)
                    Button("Choose Another Folder …", action: choose)
                    Divider()
                    Button("Turn Off Backup Copy", action: backup.turnOff)
                }
                .fixedSize()
            } else {
                Button("Choose Disk …", action: choose)
            }
        }
        if let folder = backup.folder {
            if let failure = backup.failure {
                VStack(alignment: .leading, spacing: 6) {
                    warning(failure)
                    Button("Try Again", action: backup.run)
                }
            } else if let progress = backup.progress {
                ProgressView(value: progress) {
                    Text(backup.isPaused ? "Paused while recording" : "Copying, \(Format.percent(progress))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if !backup.isAvailable {
                warning(backup.pending.isEmpty
                    ? String(localized: "“\(folder.displayName)” is not connected.")
                    : String(localized: "“\(folder.displayName)” is not connected. Recordings waiting for it: \(backup.pending.count)"))
            } else if backup.isOnSameDisk(as: recordings) {
                warning(String(localized: "This folder is on the same disk as your recordings. If the disk fails, both are lost."))
            } else {
                Text("Every new recording is also saved here.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = backup.folder ?? URL(fileURLWithPath: "/Volumes", isDirectory: true)
        panel.message = String(localized: "Choose a folder on an external disk.")
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url { backup.use(url) }
    }
}
