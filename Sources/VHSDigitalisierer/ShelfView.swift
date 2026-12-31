import SwiftUI
import WebKit

/// The VHS library fills the whole window. The room, the tapes and their physics are web pages in App/Library.
struct ShelfView: View {
    let shelf: ShelfModel

    var body: some View {
        ShelfPage(shelf: shelf)
            .ignoresSafeArea()
            .frame(minWidth: 800, minHeight: 520)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .navigationTitle("VHS Library")
    }
}

private struct ShelfPage: NSViewRepresentable {
    let shelf: ShelfModel

    func makeNSView(context: Context) -> ShelfWebView { shelf.makePage() }
    func updateNSView(_ view: ShelfWebView, context: Context) {}
    static func dismantleNSView(_ view: ShelfWebView, coordinator: ()) { view.shelf?.close(view) }
}

/// Tells the library about its window, and takes videos that are dropped on it.
final class ShelfWebView: WKWebView {
    weak var shelf: ShelfModel?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { shelf?.moved(to: window) }
    }

    private func videos(_ sender: NSDraggingInfo) -> [URL] {
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (files ?? []).filter(LibraryModel.isVideo)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !videos(sender).isEmpty else { return super.draggingEntered(sender) }
        shelf?.send("drag", ["on": true])
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        videos(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        shelf?.send("drag", ["on": false])
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        videos(sender).isEmpty ? super.prepareForDragOperation(sender) : true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let videos = videos(sender)
        guard !videos.isEmpty else { return super.performDragOperation(sender) }
        shelf?.send("drag", ["on": false])
        shelf?.model?.openVideos(videos)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, videos(sender).isEmpty { super.concludeDragOperation(sender) }
    }
}
