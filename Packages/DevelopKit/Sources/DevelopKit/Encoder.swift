import CoreImage
import DevelopCore
import Foundation

public enum ExportFormat: String, Codable, CaseIterable, Sendable {
    case heif, jpeg
    public var fileExtension: String { self == .heif ? "heic" : "jpg" }
}

public struct ExportSettings: Codable, Hashable, Sendable {
    public var format: ExportFormat = .heif
    /// 0…1 compression quality.
    public var quality: Double = 0.92
    /// Longest edge in pixels; nil = full size.
    public var maxDimension: Int? = nil
    public var tenBit = false
    public init(format: ExportFormat = .heif, quality: Double = 0.92, maxDimension: Int? = nil, tenBit: Bool = false) {
        self.format = format; self.quality = quality; self.maxDimension = maxDimension; self.tenBit = tenBit
    }
}

extension Developer {
    /// Develops and encodes a finished file (Display P3, sharpened for its output size).
    public func export(_ source: DevelopSource, recipe: EditRecipe, settings: ExportSettings,
                       metadata: [String: Any] = [:]) throws -> Data {
        var options = DevelopOptions.export
        options.maxDimension = settings.maxDimension
        let (image, _) = try develop(source, recipe: recipe, options: options)
        return try encode(image, settings: settings, metadata: metadata)
    }

    public func encode(_ image: CIImage, settings: ExportSettings, metadata: [String: Any] = [:]) throws -> Data {
        let tagged = metadata.isEmpty ? image : image.settingProperties(metadata)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let opts: [CIImageRepresentationOption: Any] = [quality: settings.quality]
        let data: Data?
        switch settings.format {
        case .heif where settings.tenBit:
            data = try? context.heif10Representation(of: tagged, colorSpace: Developer.outputSpace, options: opts)
        case .heif:
            data = context.heifRepresentation(of: tagged, format: .RGBA8, colorSpace: Developer.outputSpace, options: opts)
        case .jpeg:
            data = context.jpegRepresentation(of: tagged, colorSpace: Developer.outputSpace, options: opts)
        }
        guard let data else { throw DevelopError.renderFailed("encode \(settings.format.rawValue)") }
        return data
    }
}
