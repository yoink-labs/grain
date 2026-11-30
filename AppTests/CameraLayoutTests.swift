import CoreGraphics
import SwiftUI
import Testing
@testable import CameraApp

/// Layout decisions for every device shape (SPEC §5): never letterbox a phone layout.
struct CameraLayoutTests {
    @Test func phoneIsCompact() {
        #expect(CameraLayoutKind.choose(size: CGSize(width: 402, height: 874), fold: nil) == .compact)
        #expect(CameraLayoutKind.choose(size: CGSize(width: 874, height: 402), fold: nil) == .compact)
    }

    @Test func duoOpenAndIPadAreWide() {
        #expect(CameraLayoutKind.choose(size: CGSize(width: 760, height: 820), fold: nil) == .wide)
        #expect(CameraLayoutKind.choose(size: CGSize(width: 1032, height: 1376), fold: nil) == .wide)
        #expect(CameraLayoutKind.choose(size: CGSize(width: 1376, height: 1032), fold: nil) == .wide)
    }

    @Test func halfFoldedWithHorizontalFoldIsTripod() {
        let size = CGSize(width: 820, height: 760)
        let fold = CGRect(x: 0, y: 372, width: 820, height: 16)
        #expect(CameraLayoutKind.choose(size: size, fold: fold) == .tripod(fold: fold))
    }

    @Test func verticalFoldStaysWide() {
        // Book-style fold (vertical): keep the wide layout; controls avoid the fold.
        let size = CGSize(width: 820, height: 760)
        #expect(CameraLayoutKind.choose(size: size, fold: CGRect(x: 402, y: 0, width: 16, height: 760)) == .wide)
    }

    @Test func brandNameComesFromConfig() {
        #expect(!AppBrand.displayName.isEmpty)
        #expect(AppBrand.displayName != "Camera", "AppDisplayName missing from Info.plist")
    }
}

struct CompactFrameTests {
    /// Duo outer display: 466×678 pt, right strip reserved for the status island and camera.
    static let duoInsets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)
    static let duoOcclusions = [CGRect(x: 382, y: 0, width: 84, height: 82)]

    @Test func duoOuterFillsTheWholeScreenWithASideRail() {
        let f = CompactFrame(screen: CGSize(width: 466, height: 678), insets: Self.duoInsets,
                             occlusions: Self.duoOcclusions, aspect: 4.0 / 3)
        // Viewfinder covers every point of the screen (crops ~8% of the 4:3 frame's width).
        #expect(f.photo.contains(CGRect(x: 0, y: 0, width: 466, height: 678)))
        #expect(f.topBar == nil)
        let rail = try! #require(f.rail)
        #expect(rail.minX == 382 && rail.minY >= 82, "rail sits in the strip, below the island")
        #expect(f.controls.maxX <= 382, "bottom controls stay left of the rail")
    }

    @Test func tallPhoneShowsTheTrueFrameOverABackdrop() {
        // 4:3 on a 19.5:9 phone would hide 39% of the photo if filled: frame at full width instead.
        let f = CompactFrame(screen: CGSize(width: 402, height: 874),
                             insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0), aspect: 4.0 / 3)
        #expect(abs(f.photo.width - 402) < 0.5 && abs(f.photo.height - 536) < 0.5)
        #expect(f.photo.minY >= 62 + CompactFrame.topBarHeight - 4)
        #expect(f.rail == nil && f.topBar != nil)
    }

    @Test func sixteenNineFillsATallPhone() {
        let f = CompactFrame(screen: CGSize(width: 402, height: 874),
                             insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0), aspect: 16.0 / 9)
        #expect(f.photo.contains(CGRect(x: 0, y: 0, width: 402, height: 874)))
    }

    @Test func squareOnDuoOuterFitsLeftOfTheRail() {
        let f = CompactFrame(screen: CGSize(width: 466, height: 678), insets: Self.duoInsets,
                             occlusions: Self.duoOcclusions, aspect: 1)
        #expect(abs(f.photo.width - 382) < 0.5 && abs(f.photo.height - 382) < 0.5)
    }

    @Test func photoFrameRuleFillsOnlyWhenItCropsLittle() {
        #expect(PhotoFrame.hiddenFraction(area: CGSize(width: 466, height: 678),
                                          photo: PhotoFrame.fillRect(in: CGSize(width: 466, height: 678), aspect: 4.0 / 3)) < 0.1)
        // Landscape area → landscape frame.
        let r = PhotoFrame.rect(in: CGSize(width: 800, height: 600), aspect: 4.0 / 3)
        #expect(abs(r.width - 800) < 0.5 && abs(r.height - 600) < 0.5)
    }
}
