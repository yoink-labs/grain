import Foundation

/// Filmic tone curve, defined in log2 exposure around scene mid-gray (0.18).
///
/// Output is display-encoded (sRGB/P3 transfer). Toe and shoulder are separate
/// soft-clips that approach `black` and `white` asymptotically, so nothing clips hard.
public struct ToneCurve: Codable, Hashable, Sendable {
    /// Display-encoded output for scene mid-gray (0.18).
    public var mid: Double
    /// Display units per stop at mid-gray (≈0.17–0.22; higher = more contrast).
    public var slope: Double
    /// Display-encoded output for scene black (the "lift"; 11/255 ≈ 0.043).
    public var black: Double
    /// Display-encoded asymptote for very bright input (the highlight peak).
    public var white: Double
    /// Toe sharpness: higher = shadows fall to `black` faster (cleaner, less milky).
    public var toe: Double
    /// Shoulder sharpness: higher = stays linear longer, then rolls off more abruptly.
    public var shoulder: Double
    /// 0 = per-channel tone (film-like highlight desaturation), 1 = luminance-ratio (hue preserving).
    public var huePreservation: Double
    /// Stops above mid-gray where the shoulder starts (straight line below it).
    public var shoulderStart: Double
    /// Stops below mid-gray where the toe starts.
    public var toeStart: Double
    /// Display units per stop below mid-gray (display curves are shallower in the shadows).
    public var shadowSlope: Double

    public init(mid: Double, slope: Double, black: Double, white: Double, toe: Double, shoulder: Double,
                huePreservation: Double, shoulderStart: Double = 1, toeStart: Double = 0.5, shadowSlope: Double? = nil) {
        self.mid = mid; self.slope = slope; self.black = black; self.white = white
        self.toe = toe; self.shoulder = shoulder; self.huePreservation = huePreservation
        self.shoulderStart = shoulderStart; self.toeStart = toeStart
        self.shadowSlope = shadowSlope ?? slope
    }

    /// Display-encoded output for a scene-linear input.
    public func apply(_ linear: Double) -> Double {
        let x = log2(max(linear, 1e-7) / 0.18)
        if x >= 0 {
            let k = min(shoulderStart, (white - mid) / slope * 0.8)
            if x <= k { return mid + slope * x }
            let yk = mid + slope * k, span = white - yk
            return yk + span * Self.softClip((x - k) * slope / span, sharpness: shoulder)
        } else {
            let sl = shadowSlope
            let k = min(toeStart, (mid - black) / sl * 0.8)
            if -x <= k { return mid + sl * x }
            let yk = mid - sl * k, span = yk - black
            return yk - span * Self.softClip((-x - k) * sl / span, sharpness: toe)
        }
    }

    /// t / (1 + t^p)^(1/p): slope 1 at 0, approaches 1 as t → ∞.
    @inline(__always) static func softClip(_ t: Double, sharpness p: Double) -> Double {
        t / pow(1 + pow(t, p), 1 / p)
    }
}

/// One hue-selective adjustment band in OKLCh.
public struct HueBand: Codable, Hashable, Sendable {
    /// Band centre, OKLCh hue in degrees.
    public var hue: Double
    /// Half-width of the raised-cosine window in degrees.
    public var width: Double
    /// Chroma multiplier offset (+0.2 = 20% more saturated).
    public var saturation: Double
    /// Hue rotation in degrees.
    public var hueShift: Double
    /// OKLab lightness offset (−0.03 = a little darker).
    public var lightness: Double

    public init(hue: Double, width: Double, saturation: Double = 0, hueShift: Double = 0, lightness: Double = 0) {
        self.hue = hue; self.width = width; self.saturation = saturation; self.hueShift = hueShift; self.lightness = lightness
    }
}

/// Split toning: tints added to shadows and highlights.
public struct SplitTone: Codable, Hashable, Sendable {
    /// Shadow tint hue on the familiar HSL wheel (195 ≈ teal).
    public var shadowHue: Double
    /// Shadow tint strength in OKLab chroma units (0.01 is subtle).
    public var shadowAmount: Double
    /// Highlight tint hue on the HSL wheel (44 ≈ cream).
    public var highlightHue: Double
    public var highlightAmount: Double
    /// −1…1: moves the shadow/highlight crossover darker (−) or brighter (+).
    public var balance: Double

    public init(shadowHue: Double, shadowAmount: Double, highlightHue: Double, highlightAmount: Double, balance: Double) {
        self.shadowHue = shadowHue; self.shadowAmount = shadowAmount
        self.highlightHue = highlightHue; self.highlightAmount = highlightAmount; self.balance = balance
    }

    public static let none = SplitTone(shadowHue: 0, shadowAmount: 0, highlightHue: 0, highlightAmount: 0, balance: 0)
}

public struct ColorGrade: Codable, Hashable, Sendable {
    /// Global chroma offset (−0.1 = 10% less saturated).
    public var saturation: Double
    /// 0…1: how much skin hues are shielded from saturation and hue moves.
    public var skinProtection: Double
    /// OKLab lightness lift for skin hues (small, e.g. 0.01).
    public var skinLightness: Double
    public var split: SplitTone
    public var bands: [HueBand]
    /// Film-style "density": saturated colours get darker in proportion to their chroma, like
    /// dye in film, so rich colour reads deep instead of neon (Yedlin's "two kinds of
    /// saturation", OpenDRT's brilliance). OKLab L drop per unit chroma; 0 = off, ~0.4 = rich.
    public var density: Double

    public init(saturation: Double, skinProtection: Double, skinLightness: Double, split: SplitTone, bands: [HueBand], density: Double = 0) {
        self.saturation = saturation; self.skinProtection = skinProtection; self.skinLightness = skinLightness
        self.split = split; self.bands = bands; self.density = density
    }
}

public struct WhiteBalanceShift: Codable, Hashable, Sendable {
    /// Positive = warmer, in mireds (≈ 10 mired ≈ +300 K around 5500 K).
    public var mired: Double
    /// Positive = magenta, negative = green, in Δuv × 1000.
    public var tint: Double

    public init(mired: Double, tint: Double) { self.mired = mired; self.tint = tint }
}

public struct Texture: Codable, Hashable, Sendable {
    /// 0…100, editor-style grain amount at ISO 100 and below.
    public var grainAmount: Double
    /// Extra grain per doubling of ISO above 100 (clean daylight files get almost none,
    /// noisy night files get enough to turn digital noise into texture).
    public var grainPerStop: Double
    /// Grain size 0…1 (0 = finest).
    public var grainSize: Double
    /// 0…100 halation strength.
    public var halationAmount: Double
    /// Scene-linear level above which halation starts.
    public var halationThreshold: Double

    public init(grainAmount: Double, grainPerStop: Double = 0, grainSize: Double, halationAmount: Double, halationThreshold: Double) {
        self.grainAmount = grainAmount; self.grainPerStop = grainPerStop; self.grainSize = grainSize
        self.halationAmount = halationAmount; self.halationThreshold = halationThreshold
    }

    /// Grain amount for a capture at `iso` (nil = unknown, treated as ISO 100).
    public func grain(iso: Double?) -> Double {
        let stops = max(0, log2(max(iso ?? 100, 25) / 100))
        return min(100, max(0, grainAmount + grainPerStop * stops))
    }
}

public struct Detail: Codable, Hashable, Sendable {
    /// Output sharpening strength (unsharp-mask intensity at 12 MP).
    public var sharpen: Double
    /// RAW decoder luminance noise reduction at base ISO (0…1).
    public var noiseReductionBase: Double
    /// Extra noise reduction added per doubling of ISO above 100.
    public var noiseReductionPerStop: Double

    /// Local contrast ("clarity"): large-radius unsharp mask in display-encoded space,
    /// the job Apple's local tone mapping does in the stock camera. 0 = off, ~0.3 = clear pop.
    public var clarity: Double

    public init(sharpen: Double, clarity: Double = 0, noiseReductionBase: Double, noiseReductionPerStop: Double) {
        self.sharpen = sharpen; self.clarity = clarity; self.noiseReductionBase = noiseReductionBase; self.noiseReductionPerStop = noiseReductionPerStop
    }

    /// Luminance NR amount for a capture ISO, clamped to 0…1.
    public func noiseReduction(iso: Double?) -> Double {
        let stops = max(0, log2(max(iso ?? 100, 25) / 100))
        return min(1, max(0, noiseReductionBase + noiseReductionPerStop * stops))
    }
}

/// Everything that defines a look. A published look version is frozen forever.
public struct LookParameters: Codable, Hashable, Sendable {
    public var exposure: Double            // develop exposure in EV
    public var whiteBalance: WhiteBalanceShift
    public var tone: ToneCurve
    public var color: ColorGrade
    public var texture: Texture
    public var detail: Detail
    /// Auto-exposure bias the camera applies when this look is selected (EV).
    public var meteringBias: Double

    public init(exposure: Double, whiteBalance: WhiteBalanceShift, tone: ToneCurve, color: ColorGrade,
                texture: Texture, detail: Detail, meteringBias: Double) {
        self.exposure = exposure; self.whiteBalance = whiteBalance; self.tone = tone; self.color = color
        self.texture = texture; self.detail = detail; self.meteringBias = meteringBias
    }
}
