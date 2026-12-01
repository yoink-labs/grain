import CoreGraphics
import DevelopCore
import SwiftUI

/// Where the live camera frame and the photo sit on screen (pure; unit-tested).
///
/// The viewfinder fills the whole screen, like the system camera, whenever that hides only a
/// little of the camera frame (every iPhone Duo screen and pose, iPad, phones in 16:9).
/// What you see is what you get: `photo` is exactly the region that is saved. Anything on
/// screen outside it is dimmed, and the photo's crop (`crop`) goes into the recipe, so the
/// developed photo never shows area that wasn't in the viewfinder. The RAW original keeps the
/// full sensor, so the crop can be undone in the editor.
struct ViewfinderGeometry: Equatable {
    /// The live camera frame, in screen points. May extend past the screen (it's cropped there).
    var image: CGRect
    /// The photo that will be saved, in screen points; always inside `image` and the screen.
    var photo: CGRect
    /// Whether the camera frame covers the whole screen.
    var fills: Bool

    /// Fill the screen when that hides at most this fraction of the camera frame. Beyond it
    /// (4:3 on a 19.5:9 phone hides 39%) the frame fits the width instead, so the photo
    /// doesn't lose most of its pixels; the rest of the screen is the blurred feed.
    static let maxHiddenFraction = 0.25

    /// - Parameters:
    ///   - screen: The viewfinder's size.
    ///   - frameAspect: Width ÷ height of the upright camera frame (nil before the first frame:
    ///     4:3 in the screen's orientation).
    ///   - aspect: The photo's long edge ÷ short edge (4:3, 3:2, 1:1, 16:9). The photo takes the
    ///     camera frame's orientation.
    ///   - band: When the frame doesn't fill, it's centred in this vertical band if it fits there
    ///     (between the top controls and the bottom controls).
    init(screen: CGSize, frameAspect: Double?, aspect: Double, band: ClosedRange<CGFloat>? = nil) {
        let bounds = CGRect(origin: .zero, size: screen)
        let frameAspect = frameAspect ?? (screen.width >= screen.height ? 4.0 / 3 : 3.0 / 4)
        let frameSize = CGSize(width: frameAspect, height: 1)
        let fill = Self.place(frameSize, in: screen, fill: true)
        if Self.hiddenFraction(of: fill, in: bounds) <= Self.maxHiddenFraction {
            image = fill
            fills = true
        } else {
            var fit = Self.place(frameSize, in: screen, fill: false)
            if let band, band.upperBound - band.lowerBound >= fit.height {
                fit.origin.y = band.lowerBound + (band.upperBound - band.lowerBound - fit.height) / 2
            }
            image = fit
            fills = false
        }
        let visible = image.intersection(bounds)
        let photoSize = frameAspect >= 1 ? CGSize(width: aspect, height: 1) : CGSize(width: 1, height: aspect)
        let p = Self.place(photoSize, in: visible.size, fill: false)
        photo = p.offsetBy(dx: visible.minX, dy: visible.minY)
    }

    /// The photo as a crop of the camera frame (0…1, top-left origin), or nil when it's the
    /// whole frame. The frame and the photo share the same field of view and orientation, so
    /// this is also the crop of the photo itself.
    var crop: CropRect? {
        guard image.width > 0, image.height > 0 else { return nil }
        let c = CropRect(x: Double((photo.minX - image.minX) / image.width), y: Double((photo.minY - image.minY) / image.height),
                         width: Double(photo.width / image.width), height: Double(photo.height / image.height))
        let whole = abs(c.x) < 0.002 && abs(c.y) < 0.002 && abs(c.width - 1) < 0.004 && abs(c.height - 1) < 0.004
        return whole ? nil : c
    }

    /// Centres a rect of `size`'s aspect in `area`, filling or fitting it.
    static func place(_ size: CGSize, in area: CGSize, fill: Bool) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let sx = area.width / size.width, sy = area.height / size.height
        let s = fill ? max(sx, sy) : min(sx, sy)
        let w = size.width * s, h = size.height * s
        return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
    }

    static func hiddenFraction(of rect: CGRect, in bounds: CGRect) -> Double {
        let visible = rect.intersection(bounds)
        guard rect.width > 0, rect.height > 0, !visible.isNull else { return 1 }
        return 1 - Double((visible.width * visible.height) / (rect.width * rect.height))
    }
}

/// Side safe inset at least this wide counts as a reserved strip (Duo outer display's island).
enum CompactFrame {
    static let railMinInset: CGFloat = 44
}
