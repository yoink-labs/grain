import CoreImage
import DevelopCore
@testable import DevelopKit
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

@Suite("Shaped cube in Core Image")
struct ShapedCubeTests {
    /// The Core Image shaper (cube root + `CIColorCurves`) must land exactly on the cube
    /// lattice the engine was baked on; otherwise every develop is subtly off-grid.
    @Test("Lattice colours render to the engine's values")
    func latticeMatchesEngine() throws {
        let dev = Developer.shared
        let params = LookRegistry.latest(.night).parameters
        let n = 33
        let cube = dev.cube(for: params, size: n)
        let engine = LookEngine(params)
        // Grid indices around skin and shadow levels, plus a highlight.
        let points: [(Int, Int, Int)] = [(10, 9, 8), (14, 12, 11), (20, 20, 20), (25, 18, 12), (30, 29, 31)]
        var pixels: [Float] = []
        for (r, g, b) in points {
            for i in [r, g, b] { pixels.append(Float(Shaper.decode(Double(i) / Double(n - 1)))) }
            pixels.append(1)
        }
        let input = CIImage(bitmapData: pixels.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: points.count * 16,
                            size: CGSize(width: points.count, height: 1), format: .RGBAf, colorSpace: Developer.workingSpace)
        let output = dev.applyCube(input, cube: cube, shaped: true)
        var out = [Float](repeating: 0, count: points.count * 4)
        dev.context.render(output, toBitmap: &out, rowBytes: points.count * 16, bounds: CGRect(x: 0, y: 0, width: points.count, height: 1),
                           format: .RGBAf, colorSpace: Developer.workingSpace)
        for (k, (r, g, b)) in points.enumerated() {
            let scene = RGB(Shaper.decode(Double(r) / Double(n - 1)), Shaper.decode(Double(g) / Double(n - 1)), Shaper.decode(Double(b) / Double(n - 1)))
            let want = engine.apply(scene)
            for c in 0..<3 {
                #expect(abs(Double(out[k * 4 + c]) - want[c]) < 0.004, "point \(k) channel \(c): \(out[k * 4 + c]) vs \(want[c])")
            }
        }
    }
}
