#if os(iOS)
import AVFoundation
import CoreImage
import Foundation
import ImageIO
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
    private var captureAngle: CGFloat = 90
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
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { throw CaptureError.unavailable("session did not start") }
    }

    func stop() {
        wantsRunning = false
        lockTask?.cancel()
        if session.isRunning { session.stopRunning() }
    }

    func configure(_ new: CaptureConfiguration) throws {
        let old = configuration
        configuration = new
        if input == nil || new.lensID != old.lensID {
            try configureSession()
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
        if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(frames, queue: videoQueue)
            session.addOutput(videoOutput)
        }
        // Mirroring is done by the preview view for the front camera, never in the buffers.
        if let connection = videoOutput.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        session.commitConfiguration()

        // Pick the RAW format for this lens (formats only update after commit).
        capturePath = chooseCapturePath()
        log.info("camera \(device.localizedName, privacy: .public): \(String(describing: self.capturePath), privacy: .public)")

        frames.setDevice(device)
        setUpRotation(for: device)
        prepareDevice(device)
        applyExposureBias()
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

    /// Horizon-level angle for capture, applied to the photo and preview connections. We draw
    /// the preview ourselves (no preview layer), so the capture angle keeps frames upright too.
    private func setUpRotation(for device: AVCaptureDevice) {
        rotationObservation?.invalidate()
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotationCoordinator = coordinator
        applyRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
        // KVO updates arrive on the main queue; hop back onto the session queue.
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { await self?.applyRotation(angle) }
        }
    }

    private func applyRotation(_ angle: CGFloat) {
        captureAngle = angle
        for connection in [photoOutput.connection(with: .video), videoOutput.connection(with: .video)].compactMap({ $0 })
        where connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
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
        let devicePoint = CameraGeometry.devicePoint(fromPreview: point, rotationAngle: captureAngle, mirrored: mirrored)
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
        defer { inFlight[id] = nil }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CapturedPhoto, Error>) in
            let delegate = PhotoCaptureDelegate(kind: kind, fileExtension: fileExtension, lensLabel: lensLabel,
                                                continuation: continuation)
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
        log.info("session interrupted, reason \(reason)")
    }

    /// Restart the session once automatically after a runtime error (e.g. media services reset).
    private func handleRuntimeError(code: Int) {
        log.error("session runtime error \(code)")
        guard wantsRunning, !restartAttempted else { return }
        restartAttempted = true
        session.startRunning()
    }

    private func resumeIfNeeded() {
        guard wantsRunning, !session.isRunning else { return }
        session.startRunning()
    }
}

// MARK: - Photo delegate

/// One per capture. Resumes its continuation exactly once: with the photo when the capture
/// finishes, or with an error.
final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let kind: CapturedPhoto.Kind
    private let fileExtension: String
    private let lensLabel: String
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CapturedPhoto, Error>?
    private var result: CapturedPhoto?
    private var failure: Error?

    init(kind: CapturedPhoto.Kind, fileExtension: String, lensLabel: String, continuation: CheckedContinuation<CapturedPhoto, Error>) {
        self.kind = kind
        self.fileExtension = fileExtension
        self.lensLabel = lensLabel
        self.continuation = continuation
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        let duration = (exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        let data = error == nil ? photo.fileDataRepresentation() : nil
        lock.withLock {
            if let error { failure = error; return }
            guard let data else { failure = CaptureError.captureFailed("no photo data"); return }
            result = CapturedPhoto(data: data, kind: kind, fileExtension: fileExtension, captureDate: Date(),
                                   lensLabel: lensLabel, iso: iso, exposureDuration: duration)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let (continuation, outcome): (CheckedContinuation<CapturedPhoto, Error>?, Result<CapturedPhoto, Error>) = lock.withLock {
            defer { self.continuation = nil }
            if let error { return (self.continuation, .failure(CaptureError.captureFailed(error.localizedDescription))) }
            if let failure { return (self.continuation, .failure(CaptureError.captureFailed(failure.localizedDescription))) }
            if let result { return (self.continuation, .success(result)) }
            return (self.continuation, .failure(CaptureError.captureFailed("no photo")))
        }
        continuation?.resume(with: outcome)
    }
}

// MARK: - Preview frames

/// Receives video frames on the video queue and fans them out to preview streams.
final class FrameHub: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<PreviewFrame>.Continuation] = [:]
    private weak var device: AVCaptureDevice?

    func setDevice(_ device: AVCaptureDevice) { lock.withLock { self.device = device } }

    func makeStream() -> AsyncStream<PreviewFrame> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<PreviewFrame>.makeStream(bufferingPolicy: .bufferingNewest(1))
        lock.withLock { continuations[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let (targets, device) = lock.withLock { (Array(continuations.values), self.device) }
        guard !targets.isEmpty else { return }
        // Device exposure properties are safe to read from any thread (they're KVO-observable).
        let duration = device.map { CMTimeGetSeconds($0.exposureDuration) }
        let frame = PreviewFrame(image: CIImage(cvPixelBuffer: pixelBuffer),
                                 timestamp: CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)),
                                 exposureDuration: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                                 iso: device.map { Double($0.iso) },
                                 aperture: device.map { Double($0.lensAperture) })
        for continuation in targets { continuation.yield(frame) }
    }
}
#endif
