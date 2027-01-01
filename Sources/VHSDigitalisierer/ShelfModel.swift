import AppKit
import Combine
import VHSKern
import WebKit

/// Connects the VHS library, which is a web page, with the recordings.
/// It only reads videos. What it saves lies next to the other details in the folder "VHS-Archiv".
@MainActor
final class ShelfModel: NSObject {
    /// Set by the model that owns this one.
    weak var model: AppModel?
    let library: LibraryModel
    /// Whether the room is visible. Tests wait for this.
    private(set) var isShown = false
    private(set) weak var page: ShelfWebView?

    private let defaults: UserDefaults
    let files = LibraryFiles()
    private var isReady = false
    private var waiting: (Recording, isNew: Bool)?
    private var lastTapes: [[String: AnyHashable]] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var activity: NSObjectProtocol?
    /// The disk with the recordings was missing when the page asked for the shelves.
    private var lacksFolder = false

    // Full screen
    private weak var window: NSWindow?
    private var wantsFullScreen = false
    private var ownsFullScreen = false
    private var transitionEnd: Date?

    init(library: LibraryModel, defaults: UserDefaults) {
        self.library = library
        self.defaults = defaults
    }

    // MARK: Page

    func makePage() -> ShelfWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: LibraryFiles.scheme)
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: "library")
        #if DEBUG
        if ProcessInfo.processInfo.environment["CI"] != nil { configuration.userContentController.addUserScript(Demo.readableCanvases) }
        #endif
        let page = ShelfWebView(frame: .zero, configuration: configuration)
        page.shelf = self
        page.navigationDelegate = self
        page.uiDelegate = self
        page.allowsMagnification = false
        page.underPageBackgroundColor = NSColor(red: 0.09, green: 0.29, blue: 0.31, alpha: 1)
        self.page = page
        isReady = false
        isShown = false
        observe()
        load()
        return page
    }

    private func load() {
        page?.load(URLRequest(url: LibraryFiles.start))
    }

    func close(_ page: ShelfWebView) {
        page.configuration.userContentController.removeAllScriptMessageHandlers()
        page.pauseAllMediaPlayback()
        page.stopLoading()
        guard page === self.page || self.page == nil else { return }
        self.page = nil
        isReady = false
        isShown = false
        subscriptions = []
        model?.isDesigning = false
        stayAwake(false)
        setFullScreen(false)
        if let window {
            window.titlebarAppearsTransparent = false
            window.titleVisibility = .visible
        }
    }

    func send(_ type: String, _ values: [String: Any] = [:]) {
        guard isReady, let page else { return }
        var message = values
        message["type"] = type
        page.callAsyncJavaScript("window.tapeglow.receive(message)", arguments: ["message": message], in: nil, in: .page)
    }

    private func observe() {
        subscriptions = []
        Publishers.MergeMany(
            library.$recordings.map { _ in }.eraseToAnyPublisher(), library.$infos.map { _ in }.eraseToAnyPublisher(),
            library.$durations.map { _ in }.eraseToAnyPublisher())
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sendTapes() }
            .store(in: &subscriptions)
        library.$importProgress
            .map { $0.map { Int($0 * 100) } }
            .removeDuplicates()
            .sink { [weak self] in self?.send("copying", ["progress": $0 ?? NSNull()]) }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        let center = NotificationCenter.default
        for (name, begins) in [
            (NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, true),
            (NSWindow.didEnterFullScreenNotification, false), (NSWindow.didExitFullScreenNotification, false),
        ] {
            center.publisher(for: name)
                .sink { [weak self] in
                    guard let self, let window, $0.object as? NSWindow === window else { return }
                    fullScreenChanged(begins: begins)
                }
                .store(in: &subscriptions)
        }
    }

    private func refresh() {
        guard let model else { return }
        library.refresh(folder: model.folder, recording: model.recordingURL)
        // The disk is back, and with it the shelves. The page must not replace them with its empty ones.
        if lacksFolder, hasFolder { reload() }
    }

    /// Starts over, for example because the recordings are in another folder now.
    func reload() {
        guard isReady else { return }
        isReady = false
        isShown = false
        load()
    }

    private var hasFolder: Bool { model.map { FileManager.default.fileExists(atPath: $0.folder.path) } ?? false }

    // MARK: Recordings

    private func store(_ recording: Recording) -> ArchiveStore {
        ArchiveStore(folder: recording.url.deletingLastPathComponent())
    }

    private func tapes() -> [[String: AnyHashable]] {
        library.recordings.map { recording in
            let info = library.info(for: recording), store = store(recording)
            let photo = Self.changed(store.coverURL(recording.url)), design = Self.changed(store.designURL(recording.url))
            return [
                "id": recording.url.lastPathComponent,
                "title": library.title(of: recording),
                "year": info.year.map(String.init) ?? "",
                "date": Self.day(info),
                "seconds": library.durations[recording.url] ?? 0,
                "notes": info.notes,
                "people": info.people,
                "version": "\(Int(recording.date.timeIntervalSince1970))-\(recording.size)-\(photo ?? 0)",
                "hasPhoto": photo != nil,
                "hasDesign": design != nil,
            ]
        }
    }

    private static func changed(_ file: URL) -> Int? {
        let date = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        return date.map { Int($0.timeIntervalSince1970) }
    }

    /// As exact as it is known: day, month or only the year.
    static func day(_ info: RecordingInfo) -> String {
        guard let year = info.year, let date = info.date() else { return "" }
        guard info.month != nil else { return String(year) }
        var style = Date.FormatStyle(locale: .app).year().month(.wide)
        // For February 31, only the month counts.
        if let day = info.day, Calendar(identifier: .gregorian).component(.day, from: date) == day { style = style.day() }
        return date.formatted(style)
    }

    private func sendTapes() {
        let tapes = tapes()
        guard isReady, tapes != lastTapes else { return }
        lastTapes = tapes
        files.update(library.recordings)
        send("tapes", ["tapes": tapes])
    }

    /// Takes the tape from the shelf, inserts it and plays it.
    func open(_ recording: Recording, isNew: Bool) {
        guard isReady else {
            waiting = (recording, isNew)
            return
        }
        waiting = nil
        lastTapes = tapes()
        files.update(library.recordings)
        send("open", ["id": recording.url.lastPathComponent, "fresh": isNew, "tapes": lastTapes])
    }

    /// The television has shown the film up to here.
    func watched(_ recording: Recording, until time: Double) {
        send("watched", ["id": recording.url.lastPathComponent, "position": time])
    }

    private func start() {
        refresh()
        files.update(library.recordings)
        lastTapes = tapes()
        lacksFolder = !hasFolder
        model?.isDesigning = false
        var state: Any = NSNull()
        if let folder = model?.folder, let saved = ArchiveStore(folder: folder).shelves(),
           let object = try? JSONSerialization.jsonObject(with: saved) { state = object }
        isReady = true
        send("setup", [
            "language": Bundle.main.preferredLocalizations.first ?? "en",
            "settings": [
                "curve": defaults.object(forKey: "shelfCurve") as? Int ?? 45,
                "auto": defaults.object(forKey: "shelfAutoFullScreen") as? Bool ?? true,
                "muted": defaults.bool(forKey: "shelfMuted"),
            ],
            "state": state, "tapes": lastTapes, "top": top,
        ])
    }

    // MARK: Messages from the page

    private func received(_ type: String, _ values: [String: Any]) {
        switch type {
        case "ready": start()
        case "shown":
            isShown = true
            page.map { _ = $0.window?.makeFirstResponder($0) }
            if let (recording, isNew) = waiting { open(recording, isNew: isNew) }
        case "back": model?.showsShelves = false
        case "choose": model?.chooseVideos()
        case "tv":
            guard let recording = recording(values) else { return }
            model?.watch([recording], from: values["position"] as? Double ?? 0)
        case "edit":
            guard let recording = recording(values) else { return }
            library.search = ""
            library.selection = recording.url
            model?.page = .library
            model?.showsShelves = false
        case "save":
            guard !lacksFolder, hasFolder, let folder = model?.folder, let state = values["state"], JSONSerialization.isValidJSONObject(state) else { return }
            save { try ArchiveStore(folder: folder).saveShelves(JSONSerialization.data(withJSONObject: state, options: .sortedKeys)) }
        case "design":
            guard let recording = recording(values) else { return }
            save {
                try store(recording).setDesign((values["design"] as? String).map { Data($0.utf8) }, for: recording.url)
                library.onDetailsChange(recording.url)
            }
        case "settings":
            guard let settings = values["settings"] as? [String: Any] else { return }
            if let curve = settings["curve"] as? Int { defaults.set(curve, forKey: "shelfCurve") }
            if let auto = settings["auto"] as? Bool { defaults.set(auto, forKey: "shelfAutoFullScreen") }
            if let muted = settings["muted"] as? Bool { defaults.set(muted, forKey: "shelfMuted") }
        case "fullscreen": setFullScreen(values["on"] as? Bool ?? false)
        case "designing": model?.isDesigning = values["on"] as? Bool ?? false
        case "playing": stayAwake(values["on"] as? Bool ?? false)
        default: break
        }
    }

    private func recording(_ values: [String: Any]) -> Recording? {
        library.recordings.first { $0.url.lastPathComponent == values["id"] as? String }
    }

    private var hasReportedFailure = false
    private func save(_ action: () throws -> Void) {
        do { try action() } catch {
            // The shelves are saved after every move, but one message is enough.
            guard !hasReportedFailure else { return }
            hasReportedFailure = true
            model?.notice = AppModel.Notice(
                title: String(localized: "The library could not be saved"), text: error.localizedDescription)
        }
    }

    private func stayAwake(_ on: Bool) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = on ? ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Playing a tape") : nil
    }

    // MARK: Window

    func moved(to window: NSWindow) {
        self.window = window
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
    }

    /// Space that the buttons of the window need above those of the page.
    private var top: Int {
        guard let window, !window.styleMask.contains(.fullScreen) else { return 14 }
        return Int(max(28, window.frame.height - window.contentLayoutRect.height)) + 6
    }

    /// The window goes back to its size afterwards, unless it had been in full screen before.
    private func setFullScreen(_ on: Bool) {
        wantsFullScreen = on
        guard let window, transitionEnd.map({ $0 < Date() }) ?? true else { return }
        let isFull = window.styleMask.contains(.fullScreen)
        if on, !isFull {
            ownsFullScreen = true
        } else if !on, isFull, ownsFullScreen {
            ownsFullScreen = false
        } else { return }
        // In case the change fails, the next one may start anyway.
        transitionEnd = Date().addingTimeInterval(4)
        window.toggleFullScreen(nil)
    }

    private func fullScreenChanged(begins: Bool) {
        guard !begins, let window else {
            transitionEnd = Date().addingTimeInterval(4)
            return
        }
        transitionEnd = nil
        let isFull = window.styleMask.contains(.fullScreen)
        if !isFull {
            // Someone may also use the green button or the menu.
            if wantsFullScreen, ownsFullScreen { wantsFullScreen = false }
            ownsFullScreen = false
        }
        send("fullscreen", ["on": isFull, "top": top])
        if isFull, !wantsFullScreen, ownsFullScreen { setFullScreen(false) }
    }
}

extension ShelfModel: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === page, let values = message.body as? [String: Any], let type = values["type"] as? String else { return }
        received(type, values)
    }
}

extension ShelfModel: WKNavigationDelegate, WKUIDelegate {
    /// The page never leaves the app.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == LibraryFiles.scheme ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        isShown = false
        stayAwake(false)
        load()
    }

    /// Pictures for a cover
    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = String(localized: "Choose")
        return panel.runModal() == .OK ? panel.urls : nil
    }
}
