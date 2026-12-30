import SwiftUI
import VHSKern

enum SetupStep: Int, CaseIterable, Identifiable {
    case access, grabber, picture, sound

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .access: "Permission"
        case .grabber: "Video grabber"
        case .picture: "Picture"
        case .sound: "Sound"
        }
    }
}

/// Remembers for the setup whether a real picture and real sound have arrived.
/// Scenes can be dark or silent for a moment, so what has been seen once counts.
struct SignalCheck: Equatable {
    private var pictureTicks = 0
    private var soundTicks = 0

    var hasPicture: Bool { pictureTicks >= 10 }
    var hasSound: Bool { soundTicks >= 5 }

    /// Called ten times a second.
    mutating func update(_ status: CaptureEngine.Status) {
        // Grabbers without a signal often deliver a blue or black picture.
        if !hasPicture, status.hasPicture, !status.isPicturePlain { pictureTicks += 1 }
        if !hasSound, let level = status.audioLevels.max(), level > SignalMonitor.silenceThreshold { soundTicks += 1 }
    }
}

/// Walks through permission, grabber, picture and sound, checks each one and helps when something is missing.
struct SetupView: View {
    @ObservedObject var model: AppModel
    /// nil shows the summary at the end.
    @State private var step: SetupStep? = .access

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                overview.frame(width: 200).padding(24)
                Divider()
                VStack(alignment: .leading, spacing: 14) { content }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(24)
            }
            Divider()
            buttons.padding(16)
        }
        .frame(width: 780, height: 560)
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.text), dismissButton: .default(Text("OK")))
        }
        .onAppear { step = SetupStep.allCases.first { !model.isSetUp($0) } }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set Up Tapeglow").font(.title2.bold())
            ForEach(SetupStep.allCases) { item in
                Button { step = item } label: {
                    HStack(spacing: 8) {
                        Image(systemName: model.isSetUp(item) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(model.isSetUp(item) ? Color.green : .secondary)
                        Text(item.title).fontWeight(item == step ? .semibold : .regular)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(model.isSetUp(item) ? Text("Done") : Text("Open"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .access: access
        case .grabber: grabber
        case .picture: picture
        case .sound: sound
        case nil: summary
        }
    }

    @ViewBuilder private var access: some View {
        heading("Allow camera and microphone", "macOS treats a video grabber like a camera with a microphone. Tapeglow only uses it to record your tapes. Your recordings stay on your Mac.")
        switch model.access {
        case .granted: success("Access is allowed.")
        case .unknown:
            Button("Allow Access") { Task { await model.requestAccess() } }.controlSize(.large)
        case .denied:
            problem("Access is not allowed yet.")
            tips(["Open both pages below and turn on Tapeglow.", "Then quit Tapeglow and open it again."])
            HStack {
                Button("Open Camera Settings") { Privacy.open("Privacy_Camera") }
                Button("Open Microphone Settings") { Privacy.open("Privacy_Microphone") }
            }
        }
    }

    @ViewBuilder private var grabber: some View {
        heading("Connect the grabber", "The grabber is the small USB device that turns the signal of your VCR into a video.")
        if let device = model.selectedVideo {
            success("Found: \(device.name)")
            if model.videoDevices.count > 1 { videoPicker }
        } else {
            problem("No grabber found yet. This page updates by itself.")
            tips([
                "Plug the grabber directly into your Mac, not into a hub.",
                "Your Mac only has USB-C ports? Then a grabber with a wide USB plug needs an adapter.",
                "Unplug it, wait a few seconds and plug it in again.",
                "The grabber has to work on a Mac without its own driver. The description then says “UVC” or “driver-free”.",
            ])
        }
    }

    @ViewBuilder private var picture: some View {
        heading("Check the picture", "Put a tape in the VCR and press Play. You should see the film here.")
        PreviewView(session: model.engine.session)
            .aspectRatio(4 / 3, contentMode: .fit)
            .frame(height: 190)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        if model.signal.hasPicture {
            success("The picture arrives.")
        } else {
            problem(model.status.hasPicture ? "The grabber works, but only a black or blue picture arrives." : "No picture yet.")
            tips([
                "Is the tape playing? Some VCRs need a moment before the picture appears.",
                "The yellow cable belongs in the video output of the VCR, marked “Video Out”.",
                "With a SCART adapter, set its small switch to “OUT”.",
            ])
        }
        Picker("TV standard", selection: $model.standard) {
            ForEach(TapeStandard.allCases) { Text($0.label).tag($0) }
        }
        .fixedSize()
    }

    @ViewBuilder private var sound: some View {
        heading("Check the sound", "Let the tape play a scene in which someone speaks or music plays. The bars should move.")
        LevelMeter(levels: model.status.audioLevels).frame(width: 300, height: 20)
        Picker("Sound", selection: $model.audioID) {
            Text("Without sound").tag(String?.none)
            ForEach(model.audioDevices) { Text($0.name).tag(String?.some($0.id)) }
        }
        .fixedSize()
        if model.isSetUp(.sound) {
            success("The sound arrives.")
        } else if model.audioID == nil {
            problem("No sound input is selected. Choose the one that belongs to the grabber.")
        } else if !model.soundComesFromGrabber {
            problem("This is not the sound of the grabber. Choose the input with a similar name to the grabber.")
        } else {
            problem("No sound yet.")
            tips([
                "The red and white cables belong in the audio output of the VCR, marked “Audio Out”.",
                "The VCR has only one audio output? Then the white cable is enough.",
                "Try another place on the tape. Some old films have no sound.",
            ])
        }
    }

    @ViewBuilder private var summary: some View {
        if SetupStep.allCases.allSatisfy(model.isSetUp) {
            heading("Everything is ready", "Rewind the tape, enter a title and start your first recording. A short trial of a few minutes is a good start.")
        } else {
            heading("Not everything is ready yet", "You can look around in the meantime. To continue later, choose “Set Up Tapeglow” in the Help menu.")
        }
        LabeledContent("Save to") { Button(model.folder.lastPathComponent, action: model.chooseFolder) }.fixedSize()
    }

    private var videoPicker: some View {
        Picker("Picture", selection: $model.videoID) {
            ForEach(model.videoDevices) { Text($0.name).tag(String?.some($0.id)) }
        }
        .fixedSize()
    }

    private var buttons: some View {
        HStack {
            if step != nil { Button("Later") { model.showsSetup = false }.keyboardShortcut(.cancelAction) }
            Spacer()
            if step != .access {
                Button("Back") { step = step.flatMap { SetupStep(rawValue: $0.rawValue - 1) } ?? .sound }
            }
            if let step {
                Button(model.isSetUp(step) ? "Continue" : "Skip") { self.step = SetupStep(rawValue: step.rawValue + 1) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Done") { model.showsSetup = false }.keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    // MARK: Building blocks

    private func heading(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title3.bold())
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func success(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    }

    private func problem(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
    }

    private func tips(_ texts: [LocalizedStringKey]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "•").accessibilityHidden(true)
                    Text(text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

enum Privacy {
    /// Opens a page of System Settings under Privacy & Security.
    @MainActor static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
