import CoreImage
import CoreImage.CIFilterBuiltins
import DevelopCore
import Foundation

/// Texture and detail effects built from stock Core Image filters (no custom kernels),
/// so the same graph runs on iOS, in extensions and headless on macOS.
enum Effects {
    /// Sizes are defined relative to a 3000 px short edge (≈12 MP) so a look renders
    /// the same at any output size.
    static let referenceShortEdge = 3000.0

    // MARK: Halation (scene-linear)

    /// Warm glow around very bright lights: threshold → blur → tint → add.
    static func halation(_ image: CIImage, amount: Double, threshold: Double, shortEdge: Double) -> CIImage {
        let extent = image.extent
        let k = shortEdge / referenceShortEdge
        let bright = image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputBiasVector": CIVector(x: -threshold, y: -threshold, z: -threshold, w: 0),
            ])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputMaxComponents": CIVector(x: 8, y: 8, z: 8, w: 1),
            ])
        // Use the brightest channel's energy, tinted red-orange.
        let s = amount / 100 * 0.35
        let tinted = bright.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.6 * s, y: 0.3 * s, z: 0.1 * s, w: 0),
            "inputGVector": CIVector(x: 0.18 * s, y: 0.1 * s, z: 0.02 * s, w: 0),
            "inputBVector": CIVector(x: 0.04 * s, y: 0.02 * s, z: 0.01 * s, w: 0),
        ])
        let glow = tinted.clampedToExtent()
            .applyingGaussianBlur(sigma: max(2, 14 * k))
            .cropped(to: extent)
        return add(glow, to: image)
    }

    /// Unclamped per-pixel S + D for two opaque images.
    /// Blend modes such as linear dodge clamp at 1 (fatal for scene-linear highlights), and zeroing
    /// the overlay's alpha makes a colour matrix premultiply it away. Addition compositing sums the
    /// stored values (alpha becomes 2), then alpha is reset to 1 without touching RGB.
    static func add(_ overlay: CIImage, to image: CIImage) -> CIImage {
        let extent = image.extent
        return overlay.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
            .settingAlphaOne(in: extent)
    }

    // MARK: Output sharpening (display-encoded)

    static func sharpen(_ image: CIImage, amount: Double, shortEdge: Double) -> CIImage {
        guard amount > 0 else { return image }
        let extent = image.extent
        let radius = max(0.6, 1.0 * shortEdge / referenceShortEdge)
        let f = CIFilter.unsharpMask()
        f.inputImage = image.clampedToExtent()
        f.radius = Float(radius)
        f.intensity = Float(amount)
        return (f.outputImage ?? image).cropped(to: extent)
    }

    /// Local contrast: an unsharp mask with a radius of ~1.5% of the short edge, on
    /// display-encoded pixels. Lifts mid-tone separation without changing global tone.
    static func clarity(_ image: CIImage, amount: Double, shortEdge: Double) -> CIImage {
        guard amount > 0 else { return image }
        let extent = image.extent
        let f = CIFilter.unsharpMask()
        f.inputImage = image.clampedToExtent()
        f.radius = Float(max(2, shortEdge * 0.015))
        f.intensity = Float(amount)
        return (f.outputImage ?? image).cropped(to: extent)
    }

    // MARK: Grain (display-encoded)

    /// Monochrome, zero-mean grain, strongest in mid-tones and fading toward black and white.
    static func grain(_ image: CIImage, amount: Double, size: Double, seed: UInt32, shortEdge: Double) -> CIImage {
        let extent = image.extent
        let k = shortEdge / referenceShortEdge
        // Grain particle size in output pixels.
        let sigma = (0.55 + 1.6 * size) * k
        // Seeded offset into the infinite random field: stable per photo.
        let ox = CGFloat(seed % 4096) * 7.3, oy = CGFloat((seed / 4096) % 4096) * 5.1
        // CIRandomGenerator randomises alpha too; make it opaque before any colour matrix,
        // which would otherwise unpremultiply (RGB ÷ α) and produce bright outliers.
        let field = extent.insetBy(dx: -64, dy: -64)
        var noise = CIFilter.randomGenerator().outputImage!
            .transformed(by: CGAffineTransform(translationX: -ox, y: -oy))
            .cropped(to: field)
            .settingAlphaOne(in: field)
        // Monochrome, centred on zero, unit standard deviation (uniform σ = 1/√12).
        noise = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: -0.5, y: -0.5, z: -0.5, w: 1),
        ])
        var stdScale = 12.0.squareRoot()
        if sigma > 0.35 {
            noise = noise.applyingGaussianBlur(sigma: sigma)
            // A Gaussian blur of white noise reduces σ by ≈ 1 / (2√π σ).
            stdScale *= 2 * Double.pi.squareRoot() * max(sigma, 0.5)
        }
        // Encoded-space standard deviation at mid-tones. Below the reference size (screen
        // previews, thumbnails) grain is what a downscaled full-size photo would show: the
        // downscale box (σ ≈ 0.29 / k reference pixels) averages grain of size σ0 away.
        let sigma0 = 0.55 + 1.6 * size
        let visible = { (k: Double) in sigma0 / (sigma0 * sigma0 + pow(0.29 / k, 2)).squareRoot() }
        let downscale = k < 1 ? visible(k) / visible(1) : 1
        let strength = amount * 0.0007 * stdScale * downscale
        noise = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0),
        ]).cropped(to: extent)

        // Tone mask m = 4·v·(1−v) on luma (peaks at mid-tones), floored so shadows keep some grain.
        let luma = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
            "inputGVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
            "inputBVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ]).applyingFilter("CIColorClamp")
        let inverse = luma.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: -1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: -1, w: 0),
            "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0),
        ])
        let mask = luma.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: inverse])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 3.4, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 3.4, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 3.4, w: 0),
                "inputBiasVector": CIVector(x: 0.15, y: 0.15, z: 0.15, w: 0),
            ])
        let shaped = noise.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        return add(shaped, to: image)
    }
}

/// Crop, rotation and flips from the recipe.
enum Geometry {
    static func apply(_ recipe: EditRecipe, to input: CIImage) -> CIImage {
        var image = input
        let o = recipe.orientation
        if o.flipHorizontal { image = image.oriented(.upMirrored) }
        if o.flipVertical { image = image.oriented(.downMirrored) }
        switch ((o.quarterTurns % 4) + 4) % 4 {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        if let crop = recipe.crop {
            let e = image.extent
            if crop.straighten != 0 {
                let r = CGFloat(crop.straighten * .pi / 180)
                let c = CGPoint(x: e.midX, y: e.midY)
                // Scale up just enough that the rotated image still covers the frame (no
                // empty or smeared corners).
                let cosA = abs(cos(r)), sinA = abs(sin(r))
                let scale = max(cosA + (e.height / e.width) * sinA, cosA + (e.width / e.height) * sinA)
                image = image.clampedToExtent()
                    .transformed(by: CGAffineTransform(translationX: -c.x, y: -c.y)
                        .concatenating(CGAffineTransform(rotationAngle: r))
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
                    .cropped(to: e)
            }
            // Crop is top-left origin; Core Image is bottom-left.
            let rect = CGRect(x: e.width * crop.x, y: e.height * (1 - crop.y - crop.height),
                              width: e.width * crop.width, height: e.height * crop.height).integral
            image = image.cropped(to: rect)
            image = image.transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        }
        return image
    }
}
