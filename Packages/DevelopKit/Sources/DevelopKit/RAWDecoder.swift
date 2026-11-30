import CoreImage
import DevelopCore
import Foundation
import ImageIO

public enum DevelopError: Error, CustomStringConvertible {
    case unsupportedFile(String)
    case decodeFailed(String)
    case renderFailed(String)

    public var description: String {
        switch self {
        case .unsupportedFile(let s): "Unsupported file: \(s)"
        case .decodeFailed(let s): "Couldn't decode: \(s)"
        case .renderFailed(let s): "Couldn't render: \(s)"
        }
    }
}

/// Where a develop starts from.
public enum DevelopSource: Sendable {
    /// A RAW / DNG file on disk.
    case rawFile(URL)
    /// RAW bytes in memory (fresh capture). `typeHint` is a UTType identifier such as "com.adobe.raw-image".
    case rawData(Data, typeHint: String)
    /// A display-referred image (processed capture, camera without RAW, preview frame).
    case processed(URL)
}

/// Metadata the pipeline needs from the original.
public struct SourceInfo: Sendable {
    public var iso: Double?
    public var cameraModel: String?
    public var nativeSize: CGSize
    public var decoderVersion: String?
    public var isRAW: Bool
}

/// Decodes RAW files into scene-linear images in the context's working space (linear Display P3).
public struct RAWDecoder: Sendable {
    public struct Settings: Sendable {
        /// Fraction of full resolution to decode (previews, thumbnails).
        public var scaleFactor: Double = 1
        /// Fast, lower-quality demosaic for instant review.
        public var draft = false
        /// Luminance noise reduction 0…1 (decoder's own NR).
        public var luminanceNoiseReduction: Double = 0.1
        /// Decoder sharpening; we do our own output sharpening, so keep this low.
        public var decoderSharpness: Double = 0.1
        /// Specific decoder version (e.g. "9"); nil = newest supported.
        public var decoderVersion: String? = nil
        public init() {}
    }

    public init() {}

    /// Creates a configured `CIRAWFilter`. Throws if the file isn't a RAW Core Image can decode.
    public func makeFilter(_ source: DevelopSource) throws -> CIRAWFilter {
        let filter: CIRAWFilter?
        switch source {
        case .rawFile(let url):
            filter = CIRAWFilter(imageURL: url)
        case .rawData(let data, let hint):
            filter = CIRAWFilter(imageData: data, identifierHint: hint)
        case .processed(let url):
            throw DevelopError.unsupportedFile("\(url.lastPathComponent) is not RAW")
        }
        guard let filter else { throw DevelopError.unsupportedFile("not a supported RAW file") }
        return filter
    }

    /// Scene-linear image + metadata. Apple's look processing is switched off so we own tone and colour.
    /// Tries the requested (or newest) decoder first, then older ones: a decoder whose on-demand
    /// resources aren't present (e.g. RAW 9 models in the Simulator) yields no image.
    public func decode(_ source: DevelopSource, settings: Settings) throws -> (CIImage, SourceInfo) {
        let probe = try makeFilter(source)
        // The file's default decoder first: it is the one Apple validated for this camera.
        // Forcing the newest decoder (e.g. "9.dng" on older files) can silently decode with the
        // wrong colour (a strong green cast on iPhone 8 / 7 Plus DNGs), so newer versions are only
        // a fallback for when the default produces no image.
        var versions = [probe.decoderVersion] + probe.supportedDecoderVersions.reversed().filter { $0 != probe.decoderVersion }
        if let wanted = settings.decoderVersion, let i = versions.firstIndex(where: { $0.rawValue == wanted }) {
            versions.insert(versions.remove(at: i), at: 0)
        }
        var tried: [String] = []
        for version in versions {
            let filter = try makeFilter(source)
            filter.decoderVersion = version
            configure(filter, settings)
            if let image = filter.outputImage, !image.extent.isEmpty, !image.extent.isInfinite {
                let info = SourceInfo(iso: Self.iso(from: filter.properties), cameraModel: Self.model(from: filter.properties),
                                      nativeSize: filter.nativeSize, decoderVersion: version.rawValue, isRAW: true)
                return (image, info)
            }
            tried.append(version.rawValue)
        }
        throw DevelopError.decodeFailed("no decoder produced an image (tried \(tried.joined(separator: ", ")))")
    }

    private func configure(_ filter: CIRAWFilter, _ settings: Settings) {
        // Scene-referred linear output (WWDC21 "Capture and process ProRAW images").
        filter.boostAmount = 0
        filter.boostShadowAmount = 0
        if filter.isLocalToneMapSupported { filter.localToneMapAmount = 0 }
        if filter.isContrastSupported { filter.contrastAmount = 0 }
        filter.extendedDynamicRangeAmount = 0
        if #available(iOS 26.0, macOS 26.0, *), filter.isHighlightRecoverySupported {
            filter.isHighlightRecoveryEnabled = true
        }
        if filter.isLensCorrectionSupported { filter.isLensCorrectionEnabled = true }
        if filter.isGamutMappingEnabled { filter.isGamutMappingEnabled = false }   // we gamut-map in the look
        if filter.isSharpnessSupported { filter.sharpnessAmount = Float(settings.decoderSharpness) }
        if filter.isLuminanceNoiseReductionSupported {
            filter.luminanceNoiseReductionAmount = Float(settings.luminanceNoiseReduction)
        }
        filter.scaleFactor = Float(min(max(settings.scaleFactor, 0.02), 1))
        filter.isDraftModeEnabled = settings.draft
    }

    /// Reads ISO and size without decoding pixels.
    public func inspect(_ source: DevelopSource) throws -> SourceInfo {
        let filter = try makeFilter(source)
        return SourceInfo(iso: Self.iso(from: filter.properties), cameraModel: Self.model(from: filter.properties),
                          nativeSize: filter.nativeSize, decoderVersion: filter.supportedDecoderVersions.last?.rawValue, isRAW: true)
    }

    static func iso(from props: [AnyHashable: Any]) -> Double? {
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        if let list = exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let first = list.first {
            return first.doubleValue
        }
        return nil
    }

    static func model(from props: [AnyHashable: Any]) -> String? {
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        return tiff?[kCGImagePropertyTIFFModel as String] as? String
    }
}
