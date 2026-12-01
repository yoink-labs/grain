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
    let settings = AppSettings()
    let camera: CameraModel
    private(set) var photos: [StoredPhoto] = []
    private(set) var trashed: [StoredPhoto] = []
    private(set) var thumbnails: [UUID: UIImage] = [:]
    /// Bottom toast (saved, deleted with undo, errors).
    var toast: ToastMessage?

    init() {
        let root = (try? PhotoStore.defaultRoot()) ?? FileManager.default.temporaryDirectory.appendingPathComponent("Library")
        store = PhotoStore(root: root)
        camera = CameraModel(source: AppModel.makeSource(), settings: settings)
        camera.onCapture = { [weak self] captured, recipe, burstID in
            await self?.ingest(captured, recipe: recipe, burstID: burstID)
        }
    }

    /// Simulator and `-mockCamera` use the mock source; devices use AVFoundation.
    static func makeSource() -> any CaptureSource {
        #if targetEnvironment(simulator)
        return makeMockSource()
        #else
        if LaunchFlags.mockCamera { return makeMockSource() }
        return AVCaptureSource()
        #endif
    }

    /// The mock previews the first fixture. `-mockDark` puts the night street first, so the
    /// Night chip can be checked against a real low-light exposure in the Simulator.
    static func makeMockSource() -> any CaptureSource {
        var fixtures = (Bundle.main.urls(forResourcesWithExtension: "dng", subdirectory: "MockFixtures") ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if LaunchFlags.mockDark,
           let night = fixtures.firstIndex(where: { $0.lastPathComponent.contains("night") }) {
            fixtures.insert(fixtures.remove(at: night), at: 0)
        } else if let lake = fixtures.firstIndex(where: { $0.lastPathComponent.contains("lake") }) {
            fixtures.insert(fixtures.remove(at: lake), at: 0)
        }
        // `-mockDark` keeps the night fixture whatever the orientation.
        return MockCaptureSource(fixtures: fixtures, followsOrientation: !LaunchFlags.mockDark)
    }

    func start() async {
        do {
            try await store.cleanUpIncomplete()
            photos = try await store.load()
            await refreshTrash()
            _ = try await store.runMaintenance(policy: settings.retention)
        } catch {
            print("Library load failed: \(error)")
        }
        for photo in photos.prefix(24) { await loadThumbnail(photo) }
    }

    func ingest(_ captured: CapturedPhoto, recipe: EditRecipe, burstID: UUID?) async {
        do {
            let photo = try await store.ingest(captured, recipe: recipe, burstID: burstID)
            photos.insert(photo, at: 0)
            await loadThumbnail(photo)
            camera.lastThumbnail = thumbnails[photo.id]
            if settings.autoExport { await saveToPhotos(photo, quiet: true) }
        } catch {
            show(ToastMessage(text: "Couldn't save the photo"))
        }
    }

    /// An editor draft: written to disk only, no thumbnail or library update (`updateRecipe`
    /// does both when the editor closes).
    func saveRecipeDraft(_ photo: StoredPhoto, _ recipe: EditRecipe) async {
        do { try await store.updateRecipe(photo.id, recipe) } catch {
            CrashReporting.breadcrumb("editor", "draft save failed: \(type(of: error))")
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
        await refreshTrash()
        show(ToastMessage(text: "Moved to Recently Deleted", actionTitle: "Undo") { [weak self] in
            Task { await self?.restore(photo) }
        })
    }

    func restore(_ photo: StoredPhoto) async {
        try? await store.restore(photo.id)
        await reloadPhotos()
    }

    func deletePermanently(_ photo: StoredPhoto) async {
        try? await store.deletePermanently(photo.id)
        thumbnails[photo.id] = nil
        await refreshTrash()
    }

    func emptyTrash() async {
        for photo in trashed { try? await store.deletePermanently(photo.id); thumbnails[photo.id] = nil }
        await refreshTrash()
    }

    func toggleFavorite(_ photo: StoredPhoto) async {
        try? await store.updateMeta(photo.id) { $0.favorite.toggle() }
        if let i = photos.firstIndex(where: { $0.id == photo.id }) { photos[i].meta.favorite.toggle() }
    }

    func refreshTrash() async { trashed = await store.trashed() }

    private func reloadPhotos() async {
        photos = await store.all()
        await refreshTrash()
        for photo in photos where thumbnails[photo.id] == nil { await loadThumbnail(photo) }
    }

    /// Developed file for sharing, with the export settings (SPEC §8.2).
    func exportFile(_ photo: StoredPhoto) async -> URL? {
        let settings = self.settings.exportSettings
        return await Task.detached(priority: .userInitiated) {
            let source: DevelopSource = photo.meta.kind == .bayerRAW ? .rawFile(photo.originalURL) : .processed(photo.originalURL)
            guard let data = try? Developer.shared.export(source, recipe: photo.recipe, settings: settings) else { return nil }
            let stamp = photo.meta.captureDate.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
                .replacingOccurrences(of: ":", with: "")
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(AppBrand.displayName) \(stamp).\(settings.format.fileExtension)")
            try? data.write(to: url, options: .atomic)
            return url
        }.value
    }

    /// Saves the developed photo (and optionally the RAW) to Photos.
    func saveToPhotos(_ photo: StoredPhoto, quiet: Bool = false) async {
        guard let url = await exportFile(photo) else {
            show(ToastMessage(text: "Couldn't develop this photo")); return
        }
        do {
            try await PhotoExporter.save(developed: url, raw: settings.saveRawWithExport && photo.meta.kind == .bayerRAW ? photo.originalURL : nil)
            try? await store.updateMeta(photo.id) { $0.exportedToPhotos = true }
            if let i = photos.firstIndex(where: { $0.id == photo.id }) { photos[i].meta.exportedToPhotos = true }
            if !quiet { show(ToastMessage(text: "Saved to Photos")) }
        } catch PhotoExporter.Failure.denied {
            show(ToastMessage(text: "Allow \(AppBrand.displayName) to add photos in Settings", actionTitle: "Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            })
        } catch {
            show(ToastMessage(text: "Couldn't save to Photos"))
        }
        try? FileManager.default.removeItem(at: url)
    }

    /// Imports RAW files picked from Files (SPEC §8.4).
    func importFiles(_ urls: [URL]) async {
        var imported = 0, rejected = 0
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            // Only accept files Core Image can actually decode as RAW.
            guard (try? Developer.shared.develop(.rawFile(url), recipe: EditRecipe(look: .neutral), options: .screen(64))) != nil else {
                rejected += 1; continue
            }
            if let photo = try? await store.importFile(url, recipe: EditRecipe(look: camera.look, grainSeed: .random(in: 0...UInt32.max))) {
                photos.insert(photo, at: 0)
                imported += 1
                await loadThumbnail(photo)
            }
        }
        photos.sort { $0.meta.captureDate > $1.meta.captureDate }
        if rejected > 0 {
            show(ToastMessage(text: imported == 0 ? "This RAW format isn't supported" : "Imported \(imported). \(rejected) not supported"))
        } else if imported > 0 {
            show(ToastMessage(text: imported == 1 ? "Imported 1 photo" : "Imported \(imported) photos"))
        }
    }

    private var toastTask: Task<Void, Never>?
    func show(_ message: ToastMessage) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(message.actionTitle == nil ? 2.2 : 4))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    struct StorageUse { var libraryBytes: Int64; var freeBytes: Int64; var trashCount: Int }

    /// Library size, free space and Trash count for Settings.
    func storageUse() async -> StorageUse {
        let root = store.root
        let trashCount = await store.trashed().count
        let bytes = await Task.detached(priority: .utility) { Self.folderSize(root) }.value
        let free = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        return StorageUse(libraryBytes: bytes, freeBytes: free, trashCount: trashCount)
    }

    nonisolated static func folderSize(_ root: URL) -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return 0 }
        while let url = e.nextObject() as? URL {
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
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

struct ToastMessage: Identifiable {
    let id = UUID()
    var text: String
    var actionTitle: String?
    var action: (() -> Void)?
}
