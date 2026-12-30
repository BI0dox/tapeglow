import Foundation
import Photos

enum PhotosLibrary {
    enum Failure: LocalizedError {
        case denied

        var errorDescription: String? {
            String(localized: "The app isn’t allowed to add anything to Photos. Allow it in System Settings under Privacy & Security → Photos.")
        }
    }

    /// Kopiert das Video in Apple Fotos und ordnet es unter dem Aufnahmedatum ein.
    static func add(_ url: URL, date: Date?) async throws {
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else { throw Failure.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            if let date { request?.creationDate = date }
        }
    }
}
