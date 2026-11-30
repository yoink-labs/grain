import CoreImage
import DevelopCore
import DevelopKit
import Foundation
import ImageIO
import os
import Synchronization

/// Camera stand-in for the Simulator, SwiftUI previews and UI tests (no camera there).
///
/// Preview frames are a slowly panning neutral develop of a fixture RAW (or a generated
/// test chart if no fixture is bundled). `capture` returns the fixture's DNG bytes, so the
/// whole capture → library → develop path is exercised with real RAW data.
///
/// Frames report the preview fixture's own EXIF exposure (ISO, shutter, f-number), so the
/// Night suggestion reacts to the scene like it would on a phone: a daylight fixture meters
/// bright, a night fixture meters dark. Put a night fixture first to test low light.
public final class MockCaptureSource: CaptureSource {
    private struct State {
        var running = false
        var bias = 0.0
        var continuations: [UUID: AsyncStream<PreviewFrame>.Continuation] = [:]
        var task: Task<Void, Never>?
        var nextFixture = 0
        var lensID = "mock.wide"
    }

    private let state = Mutex(State())
    private let fixtures: [URL]
    private let frameRate: Double
    private let base: CIImage
    /// Exposure of the fixture shown in the preview (nil for the generated chart).
    private let previewMetering: Metering?

    public static let lenses = [
        CameraLens(id: "mock.ultra", position: .back, zoomFactor: 0.5, supportsRAW: true, supportsFlash: false),
        CameraLens(id: "mock.wide", position: .back, zoomFactor: 1, supportsRAW: true, supportsFlash: true),
        CameraLens(id: "mock.front", position: .front, zoomFactor: 1, supportsRAW: false, supportsFlash: false),
    ]

    /// - Parameter fixtures: RAW files to "capture" (round-robin). The first one is the preview.
    ///   Empty = generated chart only.
    public init(fixtures: [URL], frameRate: Double = 30) {
        self.fixtures = fixtures
        self.frameRate = frameRate
        previewMetering = fixtures.first.flatMap(Metering.init(contentsOf:))
        let log = Logger(subsystem: "dev.yoinklabs.camera", category: "mock")
        var developed: CIImage?
        if let first = fixtures.first {
            do {
                // Preview frames are display-referred, like AVCaptureVideoDataOutput's. Render once to
                // a bitmap so per-frame work doesn't re-decode the RAW.
                let (img, info) = try Developer.shared.develop(.rawFile(first), recipe: EditRecipe(look: .neutral),
                                                               options: DevelopOptions.screen(1600))
                let cg = try Developer.shared.cgImage(img)
                developed = CIImage(cgImage: cg)
                log.info("mock preview from \(first.lastPathComponent, privacy: .public), decoder \(info.decoderVersion ?? "?", privacy: .public)")
            } catch {
                log.error("mock fixture develop failed: \(String(describing: error), privacy: .public)")
            }
        } else {
            log.info("no mock fixtures bundled; using test chart")
        }
        base = developed ?? MockCaptureSource.testChart()
    }

    public func capabilities() async -> CaptureCapabilities {
        CaptureCapabilities(lenses: Self.lenses, exposureBiasRange: -3...3)
    }

    public func start() async throws {
        let alreadyRunning = state.withLock { s -> Bool in
            defer { s.running = true }
            return s.running
        }
        guard !alreadyRunning else { return }
        let interval = 1 / frameRate
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let start = Date()
            while !Task.isCancelled, let self {
                let t = Date().timeIntervalSince(start)
                self.emit(self.frame(at: t))
                try? await Task.sleep(for: .seconds(interval))
            }
        }
        state.withLock { $0.task = task }
    }

    public func stop() async {
        let task = state.withLock { s -> Task<Void, Never>? in
            s.running = false
            defer { s.task = nil }
            return s.task
        }
        task?.cancel()
    }

    public func configure(_ configuration: CaptureConfiguration) async throws {
        state.withLock { s in if let id = configuration.lensID { s.lensID = id } }
    }

    public func focusAndExpose(at point: CGPoint, lock: Bool) async {}

    public func setExposureBias(_ ev: Double) async {
        state.withLock { $0.bias = ev }
    }

    public func previewFrames() -> AsyncStream<PreviewFrame> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<PreviewFrame>.makeStream(bufferingPolicy: .bufferingNewest(1))
        state.withLock { $0.continuations[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    public func capture(_ request: CaptureRequest) async throws -> CapturedPhoto {
        let (index, lensID) = state.withLock { s -> (Int, String) in
            defer { s.nextFixture += 1 }
            return (s.nextFixture, s.lensID)
        }
        let lens = Self.lenses.first { $0.id == lensID } ?? Self.lenses[1]
        try await Task.sleep(for: .milliseconds(120))   // feels like a shutter
        guard !fixtures.isEmpty else {
            // No fixtures: return the chart as a processed HEIF.
            let data = try Developer.shared.encode(Self.testChart(), settings: ExportSettings(format: .heif, quality: 0.9))
            return CapturedPhoto(data: data, kind: .processed, fileExtension: "heic", lensLabel: lens.label)
        }
        let url = fixtures[index % fixtures.count]
        let data = try Data(contentsOf: url)
        let metering = Metering(contentsOf: url)
        return CapturedPhoto(data: data, kind: .bayerRAW, fileExtension: url.pathExtension.lowercased(),
                             lensLabel: lens.label, iso: metering?.iso, exposureDuration: metering?.exposureDuration)
    }

    /// The preview fixture's exposure as the mock reports it with every frame.
    public var previewSceneEV100: Double? {
        previewMetering.map { SceneLight.ev100(iso: $0.iso, exposureDuration: $0.exposureDuration, aperture: $0.aperture) }
    }

    /// Exposure recorded in a RAW file's EXIF.
    struct Metering {
        var iso: Double
        var exposureDuration: Double
        var aperture: Double

        init?(contentsOf url: URL) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                  let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue,
                  let duration = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue,
                  iso > 0, duration > 0 else { return nil }
            self.iso = iso
            self.exposureDuration = duration
            self.aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue ?? SceneLight.typicalAperture
        }
    }

    // MARK: Frames

    private func emit(_ frame: PreviewFrame) {
        let targets = state.withLock { Array($0.continuations.values) }
        for c in targets { c.yield(frame) }
    }

    /// A gentle pan and zoom over the base image so the viewfinder feels alive.
    private func frame(at t: TimeInterval) -> PreviewFrame {
        let bias = state.withLock { $0.bias }
        let e = base.extent
        let zoom = 1.08 + 0.04 * sin(t * 0.21)
        let dx = e.width * 0.03 * sin(t * 0.33), dy = e.height * 0.02 * cos(t * 0.27)
        var img = base
            .transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
                .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
                .concatenating(CGAffineTransform(translationX: e.midX + dx, y: e.midY + dy)))
            .cropped(to: e)
        if bias != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: bias]) }
        // Exposure compensation brightens the frame by raising the (simulated) exposure time.
        let m = previewMetering
        return PreviewFrame(image: img, timestamp: t, exposureDuration: m.map { $0.exposureDuration * pow(2, bias) },
                            iso: m?.iso, aperture: m?.aperture)
    }

    /// Procedural scene for when no fixture is available: gray ramp, colour patches, sky gradient.
    public static func testChart(size: CGSize = CGSize(width: 1600, height: 1200)) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let sky = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: size.height * 0.4),
            "inputPoint1": CIVector(x: 0, y: size.height),
            "inputColor0": CIColor(red: 0.85, green: 0.82, blue: 0.75),
            "inputColor1": CIColor(red: 0.35, green: 0.52, blue: 0.78),
        ])!.outputImage!.cropped(to: rect)
        var image = sky
        let colors: [CIColor] = [
            CIColor(red: 0.45, green: 0.32, blue: 0.27), CIColor(red: 0.76, green: 0.59, blue: 0.51),
            CIColor(red: 0.38, green: 0.48, blue: 0.62), CIColor(red: 0.35, green: 0.42, blue: 0.26),
            CIColor(red: 0.85, green: 0.47, blue: 0.17), CIColor(red: 0.69, green: 0.21, blue: 0.24),
        ]
        let w = size.width / CGFloat(colors.count)
        for (i, c) in colors.enumerated() {
            let patch = CIImage(color: c).cropped(to: CGRect(x: CGFloat(i) * w + 8, y: size.height * 0.2, width: w - 16, height: size.height * 0.18))
            image = patch.composited(over: image)
        }
        for i in 0..<10 {
            let v = CGFloat(i) / 9
            let patch = CIImage(color: CIColor(red: v, green: v, blue: v))
                .cropped(to: CGRect(x: CGFloat(i) * size.width / 10, y: 0, width: size.width / 10, height: size.height * 0.18))
            image = patch.composited(over: image)
        }
        return image
    }
}
