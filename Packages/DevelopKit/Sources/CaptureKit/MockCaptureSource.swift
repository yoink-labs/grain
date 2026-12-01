import CoreImage
import DevelopCore
import DevelopKit
import Foundation
import ImageIO
import os
import Synchronization

/// Camera stand-in for the Simulator, SwiftUI previews and UI tests (no camera there).
///
/// Preview frames are a neutral develop of the fixture RAW the next capture returns, framed
/// exactly like the capture (no pan or zoom), so the Simulator proves the viewfinder is what
/// you get. A generated test chart stands in if no fixture is bundled. `capture` returns the
/// fixture's DNG bytes, so the whole capture → library → develop path runs on real RAW data,
/// then the preview moves on to the next fixture.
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
        /// Developed previews by fixture index.
        var previews: [Int: CIImage] = [:]
        var shown = 0
        /// Interface orientation, when following it.
        var wantsPortrait: Bool?
        var delivered = 0
        var lastFrame: TimeInterval?
        var frameSize: CGSize = .zero
    }

    private let state = Mutex(State())
    private let fixtures: [URL]
    private let frameRate: Double
    private let chart: CIImage
    /// Exposure of the first fixture (nil for the generated chart).
    private let meterings: [Metering?]
    /// Whether each fixture is upright portrait (EXIF orientation 5–8).
    private let portrait: [Bool]
    private let followsOrientation: Bool

    public static let lenses = [
        CameraLens(id: "mock.ultra", position: .back, zoomFactor: 0.5, supportsRAW: true, supportsFlash: false),
        CameraLens(id: "mock.wide", position: .back, zoomFactor: 1, supportsRAW: true, supportsFlash: true),
        CameraLens(id: "mock.front", position: .front, zoomFactor: 1, supportsRAW: false, supportsFlash: false),
    ]

    /// - Parameter fixtures: RAW files to "capture" (round-robin). The first one is the preview.
    ///   Empty = generated chart only.
    /// - Parameter followsOrientation: Like a real camera, preview (and capture) a fixture in
    ///   the interface's orientation (portrait fixture in portrait, landscape in landscape).
    public init(fixtures: [URL], frameRate: Double = 30, followsOrientation: Bool = true) {
        self.fixtures = fixtures
        self.frameRate = frameRate
        self.followsOrientation = followsOrientation
        portrait = fixtures.map { url in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue else { return false }
            return (5...8).contains(o)
        }
        meterings = fixtures.map(Metering.init(contentsOf:))
        chart = MockCaptureSource.testChart()
        if let first = Self.developPreview(fixtures.first) { state.withLock { $0.previews[0] = first } }
    }

    /// Preview frames are display-referred, like AVCaptureVideoDataOutput's: a neutral develop
    /// of the whole RAW (same crop as the photo), rendered once to a bitmap.
    private static func developPreview(_ url: URL?) -> CIImage? {
        guard let url else { return nil }
        let log = Logger(subsystem: "dev.yoinklabs.camera", category: "mock")
        do {
            let (img, _) = try Developer.shared.develop(.rawFile(url), recipe: EditRecipe(look: .neutral),
                                                        options: DevelopOptions.screen(1600))
            return CIImage(cgImage: try Developer.shared.cgImage(img))
        } catch {
            log.error("mock fixture develop failed: \(String(describing: error), privacy: .public)")
            return nil
        }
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
        guard let id = configuration.lensID, id != state.withLock({ $0.lensID }) else { return }
        // A real camera takes a few hundred milliseconds to switch; the viewfinder holds and
        // blurs the old camera's last frame meanwhile.
        try? await Task.sleep(for: .milliseconds(400))
        state.withLock { $0.lensID = id }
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
        if !fixtures.isEmpty {
            let next = matching(from: index + 1)
            state.withLock { $0.nextFixture = next }
            preparePreview(next)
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
        let metering = meterings[index % fixtures.count]
        return CapturedPhoto(data: data, kind: .bayerRAW, fileExtension: url.pathExtension.lowercased(),
                             lensLabel: lens.label, iso: metering?.iso, exposureDuration: metering?.exposureDuration)
    }

    /// The first fixture's exposure, as the mock reports it with that fixture's frames.
    public var previewSceneEV100: Double? {
        (meterings.first ?? nil).map { SceneLight.ev100(iso: $0.iso, exposureDuration: $0.exposureDuration, aperture: $0.aperture) }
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

    /// Fixtures are already upright.
    public func setViewfinderLayer(_ layer: ViewfinderLayer) async {}

    public func setInterfaceOrientation(_ orientation: ViewfinderOrientation) async {
        guard followsOrientation, !fixtures.isEmpty else { return }
        let wantsPortrait = orientation == .portrait || orientation == .portraitUpsideDown
        let next = state.withLock { s -> Int in
            s.wantsPortrait = wantsPortrait
            return s.nextFixture
        }
        let match = matching(from: next)
        guard match != next % fixtures.count else { return }
        state.withLock { $0.nextFixture = match }
        preparePreview(match)
    }

    /// The first fixture from `index` on in the interface's orientation (or `index` itself).
    private func matching(from index: Int) -> Int {
        let count = fixtures.count
        guard followsOrientation, let wanted = state.withLock({ $0.wantsPortrait }) else { return index % count }
        return (0..<count).map { (index + $0) % count }.first { portrait[$0] == wanted } ?? index % count
    }

    /// Develops the next fixture's preview off the capture path, then shows it.
    private func preparePreview(_ index: Int) {
        let i = index % fixtures.count
        if state.withLock({ $0.previews[i] != nil }) { state.withLock { $0.shown = i }; return }
        let url = fixtures[i]
        Task.detached(priority: .utility) { [weak self] in
            guard let image = Self.developPreview(url) else { return }
            self?.state.withLock { $0.previews[i] = image; $0.shown = i }
        }
    }

    public func diagnostics() async -> CaptureDiagnostics {
        let now = ProcessInfo.processInfo.systemUptime
        return state.withLock { s in
            var d = CaptureDiagnostics()
            d.sessionRunning = s.running
            d.framesDelivered = s.delivered
            d.lastFrameAge = s.lastFrame.map { now - $0 }
            d.bufferSize = s.frameSize
            return d
        }
    }

    private func emit(_ frame: PreviewFrame) {
        let targets = state.withLock { s in
            s.delivered += 1
            s.lastFrame = ProcessInfo.processInfo.systemUptime
            s.frameSize = frame.image.extent.size
            return Array(s.continuations.values)
        }
        for c in targets { c.yield(frame) }
    }

    /// The whole fixture, exactly as the capture frames it.
    private func frame(at t: TimeInterval) -> PreviewFrame {
        let (bias, lensID, shown, image) = state.withLock { s in (s.bias, s.lensID, s.shown, s.previews[s.shown]) }
        var img = image ?? chart
        if bias != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: bias]) }
        // Exposure compensation brightens the frame by raising the (simulated) exposure time.
        let m = meterings.indices.contains(shown) ? meterings[shown] : nil
        return PreviewFrame(image: img, timestamp: t, exposureDuration: m.map { $0.exposureDuration * pow(2, bias) },
                            iso: m?.iso, aperture: m?.aperture, lensID: lensID, isFrontFacing: lensID == "mock.front")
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
