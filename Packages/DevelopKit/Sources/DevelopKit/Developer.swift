import CoreImage
import CoreImage.CIFilterBuiltins
import DevelopCore
import Foundation
import Synchronization

/// Options for one develop.
public struct DevelopOptions: Sendable {
    /// Longest edge of the output in pixels; nil = full resolution.
    public var maxDimension: Int?
    /// Fast demosaic for instant review.
    public var draft = false
    /// Cube resolution: 33 for interactive work, 65 for export.
    public var cubeSize = 65
    public var applySharpening = true
    public var applyGrain = true
    public var applyHalation = true
    /// Specific RAW decoder version; nil = newest.
    public var decoderVersion: String?

    public init(maxDimension: Int? = nil, draft: Bool = false, cubeSize: Int = 65) {
        self.maxDimension = maxDimension
        self.draft = draft
        self.cubeSize = cubeSize
    }

    public static let export = DevelopOptions()
    public static func screen(_ maxDimension: Int) -> DevelopOptions { DevelopOptions(maxDimension: maxDimension, cubeSize: 33) }
}

/// The development pipeline (ARCHITECTURE §4): RAW → scene-linear → halation → look cube →
/// geometry → resize → output sharpening → grain. Thread-safe; share one instance.
public final class Developer: Sendable {
    public static let shared = Developer()

    public let context: CIContext
    public static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    /// Cube-root → `Shaper` encoding, as `CIColorCurves` data (RGB float triplets).
    static let shaperCurve: Data = Shaper.curveTable().withUnsafeBufferPointer { Data(buffer: $0) }
    public static let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    private let cubes = Mutex<[CubeKey: LookCube]>([:])
    private let decoder = RAWDecoder()

    struct CubeKey: Hashable {
        let parameters: LookParameters
        let size: Int
        let displayDomain: DisplayToScene?
    }

    public init(context: CIContext? = nil) {
        self.context = context ?? CIContext(options: [
            .workingColorSpace: Developer.workingSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .name: "develop",
        ])
    }

    // MARK: Develop

    /// Returns the developed image (lazy CIImage in working space) plus source info.
    public func develop(_ source: DevelopSource, recipe: EditRecipe, options: DevelopOptions = .export) throws -> (CIImage, SourceInfo) {
        let params = recipe.resolvedParameters
        var scene: CIImage
        var info: SourceInfo

        switch source {
        case .rawFile, .rawData:
            let probe = try decoder.inspect(source)
            var settings = RAWDecoder.Settings()
            if let maxDim = options.maxDimension {
                let longest = max(probe.nativeSize.width, probe.nativeSize.height)
                settings.scaleFactor = min(1, Double(maxDim) / Double(longest))
            }
            settings.draft = options.draft
            settings.luminanceNoiseReduction = params.detail.noiseReduction(iso: probe.iso) * recipe.noiseReduction.multiplier
            settings.decoderVersion = options.decoderVersion
            (scene, info) = try decoder.decode(source, settings: settings)
        case .processed(let url):
            guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw DevelopError.decodeFailed(url.lastPathComponent)
            }
            // Estimate scene-linear from the display-referred image.
            scene = applyCube(img, cube: cube(for: params, size: options.cubeSize, displayDomain: .neutralInverse), shaped: false)
            info = SourceInfo(iso: nil, cameraModel: nil, nativeSize: img.extent.size, decoderVersion: nil, isRAW: false)
            scene = scaleToFit(scene, maxDimension: options.maxDimension)
            return (finish(scene, recipe: recipe, params: params, options: options, lookAlreadyApplied: true, iso: nil), info)
        }

        scene = scaleToFit(scene, maxDimension: options.maxDimension)
        return (finish(scene, recipe: recipe, params: params, options: options, lookAlreadyApplied: false, iso: info.iso), info)
    }

    func finish(_ sceneIn: CIImage, recipe: EditRecipe, params: LookParameters, options: DevelopOptions, lookAlreadyApplied: Bool, iso: Double?) -> CIImage {
        var image = sceneIn
        let shortEdge = Double(min(image.extent.width, image.extent.height))

        if !lookAlreadyApplied {
            if options.applyHalation, params.texture.halationAmount > 0 {
                image = Effects.halation(image, amount: params.texture.halationAmount, threshold: params.texture.halationThreshold, shortEdge: shortEdge)
            }
            image = applyCube(image, cube: cube(for: params, size: options.cubeSize), shaped: true)
        }

        image = Geometry.apply(recipe, to: image)

        // Output sharpening and grain happen in display-encoded space, after resizing.
        image = image.applyingFilter("CILinearToSRGBToneCurve")
        image = Effects.clarity(image, amount: params.detail.clarity, shortEdge: shortEdge)
        if options.applySharpening {
            image = Effects.sharpen(image, amount: params.detail.sharpen * recipe.sharpen.multiplier, shortEdge: shortEdge)
        }
        let grainAmount = params.texture.grain(iso: iso)
        if options.applyGrain, grainAmount > 0 {
            image = Effects.grain(image, amount: grainAmount, size: params.texture.grainSize,
                                  seed: recipe.grainSeed, shortEdge: shortEdge)
        }
        image = image.applyingFilter("CISRGBToneCurveToLinear")
        return image
    }

    /// The RAW developed with Apple's own default processing (boost, local tone mapping,
    /// contrast, sharpening at their defaults). Benchmark only: what a normal camera app gives.
    public func appleDefault(_ source: DevelopSource, maxDimension: Int?) throws -> CIImage {
        let filter = try decoder.makeFilter(source)
        if let maxDimension {
            let longest = max(filter.nativeSize.width, filter.nativeSize.height)
            filter.scaleFactor = Float(min(1, Double(maxDimension) / Double(longest)))
        }
        guard let image = filter.outputImage, !image.extent.isEmpty else {
            throw DevelopError.renderFailed("apple default develop")
        }
        return scaleToFit(image, maxDimension: maxDimension)
    }

    // MARK: Edit session

    /// A decoded, screen-sized scene image kept in memory so the editor can re-render a recipe
    /// in milliseconds (look, sliders, crop) without decoding the RAW again.
    public final class EditSession: @unchecked Sendable {
        public let info: SourceInfo
        let scene: CIImage
        let lookAlreadyApplied: Bool
        public let noiseReduction: NoiseReductionLevel
        init(info: SourceInfo, scene: CIImage, lookAlreadyApplied: Bool, noiseReduction: NoiseReductionLevel) {
            self.info = info; self.scene = scene; self.lookAlreadyApplied = lookAlreadyApplied; self.noiseReduction = noiseReduction
        }
    }

    /// Decodes `source` once at `maxDimension` (scene-linear) and caches the pixels.
    public func makeSession(_ source: DevelopSource, recipe: EditRecipe, maxDimension: Int) throws -> EditSession {
        let params = recipe.resolvedParameters
        switch source {
        case .processed(let url):
            // Processed originals: the look is applied in display space, so keep the source as-is.
            guard let raw = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw DevelopError.decodeFailed(url.lastPathComponent)
            }
            let info = SourceInfo(iso: nil, cameraModel: nil, nativeSize: raw.extent.size, decoderVersion: nil, isRAW: false)
            let scaled = scaleToFit(raw, maxDimension: maxDimension)
            return EditSession(info: info, scene: try materialise(scaled), lookAlreadyApplied: true, noiseReduction: recipe.noiseReduction)
        case .rawFile, .rawData:
            let probe = try decoder.inspect(source)
            var settings = RAWDecoder.Settings()
            let longest = max(probe.nativeSize.width, probe.nativeSize.height)
            settings.scaleFactor = min(1, Double(maxDimension) / Double(longest))
            settings.luminanceNoiseReduction = params.detail.noiseReduction(iso: probe.iso) * recipe.noiseReduction.multiplier
            let (scene, info) = try decoder.decode(source, settings: settings)
            return EditSession(info: info, scene: try materialise(scaleToFit(scene, maxDimension: maxDimension)),
                               lookAlreadyApplied: false, noiseReduction: recipe.noiseReduction)
        }
    }

    /// Renders `recipe` from a session (fast: cube + effects on cached pixels).
    public func render(_ session: EditSession, recipe: EditRecipe, cubeSize: Int = 33) -> CIImage {
        let params = recipe.resolvedParameters
        var options = DevelopOptions.screen(Int(max(session.scene.extent.width, session.scene.extent.height)))
        options.cubeSize = cubeSize
        if session.lookAlreadyApplied {
            let scene = applyCube(session.scene, cube: cube(for: params, size: cubeSize, displayDomain: .neutralInverse), shaped: false)
            return finish(scene, recipe: recipe, params: params, options: options, lookAlreadyApplied: true, iso: nil)
        }
        return finish(session.scene, recipe: recipe, params: params, options: options, lookAlreadyApplied: false, iso: session.info.iso)
    }

    /// Renders a lazy image into memory (half-float, linear working space) so later renders reuse the pixels.
    func materialise(_ image: CIImage) throws -> CIImage {
        let r = image.extent.integral
        let rowBytes = Int(r.width) * 8
        var data = Data(count: rowBytes * Int(r.height))
        data.withUnsafeMutableBytes { buf in
            context.render(image, toBitmap: buf.baseAddress!, rowBytes: rowBytes, bounds: r, format: .RGBAh, colorSpace: Developer.workingSpace)
        }
        return CIImage(bitmapData: data, bytesPerRow: rowBytes, size: r.size, format: .RGBAh, colorSpace: Developer.workingSpace)
    }

    // MARK: Preview look

    /// Applies a look to a display-referred frame (camera preview, processed capture) through a
    /// small cube baked as `look ∘ displayToScene` (ARCHITECTURE §4.3). Cheap enough per frame.
    public func previewLook(_ frame: CIImage, parameters: LookParameters,
                            displayToScene: DisplayToScene = .neutralInverse, cubeSize: Int = 33) -> CIImage {
        let looked = applyCube(frame, cube: cube(for: parameters, size: cubeSize, displayDomain: displayToScene), shaped: false)
        guard parameters.detail.clarity > 0 else { return looked }
        // Same local contrast as the develop, so the viewfinder matches the photo.
        let shortEdge = Double(min(looked.extent.width, looked.extent.height))
        return Effects.clarity(looked.applyingFilter("CILinearToSRGBToneCurve"), amount: parameters.detail.clarity, shortEdge: shortEdge)
            .applyingFilter("CISRGBToneCurveToLinear")
    }

    // MARK: Cube

    public func cube(for params: LookParameters, size: Int, displayDomain: DisplayToScene? = nil) -> LookCube {
        let key = CubeKey(parameters: params, size: size, displayDomain: displayDomain)
        if let cached = cubes.withLock({ $0[key] }) { return cached }
        let engine = LookEngine(params)
        let cube = LookCube.bake(engine, size: size, domain: displayDomain.map { .displayEncoded($0) } ?? .sceneShaped)
        cubes.withLock { cache in
            if cache.count > 24 { cache.removeAll() }
            cache[key] = cube
        }
        return cube
    }

    /// Applies a cube. `shaped`: input is scene-linear and goes through the `Shaper` first.
    /// Unshaped cubes take display-encoded input (the cube's output is display-encoded too).
    func applyCube(_ image: CIImage, cube: LookCube, shaped: Bool) -> CIImage {
        var input = image
        if shaped {
            // x → Shaper.encode(x): cube root of x / maxLinear, then a 1D curve to the log encoding.
            let s = CGFloat(1 / Shaper.maxLinear)
            input = input
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: s, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: s, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: s, w: 0),
                ])
                .applyingFilter("CIColorClamp", parameters: [
                    "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
                ])
                .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / Shaper.preGamma])
                .applyingFilter("CIColorCurves", parameters: [
                    "inputCurvesData": Self.shaperCurve,
                    "inputCurvesDomain": CIVector(x: 0, y: 1),
                    "inputColorSpace": Developer.workingSpace,
                ])
        } else {
            input = input.applyingFilter("CILinearToSRGBToneCurve")
                .applyingFilter("CIColorClamp", parameters: [
                    "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
                ])
        }
        let f = CIFilter.colorCube()
        f.inputImage = input
        f.cubeDimension = Float(cube.size)
        f.cubeData = cube.byteData
        var out = f.outputImage ?? image
        if !shaped {
            // Display-encoded cube output → linear for the rest of the pipeline.
            out = out.applyingFilter("CISRGBToneCurveToLinear")
        }
        return out
    }

    func scaleToFit(_ image: CIImage, maxDimension: Int?) -> CIImage {
        guard let maxDimension else { return image }
        let longest = max(image.extent.width, image.extent.height)
        guard longest > CGFloat(maxDimension) + 1 else { return image }
        let scale = CGFloat(maxDimension) / longest
        let f = CIFilter.lanczosScaleTransform()
        f.inputImage = image
        f.scale = Float(scale)
        f.aspectRatio = 1
        return f.outputImage ?? image
    }

    // MARK: Render

    /// Renders to a CGImage in Display P3 (8-bit) — for thumbnails, contact sheets, UI.
    public func cgImage(_ image: CIImage) throws -> CGImage {
        guard let cg = context.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: Developer.outputSpace) else {
            throw DevelopError.renderFailed("createCGImage")
        }
        return cg
    }
}
