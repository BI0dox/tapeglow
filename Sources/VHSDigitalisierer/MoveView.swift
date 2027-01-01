import SwiftUI
import VHSKern

/// Asks once whether the recordings should move from “Movies” to a folder of their own.
struct MoveView: View {
    struct Videos: Identifiable {
        let list: [Recording]
        var id: Int { list.count }
    }

    @ObservedObject var model: AppModel
    let videos: [Recording]
    /// Videos that stay, because they have nothing to do with Tapeglow.
    @State private var left: Set<URL> = []

    private var place: String { videos.first?.url.deletingLastPathComponent().displayName ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("A folder of its own for your recordings").font(.title3.bold())
            Text("Until now, Tapeglow saved everything loose in “\(place)”. From now on, there is a folder “Tapeglow” in it. These videos move there together with their details, covers and shelves. Nothing is changed or deleted.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(videos) { video in
                Toggle(isOn: Binding { !left.contains(video.url) } set: { isOn in
                    if isOn { left.remove(video.url) } else { left.insert(video.url) }
                }) {
                    Text(video.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                .toggleStyle(.checkbox)
            }
            .listStyle(.bordered)
            .frame(height: min(260, CGFloat(videos.count) * 28 + 20))
            Text("Videos without a check mark stay where they are and no longer appear in Tapeglow.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Leave Everything as It Is", action: model.keepFolder)
                Spacer()
                Button("Move Videos") { model.moveToHome(videos.filter { !left.contains($0.url) }) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(left.count == videos.count)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 520)
        .interactiveDismissDisabled()
    }
}
