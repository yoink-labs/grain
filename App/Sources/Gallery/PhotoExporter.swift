import Photos

/// Adds developed photos to the user's library with add-only access (SPEC §8.2).
enum PhotoExporter {
    enum Failure: Error { case denied }

    /// - Parameter raw: optional DNG stored as the alternate (RAW) resource of the same asset.
    static func save(developed: URL, raw: URL?) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: developed, options: nil)
            if let raw {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .alternatePhoto, fileURL: raw, options: options)
            }
        }
    }
}
