import Foundation

/// User adjustments on top of a look. Every value is relative: 0 = the look as designed.
/// Slider values are stored as −1…1 (the UI shows −100…100).
public struct Adjustments: Codable, Hashable, Sendable {
    // Tone
    public var exposure: Double = 0      // EV, −2…2
    public var contrast: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    // Color
    public var warmth: Double = 0
    public var tint: Double = 0
    public var saturation: Double = 0
    public var split: Double = 0
    // Texture
    public var grain: Double = 0
    public var grainSize: GrainSize? = nil   // nil = look default
    public var halation: Double = 0
    public var fade: Double = 0              // 0…1

    public init() {}

    public static let zero = Adjustments()
    public var isZero: Bool { self == .zero }

    public enum GrainSize: String, Codable, CaseIterable, Sendable {
        case fine, medium, coarse
        var value: Double { switch self { case .fine: 0.15; case .medium: 0.4; case .coarse: 0.75 } }
    }

    /// Applies the adjustments to a look's parameters.
    public func applied(to base: LookParameters) -> LookParameters {
        var p = base
        let c = { (v: Double) in min(max(v, -1), 1) }

        p.exposure += min(max(exposure, -2), 2)

        // Tone
        p.tone.slope *= 1 + 0.35 * c(contrast)
        p.tone.shadowSlope *= 1 + 0.35 * c(contrast)
        let h = c(highlights)
        if h < 0 {
            p.tone.shoulder *= 1 + 0.45 * h            // softer shoulder = more roll-off
            p.tone.white -= 0.04 * -h
        } else if h > 0 {
            p.tone.shoulder *= 1 + 0.8 * h
            p.tone.white = min(0.995, p.tone.white + 0.035 * h)
        }
        let s = c(shadows)
        if s > 0 {
            p.tone.toe *= 1 - 0.4 * s                    // softer toe lifts deep shadows
        } else if s < 0 {
            p.tone.toe *= 1 + 0.8 * -s
            p.tone.black = max(0, p.tone.black * (1 + s))
        }
        if fade > 0 { p.tone.black = min(0.15, p.tone.black + 0.08 * min(fade, 1)) }

        // Color
        p.whiteBalance.mired += 40 * c(warmth)
        p.whiteBalance.tint += 4 * c(tint)
        p.color.saturation += 0.5 * c(saturation)
        let splitScale = 1 + c(split)
        p.color.split.shadowAmount *= splitScale
        p.color.split.highlightAmount *= splitScale

        // Texture
        p.texture.grainAmount = min(100, max(0, p.texture.grainAmount + 50 * c(grain)))
        if let grainSize { p.texture.grainSize = grainSize.value }
        p.texture.halationAmount = min(100, max(0, p.texture.halationAmount + 50 * c(halation)))
        return p
    }
}

public enum SharpenLevel: String, Codable, CaseIterable, Sendable {
    case low, standard, high
    public var multiplier: Double { switch self { case .low: 0.5; case .standard: 1; case .high: 1.6 } }
}

public enum NoiseReductionLevel: String, Codable, CaseIterable, Sendable {
    case auto, low, high
    public var multiplier: Double { switch self { case .auto: 1; case .low: 0.5; case .high: 1.8 } }
}

/// Normalised crop rectangle (0…1, origin top-left of the oriented image) plus straighten angle.
public struct CropRect: Codable, Hashable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public var straighten: Double   // degrees, −15…15
    public init(x: Double, y: Double, width: Double, height: Double, straighten: Double = 0) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.straighten = straighten
    }

    /// The same region after the image is rotated clockwise by `quarterTurns` × 90°.
    public func rotated(quarterTurns: Int) -> CropRect {
        var r = self
        for _ in 0..<(((quarterTurns % 4) + 4) % 4) {
            r = CropRect(x: 1 - r.y - r.height, y: r.x, width: r.height, height: r.width, straighten: r.straighten)
        }
        return r
    }
}

public struct ImageOrientation: Codable, Hashable, Sendable {
    public var quarterTurns: Int = 0     // clockwise
    public var flipHorizontal = false
    public var flipVertical = false
    public init() {}
}

/// Non-destructive edit recipe stored next to each original as `recipe.json`.
public struct EditRecipe: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var look: LookID
    public var lookVersion: Int
    public var adjustments: Adjustments
    public var crop: CropRect?
    /// The viewfinder's framing when the photo was taken (what you saw is what you got): the
    /// crop "as shot", so it doesn't count as an edit and Revert goes back to it. Nil for
    /// imports and photos taken before it was recorded.
    public var shotCrop: CropRect?
    public var orientation: ImageOrientation
    public var grainSeed: UInt32
    public var sharpen: SharpenLevel
    public var noiseReduction: NoiseReductionLevel

    public init(look: LookID, lookVersion: Int? = nil, adjustments: Adjustments = .zero,
                crop: CropRect? = nil, orientation: ImageOrientation = .init(), grainSeed: UInt32 = 0,
                sharpen: SharpenLevel = .standard, noiseReduction: NoiseReductionLevel = .auto) {
        self.schemaVersion = Self.currentSchemaVersion
        self.look = look
        self.lookVersion = lookVersion ?? LookRegistry.latest(look).version
        self.adjustments = adjustments
        self.crop = crop
        self.orientation = orientation
        self.grainSeed = grainSeed
        self.sharpen = sharpen
        self.noiseReduction = noiseReduction
    }

    /// Changed since it was shot (or imported); a change of look alone doesn't count.
    public var isEdited: Bool {
        !adjustments.isZero || crop != shotCrop || orientation != ImageOrientation()
            || sharpen != .standard || noiseReduction != .auto
    }

    /// The look definition this recipe was made with.
    public var lookDefinition: LookDefinition { LookRegistry.resolve(look, version: lookVersion) }

    /// Final look parameters (look version + adjustments).
    public var resolvedParameters: LookParameters { adjustments.applied(to: lookDefinition.parameters) }

    /// Whether a newer version of this recipe's look exists.
    public var hasNewerLook: Bool { LookRegistry.latest(look).version > lookVersion }

    /// Stable JSON encoding (sorted keys) used on disk and for cache keys.
    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> EditRecipe {
        try JSONDecoder().decode(EditRecipe.self, from: data)
    }
}
