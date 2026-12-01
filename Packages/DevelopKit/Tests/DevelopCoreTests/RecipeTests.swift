import CryptoKit
import Foundation
import Testing
@testable import DevelopCore

@Suite("Recipes and look versions")
struct RecipeTests {
    @Test("Recipe JSON round-trips")
    func roundTrip() throws {
        var adj = Adjustments()
        adj.exposure = 0.3; adj.warmth = -0.2; adj.grainSize = .coarse
        let recipe = EditRecipe(look: .punch, adjustments: adj, crop: CropRect(x: 0.1, y: 0, width: 0.8, height: 1),
                                grainSeed: 42, sharpen: .high)
        let decoded = try EditRecipe.decode(recipe.encoded())
        #expect(decoded == recipe)
        #expect(decoded.lookVersion == LookRegistry.latest(.punch).version)
    }

    @Test("Zero adjustments leave the look untouched")
    func zeroAdjustments() {
        for def in LookRegistry.all {
            #expect(Adjustments.zero.applied(to: def.parameters) == def.parameters)
        }
    }

    @Test("Unknown look version falls back to latest")
    func unknownVersion() {
        #expect(LookRegistry.resolve(.cream, version: 999).version == LookRegistry.latest(.cream).version)
    }

    @Test("Every look id has a published version")
    func everyLookPublished() {
        for id in LookID.allCases { _ = LookRegistry.latest(id) }
    }

    /// Published look versions are frozen. If this fails you edited a shipped look:
    /// revert it and add a new version instead (old photos must not change).
    /// Only update a pin for a version that has never shipped.
    @Test("Published looks are frozen")
    func frozen() throws {
        let pins: [String: String] = Self.pins
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for def in LookRegistry.all where LookRegistry.shipped.contains(def.key) {
            let digest = SHA256.hash(data: try encoder.encode(def.parameters))
            let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
            #expect(pins[def.key] == hex, "\(def.key) parameters hash \(hex)")
        }
    }

    /// key → first 8 bytes of SHA-256 of the sorted-keys JSON of the parameters.
    static let pins: [String: String] = [
        "neutral@1": "70968ce634cb6dbb",
        "cream@1": "fb88eda046bd3454",
        "punch@1": "2cd4196e14779ea9",
        "night@1": "1a6a605986300582",
    ]
}
