import CaptureKit
import DevelopCore
import DevelopKit
import Foundation
import Observation
import UIKit

/// App-wide state: the capture source, the photo library and the camera.
@MainActor @Observable
final class AppModel {
    let store: PhotoStore
    let camera: CameraModel
    private(set) var photos: [StoredPhoto] = []
    private(set) var thumbnails: [UUID: UIImage] = [:]

    init() {
        let root = (try? PhotoStore.defaultRoot()) ?? FileManager.default.temporaryDirectory.appendingPathComponent("Library")
        store = PhotoStore(root: root)
        camera = CameraModel(source: AppModel.makeSource())
        camera.onCapture = { [weak self] captured, recipe, burstID in
            await self?.ingest(captured, recipe: recipe, burstID: burstID)
        }
    }

    /// Simulator and `-mockCamera` use the mock source; devices use AVFoundation (M2).
    static func makeSource() -> any CaptureSource {
        let fixtures = (Bundle.main.urls(forResourcesWithExtension: "dng", subdirectory: "MockFixtures") ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return MockCaptureSource(fixtures: fixtures)
    }

    func start() async {
        do {
            try await store.cleanUpIncomplete()
            photos = try await store.load()
            try await store.runMaintenance(policy: .keepForever)
        } catch {
            print("Library load failed: \(error)")
        }
        await camera.start()
        for photo in photos.prefix(24) { await loadThumbnail(photo) }
    }

    func ingest(_ captured: CapturedPhoto, recipe: EditRecipe, burstID: UUID?) async {
        do {
            let photo = try await store.ingest(captured, recipe: recipe, burstID: burstID)
            photos.insert(photo, at: 0)
            await loadThumbnail(photo)
            camera.lastThumbnail = thumbnails[photo.id]
        } catch {
            camera.message = "Couldn't save the photo"
        }
    }

    func updateRecipe(_ photo: StoredPhoto, _ recipe: EditRecipe) async {
        try? await store.updateRecipe(photo.id, recipe)
        if let i = photos.firstIndex(where: { $0.id == photo.id }) { photos[i].recipe = recipe }
        await loadThumbnail(photos.first { $0.id == photo.id } ?? photo)
    }

    func delete(_ photo: StoredPhoto) async {
        try? await store.moveToTrash(photo.id)
        photos.removeAll { $0.id == photo.id }
        thumbnails[photo.id] = nil
    }

    func loadThumbnail(_ photo: StoredPhoto, maxDimension: Int = 480) async {
        if let image = await Renderer.render(photo, maxDimension: maxDimension) {
            thumbnails[photo.id] = image
        }
    }
}

/// Off-main rendering of stored photos.
enum Renderer {
    static func render(_ photo: StoredPhoto, maxDimension: Int, draft: Bool = false) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let source: DevelopSource = photo.meta.kind == .bayerRAW ? .rawFile(photo.originalURL) : .processed(photo.originalURL)
            var options = DevelopOptions.screen(maxDimension)
            options.draft = draft
            guard let (image, _) = try? Developer.shared.develop(source, recipe: photo.recipe, options: options),
                  let cg = try? Developer.shared.cgImage(image) else { return nil }
            return UIImage(cgImage: cg)
        }.value
    }
}
