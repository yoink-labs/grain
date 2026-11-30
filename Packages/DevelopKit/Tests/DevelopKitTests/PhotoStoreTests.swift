import CaptureKit
import CryptoKit
import DevelopCore
import Foundation
import Synchronization
import Testing

final class Clock: Sendable {
    private let value: Mutex<Date>
    init(_ date: Date) { value = Mutex(date) }
    var now: Date { value.withLock { $0 } }
    func advance(days: Double) { value.withLock { $0 = $0.addingTimeInterval(days * 86_400) } }
}

func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("store-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func fakeCapture(_ date: Date, bytes: Int = 64) -> CapturedPhoto {
    CapturedPhoto(data: Data((0..<bytes).map { UInt8($0 % 251) }), kind: .bayerRAW, fileExtension: "dng",
                  captureDate: date, lensLabel: "1×", iso: 100)
}

@Suite("Photo store")
struct PhotoStoreTests {
    let start = Date(timeIntervalSince1970: 1_790_000_000)

    @Test("Ingest persists original, recipe and meta; reload finds it")
    func ingestAndReload() async throws {
        let root = tempDir()
        let store = PhotoStore(root: root)
        try await store.load()
        let photo = try await store.ingest(fakeCapture(start), recipe: EditRecipe(look: .punch))
        #expect(FileManager.default.fileExists(atPath: photo.originalURL.path))
        #expect(photo.recipe.grainSeed != 0)

        let reopened = PhotoStore(root: root)
        let all = try await reopened.load()
        #expect(all.count == 1)
        #expect(all.first?.recipe.look == .punch)
        #expect(all.first?.meta.lensLabel == "1×")
    }

    @Test("Edits never touch the original bytes")
    func nonDestructive() async throws {
        let store = PhotoStore(root: tempDir())
        try await store.load()
        let photo = try await store.ingest(fakeCapture(start, bytes: 4096), recipe: EditRecipe(look: .cream))
        let before = SHA256.hash(data: try Data(contentsOf: photo.originalURL))
        var recipe = photo.recipe
        recipe.look = .night
        recipe.adjustments.exposure = 1
        try await store.updateRecipe(photo.id, recipe)
        let after = SHA256.hash(data: try Data(contentsOf: photo.originalURL))
        #expect(before == after)
        #expect(await store.photo(photo.id)?.recipe.look == .night)
    }

    @Test("Trash purges after 30 days, restore works before that")
    func trash() async throws {
        let clock = Clock(start)
        let store = PhotoStore(root: tempDir(), now: { clock.now })
        try await store.load()
        let a = try await store.ingest(fakeCapture(start), recipe: EditRecipe(look: .cream))
        let b = try await store.ingest(fakeCapture(start), recipe: EditRecipe(look: .cream))
        try await store.moveToTrash(a.id)
        try await store.moveToTrash(b.id)
        clock.advance(days: 10)
        try await store.restore(b.id)
        clock.advance(days: 25)
        let result = try await store.runMaintenance(policy: .keepForever)
        #expect(result.purged == 1)
        #expect(await store.photo(a.id) == nil)
        #expect(await store.photo(b.id) != nil)
    }

    @Test("30-day retention trashes old photos, spares favourites and future dates")
    func retention() async throws {
        let clock = Clock(start)
        let store = PhotoStore(root: tempDir(), now: { clock.now })
        try await store.load()
        let old = try await store.ingest(fakeCapture(start.addingTimeInterval(-40 * 86_400)), recipe: EditRecipe(look: .cream))
        let fav = try await store.ingest(fakeCapture(start.addingTimeInterval(-40 * 86_400)), recipe: EditRecipe(look: .cream))
        let recent = try await store.ingest(fakeCapture(start.addingTimeInterval(-5 * 86_400)), recipe: EditRecipe(look: .cream))
        let future = try await store.ingest(fakeCapture(start.addingTimeInterval(400 * 86_400)), recipe: EditRecipe(look: .cream))
        try await store.updateMeta(fav.id) { $0.favorite = true }

        let keep = try await store.runMaintenance(policy: .keepForever)
        #expect(keep.trashed == 0)
        let r = try await store.runMaintenance(policy: .trashAfter30Days)
        #expect(r.trashed == 1)
        #expect(await store.photo(old.id)?.isTrashed == true)
        #expect(await store.photo(fav.id)?.isTrashed == false)
        #expect(await store.photo(recent.id)?.isTrashed == false)
        #expect(await store.photo(future.id)?.isTrashed == false)
    }

    @Test("Interrupted ingest: original kept and repaired, empty folders removed")
    func crashRecovery() async throws {
        let root = tempDir()
        let photos = root.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        // Crash after writing the original, before meta.json.
        let withOriginal = photos.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: withOriginal, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: withOriginal.appendingPathComponent("original.dng"))
        // Crash before anything was written.
        let empty = photos.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

        let store = PhotoStore(root: root)
        #expect(try await store.cleanUpIncomplete() == 2)
        let all = try await store.load()
        #expect(all.count == 1)
        #expect(all.first?.meta.originalFile == "original.dng")
        #expect(!FileManager.default.fileExists(atPath: empty.path))
    }
}

@Suite("Mock capture source")
struct MockCaptureSourceTests {
    @Test("Delivers preview frames and captures into the store")
    func mockEndToEnd() async throws {
        let source = MockCaptureSource(fixtures: Fixtures.iphone.prefix(1).map { $0 }, frameRate: 60)
        try await source.start()
        var iterator = source.previewFrames().makeAsyncIterator()
        let frame = await iterator.next()
        #expect(frame != nil)
        #expect((frame?.image.extent.width ?? 0) > 0)

        let store = PhotoStore(root: tempDir())
        try await store.load()
        for _ in 0..<3 {
            let shot = try await source.capture(CaptureRequest(recipe: EditRecipe(look: .cream)))
            try await store.ingest(shot, recipe: EditRecipe(look: .cream))
        }
        await source.stop()
        #expect(await store.all().count == 3)
    }
}
