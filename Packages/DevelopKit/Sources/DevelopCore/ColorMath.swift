import Foundation
import simd

/// Linear RGB triple. Unless stated otherwise, values are linear Display P3 (D65).
public typealias RGB = SIMD3<Double>

/// Colour-space constants and conversions used by the look engine.
///
/// The pipeline's working space is linear Display P3. Perceptual colour work
/// (split tone, hue-selective moves, saturation, gamut mapping) happens in OKLab.
public enum ColorMath {
    // MARK: Matrices (row-major literals, converted to simd's column-major storage)

    static func matrix(_ rows: [[Double]]) -> simd_double3x3 {
        simd_double3x3(rows: rows.map { SIMD3($0[0], $0[1], $0[2]) })
    }

    /// Linear Display P3 → CIE XYZ (D65).
    public static let p3ToXYZ = matrix([
        [0.4865709486, 0.2656676932, 0.1982172852],
        [0.2289745641, 0.6917385218, 0.0792869141],
        [0.0000000000, 0.0451133819, 1.0439443689],
    ])
    public static let xyzToP3 = p3ToXYZ.inverse

    /// Linear sRGB / Rec.709 → CIE XYZ (D65).
    public static let srgbToXYZ = matrix([
        [0.4124564, 0.3575761, 0.1804375],
        [0.2126729, 0.7151522, 0.0721750],
        [0.0193339, 0.1191920, 0.9503041],
    ])
    public static let xyzToSRGB = srgbToXYZ.inverse
    public static let srgbToP3 = xyzToP3 * srgbToXYZ
    public static let p3ToSRGB = xyzToSRGB * p3ToXYZ

    /// Luminance weights for linear Display P3 (second row of `p3ToXYZ`).
    public static let p3Luma = RGB(0.2289745641, 0.6917385218, 0.0792869141)

    @inline(__always) public static func luminance(_ c: RGB) -> Double { simd_dot(c, p3Luma) }

    // MARK: OKLab (Björn Ottosson, 2020)

    static let oklabM1 = matrix([
        [0.8189330101, 0.3618667424, -0.1288597137],
        [0.0329845436, 0.9293118715, 0.0361456387],
        [0.0482003018, 0.2643662691, 0.6338517070],
    ])
    static let oklabM2 = matrix([
        [0.2104542553, 0.7936177850, -0.0040720468],
        [1.9779984951, -2.4285922050, 0.4505937099],
        [0.0259040371, 0.7827717662, -0.8086757660],
    ])
    static let oklabM1Inv = oklabM1.inverse
    static let oklabM2Inv = oklabM2.inverse
    static let p3ToLMS = oklabM1 * p3ToXYZ
    static let lmsToP3 = xyzToP3 * oklabM1Inv

    @inline(__always) static func cbrtSigned(_ v: Double) -> Double { v < 0 ? -cbrt(-v) : cbrt(v) }

    /// Linear Display P3 → OKLab (L, a, b).
    public static func oklab(fromP3 c: RGB) -> SIMD3<Double> {
        let lms = p3ToLMS * c
        return oklabM2 * SIMD3(cbrtSigned(lms.x), cbrtSigned(lms.y), cbrtSigned(lms.z))
    }

    /// OKLab → linear Display P3 (may be out of gamut).
    public static func p3(fromOKLab lab: SIMD3<Double>) -> RGB {
        let l = oklabM2Inv * lab
        return lmsToP3 * (l * l * l)
    }

    /// OKLab → (L, C, h in degrees 0..<360).
    public static func lch(fromLab lab: SIMD3<Double>) -> SIMD3<Double> {
        let c = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        var h = atan2(lab.z, lab.y) * 180 / .pi
        if h < 0 { h += 360 }
        return SIMD3(lab.x, c, h)
    }

    public static func lab(fromLCh lch: SIMD3<Double>) -> SIMD3<Double> {
        let r = lch.z * .pi / 180
        return SIMD3(lch.x, lch.y * cos(r), lch.y * sin(r))
    }

    /// Signed shortest difference between two hue angles in degrees (-180...180].
    public static func hueDelta(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    // MARK: Transfer functions

    /// sRGB / Display P3 transfer function (encode linear → display).
    @inline(__always) public static func encodeSRGB(_ v: Double) -> Double {
        if v <= 0.0031308 { return 12.92 * v }
        return 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    @inline(__always) public static func decodeSRGB(_ v: Double) -> Double {
        if v <= 0.04045 { return v / 12.92 }
        return pow((v + 0.055) / 1.055, 2.4)
    }

    // MARK: Helpers

    /// OKLCh hue (degrees) of a fully saturated sRGB colour with the given HSL hue.
    /// Lets look parameters be written in the familiar HSL hue wheel (as editors show it).
    public static func oklchHue(fromHSLHue hue: Double) -> Double {
        let c = hslToSRGB(h: hue, s: 1, l: 0.5)
        let lin = RGB(decodeSRGB(c.x), decodeSRGB(c.y), decodeSRGB(c.z))
        return lch(fromLab: oklab(fromP3: srgbToP3 * lin)).z
    }

    /// HSL (h degrees, s, l in 0...1) → encoded sRGB.
    public static func hslToSRGB(h: Double, s: Double, l: Double) -> RGB {
        let c = (1 - abs(2 * l - 1)) * s
        let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let rgb: RGB
        switch hp {
        case 0..<1: rgb = RGB(c, x, 0)
        case 1..<2: rgb = RGB(x, c, 0)
        case 2..<3: rgb = RGB(0, c, x)
        case 3..<4: rgb = RGB(0, x, c)
        case 4..<5: rgb = RGB(x, 0, c)
        default: rgb = RGB(c, 0, x)
        }
        return rgb + RGB(repeating: m)
    }

    /// Encoded sRGB (0...1) → linear Display P3.
    public static func p3Linear(fromEncodedSRGB c: RGB) -> RGB {
        srgbToP3 * RGB(decodeSRGB(c.x), decodeSRGB(c.y), decodeSRGB(c.z))
    }

    @inline(__always) public static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    @inline(__always) public static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }
}

// MARK: - White balance

/// Chromatic adaptation used for the looks' warmth/tint shifts.
public enum WhiteBalance {
    /// Bradford cone response matrix.
    static let bradford = ColorMath.matrix([
        [0.8951, 0.2664, -0.1614],
        [-0.7502, 1.7135, 0.0367],
        [0.0389, -0.0685, 1.0296],
    ])
    static let bradfordInv = bradford.inverse

    /// CIE daylight-locus chromaticity for a correlated colour temperature (4000–25000 K).
    public static func daylightXY(cct: Double) -> SIMD2<Double> {
        let t = ColorMath.clamp(cct, 4000, 25000)
        let x: Double
        if t <= 7000 {
            x = -4.6070e9 / (t * t * t) + 2.9678e6 / (t * t) + 0.09911e3 / t + 0.244063
        } else {
            x = -2.0064e9 / (t * t * t) + 1.9018e6 / (t * t) + 0.24748e3 / t + 0.237040
        }
        return SIMD2(x, -3 * x * x + 2.870 * x - 0.275)
    }

    static func uv(fromXY p: SIMD2<Double>) -> SIMD2<Double> {
        let d = -2 * p.x + 12 * p.y + 3
        return SIMD2(4 * p.x / d, 9 * p.y / d)   // CIE 1976 u'v'
    }

    static func xy(fromUV p: SIMD2<Double>) -> SIMD2<Double> {
        let d = 6 * p.x - 16 * p.y + 12
        return SIMD2(9 * p.x / d, 4 * p.y / d)
    }

    static func xyz(fromXY p: SIMD2<Double>) -> SIMD3<Double> {
        SIMD3(p.x / p.y, 1, (1 - p.x - p.y) / p.y)
    }

    /// Reference white of the pipeline (D65, ≈ 6504 K on the daylight locus).
    public static let referenceCCT = 6504.0

    /// A matrix (linear P3 → linear P3) that renders the image as if its white were
    /// shifted by `mired` along the daylight locus (positive = warmer) and by `tint`
    /// (in Δuv × 1000; positive = magenta, negative = green).
    public static func shiftMatrix(mired: Double, tint: Double) -> simd_double3x3 {
        if mired == 0 && tint == 0 { return matrix_identity_double3x3 }
        let refMired = 1e6 / referenceCCT
        let targetCCT = 1e6 / max(refMired + mired, 1)
        var uvTarget = uv(fromXY: daylightXY(cct: targetCCT))
        if tint != 0 {
            // Unit normal to the locus in u'v', pointing toward magenta (below the locus).
            let a = uv(fromXY: daylightXY(cct: targetCCT - 50))
            let b = uv(fromXY: daylightXY(cct: targetCCT + 50))
            let tangent = simd_normalize(b - a)
            var normal = SIMD2(tangent.y, -tangent.x)
            if normal.y > 0 { normal = -normal }   // magenta = lower v'
            uvTarget += normal * (tint / 1000)
        }
        let src = bradford * xyz(fromXY: daylightXY(cct: referenceCCT))
        let dst = bradford * xyz(fromXY: xy(fromUV: uvTarget))
        let scale = simd_double3x3(diagonal: dst / src)
        let xyzAdapt = bradfordInv * scale * bradford
        // Normalise so the shift does not change luminance of white.
        let m = ColorMath.xyzToP3 * xyzAdapt * ColorMath.p3ToXYZ
        let white = m * RGB(1, 1, 1)
        let y = ColorMath.luminance(white)
        return m * (1 / y)
    }
}
