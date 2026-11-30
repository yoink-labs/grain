import CoreImage
import DevelopCore
import Foundation
import simd

/// Whole-image statistics for regression checks on rendered fixtures.
public struct ImageStats: Sendable, CustomStringConvertible {
    /// Fraction of pixels with any channel ≥ 254/255 (display-encoded).
    public var clippedFraction: Double
    /// Fraction of pixels with all channels ≤ 1/255.
    public var crushedFraction: Double
    /// Mean OKLab of the image (display-linear P3 → OKLab).
    public var meanLab: SIMD3<Double>
    /// Mean display-encoded luma.
    public var meanLuma: Double
    /// Mean OKLab of pixels that are near-neutral in the input (cast check), if any.
    public var pixelCount: Int

    public var description: String {
        String(format: "clip %.2f%%  crush %.2f%%  L %.3f  a %+.4f  b %+.4f  luma %.3f",
               clippedFraction * 100, crushedFraction * 100, meanLab.x, meanLab.y, meanLab.z, meanLuma)
    }
}

extension Developer {
    /// Measures a developed image at reduced size (longest edge `sampleSize`).
    public func stats(_ image: CIImage, sampleSize: Int = 512) throws -> ImageStats {
        let longest = max(image.extent.width, image.extent.height)
        let scale = min(1, CGFloat(sampleSize) / longest)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rect = small.extent.integral
        let w = Int(rect.width), h = Int(rect.height)
        var buffer = [Float](repeating: 0, count: w * h * 4)
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        buffer.withUnsafeMutableBytes { ptr in
            context.render(small, toBitmap: ptr.baseAddress!, rowBytes: w * 16, bounds: rect, format: .RGBAf, colorSpace: linear)
        }
        var clipped = 0, crushed = 0
        var labSum = SIMD3<Double>.zero, lumaSum = 0.0
        let hi = ColorMath.decodeSRGB(254.0 / 255.0), lo = ColorMath.decodeSRGB(1.0 / 255.0)
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let c = RGB(Double(buffer[i]), Double(buffer[i + 1]), Double(buffer[i + 2]))
            if c.max() >= hi { clipped += 1 }
            if c.max() <= lo { crushed += 1 }
            labSum += ColorMath.oklab(fromP3: simd_clamp(c, .zero, RGB(repeating: 1)))
            lumaSum += ColorMath.encodeSRGB(min(max(ColorMath.luminance(c), 0), 1))
        }
        let n = Double(w * h)
        return ImageStats(clippedFraction: Double(clipped) / n, crushedFraction: Double(crushed) / n,
                          meanLab: labSum / n, meanLuma: lumaSum / n, pixelCount: w * h)
    }
}
