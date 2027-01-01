import SwiftUI

@main
struct VHSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window(Text(verbatim: "Tapeglow"), id: "main") {
            ContentView(model: delegate.model)
                .task { await clearFirstFocus() }
                .task {
                    // macOS puts the cursor into the title field, selects its text and scrolls the settings.
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #if DEBUG
                    if let demo = Demo.current { return await demo.showOff(delegate.model) }
                    #endif
                    await delegate.model.start()
                }
        }
        .defaultSize(width: 1240, height: 780)
        .commands {
            SidebarCommands()
            CommandGroup(after: .sidebar) { ShelvesCommand(model: delegate.model) }
            CommandGroup(after: .newItem) { AddVideosCommand(model: delegate.model, library: delegate.model.library) }
            CommandGroup(after: .appInfo) { UpdateCommand(updater: delegate.updater) }
            CommandMenu("Recording") { RecordingCommands(model: delegate.model) }
            CommandGroup(replacing: .help) { SetupCommand(model: delegate.model) }
        }
        Settings { LanguageSettings(updater: delegate.updater) }
    }

    /// macOS puts the cursor into the first text field and selects its text, so a stray key would
    /// overwrite the title.
    private func clearFirstFocus() async {
        for _ in 0..<20 where !(NSApp.keyWindow?.firstResponder is NSText) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
}

struct AddVideosCommand: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryModel

    var body: some View {
        Button("Add Videos …", action: model.chooseVideos)
            .disabled(!model.canAddVideos)
            .keyboardShortcut("o", modifiers: .command)
    }
}

struct ShelvesCommand: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button(model.showsShelves ? "Editor and Recorder" : "VHS Library") {
            if model.showsShelves { model.showsShelves = false } else { model.openShelves() }
        }
        .disabled(model.isDesigning || !model.showsShelves && !model.canShowShelves)
        .keyboardShortcut("l", modifiers: .command)
        Divider()
    }
}

struct SetupCommand: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button("Set Up Tapeglow", action: model.openSetup).disabled(model.status.isRecording || model.isDesigning)
    }
}

/// The same commands as in the control bar, so that they can also be reached by menu and keyboard.
struct RecordingCommands: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button(model.status.isRecording ? "Stop Recording" : "Start Recording") {
            model.showsShelves = false
            model.page = .capture
            model.toggleRecording()
        }
            .disabled(!model.status.isRecording && !model.canRecord || model.isDesigning)
            .keyboardShortcut("r", modifiers: .command)
        Divider()
        Button("View Last Recording", action: model.showLastRecording)
            .disabled(model.lastRecording == nil || model.status.isRecording || model.isDesigning)
        Toggle("Show Recording Settings", isOn: $model.showsSettings)
            .disabled(model.page != .capture || model.showsShelves)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if DEBUG
    let model = Demo.makeModel()
    #else
    let model = AppModel()
    #endif

    private(set) lazy var updater = Updater { [model] in model.status.isRecording || model.library.isBusy || model.library.speech.isBusy || model.backup.isBusy || model.tv != nil }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.openVideos(urls.filter(\.isFileURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Demo.current != nil { return }
        #endif
        updater.start()
    }

    /// Closing the window quits the app, except during a recording, which then continues.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !model.status.isRecording
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.status.isRecording else {
            guard model.library.isWriting else { return askAboutCover() ? stopBackup(sender) : .terminateCancel }
            let alert = NSAlert()
            alert.messageText = String(localized: "A copy is still being created")
            alert.informativeText = String(localized: "If you quit now, it will be discarded. The original is kept.")
            alert.addButton(withTitle: String(localized: "Keep Creating"))
            alert.addButton(withTitle: String(localized: "Discard and Quit"))
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            // The copy may have finished while the question was showing.
            guard model.library.isWriting else { return stopBackup(sender) }
            model.library.cancelThen { sender.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Still recording")
        alert.informativeText = String(localized: "If you quit now, the recording will be saved up to this point.")
        alert.addButton(withTitle: String(localized: "Keep Recording"))
        alert.addButton(withTitle: String(localized: "Save and Quit"))
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        guard model.status.isRecording else { return stopBackup(sender) }
        model.finishThen { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    /// Whether the app may quit although a cover is not finished.
    private func askAboutCover() -> Bool {
        guard model.isDesigning else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "The cover isn’t finished yet")
        alert.informativeText = String(localized: "If you quit now, your changes to the cover will be lost.")
        alert.addButton(withTitle: String(localized: "Keep Designing"))
        alert.addButton(withTitle: String(localized: "Discard and Quit"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// No question needed: a backup copy starts over by itself with the next launch.
    private func stopBackup(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.backup.isBusy else { return .terminateNow }
        model.backup.cancelThen { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
