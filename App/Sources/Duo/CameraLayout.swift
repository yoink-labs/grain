import CoreGraphics
import SwiftUI

/// Which camera layout fits the current container (SPEC §4–5). Chosen from geometry and the
/// fold, never from the device model, so iPhone, iPhone Duo (every pose) and iPad all get a
/// layout built for their space; nothing is letterboxed.
enum CameraLayoutKind: Equatable {
    /// Phone-sized (iPhone, Duo closed or Standing on the outer display).
    case compact
    /// Big, roughly square or landscape (Duo open flat, iPad): viewfinder + side rail.
    case wide
    /// Half-folded with a horizontal fold (Duo Seated): viewfinder on top, controls below.
    case tripod(fold: CGRect)

    /// Pure decision function (unit-tested).
    static func choose(size: CGSize, fold: CGRect?) -> CameraLayoutKind {
        if let fold, fold.width > fold.height, fold.minY > size.height * 0.25, fold.maxY < size.height * 0.75 {
            return .tripod(fold: fold)
        }
        let short = min(size.width, size.height)
        if short >= 600 || (size.width >= 700 && size.height >= 500) { return .wide }
        return .compact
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
