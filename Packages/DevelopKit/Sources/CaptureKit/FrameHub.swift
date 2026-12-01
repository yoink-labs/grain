#if os(iOS)
import AVFoundation
import CoreImage
import Foundation
import os

/// Receives video frames on the video queue and fans them out to preview streams. Each frame
/// is tagged with the camera that produced it (from its connection), and counted.
final class FrameHub: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Stats {
        var subscribers = 0
        var delivered = 0
        var dropped = 0
        var lastDropReason: String?
        var lastFrameAge: Double?
        /// Seconds since the clock was last reset (start or recovery), for "no frame yet".
        var ageSinceReset: Double?
        var bufferSize: CGSize = .zero
    }

    private let lock = NSLock()
    private let log = Logger(subsystem: "dev.yoinklabs.camera", category: "frames")
    private var continuations: [UUID: AsyncStream<PreviewFrame>.Continuation] = [:]
    private var delivered = 0
    private var dropped = 0
    private var lastDropReason: String?
    private var lastFrame: TimeInterval?
    private var clockReset = ProcessInfo.processInfo.systemUptime
    private var bufferSize: CGSize = .zero

    func makeStream() -> AsyncStream<PreviewFrame> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<PreviewFrame>.makeStream(bufferingPolicy: .bufferingNewest(1))
        lock.withLock {
            continuations[id] = continuation
            clockReset = ProcessInfo.processInfo.systemUptime
        }
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    func stats() -> Stats {
        let now = ProcessInfo.processInfo.systemUptime
        return lock.withLock {
            Stats(subscribers: continuations.count, delivered: delivered, dropped: dropped, lastDropReason: lastDropReason,
                  lastFrameAge: lastFrame.map { now - max($0, clockReset) }, ageSinceReset: now - clockReset,
                  bufferSize: bufferSize)
        }
    }

    func resetClock() { lock.withLock { clockReset = ProcessInfo.processInfo.systemUptime } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let (targets, first) = lock.withLock { () -> ([AsyncStream<PreviewFrame>.Continuation], Bool) in
            delivered += 1
            lastFrame = ProcessInfo.processInfo.systemUptime
            let first = bufferSize != size
            bufferSize = size
            return (Array(continuations.values), first)
        }
        if first { log.info("preview buffers \(Int(size.width))×\(Int(size.height))") }
        guard !targets.isEmpty else { return }
        // The device that produced this frame (not the one selected since): exposure info and
        // the lens tag both come from it. Exposure properties are KVO-observable, safe anywhere.
        let device = (connection.inputPorts.first?.input as? AVCaptureDeviceInput)?.device
        let duration = device.map { CMTimeGetSeconds($0.exposureDuration) }
        let frame = PreviewFrame(image: CIImage(cvPixelBuffer: pixelBuffer),
                                 timestamp: CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)),
                                 exposureDuration: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                                 iso: device.map { Double($0.iso) },
                                 aperture: device.map { Double($0.lensAperture) },
                                 lensID: device?.uniqueID,
                                 isFrontFacing: device?.position == .front)
        for continuation in targets { continuation.yield(frame) }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let reason = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil) as? String
        let count = lock.withLock { () -> Int in
            dropped += 1
            lastDropReason = reason
            return dropped
        }
        // Late frames are normal under load; a steady stream of drops is what starves the viewfinder.
        if count == 1 || count % 300 == 0 {
            log.info("preview frames dropped: \(count) (\(reason ?? "unknown", privacy: .public))")
        }
    }
}
#endif
