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

/// Latest preview frame, shared between the frame task and the Metal views (any thread).
final class PreviewFrameStore: Sendable {
    private let latest = Mutex<CIImage?>(nil)
    func set(_ image: CIImage) { latest.withLock { $0 = image } }
    func get() -> CIImage? { latest.withLock { $0 } }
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
    var subjectPreviewEnabled = true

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

    func start() async {
        let caps = await source.capabilities()
        lenses = caps.lenses
        let preferredZoom = settings.defaultLens == .ultraWide ? 0.5 : 1
        lensID = lensID ?? caps.lenses.first { $0.position == .back && $0.zoomFactor == preferredZoom }?.id
            ?? caps.lenses.first { $0.position == .back && $0.zoomFactor == 1 }?.id
        do {
            try await source.configure(configuration)
            try await source.start()
        } catch {
            message = "Camera unavailable"
            return
        }
        startFrameTask()
    }

    func stop() async {
        frameTask?.cancel()
        frameTask = nil
        await source.stop()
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
            for await frame in stream {
                if Task.isCancelled { break }
                let looked = Developer.shared.previewLook(frame.image, parameters: params.get())
                store.set(looked)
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

    func selectLens(_ id: String) {
        lensID = id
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
            do {
                let photo = try await source.capture(CaptureRequest(recipe: recipe, burstID: burstID, aspect: aspect))
                flashOverlay = false
                await onCapture?(photo, recipe, burstID)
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
