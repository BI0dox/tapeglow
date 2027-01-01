import SwiftUI
import VHSKern

/// What is said in a recording. A click on a line plays that moment.
struct SpokenList: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var speech: SpeechModel
    let recording: Recording
    let isRecording: Bool
    let time: Double
    let jump: (Double) -> Void
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            if let text = library.spoken[recording.url], speech.state(of: recording.url) == nil {
                TextField("Search in this recording", text: $search, prompt: Text("Search in this recording"))
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                phrases(text)
                VStack(spacing: 10) {
                    if let failure = speech.failures[recording.url] { Text(failure).font(.callout).foregroundStyle(.secondary) }
                    LanguagePicker(speech: speech)
                    Button { listen() } label: { Text("Listen Again").frame(maxWidth: .infinity) }.disabled(isRecording)
                }
                .controlSize(.large)
                .padding(20)
            } else {
                Spacer()
                VStack(spacing: 14) { start }
                    .multilineTextAlignment(.center)
                    .padding(20)
                Spacer()
            }
        }
        .onAppear { search = library.search }
        .onChange(of: library.search) { search = library.search }
        .task { await speech.loadLanguages() }
    }

    @ViewBuilder private func phrases(_ text: SpokenText) -> some View {
        let isSearching = !search.allSatisfy(\.isWhitespace)
        let shown = isSearching ? text.find(search) : text.transcript.phrases
        let current = shown.lastIndex { $0.time <= time + 0.1 }
        List(Array(shown.enumerated()), id: \.offset) { index, phrase in
            Button { jump(phrase.time) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Format.time(phrase.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(phrase.text).fontWeight(index == current && !isSearching ? .semibold : .regular)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Play from here")
        }
        .overlay {
            if shown.isEmpty {
                Text(isSearching ? "Nothing found" : "No speech was recognized in this recording.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            }
        }
    }

    @ViewBuilder private var start: some View {
        if let state = speech.state(of: recording.url) {
            switch state {
            case .waiting: ProgressView { Text(speech.isPaused ? "Paused while recording" : "Waiting for the other recordings") }
            case .preparing: ProgressView { Text("macOS is preparing the language. The first time, it is downloaded.") }
            case .listening(let share): ProgressView(value: share) { Text("Listening, \(Format.percent(share))") }
            }
            Button("Cancel") { speech.cancel(recording.url) }
        } else if !SpeechReader.isSupported {
            Text("Searching for spoken words needs macOS 26 or later.").foregroundStyle(.secondary)
        } else if speech.languages?.isEmpty == true {
            Text("This Mac can’t recognize speech.").foregroundStyle(.secondary)
        } else {
            Image(systemName: "text.magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
            Text("Tapeglow can write down what is said in this recording. Then you can search for it, here and in the list on the left.")
            Text(SpeechNote.text).font(.caption).foregroundStyle(.secondary)
            if let failure = speech.failures[recording.url] { Text(failure).foregroundStyle(.secondary) }
            LanguagePicker(speech: speech)
            Button("Find Spoken Words", action: listen)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isRecording || speech.language == nil || speech.languages == nil)
        }
    }

    private func listen() { speech.listen(to: [recording.url]) }
}

enum SpeechNote {
    static var text: String {
        String(localized: "This happens on your Mac, the recording is not sent anywhere. With old or noisy sound, some words will be missing or wrong.")
    }
}

/// Recognizing speech only works with the right language.
struct LanguagePicker: View {
    @ObservedObject var speech: SpeechModel

    var body: some View {
        Picker("Spoken language", selection: $speech.language) {
            ForEach(speech.languages ?? [], id: \.self) { Text(SpeechModel.name(of: $0)).tag(String?.some($0)) }
        }
        .disabled(speech.languages == nil)
    }
}
