#if os(iOS)
import AVFoundation
import CoreImage
import Foundation
import os

/// The real camera (ARCHITECTURE §3.2, SPEC §6), built on AVFoundation.
///
/// All `AVCaptureSession` work happens inside `CameraController`, an actor whose executor is
/// a serial dispatch queue. Preview frames arrive on a separate video queue and go straight
/// to the streams handed out by `previewFrames()`, with no actor hop per frame.
///
/// Capture is single-frame Bayer RAW (DNG) on every lens that offers it. A lens without Bayer
/// RAW falls back to Apple ProRAW where supported, then to a processed HEIF with the least
/// Apple processing (`.speed`), which is marked `.processed` and never presented as RAW.
public final class AVCaptureSource: CaptureSource {
    private let controller: CameraController
    private let frames: FrameHub

    public init() {
        frames = FrameHub()
        controller = CameraController(frames: frames)
    }

    public func capabilities() async -> CaptureCapabilities { await controller.capabilities() }
    public func start() async throws { try await controller.start() }
    public func stop() async { await controller.stop() }
    public func configure(_ configuration: CaptureConfiguration) async throws { try await controller.configure(configuration) }
    public func focusAndExpose(at point: CGPoint, lock: Bool) async { await controller.focusAndExpose(at: point, lock: lock) }
    public func setExposureBias(_ ev: Double) async { await controller.setUserBias(ev) }
    public func previewFrames() -> AsyncStream<PreviewFrame> { frames.makeStream() }
    public func capture(_ request: CaptureRequest) async throws -> CapturedPhoto { try await controller.capture(request) }
    /// Preview rotation comes from the viewfinder's layer, not from the interface orientation,
    /// which on iPhone Duo's inner display isn't the phone's orientation.
    public func setViewfinderLayer(_ layer: ViewfinderLayer) async { await controller.setViewfinderLayer(layer) }
    public func diagnostics() async -> CaptureDiagnostics { await controller.diagnostics() }
}

// MARK: - Camera actor

actor CameraController {
    private let queue = DispatchSerialQueue(label: "dev.yoinklabs.camera.session", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let log = Logger(subsystem: "dev.yoinklabs.camera", category: "camera")
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "dev.yoinklabs.camera.video", qos: .userInteractive)
    private let frames: FrameHub

    private var input: AVCaptureDeviceInput?
    private var lenses: [CameraLens]?
    private var configuration = CaptureConfiguration()
    private var userBias = 0.0
    private var capturePath: CapturePath = .processed
    private var wantsRunning = false
    private var restartAttempted = false
    private var observers: [NSObjectProtocol] = []
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var previewRotationObservation: NSKeyValueObservation?
    private var viewfinderLayer = ViewfinderLayer(nil)
    private var captureAngle: CGFloat = 90
    private var previewAngle: CGFloat = 90
    private var interruption: String?
    private var recoveries = 0
    /// Which no-frames step comes next: re-attach the video output (even) or restart (odd).
    private var noFramesStep = 0
    private var lastIssue: String?
    private var lastRecovery: TimeInterval = 0
    private var watchdog: Task<Void, Never>?
    private var inFlight: [Int64: PhotoCaptureDelegate] = [:]
    private var lockTask: Task<Void, Never>?

    /// How the active lens records a photo.
    enum CapturePath: Equatable {
        case bayer(OSType)
        case proRAW(OSType)
        case processed
    }

    init(frames: FrameHub) {
        self.frames = frames
    }

    // MARK: Lenses

    func capabilities() -> CaptureCapabilities {
        let lenses = discoverLenses()
        let device = input?.device
        let range = device.map { Double($0.minExposureTargetBias)...Double($0.maxExposureTargetBias) } ?? -8...8
        // The UI offers ±3 EV at most.
        return CaptureCapabilities(lenses: lenses, exposureBiasRange: max(range.lowerBound, -3)...min(range.upperBound, 3))
    }

    private static var deviceTypes: [AVCaptureDevice.DeviceType] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera]
        if #available(iOS 27.1, *) {
            // iPhone Duo's cameras on the outer and inner displays.
            types += [.builtInOuterUltraWideCamera, .builtInInnerUltraWideCamera]
        }
        return types
    }

    /// Physical cameras only: RAW is per physical device, never a virtual multi-camera.
    private func discoverLenses() -> [CameraLens] {
        if let lenses { return lenses }
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: Self.deviceTypes, mediaType: .video, position: .unspecified).devices
        let back = devices.filter { $0.position == .back }
        let wide = back.first { $0.deviceType == .builtInWideAngleCamera }
        let wideFOV = wide.map { Double($0.activeFormat.videoFieldOfView) }
        var result: [CameraLens] = []
        func add(_ device: AVCaptureDevice, position: CameraLens.Position, zoom: Double) {
            guard !result.contains(where: { $0.id == device.uniqueID }) else { return }
            result.append(CameraLens(id: device.uniqueID, position: position, zoomFactor: zoom,
                                     supportsRAW: position == .back, supportsFlash: device.hasFlash))
        }
        if let ultra = back.first(where: { $0.deviceType == .builtInUltraWideCamera }) { add(ultra, position: .back, zoom: 0.5) }
        if let wide { add(wide, position: .back, zoom: 1) }
        if let tele = back.first(where: { $0.deviceType == .builtInTelephotoCamera }) {
            add(tele, position: .back, zoom: Self.zoom(of: tele, relativeToFOV: wideFOV) ?? 2)
        }
        if wide == nil, let main = back.first {
            // No standard wide (e.g. a Duo rear camera reported under another type): use it as 1×.
            add(main, position: .back, zoom: 1)
        }
        let front = devices.first { $0.position == .front && $0.deviceType == .builtInWideAngleCamera }
            ?? devices.first { $0.position == .front }
        if let front { add(front, position: .front, zoom: 1) }
        lenses = result
        return result
    }

    /// Zoom relative to the main camera from horizontal fields of view, to the nearest 0.5×.
    static func zoom(of device: AVCaptureDevice, relativeToFOV wideFOV: Double?) -> Double? {
        guard let wideFOV, wideFOV > 0 else { return nil }
        let fov = Double(device.activeFormat.videoFieldOfView)
        guard fov > 0 else { return nil }
        let ratio = tan(wideFOV * .pi / 360) / tan(fov * .pi / 360)
        return max(1, (ratio * 2).rounded() / 2)
    }

    // MARK: Session

    func start() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw CaptureError.notAuthorized }
        default:
            throw CaptureError.notAuthorized
        }
        if input == nil { try configureSession() }
        observeSession()
        wantsRunning = true
        restartAttempted = false
        // A stale interruption (its end notification missed while stopped) would keep the
        // watchdog off for good; a live one is re-reported by the session.
        interruption = nil
        if !session.isRunning { session.startRunning() }
        log.info("session started: running \(self.session.isRunning), interrupted \(self.session.isInterrupted)")
        guard session.isRunning || session.isInterrupted else {
            wantsRunning = false   // nothing may restart it behind the caller's back
            throw CaptureError.unavailable("session did not start")
        }
        startWatchdog()
    }

    func stop() {
        wantsRunning = false
        lockTask?.cancel()
        watchdog?.cancel()
        watchdog = nil
        if session.isRunning { session.stopRunning() }
    }

    /// Configuration only ever touches the session here, on the session queue (this actor's
    /// executor), between `beginConfiguration` and `commitConfiguration`.
    func configure(_ new: CaptureConfiguration) throws {
        let old = configuration
        configuration = new
        // Never configure a camera before access is granted: creating an input then fails (or
        // prompts out of turn), and the session would stay empty until relaunch.
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        if input == nil || new.lensID != old.lensID {
            do { try configureSession() } catch {
                // Keep describing the camera that's actually in use, so a retry isn't skipped.
                configuration = old
                throw error
            }
        } else if new.lookMeteringBias != old.lookMeteringBias {
            applyExposureBias()
        }
    }

    /// Builds the session on first use, or swaps the camera input when the lens changes.
    private func configureSession() throws {
        guard let device = resolveDevice(configuration.lensID) else {
            throw CaptureError.unavailable("no camera")
        }
        if input?.device.uniqueID == device.uniqueID { return }
        let newInput: AVCaptureDeviceInput
        do { newInput = try AVCaptureDeviceInput(device: device) } catch {
            throw CaptureError.unavailable("camera input: \(error.localizedDescription)")
        }

        session.beginConfiguration()
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        // iPhone Duo open behaves like an iPad: without this, sharing the screen with another
        // app interrupts the camera and the viewfinder goes blank.
        if session.isMultitaskingCameraAccessSupported, !session.isRunning, !session.isMultitaskingCameraAccessEnabled {
            session.isMultitaskingCameraAccessEnabled = true
        }
        if let input { session.removeInput(input) }
        guard session.canAddInput(newInput) else {
            if let input { session.addInput(input) }
            session.commitConfiguration()
            throw CaptureError.unavailable("can't use this camera")
        }
        session.addInput(newInput)
        input = newInput
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            // Bayer RAW requires `.speed`; ProRAW may use `.balanced`. Set once, up front.
            photoOutput.maxPhotoQualityPrioritization = .balanced
        }
        if !session.outputs.contains(videoOutput) {
            if session.canAddOutput(videoOutput) {
                addVideoOutput()
            } else {
                // Capture would still work, but the viewfinder would never get a frame.
                log.fault("can't add the video data output for \(device.localizedName, privacy: .public)")
                lastIssue = "video output rejected"
            }
        }
        session.commitConfiguration()

        // Pick the RAW format for this lens (formats only update after commit).
        capturePath = chooseCapturePath()
        let w = videoOutput.videoSettings?[kCVPixelBufferWidthKey as String] as? Int ?? 0
        let h = videoOutput.videoSettings?[kCVPixelBufferHeightKey as String] as? Int ?? 0
        log.info("camera \(device.localizedName, privacy: .public): \(String(describing: self.capturePath), privacy: .public), preview buffers \(w)×\(h), outputs \(self.session.outputs.count)")

        setUpRotation(for: device)
        prepareDevice(device)
        applyExposureBias()
    }

    /// Preview-sized BGRA buffers (roughly screen size, never full sensor resolution): the
    /// viewfinder runs a look cube on every frame, and full-size buffers starve the camera's
    /// buffer pool and the GPU. Same field of view as the photo.
    private func addVideoOutput() {
        videoOutput.automaticallyConfiguresOutputBufferDimensions = false
        videoOutput.deliversPreviewSizedOutputBuffers = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(frames, queue: videoQueue)
        session.addOutput(videoOutput)
        // Mirroring is done by the preview view for the front camera, never in the buffers.
        if let connection = videoOutput.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func resolveDevice(_ id: String?) -> AVCaptureDevice? {
        // Any physical camera by unique ID works, including ones handed over from a Duo
        // `AVCaptureDeviceDirectionCoordinator` descriptor that aren't in `lenses`.
        if let id, let device = AVCaptureDevice(uniqueID: id) { return device }
        let lenses = discoverLenses()
        let fallback = lenses.first { $0.position == .back && $0.zoomFactor == 1 } ?? lenses.first
        return fallback.flatMap { AVCaptureDevice(uniqueID: $0.id) }
    }

    private func chooseCapturePath() -> CapturePath {
        if photoOutput.isAppleProRAWEnabled { photoOutput.isAppleProRAWEnabled = false }
        if let bayer = photoOutput.availableRawPhotoPixelFormatTypes.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) {
            return .bayer(bayer)
        }
        if photoOutput.isAppleProRAWSupported {
            photoOutput.isAppleProRAWEnabled = true
            if let pro = photoOutput.availableRawPhotoPixelFormatTypes.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) {
                return .proRAW(pro)
            }
            photoOutput.isAppleProRAWEnabled = false
        }
        return .processed
    }

    /// Continuous AF/AE, no zoom (Bayer RAW requires a zoom factor of 1).
    private func prepareDevice(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.videoZoomFactor != 1 { device.videoZoomFactor = 1 }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.isSubjectAreaChangeMonitoringEnabled = true
        } catch {
            log.error("lockForConfiguration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Rotation

    /// Photos follow the device's horizon-level angle, like the system camera. Preview frames
    /// get the coordinator's horizon-level angle for the viewfinder's layer, which accounts for
    /// the screen that layer is on: on iPhone Duo's inner display the interface orientation
    /// isn't the phone's orientation relative to its cameras, so mapping one onto the other
    /// turned the viewfinder 90°. The two angles differ when the interface doesn't follow the
    /// device (rotation lock); the viewfinder crop is then rotated into the photo's orientation
    /// (`quarterTurnsFromPreview`).
    private func setUpRotation(for device: AVCaptureDevice) {
        rotationObservation?.invalidate()
        previewRotationObservation?.invalidate()
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: viewfinderLayer.layer)
        rotationCoordinator = coordinator
        // KVO updates arrive on the main queue; hop back onto the session queue. Observe before
        // the first read, so an update that lands in between isn't lost.
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { await self?.applyRotation(angle) }
        }
        previewRotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, _ in
            Task { await self?.applyPreviewRotation() }
        }
        applyRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
        log.info("rotation: capture \(coordinator.videoRotationAngleForHorizonLevelCapture), preview \(self.previewAngle) (layer \(self.viewfinderLayer.layer != nil))")
    }

    private func applyRotation(_ angle: CGFloat) {
        captureAngle = angle
        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        applyPreviewRotation()
    }

    /// The viewfinder entered or left a window. The coordinator follows its layer's screen by
    /// itself while the layer stays in a window; a layer out of any window reads 0°, so the
    /// preview falls back to the capture angle until a layer is back in one.
    func setViewfinderLayer(_ report: ViewfinderLayer) {
        if report.inWindow {
            viewfinderLayer = report
        } else {
            // Another viewfinder (full screen ↔ tripod) may already have taken over.
            guard report.layer === viewfinderLayer.layer else { return }
            viewfinderLayer = ViewfinderLayer(nil)
        }
        if let device = input?.device { setUpRotation(for: device) }
    }

    /// Without the viewfinder's layer (not on screen yet) the preview uses the capture angle.
    private func applyPreviewRotation() {
        var angle = captureAngle
        if let coordinator = rotationCoordinator, coordinator.previewLayer != nil {
            angle = coordinator.videoRotationAngleForHorizonLevelPreview
        }
        guard let connection = videoOutput.connection(with: .video) else { return }
        guard connection.isVideoRotationAngleSupported(angle) else {
            log.error("preview rotation \(angle) not supported")
            return
        }
        previewAngle = angle
        if connection.videoRotationAngle != angle { connection.videoRotationAngle = angle }
    }

    /// Clockwise quarter turns from the preview frame to the photo.
    private var quarterTurnsFromPreview: Int {
        ((Int(((captureAngle - previewAngle) / 90).rounded()) % 4) + 4) % 4
    }

    // MARK: Exposure and focus

    func setUserBias(_ ev: Double) {
        userBias = ev
        applyExposureBias()
    }

    /// User exposure compensation plus the look's metering bias (SPEC §6.2), clamped.
    private func applyExposureBias() {
        guard let device = input?.device else { return }
        let total = Float(userBias + configuration.lookMeteringBias)
        let clamped = min(max(total, device.minExposureTargetBias), device.maxExposureTargetBias)
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(clamped, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            log.error("exposure bias failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func focusAndExpose(at point: CGPoint, lock: Bool) {
        guard let device = input?.device else { return }
        let mirrored = device.position == .front
        // The tap is in preview-frame coordinates, which are rotated by `previewAngle`.
        let devicePoint = CameraGeometry.devicePoint(fromPreview: point, rotationAngle: previewAngle, mirrored: mirrored)
        lockTask?.cancel()
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = devicePoint }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = devicePoint }
            if lock {
                // Meter and focus once at the point, then hold.
                if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
                if device.isExposureModeSupported(.autoExpose) { device.exposureMode = .autoExpose }
            } else {
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            }
            device.isSubjectAreaChangeMonitoringEnabled = !lock
            device.unlockForConfiguration()
        } catch {
            log.error("focus failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard lock else { return }
        let id = device.uniqueID
        lockTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await self?.holdFocusAndExposure(deviceID: id)
        }
    }

    private func holdFocusAndExposure(deviceID: String) {
        guard let device = input?.device, device.uniqueID == deviceID else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            device.unlockForConfiguration()
        } catch {
            log.error("AE/AF lock failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Capture

    func capture(_ request: CaptureRequest) async throws -> CapturedPhoto {
        guard session.isRunning, let device = input?.device else { throw CaptureError.unavailable("camera not running") }
        let settings: AVCapturePhotoSettings
        let kind: CapturedPhoto.Kind
        let fileExtension: String
        switch capturePath {
        case .bayer(let format):
            settings = AVCapturePhotoSettings(rawPixelFormatType: format)
            settings.photoQualityPrioritization = .speed
            kind = .bayerRAW; fileExtension = "dng"
        case .proRAW(let format):
            settings = AVCapturePhotoSettings(rawPixelFormatType: format)
            settings.photoQualityPrioritization = .balanced
            // ProRAW is a (linear) DNG and develops through the RAW path like Bayer RAW.
            kind = .bayerRAW; fileExtension = "dng"
        case .processed:
            if photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.photoQualityPrioritization = .speed
            kind = .processed; fileExtension = "heic"
        }
        let flash = Self.flashMode(configuration.flash)
        settings.flashMode = photoOutput.supportedFlashModes.contains(flash) ? flash : .off
        if device.videoZoomFactor != 1, case .bayer = capturePath { prepareDevice(device) }

        let lensLabel = discoverLenses().first { $0.id == device.uniqueID }?.label ?? device.localizedName
        let id = settings.uniqueID
        let turns = quarterTurnsFromPreview
        defer { inFlight[id] = nil }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CapturedPhoto, Error>) in
            let delegate = PhotoCaptureDelegate(kind: kind, fileExtension: fileExtension, lensLabel: lensLabel,
                                                quarterTurnsFromPreview: turns, continuation: continuation)
            inFlight[id] = delegate   // the photo output doesn't keep its delegate alive
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    static func flashMode(_ mode: FlashMode) -> AVCaptureDevice.FlashMode {
        switch mode { case .off: .off; case .auto: .auto; case .on: .on }
    }

    // MARK: Interruptions

    private func observeSession() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
            let code = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.code ?? 0
            Task { await self?.handleRuntimeError(code: code) }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            Task { await self?.resumeIfNeeded() }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue ?? -1
            Task { await self?.logInterruption(reason: reason) }
        })
    }

    private func logInterruption(reason: Int) {
        let name = switch AVCaptureSession.InterruptionReason(rawValue: reason) {
        case .videoDeviceNotAvailableInBackground: "in background"
        case .audioDeviceInUseByAnotherClient: "audio in use"
        case .videoDeviceInUseByAnotherClient: "camera in use by another app"
        case .videoDeviceNotAvailableWithMultipleForegroundApps: "multiple foreground apps"
        case .videoDeviceNotAvailableDueToSystemPressure: "system pressure"
        default: "reason \(reason)"
        }
        interruption = name
        log.info("session interrupted: \(name, privacy: .public)")
    }

    /// Restart the session once automatically after a runtime error (e.g. media services reset).
    private func handleRuntimeError(code: Int) {
        log.error("session runtime error \(code)")
        lastIssue = "runtime error \(code)"
        guard wantsRunning, !restartAttempted else { return }
        restartAttempted = true
        session.startRunning()
    }

    private func resumeIfNeeded() {
        interruption = nil
        guard wantsRunning, !session.isRunning else { return }
        session.startRunning()
    }

    // MARK: No-frames watchdog

    /// While the camera should be running, checks once a second that the viewfinder is getting
    /// frames. A stopped session is restarted; a running session that stops delivering frames
    /// (the "capture works but the viewfinder is blank" failure) gets its video output
    /// re-attached, then a full restart. Every step is logged with the pipeline counters.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                await checkFrames()
            }
        }
    }

    private func checkFrames() {
        guard wantsRunning, interruption == nil, !session.isInterrupted else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRecovery > 4 else { return }
        if !session.isRunning {
            note("session stopped while the camera is on; restarting")
            lastRecovery = now
            recoveries += 1
            session.startRunning()
            return
        }
        let stats = frames.stats()
        guard stats.subscribers > 0, let age = stats.lastFrameAge ?? stats.ageSinceReset, age > 2 else { return }
        lastRecovery = now
        if noFramesStep % 2 == 0 {
            note("no preview frames for \(String(format: "%.1f", age))s (delivered \(stats.delivered), dropped \(stats.dropped) \(stats.lastDropReason ?? "-")); re-attaching video output")
            session.beginConfiguration()
            session.removeOutput(videoOutput)
            if session.canAddOutput(videoOutput) { addVideoOutput() } else { log.fault("video output can't be re-added") }
            session.commitConfiguration()
            applyRotation(captureAngle)
        } else {
            note("still no preview frames after re-attaching; restarting the session")
            session.stopRunning()
            session.startRunning()
        }
        frames.resetClock()
        noFramesStep += 1
        recoveries += 1
    }

    private func note(_ issue: String) {
        lastIssue = issue
        log.error("viewfinder: \(issue, privacy: .public)")
    }

    func diagnostics() -> CaptureDiagnostics {
        let stats = frames.stats()
        var d = CaptureDiagnostics()
        d.sessionRunning = session.isRunning
        d.interrupted = interruption ?? (session.isInterrupted ? "interrupted" : nil)
        d.framesDelivered = stats.delivered
        d.framesDropped = stats.dropped
        d.lastDropReason = stats.lastDropReason
        d.lastFrameAge = stats.lastFrameAge
        d.bufferSize = stats.bufferSize
        d.recoveries = recoveries
        d.lastIssue = lastIssue
        return d
    }
}
#endif
