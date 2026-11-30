import CoreImage
import DevelopCore
import DevelopKit
import Foundation
import Testing

/// Fixture RAWs fetched by scripts/fetch-fixtures.sh (gitignored). Tests that need them
/// are skipped when the folder is empty, so `swift test` stays green on a fresh clone.
enum Fixtures {
    static let dir: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/raw")

    static var all: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "dng" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static var iphone: [URL] { all.filter { $0.lastPathComponent.hasPrefix("apple-") } }
    static var available: Bool { !all.isEmpty }
    static func url(_ name: String) -> URL? { all.first { $0.lastPathComponent == name } }
}

@Suite("Develop pipeline", .enabled(if: Fixtures.available, "run scripts/fetch-fixtures.sh"))
struct DevelopTests {
    let developer = Developer.shared

    @Test("Every look develops an iPhone RAW at screen size")
    func developsAllLooks() throws {
        let file = try #require(Fixtures.iphone.first)
        for look in LookID.allCases {
            let (img, info) = try developer.develop(.rawFile(file), recipe: EditRecipe(look: look), options: .screen(512))
            #expect(info.isRAW)
            #expect(max(img.extent.width, img.extent.height) <= 513)
            let stats = try developer.stats(img)
            #expect(stats.meanLuma > 0.05 && stats.meanLuma < 0.95, "\(look) mean luma \(stats.meanLuma)")
        }
    }

    @Test("Export encodes HEIF and JPEG at the requested size")
    func export() throws {
        let file = try #require(Fixtures.iphone.first)
        for format in ExportFormat.allCases {
            let data = try developer.export(.rawFile(file), recipe: EditRecipe(look: .cream),
                                            settings: ExportSettings(format: format, quality: 0.8, maxDimension: 1024))
            let img = try #require(CIImage(data: data))
            #expect(max(img.extent.width, img.extent.height) == 1024)
        }
    }

    @Test("Recipe crop and rotation change the output geometry")
    func geometry() throws {
        let file = try #require(Fixtures.iphone.first)
        var recipe = EditRecipe(look: .neutral)
        let (plain, _) = try developer.develop(.rawFile(file), recipe: recipe, options: .screen(400))
        recipe.orientation.quarterTurns = 1
        recipe.crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        let (edited, _) = try developer.develop(.rawFile(file), recipe: recipe, options: .screen(400))
        #expect(abs(edited.extent.width - plain.extent.height * 0.5) <= 1)
        #expect(abs(edited.extent.height - plain.extent.width) <= 1)
    }

    @Test("Same seed, same grain; different seed, different grain")
    func grainIsSeeded() throws {
        let file = try #require(Fixtures.iphone.first)
        func render(_ seed: UInt32) throws -> Data {
            let (img, _) = try developer.develop(.rawFile(file), recipe: EditRecipe(look: .night, grainSeed: seed), options: .screen(256))
            return try developer.encode(img, settings: ExportSettings(format: .jpeg, quality: 1))
        }
        #expect(try render(7) == render(7))
        #expect(try render(7) != render(8))
    }
}

@Suite("Edit session", .enabled(if: Fixtures.available, "run scripts/fetch-fixtures.sh"))
struct EditSessionTests {
    @Test("Session render matches a full develop at the same size")
    func sessionMatchesDevelop() throws {
        guard let url = Fixtures.url("apple-iphone12pro-proraw-lake-sky.dng") else { return }
        let dev = Developer.shared
        let recipe = EditRecipe(look: .punch, grainSeed: 7)
        let session = try dev.makeSession(.rawFile(url), recipe: recipe, maxDimension: 512)
        let fast = try dev.stats(dev.render(session, recipe: recipe))
        var opts = DevelopOptions.screen(512); opts.cubeSize = 33
        let (full, _) = try dev.develop(.rawFile(url), recipe: recipe, options: opts)
        let slow = try dev.stats(full)
        #expect(abs(fast.meanLuma - slow.meanLuma) < 0.01)
        #expect(abs(fast.meanLab.z - slow.meanLab.z) < 0.005)
    }
}
