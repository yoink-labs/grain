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
        LookDefinition(id: .cream, version: 2, parameters: cream2),
        LookDefinition(id: .punch, version: 2, parameters: punch2),
        LookDefinition(id: .night, version: 2, parameters: night2),
    ]

    /// Versions that have reached users (TestFlight or App Store). These are frozen:
    /// `RecipeTests` pins their parameter hashes. Add a key here when a build ships.
    /// Until then a version can still be tuned in place.
    public static let shipped: Set<String> = ["neutral@1", "cream@1", "punch@1", "night@1"]   // TestFlight 0.1.0 (3), (4)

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
    // A straight, good-looking render (the "no look" baseline): normal camera brightness
    // (+0.7 EV rendering exposure, like the stock camera's tone curve), a little colour and
    // local contrast so it is not a flat linear dump.

    static let neutral1 = LookParameters(
        exposure: 0.7,
        whiteBalance: .init(mired: 0, tint: 0),
        tone: .init(mid: 0.47, slope: 0.22, black: 0.0, white: 1.0, toe: 1.6, shoulder: 2.0, huePreservation: 0.4, shoulderStart: 0.8, toeStart: 0.8, shadowSlope: 0.18),
        color: .init(saturation: 0.12, skinProtection: 0, skinLightness: 0, split: .none, bands: []),
        texture: .init(grainAmount: 0, grainSize: 0.2, halationAmount: 0, halationThreshold: 3),
        detail: .init(sharpen: 0.4, clarity: 0.1, noiseReductionBase: 0.05, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: - cream@1 (default daylight)
    // Sunny and nostalgic: clearly warm cream highlights, soft teal-leaning shadows and greens,
    // matte lifted blacks, soft contrast, muted but not grey colour, protected skin.

    static let cream1 = LookParameters(
        exposure: 0.75,
        whiteBalance: .init(mired: 11, tint: 1.2),
        tone: .init(mid: 0.49, slope: 0.20, black: 0.035, white: 0.96, toe: 1.4, shoulder: 1.8, huePreservation: 0.35, shoulderStart: 0.7, toeStart: 0.8, shadowSlope: 0.17),
        color: .init(
            saturation: -0.04,
            skinProtection: 0.85,
            skinLightness: 0.015,
            split: .init(shadowHue: 195, shadowAmount: 0.014, highlightHue: 50, highlightAmount: 0.02, balance: 0.15),
            bands: [
                HueBand(hue: 135, width: 45, saturation: -0.05, hueShift: 10),                     // greens toward teal
                HueBand(hue: 102, width: 28, saturation: -0.12, hueShift: -6),                     // yellows → warm, less lemon
                HueBand(hue: 255, width: 40, saturation: 0.10, hueShift: -5),                      // blues hold against the warm tint, toward teal
                HueBand(hue: 25, width: 30, saturation: -0.05),                                    // reds a touch softer
            ],
            density: 0.25
        ),
        texture: .init(grainAmount: 4, grainPerStop: 3, grainSize: 0.25, halationAmount: 18, halationThreshold: 2.5),
        detail: .init(sharpen: 0.45, clarity: 0.1, noiseReductionBase: 0.05, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: - punch@1 (rich daylight)
    // Vivid and crisp: strong contrast, deep saturated blues and reds, lush greens, clean
    // blacks, plenty of local contrast. Bolder than the stock camera, never neon.

    static let punch1 = LookParameters(
        exposure: 0.7,
        whiteBalance: .init(mired: 0, tint: -1.0),
        tone: .init(mid: 0.48, slope: 0.27, black: 0.01, white: 0.965, toe: 1.6, shoulder: 2.0, huePreservation: 0.3, shoulderStart: 0.6, toeStart: 1.1, shadowSlope: 0.17),
        color: .init(
            saturation: 0.28,
            skinProtection: 0.75,
            skinLightness: 0,
            split: .init(shadowHue: 215, shadowAmount: 0.006, highlightHue: 40, highlightAmount: 0.004, balance: 0),
            bands: [
                HueBand(hue: 25, width: 30, saturation: 0.18),                       // reds richer
                HueBand(hue: 55, width: 20, saturation: -0.08),                      // oranges: no sunburn
                HueBand(hue: 255, width: 40, saturation: 0.2, lightness: -0.04),     // blues deep
                HueBand(hue: 140, width: 45, saturation: 0.12, hueShift: 4),         // greens lush
            ],
            density: 0.45
        ),
        texture: .init(grainAmount: 0, grainPerStop: 3, grainSize: 0.15, halationAmount: 0, halationThreshold: 3.5),
        detail: .init(sharpen: 0.6, clarity: 0.25, noiseReductionBase: 0.04, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: - night@1 (clean low light)
    // Moody and clean: deep blacks, cool blue-teal shadows, warm lamps that roll off and keep
    // their colour, shadow detail held. Grain grows with ISO so noise reads as texture.

    static let night1 = LookParameters(
        exposure: 0.35,
        whiteBalance: .init(mired: -8, tint: 0),
        tone: .init(mid: 0.44, slope: 0.22, black: 0.008, white: 0.95, toe: 1.6, shoulder: 1.4, huePreservation: 0.6, shoulderStart: 0.5, toeStart: 0.9, shadowSlope: 0.17),
        color: .init(
            saturation: 0.05,
            skinProtection: 0.95,
            skinLightness: 0,
            split: .init(shadowHue: 210, shadowAmount: 0.016, highlightHue: 42, highlightAmount: 0.018, balance: 0.2),
            bands: [
                HueBand(hue: 60, width: 30, saturation: 0.1),                        // lamp ambers rich
                HueBand(hue: 140, width: 45, saturation: -0.25),                     // no sodium-green murk
            ],
            density: 0.3
        ),
        texture: .init(grainAmount: 4, grainPerStop: 3, grainSize: 0.3, halationAmount: 22, halationThreshold: 1.8),
        detail: .init(sharpen: 0.45, clarity: 0.12, noiseReductionBase: 0.25, noiseReductionPerStop: 0.12),
        meteringBias: -0.3
    )

    // MARK: - v2: cinematic
    // Moody digital-cinema rendering instead of punchy phone colour: muted colour, deep blacks
    // with a slight lift, a long soft shoulder so highlights never clip, a filmic curve, almost
    // no sharpening and no local-contrast boost. Each look keeps its own character.

    // MARK: cream@2 (soft, warm)
    // Low contrast and warm: amber highlights, a gentle teal in the shadows, greens pulled
    // toward olive-teal, yellows and blues quieted, skin protected.

    static let cream2 = LookParameters(
        exposure: 0.6,
        whiteBalance: .init(mired: 12, tint: 0.8),
        tone: .init(mid: 0.46, slope: 0.185, black: 0.035, white: 0.93, toe: 1.5, shoulder: 1.3, huePreservation: 0.3, shoulderStart: 0.5, toeStart: 0.8, shadowSlope: 0.16),
        color: .init(
            saturation: -0.18,
            skinProtection: 0.85,
            skinLightness: 0.01,
            split: .init(shadowHue: 192, shadowAmount: 0.018, highlightHue: 50, highlightAmount: 0.026, balance: 0.1),
            bands: [
                HueBand(hue: 135, width: 45, saturation: -0.25, hueShift: 12),                    // greens → olive-teal, quiet
                HueBand(hue: 102, width: 28, saturation: -0.2, hueShift: -6),                     // yellows → amber, less lemon
                HueBand(hue: 255, width: 40, saturation: -0.08, hueShift: -6),                    // blues toward teal, softer
                HueBand(hue: 25, width: 30, saturation: -0.08),                                   // reds softer
            ],
            density: 0.3
        ),
        texture: .init(grainAmount: 5, grainPerStop: 3, grainSize: 0.2, halationAmount: 12, halationThreshold: 2.5),
        detail: .init(sharpen: 0.1, clarity: 0, noiseReductionBase: 0.05, noiseReductionPerStop: 0.08),
        meteringBias: 0
    )

    // MARK: punch@2 (dramatic)
    // Drama from tone, not saturation: deep blacks with a small lift, a strong filmic curve,
    // colour pulled down overall but kept dense where it is, cool teal-steel shadows against
    // warm highlights, greens desaturated.

    static let punch2 = LookParameters(
        exposure: 0.6,
        whiteBalance: .init(mired: 0, tint: -0.5),
        tone: .init(mid: 0.44, slope: 0.23, black: 0.03, white: 0.94, toe: 1.6, shoulder: 1.3, huePreservation: 0.25, shoulderStart: 0.4, toeStart: 0.9, shadowSlope: 0.16),
        color: .init(
            saturation: -0.15,
            skinProtection: 0.8,
            skinLightness: 0,
            split: .init(shadowHue: 200, shadowAmount: 0.026, highlightHue: 46, highlightAmount: 0.02, balance: 0),
            bands: [
                HueBand(hue: 255, width: 40, saturation: -0.05, hueShift: -10, lightness: -0.03),  // blues → deep teal
                HueBand(hue: 140, width: 45, saturation: -0.3, hueShift: 10),                      // greens muted toward teal
                HueBand(hue: 25, width: 30, saturation: 0.05, lightness: -0.02),                   // reds deep
                HueBand(hue: 102, width: 28, saturation: -0.2),                                    // yellows quiet
            ],
            density: 0.55
        ),
        texture: .init(grainAmount: 4, grainPerStop: 3, grainSize: 0.2, halationAmount: 10, halationThreshold: 2.5),
        detail: .init(sharpen: 0.12, clarity: 0, noiseReductionBase: 0.04, noiseReductionPerStop: 0.08),
        meteringBias: -0.1
    )

    // MARK: night@2 (clean low light, refined)
    // Night@1's character with the cinematic base: a slight black lift, a softer shoulder on
    // lamps and signs, a little more teal in the shadows, quieter colour, low sharpening.

    static let night2 = LookParameters(
        exposure: 0.35,
        whiteBalance: .init(mired: -8, tint: 0),
        tone: .init(mid: 0.44, slope: 0.21, black: 0.018, white: 0.93, toe: 1.6, shoulder: 1.2, huePreservation: 0.55, shoulderStart: 0.4, toeStart: 0.9, shadowSlope: 0.17),
        color: .init(
            saturation: -0.05,
            skinProtection: 0.95,
            skinLightness: 0,
            split: .init(shadowHue: 205, shadowAmount: 0.02, highlightHue: 42, highlightAmount: 0.018, balance: 0.2),
            bands: [
                HueBand(hue: 60, width: 30, saturation: 0.08),                       // lamp ambers rich
                HueBand(hue: 140, width: 45, saturation: -0.3),                      // no sodium-green murk
            ],
            density: 0.3
        ),
        texture: .init(grainAmount: 4, grainPerStop: 3, grainSize: 0.3, halationAmount: 20, halationThreshold: 1.8),
        detail: .init(sharpen: 0.12, clarity: 0, noiseReductionBase: 0.25, noiseReductionPerStop: 0.12),
        meteringBias: -0.3
    )
}
