import CaptureKit
import CoreImage
import DevelopCore
import DevelopKit
import Foundation
import Observation
import Synchronization
import UIKit

enum TimerSetting: Int, CaseIterable { case off = 0, three = 3, ten = 10 }
enum BurstSetting: Int, CaseIterable { case off = 1, three = 3, five = 5 }

/// A looked preview frame, tagged with the camera that produced it.
struct LiveFrame: @unchecked Sendable {
    var image: CIImage
    var lensID: String?
    var isFrontFacing: Bool
    var sequence: Int
}

/// Latest preview frame, shared between the frame task and the Metal views (any thread), plus
/// the lens the user wants (frames from any other lens are a pending switch) and counters for
/// the `-previewDebug` overlay.
final class PreviewFrameStore: Sendable {
    private struct State {
        var latest: LiveFrame?
        var wantedLens: String?
        var sequence = 0
        var rendered = 0
        var renderFailure: String?
    }
    private let state = Mutex(State())

    func set(_ image: CIImage, lensID: String?, isFrontFacing: Bool) {
        state.withLock { s in
            s.sequence += 1
            s.latest = LiveFrame(image: image, lensID: lensID, isFrontFacing: isFrontFacing, sequence: s.sequence)
        }
    }
    func get() -> LiveFrame? { state.withLock { $0.latest } }
    var wantedLens: String? {
        get { state.withLock { $0.wantedLens } }
        set { state.withLock { $0.wantedLens = newValue } }
    }
    func noteRendered() { state.withLock { $0.rendered += 1 } }
    func noteRenderFailure(_ message: String) { state.withLock { $0.renderFailure = message } }
    var counts: (frames: Int, rendered: Int, renderFailure: String?) {
        state.withLock { s in
            let lens = s.latest.map { "lens \($0.lensID ?? "?")\($0.isFrontFacing ? " front" : "") wanted \(s.wantedLens ?? "?")" }
            return (s.sequence, s.rendered, [s.renderFailure, lens].compactMap { $0 }.joined(separator: "  "))
        }
    }
}

/// Look parameters the frame task reads off the main actor.
final class PreviewLookBox: Sendable {
    private let value: Mutex<LookParameters>
    init(_ parameters: LookParameters) { value = Mutex(parameters) }
    func set(_ parameters: LookParameters) { value.withLock { $0 = parameters } }
    func get() -> LookParameters { value.withLock { $0 } }
}

/// Camera screen state. UI binds to this; all camera work goes through `CaptureSource`.
@MainActor @Observable
final class CameraModel {
    let source: any CaptureSource
    let settings: AppSettings
    let frames = PreviewFrameStore()

    var look: LookID = .cream { didSet { lookChanged() } }
    /// Camera adjustments, saved per look and copied into each photo's recipe (SPEC §4.4).
    var adjustments: [LookID: Adjustments] = [:] { didSet { previewParameters.set(currentParameters) } }
    var sharpen: SharpenLevel = .standard
    var noiseReduction: NoiseReductionLevel = .auto
    /// Low light detected for a couple of seconds: show the Night chip (SPEC §4.1, §7.3).
    private(set) var isDark = false
    /// The look to return to when the Night chip is tapped off.
    private(set) var lookBeforeNight: LookID?
    var lenses: [CameraLens] = []
    var lensID: String?
    var flash: FlashMode = .off
    var timer: TimerSetting = .off
    var burst: BurstSetting = .off
    var aspect: AspectRatio = .fourThree
    var exposureBias: Double = 0
    var showGrid: Bool {
        get { settings.showGrid }
        set { settings.showGrid = newValue }
    }
    var subjectPreviewEnabled: Bool {
        get { settings.subjectPreview }
        set { settings.subjectPreview = newValue }
    }
    /// The system offers the outer-display accessory right now (iPhone Duo, camera running).
    var subjectPreviewAvailable = false
    /// Width ÷ height of the upright live frame (nil before the first frame).
    private(set) var frameAspect: Double?
    /// The viewfinder's visible photo as a crop of the camera frame; goes into each capture's
    /// recipe, so the photo is exactly what the viewfinder showed (set by the viewfinder).
    var viewfinderCrop: CropRect?
    /// Whether the camera is delivering (or should be).
    private(set) var isRunning = false
    /// Camera access was refused: the viewfinder says so instead of staying black.
    private(set) var accessDenied = false
    /// `-previewDebug`: pipeline counters shown over the viewfinder.
    private(set) var diagnostics: CaptureDiagnostics?
    private(set) var rendererCounts: (frames: Int, rendered: Int, renderFailure: String?) = (0, 0, nil)

    /// Sheets owned by the camera screen.
    var showAdjust = false
    var showSettings = false

    var countdown: Int?
    var isCapturing = false
    var flashOverlay = false
    var lastThumbnail: UIImage?
    var message: String?
    var lookBanner: String?

    /// Hands a capture to the library (set by AppModel).
    var onCapture: (@MainActor (CapturedPhoto, EditRecipe, UUID?) async -> Void)?

    /// Look parameters read by the frame task (off main).
    private let previewParameters = PreviewLookBox(LookRegistry.latest(.cream).parameters)
    private var frameTask: Task<Void, Never>?
    private var diagnosticsTask: Task<Void, Never>?
    private var starting = false
    private var reportedRecoveries = 0
    static let previewDebug = ProcessInfo.processInfo.arguments.contains("-previewDebug")
    private var bannerTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?

    init(source: any CaptureSource, settings: AppSettings) {
        self.source = source
        self.settings = settings
    }

    /// Binding target for the Adjust sheet: the current look's adjustments.
    var currentAdjustments: Adjustments {
        get { adjustments[look] ?? .zero }
        set { adjustments[look] = newValue }
    }
    var isModified: Bool { !(adjustments[look] ?? .zero).isZero || sharpen != .standard || noiseReduction != .auto }
    var showsNightChip: Bool { settings.nightChip && (isDark || lookBeforeNight != nil) }

    func resetAdjustments() {
        adjustments[look] = nil
        sharpen = .standard
        noiseReduction = .auto
    }

    /// Night chip: switch to Night, or back to the look you had.
    func toggleNight() {
        if look == .night, let previous = lookBeforeNight {
            lookBeforeNight = nil
            select(previous)
        } else if look != .night {
            lookBeforeNight = look
            select(.night)
        }
    }

    var currentLens: CameraLens? { lenses.first { $0.id == lensID } }
    var currentParameters: LookParameters {
        (adjustments[look] ?? .zero).applied(to: LookRegistry.latest(look).parameters)
    }

    /// Starts the camera. Safe to call again (on becoming active, after onboarding grants
    /// access, when the camera is uncovered): it does nothing while running or starting.
    func start() async {
        guard !isRunning, !starting else { return }
        starting = true
        defer { starting = false }
        if lenses.isEmpty {
            let caps = await source.capabilities()
            lenses = caps.lenses
            let preferredZoom = settings.defaultLens == .ultraWide ? 0.5 : 1
            lensID = lensID ?? caps.lenses.first { $0.position == .back && $0.zoomFactor == preferredZoom }?.id
                ?? caps.lenses.first { $0.position == .back && $0.zoomFactor == 1 }?.id
        }
        frames.wantedLens = lensID
        // Subscribe before starting, so the first frame isn't missed.
        startFrameTask()
        do {
            try await source.configure(configuration)
            try await source.start()
        } catch CaptureError.notAuthorized {
            frameTask?.cancel()
            accessDenied = true
            CrashReporting.breadcrumb("camera", "start: not authorized")
            return
        } catch {
            frameTask?.cancel()
            message = "Camera unavailable"
            CrashReporting.breadcrumb("camera", "start failed: \(type(of: error))")
            return
        }
        isRunning = true
        accessDenied = false
        startDiagnostics()
    }

    func stop() async {
        isRunning = false
        frameTask?.cancel()
        frameTask = nil
        diagnosticsTask?.cancel()
        diagnosticsTask = nil
        await source.stop()
    }

    /// The viewfinder's interface orientation (preview frames are rotated to it).
    func setInterfaceOrientation(_ orientation: ViewfinderOrientation) {
        Task { await source.setInterfaceOrientation(orientation) }
    }

    /// Every 2 s: forwards watchdog recoveries to crash-report breadcrumbs, and feeds the
    /// `-previewDebug` overlay.
    private func startDiagnostics() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                let d = await source.diagnostics()
                if d.recoveries > reportedRecoveries {
                    reportedRecoveries = d.recoveries
                    CrashReporting.breadcrumb("viewfinder", d.lastIssue ?? "recovered")
                }
                if Self.previewDebug {
                    diagnostics = d
                    rendererCounts = frames.counts
                }
            }
        }
    }

    private var configuration: CaptureConfiguration {
        CaptureConfiguration(lensID: lensID, flash: flash, lookMeteringBias: currentParameters.meteringBias)
    }

    private func startFrameTask() {
        frameTask?.cancel()
        let stream = source.previewFrames()
        let store = frames
        let params = previewParameters
        frameTask = Task.detached(priority: .userInitiated) { [weak self] in
            var gate = LowLightGate()
            var aspect: Double?
            for await frame in stream {
                if Task.isCancelled { break }
                let looked = Developer.shared.previewLook(frame.image, parameters: params.get())
                store.set(looked, lensID: frame.lensID, isFrontFacing: frame.isFrontFacing)
                let e = frame.image.extent
                let frameAspect = e.height > 0 ? Double(e.width / e.height) : nil
                if let frameAspect, abs(frameAspect - (aspect ?? 0)) > 0.01 {
                    aspect = frameAspect
                    await MainActor.run { self?.frameAspect = frameAspect }
                }
                if let changed = gate.update(ev: frame.sceneEV100, at: frame.timestamp) {
                    await MainActor.run { self?.isDark = changed }
                }
            }
        }
    }

    // MARK: Look

    func select(_ newLook: LookID) {
        guard newLook != look else { return }
        if newLook != .night { lookBeforeNight = nil }
        look = newLook
    }

    func cycleLook(by step: Int) {
        let all = LookID.userFacing
        guard let i = all.firstIndex(of: look) else { return }
        select(all[(i + step + all.count) % all.count])
    }

    private func lookChanged() {
        let params = currentParameters
        previewParameters.set(params)
        UISelectionFeedbackGenerator().selectionChanged()
        lookBanner = look.displayName
        CrashReporting.breadcrumb("look", look.rawValue)
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.lookBanner = nil }
        }
        Task { try? await source.configure(configuration) }
    }

    // MARK: Lens / exposure

    /// The viewfinder holds and blurs the old camera's last frame until the new camera's
    /// first frame arrives, then cross-fades (`PreviewRenderer`); the session is reconfigured
    /// on its own queue.
    func selectLens(_ id: String) {
        guard id != lensID else { return }
        lensID = id
        frames.wantedLens = id
        UISelectionFeedbackGenerator().selectionChanged()
        Task { try? await source.configure(configuration) }
    }

    func setFlash(_ mode: FlashMode) {
        flash = mode
        Task { try? await source.configure(configuration) }
    }

    func setExposureBias(_ ev: Double) {
        exposureBias = (ev * 3).rounded() / 3
        let value = exposureBias
        Task { await source.setExposureBias(value) }
    }

    func focus(at point: CGPoint, lock: Bool) {
        Task { await source.focusAndExpose(at: point, lock: lock) }
    }

    // MARK: Capture

    func shutterPressed() {
        if countdown != nil {   // tap again cancels the timer
            countdownTask?.cancel()
            countdown = nil
            return
        }
        guard !isCapturing else { return }
        if timer == .off {
            Task { await captureSequence() }
        } else {
            countdownTask = Task { [weak self] in
                guard let self else { return }
                for remaining in stride(from: timer.rawValue, to: 0, by: -1) {
                    countdown = remaining
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
                countdown = nil
                await captureSequence()
            }
        }
    }

    private func captureSequence() async {
        isCapturing = true
        defer { isCapturing = false }
        let burstID = burst == .off ? nil : UUID()
        for _ in 0..<burst.rawValue {
            var recipe = EditRecipe(look: look, adjustments: adjustments[look] ?? .zero)
            recipe.sharpen = sharpen
            recipe.noiseReduction = noiseReduction
            flashOverlay = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            // What you see is what you get: the photo is cropped to the viewfinder's photo
            // frame (centred, so the front camera's mirroring doesn't move it).
            let crop = viewfinderCrop
            do {
                let photo = try await source.capture(CaptureRequest(recipe: recipe, burstID: burstID, aspect: aspect))
                flashOverlay = false
                var saved = recipe
                saved.crop = crop?.rotated(quarterTurns: photo.quarterTurnsFromPreview)
                await onCapture?(photo, saved, burstID)
            } catch {
                flashOverlay = false
                message = "Capture failed"
                CrashReporting.breadcrumb("capture", "failed: \(type(of: error))")
                return
            }
        }
    }
}

/// Night suggestion gate (SPEC §7.3): the scene must meter as low light (`SceneLight`, from
/// the exposure auto-exposure chose) for 2 s before the chip shows, and bright for 2 s before
/// it hides. No reading (nil EV) never counts as dark.
struct LowLightGate {
    static let hold: TimeInterval = 2
    private(set) var isLowLight = false
    private var pendingSince: TimeInterval?

    /// Returns the new state when it flips, otherwise nil.
    mutating func update(ev: Double?, at time: TimeInterval) -> Bool? {
        let target = ev.map { SceneLight.isLowLight(ev: $0, wasLowLight: isLowLight) } ?? false
        guard target != isLowLight else { pendingSince = nil; return nil }
        let since = pendingSince ?? time
        pendingSince = since
        guard time - since >= Self.hold else { return nil }
        isLowLight = target
        pendingSince = nil
        return target
    }
}
