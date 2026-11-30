import CoreImage
@testable import DevelopKit
import Foundation
import Testing

/// Grain must be zero-mean (no brightness shift, no sparkles) and of the intended strength.
@Test("Grain is zero-mean, bounded and the intended strength")
func grainStatistics() throws {
    let size = 512
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)   // encoded mid-gray
    let grained = Effects.grain(gray, amount: 22, size: 0.25, seed: 7, shortEdge: 3000)
    var buf = [Float](repeating: 0, count: size * size * 4)
    buf.withUnsafeMutableBytes {
        Developer.shared.context.render(grained, toBitmap: $0.baseAddress!, rowBytes: size * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
    }
    var sum = 0.0, sum2 = 0.0, hi = -1.0, lo = 2.0
    for i in stride(from: 0, to: buf.count, by: 4) {
        let v = Double(buf[i]); sum += v; sum2 += v * v; hi = max(hi, v); lo = min(lo, v)
    }
    let n = Double(size * size), mean = sum / n, std = (sum2 / n - mean * mean).squareRoot()
    let base = 0.2140   // linear value of encoded 0.5
    #expect(abs(mean - base) < 0.002, "grain shifts brightness: \(mean)")
    #expect((0.006...0.025).contains(std), "grain strength \(std)")
    #expect(hi - base < 0.12 && base - lo < 0.12, "grain outliers \(lo)…\(hi)")
    #expect(buf[3] == 1, "alpha must stay 1")
}

/// Halation adds light around highlights; it must never darken or clip scene-linear values above 1.
@Test("Halation only adds light, even above 1.0 linear")
func halationNeverDarkens() throws {
    let rect = CGRect(x: 0, y: 0, width: 64, height: 64)
    let bright = CIImage(color: CIColor(red: 6, green: 5, blue: 4, alpha: 1, colorSpace: Developer.workingSpace)!).cropped(to: rect)
    let out = Effects.halation(bright, amount: 50, threshold: 2, shortEdge: 64)
    var buf = [Float](repeating: 0, count: 64 * 64 * 4)
    buf.withUnsafeMutableBytes {
        Developer.shared.context.render(out, toBitmap: $0.baseAddress!, rowBytes: 64 * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
    }
    let centre = (32 * 64 + 32) * 4
    #expect(buf[centre] > 6, "red \(buf[centre])")
    #expect(buf[centre + 1] >= 5 - 1e-3 && buf[centre + 2] >= 4 - 1e-3)
    #expect(buf[centre + 3] == 1)
}
