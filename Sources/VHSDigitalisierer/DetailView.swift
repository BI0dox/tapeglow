import SwiftUI
import UniformTypeIdentifiers
import VHSKern

struct DetailView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool

    var body: some View {
        Group {
            switch library.page {
            case .info: InfoView(library: library, recording: recording, isRecording: isRecording)
            case .chapters: ChaptersView(library: library, recording: recording, isRecording: isRecording)
            case .cut: CutView(library: library, recording: recording, isRecording: isRecording)
            case .enhance: EnhanceView(library: library, recording: recording, isRecording: isRecording)
            case .share: ShareView(library: library, recording: recording, isRecording: isRecording)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(library.title(of: recording))
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: $library.page) {
                    Text("Info").tag(LibraryModel.Page.info)
                    Text("Chapters").tag(LibraryModel.Page.chapters)
                    Text("Cut").tag(LibraryModel.Page.cut)
                    Text("Enhance").tag(LibraryModel.Page.enhance)
                    Text("Share").tag(LibraryModel.Page.share)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { NSWorkspace.shared.open(recording.url) } label: {
                    Label("Play", systemImage: "play")
                }
                .help("Play")
                Button { library.onWatch([recording], 0) } label: {
                    Label("Watch on TV", systemImage: "airplayvideo")
                }
                .help("Watch on TV")
                .disabled(isRecording)
                Button { NSWorkspace.shared.activateFileViewerSelecting([recording.url]) } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                .help("Show in Finder")
            }
        }
    }

    private var subtitle: String {
        [library.durations[recording.url].map(Format.time), Format.bytes(recording.size)]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

struct InfoView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: binding(\.title), prompt: Text(recording.name))
                    TextField("People", text: binding(\.people), prompt: Text("e.g. Grandma Rose, Peter"))
                    TextField("Notes", text: binding(\.notes), prompt: Text("e.g. tape 3, side B"), axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    dateSearch
                    TextField("Year", text: yearText, prompt: Text("e.g. 1994"))
                    Picker("Month", selection: binding(\.month)) {
                        Text("unknown").tag(Int?.none)
                        ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag(Int?.some($0)) }
                    }
                    Picker("Day", selection: binding(\.day)) {
                        Text("unknown").tag(Int?.none)
                        ForEach(1...31, id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                    }
                    .disabled(library.info(for: recording).month == nil)
                } header: {
                    Text("When was it filmed?")
                } footer: {
                    Text(dateFooter)
                        .sectionFooter()
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            cover.frame(width: 200).padding(20)
        }
        // Separate fields for each recording, so that a half-finished entry does not move on to the next one.
        .id(recording.url)
        .task(id: "\(recording.url.path)\(recording.date)\(isRecording)") {
            if !isRecording { library.findDate() }
        }
    }

    /// Dates to pick from, as long as no year has been entered.
    private var foundDates: [FoundDate] {
        library.info(for: recording).year == nil ? library.foundDates[recording.url] ?? [] : []
    }

    @ViewBuilder private var dateSearch: some View {
        if library.info(for: recording).year == nil, let progress = library.dateProgress {
            ProgressView(value: progress) { Text("Looking for a date in the picture") }
        }
        ForEach(foundDates, id: \.self) { found in
            LabeledContent {
                Button("Use Date") { library.use(found, for: recording) }
            } label: {
                Label(dayText(found), systemImage: "calendar.badge.plus")
                Text("Seen in the picture at \(Format.time(found.time))")
            }
        }
    }

    private func dayText(_ found: FoundDate) -> String {
        let date = RecordingInfo(year: found.year, month: found.month, day: found.day).date() ?? .distantPast
        return date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: .app))
    }

    private var dateFooter: String {
        if let message = library.message { return message }
        return foundDates.isEmpty
            ? String(localized: "Changes are saved right away.")
            : String(localized: "The clock of the camcorder may have been wrong. Check whether the date makes sense.")
    }

    private var cover: some View {
        VStack(spacing: 10) {
            ZStack {
                if let image = library.cover {
                    Image(nsImage: image).resizable().scaledToFit().clipShape(Self.coverShape)
                } else {
                    Self.coverShape.fill(.quinary)
                    Self.coverShape.strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [5]))
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.plus").font(.largeTitle)
                        Text("Drag a photo of\nthe sleeve here").multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .frame(height: 260)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                library.setCover(from: url, for: recording)
                return true
            }
            Button(library.cover == nil ? "Choose Photo" : "Replace Photo") { library.chooseCover(for: recording) }
            if library.cover != nil {
                Button("Remove Photo") { library.removeCover(for: recording) }
            }
        }
    }

    private static let coverShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    private static let months: [String] = {
        let formatter = DateFormatter()
        formatter.locale = .app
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
            MemoryFilmSection(library: library, recording: recording, isRecording: isRecording).id(recording)
            Section("For phones and messengers") {
                Text(phoneText).foregroundStyle(.secondary)
                if !library.isExportingMemory, let progress = library.exportProgress {
                    HStack {
                        ProgressView(value: progress)
                        Button("Cancel", action: library.cancelExport)
                    }
                } else if let url = library.phoneVersion {
                    ShareLink("Share Phone Version", item: url)
                } else {
                    Button("Create Phone Version", action: library.createPhoneVersion)
                        .disabled(isRecording || library.isBusy || library.durations[recording.url] == nil)
                }
            }
            Section("Apple Photos") {
                Text(photosText).foregroundStyle(.secondary)
                HStack {
                    Button("Add to Photos", action: library.addToPhotos).disabled(isRecording || library.isBusy)
                    if library.isAddingToPhotos { ProgressView().controlSize(.small) }
                }
            }
            Section("Original") {
                ShareLink("Share Original File (\(Format.bytes(recording.size)))", item: recording.url)
            }
            if isRecording {
                Text("While recording, only the original can be shared.").foregroundStyle(.secondary)
            } else if let message = library.message {
                Text(message)
            }
        }
        .formStyle(.grouped)
    }

    private var phoneText: String {
        guard let duration = library.durations[recording.url] else { return String(localized: "Creates a smaller copy for sending.") }
        let size = Format.bytes(ExportOptions.compactSize(ofSeconds: duration))
        return String(localized: "Creates a smaller copy for sending, about \(size).")
    }

    private var photosText: String {
        guard let date = library.info(for: recording).date() else {
            return String(localized: "Enter the year under “Info” first, so the video appears in the right place in Photos.")
        }
        let day = date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: .app))
        return String(localized: "Adds a copy to Photos, dated \(day).")
    }
}
