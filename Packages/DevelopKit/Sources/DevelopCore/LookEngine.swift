import Foundation
import simd

/// Evaluates a look: scene-linear Display P3 in → display-linear Display P3 out (0…1).
///
/// This is the single definition of each look's colour and tone. The Core Image
/// pipeline bakes it into a 3D LUT; the tests evaluate it directly.
public struct LookEngine: Sendable {
    public let parameters: LookParameters

    private let exposureGain: Double
    private let whiteBalance: simd_double3x3
    private let shadowTint: SIMD2<Double>
    private let highlightTint: SIMD2<Double>
    private let splitPivot: Double

    /// Skin hue window in OKLCh. Skin spans hue ≈ 44° (deep, red-brown) to ≈ 85° (pale,
    /// yellow), and skin in shade drifts redder, to ≈ 35° (measured on iPhone Duo portraits
    /// in open shade). Full protection over 34–86°, fading to zero 22° outside it.
    public static let skinHue = 60.0
    public static let skinPlateau = 26.0
    public static let skinWidth = 48.0

    public init(_ parameters: LookParameters) {
        self.parameters = parameters
        exposureGain = pow(2, parameters.exposure)
        whiteBalance = WhiteBalance.shiftMatrix(mired: parameters.whiteBalance.mired, tint: parameters.whiteBalance.tint)
        let split = parameters.color.split
        func direction(_ hslHue: Double, _ amount: Double) -> SIMD2<Double> {
            guard amount != 0 else { return .zero }
            let h = ColorMath.oklchHue(fromHSLHue: hslHue) * .pi / 180
            return SIMD2(cos(h), sin(h)) * amount
        }
        shadowTint = direction(split.shadowHue, split.shadowAmount)
        highlightTint = direction(split.highlightHue, split.highlightAmount)
        splitPivot = 0.55 + 0.15 * split.balance
    }

    /// Scene-linear P3 → display-linear P3 in 0…1.
    public func apply(_ input: RGB) -> RGB {
        // Skin is detected once, on the camera's own colour before the look's white balance:
        // low-chroma skin (shade, deep skin) is easily pushed out of the skin window by a
        // cool white balance, and then every later step would grade it like any other colour.
        let skin = Self.skinWeight(ColorMath.oklab(fromP3: Self.compressNegative(input)))
        var c = whiteBalance * (input * exposureGain)
        // Skin keeps the camera's white balance: cooling or tinting it turns low-chroma skin
        // grey or blue. A warming look (Cream) still warms skin by half.
        if skin > 0, parameters.whiteBalance != .init(mired: 0, tint: 0) {
            let keep = parameters.color.skinProtection * skin * (parameters.whiteBalance.mired > 0 ? 0.5 : 1)
            c += (input * exposureGain - c) * keep
        }
        c = Self.compressNegative(c)

        // Tone. Two mappings are blended:
        //  • per-channel: each channel through the curve. Desaturates bright colours the way
        //    film does, so lamps and skies roll off gracefully instead of going neon.
        //  • ratio: the curve applied to luminance, colour ratios kept. Keeps mid-tone and
        //    shadow saturation (skin stays alive under a softer curve).
        // Ratio dominates below mid-gray and fades to the look's `huePreservation` by ~+2.5 EV.
        // The black lift is added as a neutral offset so lifted blacks are milky, never tinted.
        let tone = parameters.tone
        let blackLin = ColorMath.decodeSRGB(tone.apply(0))
        let perChannel = RGB(ColorMath.decodeSRGB(tone.apply(c.x)),
                             ColorMath.decodeSRGB(tone.apply(c.y)),
                             ColorMath.decodeSRGB(tone.apply(c.z)))
        let y = ColorMath.luminance(c)
        var toned = perChannel
        if y > 1e-7 {
            let gain = max(ColorMath.decodeSRGB(tone.apply(y)) - blackLin, 0) / y
            let ratio = c * gain + RGB(repeating: blackLin)
            let w = tone.huePreservation + (1 - tone.huePreservation) * (1 - ColorMath.smoothstep(0.18, 1.0, y))
            toned = perChannel + (ratio - perChannel) * w
        }

        return grade(toned, skin: skin)
    }

    /// How skin-like an OKLab colour is (0…1), by hue window and saturation.
    ///
    /// Gates on saturation (C/L), not chroma: dark skin and skin in shade have low chroma but
    /// the same saturation. OKLab scales as the cube root, so C/L doesn't change with exposure.
    /// Skin sits at C/L ≈ 0.03–0.13 (shaded or backlit skin at the low end); strongly saturated oranges and reds (signs, flowers,
    /// lamps) are not skin and stay gradeable.
    public static func skinWeight(_ lab: SIMD3<Double>) -> Double {
        let lch = ColorMath.lch(fromLab: lab)
        guard lch.x > 0.02 else { return 0 }
        let sat = lch.y / lch.x
        return plateauWindow(ColorMath.hueDelta(lch.z, skinHue), plateau: skinPlateau, width: skinWidth)
            * ColorMath.smoothstep(0.01, 0.035, sat) * (1 - ColorMath.smoothstep(0.18, 0.3, sat))
    }

    /// Colour grading in OKLab on display-linear P3, then gamut mapping into P3.
    func grade(_ rgb: RGB, skin: Double) -> RGB {
        let color = parameters.color
        var lab = ColorMath.oklab(fromP3: rgb)
        let lightness = lab.x
        let protect = 1 - color.skinProtection * skin

        // Split tone, weighted by lightness around the pivot; skin only gets a little of it.
        if shadowTint != .zero || highlightTint != .zero {
            // Warm low-chroma colours (skin in deep shade, stubble, lips, wood) are below the skin
            // saturation gate but turn purple under a cool shadow tint, so the shadow tint skips
            // any warm hue that has a measurable colour; true greys still take it.
            let preLCh = ColorMath.lch(fromLab: lab)
            let warm = Self.plateauWindow(ColorMath.hueDelta(preLCh.z, Self.skinHue), plateau: Self.skinPlateau, width: Self.skinWidth)
                * ColorMath.smoothstep(0.003, 0.012, preLCh.y)
            // Looks that protect skin at all protect it fully from the shadow tint: a cool tint is
            // several times the chroma of skin in shade, so even a fifth of it reads as bruising.
            let shadowProtect = color.skinProtection > 0 ? 1 - ColorMath.smoothstep(0, 0.6, max(skin, warm)) : 1
            // Shadow tint fades out toward pure black so blacks stay clean, not coloured fog.
            let ws = ColorMath.smoothstep(0.06, 0.25, lightness) * (1 - ColorMath.smoothstep(0.25, splitPivot, lightness)) * shadowProtect
            let wh = ColorMath.smoothstep(splitPivot - 0.1, 0.95, lightness) * protect
            lab.y += ws * shadowTint.x + wh * highlightTint.x
            lab.z += ws * shadowTint.y + wh * highlightTint.y
        }

        var lch = ColorMath.lch(fromLab: lab)
        let chroma = lch.y
        let hue = lch.z

        var dHue = 0.0, dSat = 0.0, dL = 0.0
        let gate = ColorMath.smoothstep(0.01, 0.05, chroma)
        for band in color.bands {
            let w = Self.window(ColorMath.hueDelta(hue, band.hue), band.width) * gate * protect
            guard w > 0 else { continue }
            dHue += w * band.hueShift
            dSat += w * band.saturation
            dL += w * band.lightness * min(1, chroma / 0.1)
        }
        let global = 1 + color.saturation * protect
        lch.y = max(0, chroma * max(0, 1 + dSat) * max(0, global))
        lch.z = hue + dHue
        lch.x = lightness + dL + color.skinLightness * skin
        // Density: darken saturated colours (skin mostly exempt), fading out in deep shadows.
        if color.density > 0 {
            lch.x -= color.density * max(0, lch.y - 0.02) * (1 - 0.8 * skin) * ColorMath.smoothstep(0.1, 0.35, lightness)
        }

        return Self.gamutMap(lch)
    }

    /// Raised-cosine window: 1 at d = 0, 0 at |d| ≥ width.
    /// 1 within ±plateau, raised-cosine fall-off to 0 at ±width.
    @inline(__always) static func plateauWindow(_ d: Double, plateau: Double, width: Double) -> Double {
        let a = abs(d)
        if a <= plateau { return 1 }
        return window(a - plateau, width - plateau)
    }

    @inline(__always) static func window(_ d: Double, _ width: Double) -> Double {
        let a = abs(d)
        return a >= width ? 0 : 0.5 * (1 + cos(.pi * a / width))
    }

    /// Pulls colours with negative components (outside P3) toward their luminance.
    @inline(__always) static func compressNegative(_ c: RGB) -> RGB {
        let m = c.min()
        guard m < 0 else { return c }
        let y = max(ColorMath.luminance(c), 1e-7)
        let k = y / (y - m)
        return RGB(repeating: y) + (c - RGB(repeating: y)) * k
    }

    /// Reduces chroma (keeping lightness and hue) until the colour fits P3 0…1.
    static func gamutMap(_ lch: SIMD3<Double>) -> RGB {
        let l = ColorMath.clamp(lch.x, 0, 1)
        func inGamut(_ c: RGB) -> Bool { c.min() >= -1e-6 && c.max() <= 1 + 1e-6 }
        var full = ColorMath.p3(fromOKLab: ColorMath.lab(fromLCh: SIMD3(l, lch.y, lch.z)))
        if inGamut(full) { return simd_clamp(full, .zero, RGB(repeating: 1)) }
        var lo = 0.0, hi = 1.0
        for _ in 0..<12 {
            let mid = (lo + hi) / 2
            let c = ColorMath.p3(fromOKLab: ColorMath.lab(fromLCh: SIMD3(l, lch.y * mid, lch.z)))
            if inGamut(c) { lo = mid } else { hi = mid }
        }
        full = ColorMath.p3(fromOKLab: ColorMath.lab(fromLCh: SIMD3(l, lch.y * lo, lch.z)))
        return simd_clamp(full, .zero, RGB(repeating: 1))
    }
}
