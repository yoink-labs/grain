import Foundation

/// The looks Grain ships. All are our own; never name a look after a film stock.
public enum LookID: String, Codable, CaseIterable, Hashable, Sendable {
    case cream, punch, night
    /// Internal no-look develop for Compare and regression baselines. Not user-selectable.
    case neutral

    /// Looks shown in the camera's look strip, in order.
    public static let userFacing: [LookID] = [.cream, .punch, .night]

    public var displayName: String {
        switch self {
        case .cream: "Cream"
        case .punch: "Punch"
        case .night: "Night"
        case .neutral: "Neutral"
        }
    }
}

public struct LookDefinition: Hashable, Sendable {
    public let id: LookID
    public let version: Int
    public let parameters: LookParameters
    public var key: String { "\(id.rawValue)@\(version)" }
}

/// Every published look version. Versions are append-only: once a version ships,
/// its parameters never change (pinned by `LookRegistryTests`), so old photos
/// always develop the same way. To tune a look, add a new version.
public enum LookRegistry {
    public static let all: [LookDefinition] = [
        LookDefinition(id: .neutral, version: 1, parameters: neutral1),
        LookDefinition(id: .cream, version: 1, parameters: cream1),
        LookDefinition(id: .punch, version: 1, parameters: punch1),
        LookDefinition(id: .night, version: 1, parameters: night1),
    ]

    /// Versions that have reached users (TestFlight or App Store). These are frozen:
    /// `RecipeTests` pins their parameter hashes. Add a key here when a build ships.
    /// Until then a version can still be tuned in place.
    public static let shipped: Set<String> = []

    public static func latest(_ id: LookID) -> LookDefinition {
        all.filter { $0.id == id }.max { $0.version < $1.version }!
    }

    /// The exact version a recipe was made with; falls back to latest if unknown (newer file on older app).
    public static func resolve(_ id: LookID, version: Int) -> LookDefinition {
        all.first { $0.id == id && $0.version == version } ?? latest(id)
    }

    // MARK: - Hue landmarks (OKLCh degrees)
    // reds ≈ 25, oranges/skin ≈ 45–70, yellows ≈ 100, greens ≈ 130–145, cyan ≈ 195, blues ≈ 250–265.

    // MARK: - neutral@1

    static let neutral1 = LookParameters(
        exposure: 0,
        whiteBalance: .init(mired: 0, tint: 0),
        tone: .init(mid: 0.46, slope: 0.21, black: 0.0, white: 1.0, toe: 1.6, shoulder: 2.2, huePreservation: 0.4, shoulderStart: 1.0, toeStart: 0.8, shadowSlope: 0.165),
        color: .init(saturation: 0, skinProtection: 0, skinLightness: 0, split: .none, bands: []),
        texture: .init(grainAmount: 0, grainSize: 0.2, halationAmount: 0, halationThreshold: 3),
        detail: .init(sharpen: 0.4, noiseReductionBase: 0.05, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: - cream@1 (default daylight)
    // Warm cream highlights, yellow-green foliage, gently lifted (not milky) blacks, soft
    // saturation, long roll-off, protected skin. Warm but never yellow: whites stay neutral.

    static let cream1 = LookParameters(
        exposure: 0,
        whiteBalance: .init(mired: 7, tint: 0.5),
        tone: .init(mid: 0.465, slope: 0.205, black: 0.022, white: 0.975, toe: 1.7, shoulder: 1.9, huePreservation: 0.45, shoulderStart: 0.8, toeStart: 0.8, shadowSlope: 0.165),
        color: .init(
            saturation: -0.03,
            skinProtection: 0.85,
            skinLightness: 0.012,
            split: .init(shadowHue: 215, shadowAmount: 0.003, highlightHue: 55, highlightAmount: 0.014, balance: -0.25),
            bands: [
                HueBand(hue: 135, width: 45, saturation: -0.02, hueShift: -12),                    // greens → yellow-green
                HueBand(hue: 102, width: 28, saturation: -0.06, hueShift: -3),                     // yellows: softer, toward orange
                HueBand(hue: 255, width: 40, saturation: -0.08),                                   // blues a little quieter
            ]
        ),
        texture: .init(grainAmount: 8, grainPerStop: 5, grainSize: 0.25, halationAmount: 14, halationThreshold: 3.0),
        detail: .init(sharpen: 0.5, noiseReductionBase: 0.05, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: - punch@1 (rich daylight)
    // More mid-tone contrast and colour, deep blues and reds, shadows that fall off
    // gradually instead of crushing; still not phone-HDR.

    static let punch1 = LookParameters(
        exposure: 0,
        whiteBalance: .init(mired: 0, tint: -1.0),
        tone: .init(mid: 0.465, slope: 0.245, black: 0.02, white: 0.975, toe: 1.6, shoulder: 2.0, huePreservation: 0.55, shoulderStart: 0.7, toeStart: 0.9, shadowSlope: 0.175),
        color: .init(
            saturation: 0.10,
            skinProtection: 0.8,
            skinLightness: 0,
            split: .init(shadowHue: 205, shadowAmount: 0.004, highlightHue: 40, highlightAmount: 0.003, balance: 0),
            bands: [
                HueBand(hue: 25, width: 30, saturation: 0.15),                       // reds richer
                HueBand(hue: 55, width: 20, saturation: -0.08),                      // oranges: no sunburn
                HueBand(hue: 255, width: 40, saturation: 0.12, lightness: -0.03),    // blues deeper
                HueBand(hue: 140, width: 45, saturation: 0.06, hueShift: 3),         // greens a touch richer
            ]
        ),
        texture: .init(grainAmount: 4, grainPerStop: 4, grainSize: 0.15, halationAmount: 0, halationThreshold: 3.5),
        detail: .init(sharpen: 0.55, noiseReductionBase: 0.04, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: - night@1 (clean low light)
    // Keeps night as night: deep clean blacks, shadow detail held, lamps roll off and
    // keep their colour. Grain grows with ISO so noise reads as texture.

    static let night1 = LookParameters(
        exposure: -0.1,
        whiteBalance: .init(mired: -6, tint: 0),
        tone: .init(mid: 0.43, slope: 0.2, black: 0.012, white: 0.95, toe: 1.6, shoulder: 1.4, huePreservation: 0.65, shoulderStart: 0.5, toeStart: 0.9, shadowSlope: 0.16),
        color: .init(
            saturation: -0.05,
            skinProtection: 0.75,
            skinLightness: 0,
            split: .init(shadowHue: 205, shadowAmount: 0.006, highlightHue: 45, highlightAmount: 0.008, balance: 0.3),
            bands: []
        ),
        texture: .init(grainAmount: 10, grainPerStop: 4, grainSize: 0.3, halationAmount: 20, halationThreshold: 2.0),
        detail: .init(sharpen: 0.45, noiseReductionBase: 0.25, noiseReductionPerStop: 0.12),
        meteringBias: -0.3
    )
}
