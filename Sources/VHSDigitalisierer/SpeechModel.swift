import Foundation
import VHSKern

/// Writes down what is said in recordings, one after the other, while the rest of the app can be used.
@MainActor
final class SpeechModel: ObservableObject {
    enum State: Equatable {
        case waiting, preparing, listening(Double)
    }

    /// Recordings to listen to, in this order. The first one is running, unless everything is paused.
    @Published private(set) var queue: [URL] = []
    @Published private(set) var step: SpeechReader.Step?
    @Published private(set) var failures: [URL: String] = [:]
    /// Identifiers of the languages that this Mac understands. nil until macOS has answered.
    @Published private(set) var languages: [String]?
    @Published var language: String? {
        didSet { if language != oldValue, !isChoosing { defaults.set(language, forKey: "speechLanguage") } }
    }

    /// While a tape is being recorded, listening could cost frames. Afterwards the recording starts over.
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            if isPaused { task?.cancel() } else { run() }
        }
    }

    var isBusy: Bool { !queue.isEmpty }
    /// Gets each finished transcript.
    var onFinish: (URL, Transcript) -> Void = { _, _ in }
    /// Tests replace the speech recognition, because not every Mac has it.
    var read: (URL, String, @escaping @Sendable (SpeechReader.Step) -> Void) async throws -> Transcript = {
        try await SpeechReader.read($0, language: $1, progress: $2)
    }

    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var languageOf: [URL: String] = [:]
    /// The app picks the language itself. That is no choice to remember.
    private var isChoosing = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        language = defaults.string(forKey: "speechLanguage")
    }

    func loadLanguages() async {
        guard languages == nil else { return }
        let found = await SpeechReader.languages()
        var usual: String?
        if let language, found.contains(language) {
            usual = language
        } else {
            for wanted in Locale.preferredLanguages + ["en-US"] where usual == nil { usual = await SpeechReader.language(for: wanted) }
        }
        languages = found.sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
        isChoosing = true
        language = usual ?? languages?.first
        isChoosing = false
    }

    static func name(of language: String) -> String { Locale.app.localizedString(forIdentifier: language) ?? language }

    func state(of url: URL) -> State? {
        guard queue.contains(url) else { return nil }
        guard queue.first == url, let step else { return .waiting }
        return switch step {
        case .preparing: .preparing
        case .listening(let share): .listening(share)
        }
    }

    func listen(to urls: [URL]) {
        guard let language else { return }
        for url in urls {
            failures[url] = nil
            guard !queue.contains(url) else { continue }
            languageOf[url] = language
            queue.append(url)
        }
        run()
    }

    func cancel(_ url: URL) {
        let isRunning = queue.first == url
        queue.removeAll { $0 == url }
        languageOf[url] = nil
        if isRunning { task?.cancel() }
    }

    func cancelAll() {
        queue = []
        languageOf = [:]
        task?.cancel()
    }

    private func run() {
        guard task == nil, !isPaused, !queue.isEmpty else { return }
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Listening to recordings")
        task = Task {
            while !Task.isCancelled, !isPaused, let url = queue.first {
                step = .preparing
                do {
                    let transcript = try await read(url, languageOf[url] ?? "en_US") { step in
                        Task { @MainActor [weak self] in if self?.queue.first == url, self?.step != nil { self?.step = step } }
                    }
                    if Task.isCancelled { break }
                    onFinish(url, transcript)
                } catch {
                    if Task.isCancelled { break }
                    failures[url] = error.localizedDescription
                }
                queue.removeAll { $0 == url }
                languageOf[url] = nil
            }
            ProcessInfo.processInfo.endActivity(activity)
            step = nil
            task = nil
            // Something may have been added or continued while this one was ending.
            run()
        }
    }
}
