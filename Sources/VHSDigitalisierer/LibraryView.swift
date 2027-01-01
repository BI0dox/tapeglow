import AVFoundation
import SwiftUI
import VHSKern

/// Sidebar: the new recording at the top, all finished ones below.
/// The model is not observed, so that the list is not rebuilt with every change of the sound level.
struct SidebarView: View {
    enum Item: Hashable { case shelves, capture, recording(URL) }

    let model: AppModel
    @ObservedObject var library: LibraryModel
    let page: AppModel.Page
    /// Seconds since the running recording began.
    let recordingTime: Int?

    var body: some View {
        List(selection: selection) {
            Label("VHS Library", systemImage: "books.vertical")
                .tag(Item.shelves)
                .selectionDisabled(recordingTime != nil)
                .help(recordingTime == nil ? "Your recordings as tapes on a shelf" : "Available again once the recording is finished")
            Label("New Recording", systemImage: "record.circle")
                .badge(recordingTime.map { Text(Format.time(Double($0))).monospacedDigit() })
                .tag(Item.capture)
            Section("My Recordings") {
                ForEach(library.visibleRecordings) { recording in
                    RecordingRow(
                        recording: recording, title: library.title(of: recording),
                        year: library.info(for: recording).year,
                        thumbnail: library.thumbnails[recording.url],
                        duration: library.durations[recording.url],
                        // Reading a second video could disturb a running recording.
                        canPreview: recordingTime == nil,
                        loadPreview: { await library.preview(of: recording) })
                        .tag(Item.recording(recording.url))
                        // While a copy is being created, its recording stays selected.
                        .selectionDisabled(library.isExporting && recording.url != library.selection)
                        .contextMenu {
                            Button("Watch on TV") { model.watch(meant(by: recording), from: 0) }
                                .disabled(recordingTime != nil)
                            Divider()
                            Button("Remove …", role: .destructive) { library.removing = meant(by: recording) }
                                .disabled(library.isBusy)
                        }
                }
                if library.visibleRecordings.isEmpty {
                    Text(library.recordings.isEmpty ? "No recordings yet" : "Nothing found")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
            }
            moments
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if page == .library, !library.isBusy, let selected = library.selected { library.removing = meant(by: selected) }
        }
        .confirmationDialog(
            question,
            isPresented: Binding { !library.removing.isEmpty } set: { if !$0 { library.removing = [] } },
            presenting: library.removing.isEmpty ? nil : library.removing
        ) { recordings in
            if canRemoveCopies(of: recordings) {
                Button(recordings.count > 1 ? "Remove Recordings Only" : "Remove Recording Only", role: .destructive) {
                    model.remove(recordings)
                }
                Button(recordings.count > 1 ? "Remove Backup Copies as Well" : "Remove Backup Copy as Well", role: .destructive) {
                    model.remove(recordings, withCopies: true)
                }
            } else {
                Button("Move to Trash", role: .destructive) { model.remove(recordings) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { recordings in
            if canRemoveCopies(of: recordings) {
                Text("What you remove will be moved to the Trash with its details. You can put it back from there.")
            } else if recordings.count > 1 {
                Text(recordings.contains { model.backup.includes($0.url) }
                    ? "The videos and their details will be moved to the Trash. You can put them back from there. Their backup copies stay, because the backup disk is not connected."
                    : "The videos and their details will be moved to the Trash. You can put them back from there.")
            } else if model.backup.includes(recordings[0].url) {
                Text("The video and its details will be moved to the Trash. You can put them back from there. The backup disk is not connected. To remove the backup copy as well, connect the disk first.")
            } else {
                Text("The video and its details will be moved to the Trash. You can put them back from there.")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { addVideos.padding(12) }
        .dropDestination(for: URL.self) { files, _ in
            guard model.canAddVideos else { return false }
            model.addVideos(files)
            return true
        }
        .searchable(text: $library.search, placement: .sidebar, prompt: "Title, person, spoken word …")
        .onAppear(perform: refresh)
        .onChange(of: page) { refresh() }
        .onReceive(model.$folder.dropFirst().receive(on: RunLoop.main)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func canRemoveCopies(of recordings: [Recording]) -> Bool {
        model.backup.isAvailable && recordings.contains { model.backup.includes($0.url) }
    }

    /// A right-click on one of several selected recordings means all of them.
    private func meant(by recording: Recording) -> [Recording] {
        let batch = library.batch
        return batch.contains(recording) ? batch : [recording]
    }

    private var question: Text {
        library.removing.count > 1 ? Text("Remove \(library.removing.count) recordings?")
            : Text("Remove “\(library.removing.first.map(library.title) ?? "")”?")
    }

    /// What was found in the spoken words. The same words can come up very often, and the list stays short.
    @ViewBuilder private var moments: some View {
        if !library.moments.isEmpty {
            Section("Spoken Words") {
                ForEach(library.moments.prefix(Self.momentLimit)) { moment in
                    Button {
                        library.open(moment)
                        model.page = .library
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("“\(moment.text)”").lineLimit(2)
                            Text("\(library.recordings.first { $0.url == moment.url }.map(library.title) ?? ""), \(Format.time(moment.time))")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Play from here")
                    .disabled(library.isExporting && moment.url != library.selection)
                    .selectionDisabled()
                }
                if library.moments.count > Self.momentLimit {
                    Text("\(library.moments.count - Self.momentLimit) more. Add another word to narrow it down.")
                        .font(.caption).foregroundStyle(.secondary).selectionDisabled()
                }
            }
        }
    }

    private static let momentLimit = 50

    @ViewBuilder private var addVideos: some View {
        if let progress = library.importProgress {
            HStack {
                ProgressView(value: progress) { Text("Adding videos").font(.caption) }
                Button("Cancel", action: library.cancelExport).controlSize(.small)
            }
        } else {
            Button(action: model.chooseVideos) {
                Label("Add Videos …", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .help("Add videos you already have, such as MP4 or MOV files")
            .disabled(recordingTime != nil || library.isBusy)
        }
    }

    private var selection: Binding<Set<Item>> {
        Binding {
            if page == .capture { return [.capture] }
            let batch = library.batch
            return Set(batch.isEmpty ? [library.selection].compactMap { $0 }.map(Item.recording) : batch.map { .recording($0.url) })
        } set: { items in
            let urls = Set(items.compactMap { item -> URL? in
                if case .recording(let url) = item { return url }
                return nil
            })
            if items.contains(.shelves) {
                model.openShelves()
            } else if items.contains(.capture), urls.isEmpty || page != .capture {
                // Added to recordings with the Command key, it still can only be shown alone.
                model.page = .capture
            } else if !urls.isEmpty {
                library.select(urls)
                model.page = .library
            }
        }
    }

    private func refresh() { library.refresh(folder: model.folder, recording: model.recordingURL) }
}

struct LibraryDetail: View {
    @ObservedObject var library: LibraryModel
    let isRecording: Bool

    var body: some View {
        if !library.batch.isEmpty {
            BatchView(library: library, speech: library.speech, isRecording: isRecording)
        } else if let recording = library.selected {
            DetailView(library: library, recording: recording, isRecording: isRecording)
        } else {
            ContentUnavailableView(
                "No recording selected", systemImage: "film.stack",
                description: Text("Choose a recording on the left."))
                .navigationTitle("My Recordings")
        }
    }
}

struct RecordingRow: View {
    let recording: Recording
    let title: String
    let year: Int?
    let thumbnail: CGImage?
    let duration: Double?
    let canPreview: Bool
    let loadPreview: () async -> AVAsset?
    @State private var isHovering = false
    @State private var preview: AVAsset?
    /// Off if someone has turned off moving pictures in the system settings.
    @Environment(\.accessibilityPlayAnimatedImages) private var playsAnimatedImages

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.black
                if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable().scaledToFit() }
                if let preview { HoverPreview(movie: preview).accessibilityHidden(true) }
            }
            .frame(width: 80, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                Text([year.map(String.init), duration.map(Format.time)].compactMap { $0 }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .task(id: isHovering && canPreview && playsAnimatedImages) {
            preview = nil
            guard isHovering, canPreview, playsAnimatedImages else { return }
            // Not for a pointer that is only passing by.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let movie = await loadPreview()
            if !Task.isCancelled { preview = movie }
        }
    }
}

struct EnhanceView: View {
    @ObservedObject var library: LibraryModel
    let recording: Recording
    let isRecording: Bool
    @State private var showsOmitted = false

    var body: some View {
        VStack(spacing: 0) {
            ComparisonView(comparison: library.comparison)
            positionBar
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .background(.black, ignoresSafeAreaEdges: .bottom)
        .environment(\.colorScheme, .dark)
        .inspector(isPresented: .constant(true)) {
            options.inspectorColumnWidth(min: 290, ideal: 320, max: 400)
        }
        // The analysis reads the whole file and should not disturb a running recording.
        .task(id: "\(recording.url.path)\(recording.date)\(isRecording)") {
            if !isRecording { library.analyze() }
        }
    }

    private var positionBar: some View {
        HStack(spacing: 12) {
            Text("Position in film")
            Slider(value: $library.position, in: 0...0.98) { editing in
                if !editing { library.updateComparison() }
            }
            .accessibilityLabel("Position in film")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .floatingBar()
    }

    private var options: some View {
        VStack(spacing: 0) {
            optionsForm
            footer.padding(20)
        }
    }

    private var optionsForm: some View {
        Form {
            Section("Refresh picture") {
                Picker("Refresh picture", selection: $library.strength) {
                    ForEach(EnhancementStrength.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if library.canEnlarge {
                Section {
                    Picker("Larger copy for big TVs", selection: $library.enlargement) {
                        ForEach(EnhancementStrength.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } header: {
                    Text("Larger copy for big TVs")
                } footer: {
                    Text("Makes the copy about twice as large, in HD, and sharpens it. It takes longer and needs about twice the space.")
                        .sectionFooter()
                }
            }
            Section("Correct by hand") {
                correction("Brightness", \.brightness)
                correction("Color", \.saturation)
                correction("Blue to orange", \.warmth)
                correction("Green to pink", \.tint)
                if library.adjustments != .neutral {
                    Button("Reset") { library.setAdjustments(.neutral) }
                }
            }
            if library.isCut {
                Section("Length") {
                    Text("The copy is shortened the way you set it under “Cut”.").foregroundStyle(.secondary)
                }
            } else {
                automaticLength
            }
            Section("Sound") {
                Toggle("Boost quiet sound", isOn: $library.raisesVolume)
            }
        }
        .formStyle(.grouped)
        .disabled(library.isExporting)
    }

    private func correction(_ title: LocalizedStringKey, _ path: WritableKeyPath<PictureAdjustments, Double>) -> some View {
        LabeledContent(title) {
            Slider(value: Binding {
                library.adjustments[keyPath: path]
            } set: { value in
                var adjustments = library.adjustments
                // The middle is easy to hit.
                adjustments[keyPath: path] = abs(value) < 0.05 ? 0 : value
                library.setAdjustments(adjustments)
            }, in: -1...1)
            .labelsHidden()
            .accessibilityLabel(title)
            .frame(width: 150)
        }
    }

    private var automaticLength: some View {
        Section("Length") {
            Toggle("Remove empty start and end", isOn: $library.trims)
                .disabled(library.splits)
            if let count = library.analysis?.segments.count, count > 1 {
                Toggle("Split into \(count) separate films", isOn: $library.splits)
            }
            if !library.omitted.isEmpty {
                Button("What gets left out (\(library.omitted.count))") { showsOmitted = true }
                    .popover(isPresented: $showsOmitted, arrowEdge: .leading) { omittedList }
            }
        }
    }

    private var omittedList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("These parts are left out of the copy").font(.headline)
            Text("Make sure there is really nothing to see there. Silent title cards can look like empty parts.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                ForEach(library.omitted, id: \.lowerBound) { range in
                    HStack {
                        Text("\(Format.time(range.lowerBound)) to \(Format.time(range.upperBound))").monospacedDigit()
                        Spacer()
                        Button("Show") { library.show(range) }
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .frame(width: 300)
        .padding()
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = library.exportProgress {
                ProgressView(value: progress) { Text("Creating the copy, \(Format.percent(progress))") }
                Button(action: library.cancelExport) { Text("Cancel").frame(maxWidth: .infinity) }
            } else if isRecording {
                Text("You can enhance again once the recording is finished.").foregroundStyle(.secondary)
            } else if let progress = library.analysisProgress {
                ProgressView(value: progress) { Text("Checking the recording") }
            } else {
                Text(status).foregroundStyle(.secondary)
                if !library.results.isEmpty {
                    Button { NSWorkspace.shared.activateFileViewerSelecting(library.results) } label: {
                        Text("Show New Files").frame(maxWidth: .infinity)
                    }
                }
                Button(action: library.export) {
                    Text("Create Enhanced Copy").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(library.analysis == nil || library.films.isEmpty || library.isBusy)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var status: String {
        if let message = library.message { return message }
        if !library.results.isEmpty { return String(localized: "Done. The original is unchanged.") }
        return String(localized: "The original stays unchanged.")
    }
}

/// Shows the original on the left and the enhanced version on the right; the dividing line can be dragged.
struct ComparisonView: View {
    let comparison: LibraryModel.Comparison?
    @State private var split = 0.5

    var body: some View {
        ZStack {
            Color.black
            if let comparison {
                let ratio = CGFloat(comparison.after.width) / CGFloat(max(1, comparison.after.height))
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        picture(comparison.after, proxy.size)
                        picture(comparison.before, proxy.size)
                            .mask(alignment: .leading) { Rectangle().frame(width: proxy.size.width * split) }
                        Rectangle().fill(.white).frame(width: 2)
                            .overlay { handle }
                            .offset(x: proxy.size.width * split - 1)
                        VStack {
                            HStack {
                                label("Before")
                                Spacer()
                                label("After")
                            }
                            Spacer()
                        }
                        .padding(8)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                        split = min(1, max(0, $0.location.x / proxy.size.width))
                    })
                }
                .aspectRatio(ratio, contentMode: .fit)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Before and after comparison")
    }

    private func picture(_ image: CGImage, _ size: CGSize) -> some View {
        Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
    }

    private var handle: some View {
        Image(systemName: "chevron.left.chevron.right")
            .font(.caption.bold())
            .foregroundStyle(.black)
            .frame(width: 28, height: 28)
            .background(.white, in: Circle())
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func label(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
    }
}
