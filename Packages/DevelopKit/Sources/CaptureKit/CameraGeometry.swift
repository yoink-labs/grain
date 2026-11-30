import CoreGraphics

/// Coordinate conversions between what the viewfinder shows and the camera sensor.
public enum CameraGeometry {
    /// Converts a point in the upright preview (0…1, top-left origin, as the user sees it)
    /// to AVFoundation's point-of-interest space (0…1 in the sensor's native landscape frame).
    ///
    /// - Parameter rotationAngle: clockwise rotation applied to the sensor image to make it
    ///   upright (0, 90, 180, 270), i.e. the capture connection's `videoRotationAngle`.
    /// - Parameter mirrored: the preview is shown mirrored (front camera).
    public static func devicePoint(fromPreview point: CGPoint, rotationAngle: CGFloat, mirrored: Bool) -> CGPoint {
        let x = mirrored ? 1 - point.x : point.x, y = point.y
        let quarterTurns = ((Int((rotationAngle / 90).rounded()) % 4) + 4) % 4
        let p: CGPoint
        switch quarterTurns {
        case 1: p = CGPoint(x: y, y: 1 - x)        // portrait: sensor rotated 90° clockwise
        case 2: p = CGPoint(x: 1 - x, y: 1 - y)
        case 3: p = CGPoint(x: 1 - y, y: x)
        default: p = CGPoint(x: x, y: y)
        }
        return CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
    }
}
