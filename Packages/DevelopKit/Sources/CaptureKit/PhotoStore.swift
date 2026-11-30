import DevelopCore
import Foundation

/// Per-photo metadata stored as `meta.json`.
public struct PhotoMeta: Codable, Hashable, Sendable, Identifiable {
    public enum Source: String, Codable, Sendable { case camera, imported, lockedCapture }

    public var id: UUID
    public var captureDate: Date
    public var originalFile: String          // e.g. "original.dng"
    public var kind: CapturedPhoto.Kind
    public var source: Source
    public var lensLabel: String?
    public var iso: Double?
    public var exposureDuration: Double?
    public var burstID: UUID?
    public var favorite = false
    public var trashedAt: Date?
    public var exportedToPhotos = false

    public init(id: UUID = UUID(), captureDate: Date, originalFile: String, kind: CapturedPhoto.Kind, source: Source,
                lensLabel: String? = nil, iso: Double? = nil, exposureDuration: Double? = nil, burstID: UUID? = nil) {
        self.id = id; self.captureDate = captureDate; self.originalFile = originalFile; self.kind = kind
        self.source = source; self.lensLabel = lensLabel; self.iso = iso; self.exposureDuration = exposureDuration
        self.burstID = burstID
    }
}

public struct StoredPhoto: Hashable, Sendable, Identifiable {
    public var meta: PhotoMeta
    public var recipe: EditRecipe
    public var folder: URL
    public var id: UUID { meta.id }
    public var originalURL: URL { folder.appendingPathComponent(meta.originalFile) }
    public var isTrashed: Bool { meta.trashedAt != nil }

    public init(meta: PhotoMeta, recipe: EditRecipe, folder: URL) {
        self.meta = meta; self.recipe = recipe; self.folder = folder
    }
}

public enum RetentionPolicy: String, Codable, CaseIterable, Sendable {
    /// Keep RAW originals until the user deletes them.
    case keepForever
    /// Move photos older than 30 days to Trash automatically (favourites exempt).
    case trashAfter30Days
}

/// The app's own photo library (ARCHITECTURE §5). Folder per photo; the folder is the
/// source of truth and `index` is rebuilt from `meta.json` files at launch.
///
/// Durability rule: the original is written (atomically) before anything else, and a
/// photo only "exists" once its `meta.json` is written. Folders without `meta.json` are
/// incomplete captures and are removed by `cleanUpIncomplete()`, unless they contain an
/// original, in which case metadata is reconstructed so the shot is never lost.
public actor PhotoStore {
    public static let trashDays = 30
    public static let retentionDays = 30

    public nonisolated let root: URL
    private let now: @Sendable () -> Date
    private var index: [UUID: StoredPhoto] = [:]
    private let fm = FileManager.default

    private var photosDir: URL { root.appendingPathComponent("Photos", isDirectory: true) }

    public init(root: URL, now: @escaping @Sendable () -> Date = Date.init) {
        self.root = root
        self.now = now
    }

    /// Default location: Application Support/Library.
    public static func defaultRoot() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Library", isDirectory: true)
    }

    // MARK: Loading

    /// Builds the index from disk. Call once at launch (after `cleanUpIncomplete`).
    @discardableResult
    public func load() throws -> [StoredPhoto] {
        try fm.createDirectory(at: photosDir, withIntermediateDirectories: true)
        index = [:]
        for folder in try fm.contentsOfDirectory(at: photosDir, includingPropertiesForKeys: nil) {
            guard let photo = try? read(folder) else { continue }
            index[photo.id] = photo
        }
        return all()
    }

    private func read(_ folder: URL) throws -> StoredPhoto {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let meta = try decoder.decode(PhotoMeta.self, from: Data(contentsOf: folder.appendingPathComponent("meta.json")))
        let recipeURL = folder.appendingPathComponent("recipe.json")
        let recipe = (try? EditRecipe.decode(Data(contentsOf: recipeURL))) ?? EditRecipe(look: .cream)
        return StoredPhoto(meta: meta, recipe: recipe, folder: folder)
    }

    /// Library photos (not trashed), newest first.
    public func all() -> [StoredPhoto] {
        index.values.filter { !$0.isTrashed }.sorted { $0.meta.captureDate > $1.meta.captureDate }
    }

    public func trashed() -> [StoredPhoto] {
        index.values.filter(\.isTrashed).sorted { ($0.meta.trashedAt ?? .distantPast) > ($1.meta.trashedAt ?? .distantPast) }
    }

    public func photo(_ id: UUID) -> StoredPhoto? { index[id] }

    // MARK: Ingest

    /// Saves a capture. Returns once the original and metadata are durable on disk.
    @discardableResult
    public func ingest(_ captured: CapturedPhoto, recipe: EditRecipe, source: PhotoMeta.Source = .camera,
                       burstID: UUID? = nil) throws -> StoredPhoto {
        let id = UUID()
        let folder = photosDir.appendingPathComponent(id.uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let originalName = "original.\(captured.fileExtension)"
        // 1. Original first.
        try captured.data.write(to: folder.appendingPathComponent(originalName), options: .atomic)
        // 2. Recipe (seeded grain so every photo's grain is unique but stable).
        var recipe = recipe
        if recipe.grainSeed == 0 { recipe.grainSeed = UInt32.random(in: 1...UInt32.max) }
        try recipe.encoded().write(to: folder.appendingPathComponent("recipe.json"), options: .atomic)
        // 3. Metadata last: its presence marks the photo complete.
        let meta = PhotoMeta(id: id, captureDate: captured.captureDate, originalFile: originalName, kind: captured.kind,
                             source: source, lensLabel: captured.lensLabel, iso: captured.iso,
                             exposureDuration: captured.exposureDuration, burstID: burstID)
        try writeMeta(meta, in: folder)
        let photo = StoredPhoto(meta: meta, recipe: recipe, folder: folder)
        index[id] = photo
        return photo
    }

    /// Imports a RAW file from elsewhere (Files / Photos). The file is copied.
    @discardableResult
    public func importFile(_ url: URL, recipe: EditRecipe, captureDate: Date? = nil) throws -> StoredPhoto {
        let data = try Data(contentsOf: url)
        let captured = CapturedPhoto(data: data, kind: .bayerRAW, fileExtension: url.pathExtension.lowercased(),
                                     captureDate: captureDate ?? now(), lensLabel: "")
        return try ingest(captured, recipe: recipe, source: .imported)
    }

    private func writeMeta(_ meta: PhotoMeta, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
    }

    // MARK: Edits

    public func updateRecipe(_ id: UUID, _ recipe: EditRecipe) throws {
        guard var photo = index[id] else { return }
        try recipe.encoded().write(to: photo.folder.appendingPathComponent("recipe.json"), options: .atomic)
        photo.recipe = recipe
        index[id] = photo
    }

    public func updateMeta(_ id: UUID, _ change: @Sendable (inout PhotoMeta) -> Void) throws {
        guard var photo = index[id] else { return }
        change(&photo.meta)
        try writeMeta(photo.meta, in: photo.folder)
        index[id] = photo
    }

    // MARK: Trash

    public func moveToTrash(_ id: UUID) throws {
        let date = now()
        try updateMeta(id) { $0.trashedAt = date }
    }

    public func restore(_ id: UUID) throws {
        try updateMeta(id) { $0.trashedAt = nil }
    }

    public func deletePermanently(_ id: UUID) throws {
        guard let photo = index[id] else { return }
        try fm.removeItem(at: photo.folder)
        index[id] = nil
    }

    /// Purges trash older than 30 days and applies the retention policy.
    /// Never purges anything dated in the future (clock changes).
    @discardableResult
    public func runMaintenance(policy: RetentionPolicy) throws -> (trashed: Int, purged: Int) {
        let today = now()
        var trashed = 0, purged = 0
        if policy == .trashAfter30Days {
            let cutoff = today.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
            for photo in index.values where !photo.isTrashed && !photo.meta.favorite && photo.meta.captureDate < cutoff {
                try moveToTrash(photo.id)
                trashed += 1
            }
        }
        let trashCutoff = today.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        for photo in index.values {
            guard let at = photo.meta.trashedAt, at < trashCutoff else { continue }
            try deletePermanently(photo.id)
            purged += 1
        }
        return (trashed, purged)
    }

    // MARK: Integrity

    /// Handles folders left by a crash mid-ingest. Returns the number of folders repaired or removed.
    @discardableResult
    public func cleanUpIncomplete() throws -> Int {
        try fm.createDirectory(at: photosDir, withIntermediateDirectories: true)
        var count = 0
        for folder in try fm.contentsOfDirectory(at: photosDir, includingPropertiesForKeys: nil) {
            guard !fm.fileExists(atPath: folder.appendingPathComponent("meta.json").path) else { continue }
            let files = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            if let original = files.first(where: { $0.hasPrefix("original.") }), let id = UUID(uuidString: folder.lastPathComponent) {
                // The shot made it to disk: rebuild minimal metadata so it's never lost.
                let attrs = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(original).path)
                let date = attrs?[.creationDate] as? Date ?? now()
                let ext = (original as NSString).pathExtension.lowercased()
                let meta = PhotoMeta(id: id, captureDate: date, originalFile: original,
                                     kind: ext == "dng" ? .bayerRAW : .processed, source: .camera)
                if !files.contains("recipe.json") {
                    try EditRecipe(look: .cream).encoded().write(to: folder.appendingPathComponent("recipe.json"), options: .atomic)
                }
                try writeMeta(meta, in: folder)
            } else {
                try fm.removeItem(at: folder)
            }
            count += 1
        }
        return count
    }
}
