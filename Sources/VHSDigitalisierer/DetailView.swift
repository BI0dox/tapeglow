import SwiftUI
import UniformTypeIdentifiers
import VHSKern

struct DetailView: View {
    private enum Page { case info, enhance, share }

    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool
    @State private var page = Page.info

    var body: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $page) {
                Text("Infos").tag(Page.info)
                Text("Verbessern").tag(Page.enhance)
                Text("Teilen").tag(Page.share)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .padding(8)
            Divider()
            switch page {
            case .info: InfoView(library: library, recording: recording)
            case .enhance: EnhanceView(library: library, recording: recording, isRecording: isRecording)
            case .share: ShareView(library: library, recording: recording, isRecording: isRecording)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct InfoView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Form {
                Section {
                    TextField("Titel", text: binding(\.title), prompt: Text(recording.name))
                    TextField("Personen", text: binding(\.people), prompt: Text("z. B. Oma Inge, Klaus"))
                    TextField("Notizen", text: binding(\.notes), prompt: Text("z. B. Kassette 3, Rückseite"), axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    TextField("Jahr", text: yearText, prompt: Text("z. B. 1994"))
                    Picker("Monat", selection: binding(\.month)) {
                        Text("unbekannt").tag(Int?.none)
                        ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag(Int?.some($0)) }
                    }
                    Picker("Tag", selection: binding(\.day)) {
                        Text("unbekannt").tag(Int?.none)
                        ForEach(1...31, id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                    }
                    .disabled(library.info(for: recording).month == nil)
                } header: {
                    Text("Wann wurde gefilmt?")
                } footer: {
                    Text(library.message ?? "Änderungen werden sofort gespeichert.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            cover.frame(width: 220).padding(20)
        }
        // Eigene Felder je Aufnahme, damit eine halbe Eingabe nicht zur nächsten wandert.
        .id(recording.url)
    }

    private var cover: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                if let image = library.cover {
                    Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Text("Foto der Hülle\nhierher ziehen").multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
            }
            .frame(height: 280)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                library.setCover(from: url, for: recording)
                return true
            }
            Button(library.cover == nil ? "Foto auswählen" : "Foto ersetzen") { library.chooseCover(for: recording) }
            if library.cover != nil {
                Button("Foto entfernen") { library.removeCover(for: recording) }
            }
        }
    }

    private static let months: [String] = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        return formatter.standaloneMonthSymbols
    }()

    private func binding<Value>(_ path: WritableKeyPath<RecordingInfo, Value>) -> Binding<Value> {
        Binding {
            library.info(for: recording)[keyPath: path]
        } set: { value in
            var info = library.info(for: recording)
            info[keyPath: path] = value
            library.update(info, for: recording)
        }
    }

    private var yearText: Binding<String> {
        let year = binding(\.year)
        return Binding {
            year.wrappedValue.map(String.init) ?? ""
        } set: { text in
            year.wrappedValue = Int(text.filter(\.isNumber).prefix(4))
        }
    }
}

struct ShareView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool

    var body: some View {
        Form {
            Section("Für Handy und Messenger") {
                Text(phoneText).foregroundStyle(.secondary)
                if let progress = library.exportProgress {
                    HStack {
                        ProgressView(value: progress)
                        Button("Abbrechen", action: library.cancelExport)
                    }
                } else if let url = library.phoneVersion {
                    ShareLink("Handy-Version teilen", item: url)
                } else {
                    Button("Handy-Version erstellen", action: library.createPhoneVersion)
                        .disabled(isRecording || library.isBusy || library.durations[recording.url] == nil)
                }
            }
            Section("Apple Fotos") {
                Text(photosText).foregroundStyle(.secondary)
                HStack {
                    Button("In Fotos ablegen", action: library.addToPhotos).disabled(isRecording || library.isBusy)
                    if library.isAddingToPhotos { ProgressView().controlSize(.small) }
                }
            }
            Section("Original") {
                ShareLink("Originaldatei teilen (\(Format.bytes(recording.size)))", item: recording.url)
            }
            if isRecording {
                Text("Während einer Aufnahme ist nur das Original teilbar.").foregroundStyle(.secondary)
            } else if let message = library.message {
                Text(message)
            }
        }
        .formStyle(.grouped)
    }

    private var phoneText: String {
        guard let duration = library.durations[recording.url] else { return "Erstellt eine kleinere Kopie zum Verschicken." }
        let size = Format.bytes(ExportOptions.compactSize(ofSeconds: duration))
        return "Erstellt eine kleinere Kopie zum Verschicken, etwa \(size) groß."
    }

    private var photosText: String {
        guard let date = library.info(for: recording).date() else {
            return "Trage unter „Infos“ zuerst das Jahr ein, damit das Video in Fotos an der richtigen Stelle erscheint."
        }
        let day = date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "de_DE")))
        return "Legt eine Kopie in Fotos ab und ordnet sie unter dem \(day) ein."
    }
}
