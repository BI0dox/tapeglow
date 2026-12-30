import SwiftUI

@main
struct VHSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("VHS Digitalisierer", id: "main") {
            ContentView(model: delegate.model)
                .task { await delegate.model.start() }
        }
        .defaultSize(width: 1080, height: 720)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Fenster zu heißt App zu, außer während einer Aufnahme: Die läuft dann weiter.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !model.status.isRecording
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.status.isRecording else {
            guard model.library.isExporting else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = "Eine Kopie wird noch erstellt"
            alert.informativeText = "Beim Beenden wird sie verworfen. Das Original bleibt erhalten."
            alert.addButton(withTitle: "Weiter erstellen")
            alert.addButton(withTitle: "Verwerfen und beenden")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            // Während der Frage kann die Kopie fertig geworden sein.
            guard model.library.isExporting else { return .terminateNow }
            model.library.cancelThen { sender.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
        let alert = NSAlert()
        alert.messageText = "Die Aufnahme läuft noch"
        alert.informativeText = "Beim Beenden wird sie bis zu dieser Stelle gespeichert."
        alert.addButton(withTitle: "Weiter aufnehmen")
        alert.addButton(withTitle: "Speichern und beenden")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        guard model.status.isRecording else { return .terminateNow }
        model.finishThen { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
