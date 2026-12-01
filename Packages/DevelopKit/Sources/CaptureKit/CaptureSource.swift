import CoreGraphics
import CoreImage
import DevelopCore
import Foundation
import QuartzCore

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
    /// Exactly what the viewfinder shows, edge to edge (the shape of the screen).
    case full = "Full"
    case fourThree = "4:3", threeTwo = "3:2", square = "1:1", sixteenNine = "16:9"
    /// Long edge ÷ short edge; nil for `.full`, which follows the screen.
    public var value: Double? {
        switch self { case .full: nil; case .fourThree: 4.0 / 3; case .threeTwo: 1.5; case .square: 1; case .sixteenNine: 16.0 / 9 }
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
    /// Lens f-number, for scene brightness (`SceneLight`).
    public var aperture: Double?
    /// The camera that produced this frame, so the UI mirrors and cross-fades per frame, never
    /// by what the user just tapped (a stale frame from the old camera is never flipped).
    public var lensID: String?
    public var isFrontFacing: Bool
    public init(image: CIImage, timestamp: TimeInterval, exposureDuration: Double? = nil, iso: Double? = nil,
                aperture: Double? = nil, lensID: String? = nil, isFrontFacing: Bool = false) {
        self.image = image; self.timestamp = timestamp; self.exposureDuration = exposureDuration; self.iso = iso
        self.aperture = aperture; self.lensID = lensID; self.isFrontFacing = isFrontFacing
    }

    /// Scene brightness from the camera's auto exposure (nil until it reports).
    public var sceneEV100: Double? {
        guard let iso, let exposureDuration else { return nil }
        return SceneLight.ev100(iso: iso, exposureDuration: exposureDuration, aperture: aperture ?? SceneLight.typicalAperture)
    }
}

/// Scene brightness for the Night suggestion (SPEC §4.1, §7.3).
///
/// Auto exposure normalises the preview, so frame pixels can't tell day from night; the
/// exposure the camera chose can. EV at ISO 100 = log2(N² / t) − log2(ISO / 100).
/// Rough scale: sunlight 15, overcast 12, bright interior 8, dim room 5–6, lit street at
/// night 3–6 (cameras meter night scenes dark, so they read higher), candlelight 1–2.
/// Thresholds are first guesses from fixture EXIF; tune on device (PLAN M3).
public enum SceneLight {
    public static let typicalAperture = 1.8
    /// Show the Night chip at or below this…
    public static let lowLightEV = 6.0
    /// …and hide it again only once the scene is brighter than this (hysteresis).
    public static let brightEV = 7.0

    public static func ev100(iso: Double, exposureDuration: Double, aperture: Double) -> Double {
        guard iso > 0, exposureDuration > 0, aperture > 0 else { return .infinity }
        return log2(aperture * aperture / exposureDuration) - log2(iso / 100)
    }

    /// Next low-light state given the current one and a new reading.
    public static func isLowLight(ev: Double, wasLowLight: Bool) -> Bool {
        wasLowLight ? ev < brightEV : ev <= lowLightEV
    }
}

public struct CaptureRequest: Sendable {
    public var recipe: EditRecipe
    public var burstID: UUID?
    public init(recipe: EditRecipe, burstID: UUID? = nil) {
        self.recipe = recipe; self.burstID = burstID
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
    /// Clockwise quarter turns from the preview's orientation to the photo's (non-zero only when
    /// the interface doesn't follow the device, e.g. rotation lock): the viewfinder crop is
    /// rotated by this much before it goes into the recipe.
    public var quarterTurnsFromPreview: Int
    public init(data: Data, kind: Kind, fileExtension: String, captureDate: Date = Date(), lensLabel: String,
                iso: Double? = nil, exposureDuration: Double? = nil, quarterTurnsFromPreview: Int = 0) {
        self.data = data; self.kind = kind; self.fileExtension = fileExtension; self.captureDate = captureDate
        self.lensLabel = lensLabel; self.iso = iso; self.exposureDuration = exposureDuration
        self.quarterTurnsFromPreview = quarterTurnsFromPreview
    }
}

/// The interface orientation the viewfinder is drawn in (the mock picks a matching fixture).
public enum ViewfinderOrientation: String, Sendable {
    case portrait, portraitUpsideDown, landscapeLeft, landscapeRight
}

/// The layer the viewfinder draws into, reported each time it enters or leaves a window. The
/// real camera rotates preview frames for whichever screen that layer is on
/// (`AVCaptureDevice.RotationCoordinator`), so they're upright on the iPhone Duo's inner display
/// too, where the interface orientation isn't the phone's.
public struct ViewfinderLayer: @unchecked Sendable {
    public weak var layer: CALayer?
    /// False when the layer just left its window (the coordinator would report 0° for it).
    public var inWindow: Bool
    public init(_ layer: CALayer?, inWindow: Bool = true) { self.layer = layer; self.inWindow = inWindow }
}

/// Live pipeline counters, for the `-previewDebug` overlay and the no-frames watchdog log.
public struct CaptureDiagnostics: Sendable, Equatable {
    public var sessionRunning = false
    public var interrupted: String?
    public var framesDelivered = 0
    public var framesDropped = 0
    public var lastDropReason: String?
    /// Seconds since the last delivered frame (nil before the first).
    public var lastFrameAge: Double?
    public var bufferSize: CGSize = .zero
    public var recoveries = 0
    public var lastIssue: String?
    public init() {}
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
    /// The interface orientation the viewfinder is drawn in: the mock picks a matching fixture.
    func setInterfaceOrientation(_ orientation: ViewfinderOrientation) async
    /// The viewfinder's layer, once it's on screen: the real camera rotates preview frames for
    /// its screen (see `ViewfinderLayer`).
    func setViewfinderLayer(_ layer: ViewfinderLayer) async
    func diagnostics() async -> CaptureDiagnostics
}

/// Each source uses one of the two viewfinder hints and ignores the other.
public extension CaptureSource {
    func setInterfaceOrientation(_ orientation: ViewfinderOrientation) async {}
    func setViewfinderLayer(_ layer: ViewfinderLayer) async {}
}
