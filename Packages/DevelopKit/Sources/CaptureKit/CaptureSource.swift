import CoreGraphics
import CoreImage
import DevelopCore
import Foundation

/// A physical camera the user can pick.
public struct CameraLens: Hashable, Sendable, Identifiable {
    public enum Position: String, Sendable { case back, front }
    public var id: String
    public var position: Position
    /// Zoom factor relative to the main wide camera (0.5, 1, 2, 3, 4, 5…).
    public var zoomFactor: Double
    /// Whether this camera can record Bayer RAW. If not, captures use the processed fallback.
    public var supportsRAW: Bool
    public var supportsFlash: Bool

    public init(id: String, position: Position, zoomFactor: Double, supportsRAW: Bool, supportsFlash: Bool) {
        self.id = id; self.position = position; self.zoomFactor = zoomFactor
        self.supportsRAW = supportsRAW; self.supportsFlash = supportsFlash
    }

    public var label: String {
        if position == .front { return "Front" }
        return zoomFactor < 1 ? ".5" : (zoomFactor == zoomFactor.rounded() ? "\(Int(zoomFactor))×" : String(format: "%.1f×", zoomFactor))
    }
}

public struct CaptureCapabilities: Sendable {
    public var lenses: [CameraLens]
    public var exposureBiasRange: ClosedRange<Double>
    public init(lenses: [CameraLens], exposureBiasRange: ClosedRange<Double>) {
        self.lenses = lenses; self.exposureBiasRange = exposureBiasRange
    }
}

public enum FlashMode: String, Codable, CaseIterable, Sendable { case off, auto, on }

public enum AspectRatio: String, Codable, CaseIterable, Sendable {
    case fourThree = "4:3", threeTwo = "3:2", square = "1:1", sixteenNine = "16:9"
    /// Long edge ÷ short edge.
    public var value: Double {
        switch self { case .fourThree: 4.0 / 3; case .threeTwo: 1.5; case .square: 1; case .sixteenNine: 16.0 / 9 }
    }
}

public struct CaptureConfiguration: Sendable, Equatable {
    public var lensID: String?
    public var flash: FlashMode = .off
    /// Auto-exposure bias from the selected look (EV).
    public var lookMeteringBias: Double = 0
    public init(lensID: String? = nil, flash: FlashMode = .off, lookMeteringBias: Double = 0) {
        self.lensID = lensID; self.flash = flash; self.lookMeteringBias = lookMeteringBias
    }
}

/// One live viewfinder frame: display-referred, upright. The UI applies the preview look cube.
public struct PreviewFrame: @unchecked Sendable {
    public var image: CIImage
    public var timestamp: TimeInterval
    /// Current exposure info for the Night suggestion and HUD.
    public var exposureDuration: Double?
    public var iso: Double?
    public init(image: CIImage, timestamp: TimeInterval, exposureDuration: Double? = nil, iso: Double? = nil) {
        self.image = image; self.timestamp = timestamp; self.exposureDuration = exposureDuration; self.iso = iso
    }
}

public struct CaptureRequest: Sendable {
    public var recipe: EditRecipe
    public var burstID: UUID?
    public var aspect: AspectRatio
    public init(recipe: EditRecipe, burstID: UUID? = nil, aspect: AspectRatio = .fourThree) {
        self.recipe = recipe; self.burstID = burstID; self.aspect = aspect
    }
}

/// What a capture returns: the original's bytes and what we know about it.
public struct CapturedPhoto: Sendable {
    public enum Kind: String, Codable, Sendable { case bayerRAW, processed }
    public var data: Data
    public var kind: Kind
    /// File extension for the original ("dng", "heic").
    public var fileExtension: String
    public var captureDate: Date
    public var lensLabel: String
    public var iso: Double?
    public var exposureDuration: Double?
    public init(data: Data, kind: Kind, fileExtension: String, captureDate: Date = Date(), lensLabel: String,
                iso: Double? = nil, exposureDuration: Double? = nil) {
        self.data = data; self.kind = kind; self.fileExtension = fileExtension; self.captureDate = captureDate
        self.lensLabel = lensLabel; self.iso = iso; self.exposureDuration = exposureDuration
    }
}

public enum CaptureError: Error, Equatable, Sendable {
    case notAuthorized
    case unavailable(String)
    case interrupted
    case captureFailed(String)
}

/// The camera, real or mock (ARCHITECTURE §3.1). Implementations own their threading;
/// every method is safe to call from any context.
public protocol CaptureSource: AnyObject, Sendable {
    func capabilities() async -> CaptureCapabilities
    func start() async throws
    func stop() async
    func configure(_ configuration: CaptureConfiguration) async throws
    /// Point in normalised preview coordinates (0…1, top-left origin).
    func focusAndExpose(at point: CGPoint, lock: Bool) async
    func setExposureBias(_ ev: Double) async
    /// Live frames. Each call returns a new stream; finishing the stream stops delivery to it.
    func previewFrames() -> AsyncStream<PreviewFrame>
    func capture(_ request: CaptureRequest) async throws -> CapturedPhoto
}
