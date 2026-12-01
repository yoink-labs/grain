#if os(iOS)
import AVFoundation
import Foundation
import ImageIO

/// One per capture. Resumes its continuation exactly once: with the photo when the capture
/// finishes, or with an error.
final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let kind: CapturedPhoto.Kind
    private let fileExtension: String
    private let lensLabel: String
    private let quarterTurnsFromPreview: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CapturedPhoto, Error>?
    private var result: CapturedPhoto?
    private var failure: Error?

    init(kind: CapturedPhoto.Kind, fileExtension: String, lensLabel: String, quarterTurnsFromPreview: Int,
         continuation: CheckedContinuation<CapturedPhoto, Error>) {
        self.kind = kind
        self.fileExtension = fileExtension
        self.lensLabel = lensLabel
        self.quarterTurnsFromPreview = quarterTurnsFromPreview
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
                                   lensLabel: lensLabel, iso: iso, exposureDuration: duration,
                                   quarterTurnsFromPreview: quarterTurnsFromPreview)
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

#endif
