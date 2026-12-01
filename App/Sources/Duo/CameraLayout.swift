import CoreGraphics
import SwiftUI

/// Which camera layout fits the current container (SPEC §4–5). Chosen from the fold, never
/// from the device model.
enum CameraLayoutKind: Equatable {
    /// Full-screen viewfinder with floating controls: iPhone, iPhone Duo inner and outer
    /// displays in every orientation, iPad.
    case fullScreen
    /// Half-folded with a horizontal fold (Duo Seated): viewfinder on top, controls below.
    case tripod(fold: CGRect)

    /// Pure decision function (unit-tested).
    static func choose(size: CGSize, fold: CGRect?) -> CameraLayoutKind {
        if let fold, fold.width > fold.height, fold.minY > size.height * 0.25, fold.maxY < size.height * 0.75 {
            return .tripod(fold: fold)
        }
        return .fullScreen
    }
}

/// Reads the active fold (division reserved region) on iOS 27.1+.
enum FoldReader {
    static func activeFold(_ proxy: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division).first(where: \.isActive)?.frame
        }
        return nil
    }
}
