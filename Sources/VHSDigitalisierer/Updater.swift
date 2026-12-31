import AppKit
import Combine
import Sparkle
import SwiftUI

/// Looks for new versions on GitHub and installs them with Sparkle.
/// Sparkle only accepts files signed with the private key that belongs to `SUPublicEDKey` in Info.plist.
@MainActor
final class Updater: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published private(set) var canCheck = false
    /// Says whether a recording or a copy is running that a restart would cut off.
    private let isBusy: () -> Bool
    private var controller: SPUStandardUpdaterController?

    /// Without a public key there is nothing to check updates against, so the feature stays off.
    init(enabled: Bool = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil, isBusy: @escaping () -> Bool) {
        self.isBusy = isBusy
        super.init()
        guard enabled else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        self.controller = controller
    }

    var isAvailable: Bool { controller != nil }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    /// Also looks right away, however recent the last check was. After that Sparkle keeps to `SUScheduledCheckInterval`.
    func start() {
        controller?.startUpdater()
        if checksAutomatically { controller?.updater.checkForUpdatesInBackground() }
    }

    func check() { controller?.checkForUpdates(nil) }

    /// Keeps update windows away while a tape is being recorded. Sparkle tries again after the usual interval.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard isBusy() else { return }
        throw NSError(domain: "Tapeglow", code: 1, userInfo: [
            NSLocalizedDescriptionKey: String(localized: "Tapeglow is still busy"),
            NSLocalizedRecoverySuggestionErrorKey:
                String(localized: "Check for updates again once the recording or copy is finished."),
        ])
    }
}

struct UpdateCommand: View {
    @ObservedObject var updater: Updater

    var body: some View {
        if updater.isAvailable {
            Button("Check for Updates …", action: updater.check).disabled(!updater.canCheck)
        }
    }
}

struct UpdateSettings: View {
    @ObservedObject var updater: Updater

    var body: some View {
        if updater.isAvailable {
            Section {
                Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
                Button("Check Now", action: updater.check).disabled(!updater.canCheck)
            } footer: {
                Text("Tapeglow asks GitHub for a new version at every start and every three hours. Nothing about you or your recordings is sent.")
                    .sectionFooter()
            }
        }
    }
}
