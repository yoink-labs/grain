import Foundation

/// Maps unbounded scene-linear values into the 0…1 domain of the look cube.
///
/// `encode(x) = (x / maxLinear)^(1/gamma)`. With gamma 3 and maxLinear 16
/// (≈ +6.5 stops over mid-gray), a 33³ cube still has samples at −8.5, −5.5,
/// −3.8 and −2.5 stops, so shadows interpolate smoothly.
public enum Shaper {
    public static let gamma = 3.0
    public static let maxLinear = 16.0

    @inline(__always) public static func encode(_ x: Double) -> Double { pow(max(x, 0) / maxLinear, 1 / gamma) }
    @inline(__always) public static func decode(_ v: Double) -> Double { maxLinear * pow(max(v, 0), gamma) }
}

/// A baked 3D LUT in Core Image's `CIColorCube` layout (RGBA Float32, red fastest).
public struct LookCube: Sendable {
    public let size: Int
    public let data: [Float]

    public enum Domain: Sendable {
        /// Input: `Shaper`-encoded scene-linear P3. Output: display-linear P3.
        case sceneShaped
        /// Input: display-encoded P3 (e.g. a camera preview frame). Output: display-encoded P3.
        /// Uses `DisplayToScene` to estimate scene-linear first.
        case displayEncoded(DisplayToScene)
    }

    /// Bakes `engine` into a cube. 33³ for interactive use, 65³ for export.
    public static func bake(_ engine: LookEngine, size: Int, domain: Domain = .sceneShaped) -> LookCube {
        let n = size
        let count = n * n * n * 4
        var data = [Float](repeating: 0, count: count)
        let step = 1.0 / Double(n - 1)
        data.withUnsafeMutableBufferPointer { buffer in
            let base = buffer.baseAddress!
            // Each blue slice is independent; parallelise across slices.
            nonisolated(unsafe) let out = base
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0..<n {
                    for r in 0..<n {
                        let v = RGB(Double(r) * step, Double(g) * step, Double(b) * step)
                        let result: RGB
                        switch domain {
                        case .sceneShaped:
                            let scene = RGB(Shaper.decode(v.x), Shaper.decode(v.y), Shaper.decode(v.z))
                            result = engine.apply(scene)
                        case .displayEncoded(let d2s):
                            let lin = engine.apply(d2s.sceneLinear(fromEncoded: v))
                            result = RGB(ColorMath.encodeSRGB(lin.x), ColorMath.encodeSRGB(lin.y), ColorMath.encodeSRGB(lin.z))
                        }
                        let i = ((b * n + g) * n + r) * 4
                        out[i] = Float(result.x)
                        out[i + 1] = Float(result.y)
                        out[i + 2] = Float(result.z)
                        out[i + 3] = 1
                    }
                }
            }
        }
        return LookCube(size: n, data: data)
    }

    public var byteData: Data { data.withUnsafeBufferPointer { Data(buffer: $0) } }
}

/// Estimates scene-linear values from a display-referred image (camera preview frames,
/// processed captures from cameras without RAW).
///
/// v1 inverts our neutral tone curve per channel. M3 replaces the curve with one
/// calibrated against real preview/RAW pairs per device family.
public struct DisplayToScene: Codable, Hashable, Sendable {
    public var curve: ToneCurve
    /// Exposure offset in EV applied after inversion (calibrated per device).
    public var exposure: Double

    public init(curve: ToneCurve, exposure: Double = 0) {
        self.curve = curve
        self.exposure = exposure
    }

    /// Default: inverse of the neutral look's tone curve and rendering exposure (exact in tone for
    /// frames rendered by our neutral develop).
    public static let neutralInverse = DisplayToScene(curve: LookRegistry.latest(.neutral).parameters.tone,
                                                      exposure: -LookRegistry.latest(.neutral).parameters.exposure)

    public func sceneLinear(fromEncoded e: RGB) -> RGB {
        let gain = pow(2, exposure)
        return RGB(invert(e.x), invert(e.y), invert(e.z)) * gain
    }

    /// Inverts the monotonic tone curve by bisection in log2 exposure.
    func invert(_ encoded: Double) -> Double {
        let lo0 = log2(1e-5 / 0.18), hi0 = log2(Shaper.maxLinear / 0.18)
        if encoded <= curve.apply(0.18 * pow(2, lo0)) { return 0 }
        if encoded >= curve.apply(0.18 * pow(2, hi0)) { return Shaper.maxLinear }
        var lo = lo0, hi = hi0
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if curve.apply(0.18 * pow(2, mid)) < encoded { lo = mid } else { hi = mid }
        }
        return 0.18 * pow(2, (lo + hi) / 2)
    }
}
