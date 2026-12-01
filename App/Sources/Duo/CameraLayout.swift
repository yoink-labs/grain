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

/// Camera cutouts and other occlusions (iOS 27.1 reserved regions), for the camera and the
/// editor.
enum OcclusionReader {
    /// A side safe inset at least this wide is a reserved strip (the Duo outer display's
    /// island side); the editor puts its actions there.
    static let sideStripMinWidth: CGFloat = 44

    /// Active occlusions in full-screen coordinates (the proxy reports them relative to its safe area).
    static func regions(_ proxy: GeometryProxy) -> [CGRect] {
        if #available(iOS 27.1, *) {
            let i = proxy.safeAreaInsets
            return proxy.reservedRegions(kind: .occlusion).filter(\.isActive)
                .map { $0.frame.offsetBy(dx: i.leading, dy: i.top) }
        }
        return []
    }

    /// Top inset to respect. With occlusion info, only what the occlusions need (side cutouts
    /// don't push everything down); otherwise the system's top safe inset.
    static func topInset(insets: EdgeInsets, occlusions: [CGRect]) -> CGFloat {
        occlusions.isEmpty ? insets.top : min(insets.top, occlusions.map(\.maxY).min() ?? insets.top)
    }
}
